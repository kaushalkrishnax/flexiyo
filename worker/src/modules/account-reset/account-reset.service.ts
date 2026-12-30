import { AppError } from '../../core/app-error.js';
import { utcMonthKey, type Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import { generateId } from '../../ports/crypto.port.js';
import type { StoragePort } from '../../ports/storage.port.js';
import { EXPORT_MIN_R2_RETENTION_SECONDS } from '../data-export/data-export.service.js';
import type { AccountResetRepository } from './account-reset.repository.interface.js';
import {
  parseResetCursor,
  RESET_PHASE_ORDER,
  toAccountResetPublicDto,
  type AccountResetJobRecord,
  type AccountResetPublicDto,
  type ResetCursor,
} from './account-reset.types.js';

export const ACCOUNT_RESET_COUNTDOWN_SECONDS = 48 * 3600;
const RESET_LOCK_SECONDS = 5 * 60;
const READY_EXPORT_STATUSES = new Set(['ready', 'emailed', 'expired']);

export class AccountResetService {
  constructor(
    private readonly repo: AccountResetRepository,
    private readonly mediaStorage: StoragePort,
    private readonly config: AppConfig,
    private readonly clock: Clock,
  ) {}

  async scheduleReset(params: {
    userId: string;
    profileId: string;
    includeExport: boolean;
  }): Promise<AccountResetPublicDto> {
    const active = await this.repo.findActiveJobForUser(params.userId);
    if (active) {
      throw new AppError('RESET_ALREADY_SCHEDULED', 'An account reset is already scheduled', 409, {
        legacyBody: {
          code: 'RESET_ALREADY_SCHEDULED',
          error: 'An account reset is already scheduled',
          resetJobId: active.id,
        },
      });
    }

    if (params.includeExport) {
      const hasVault = await this.repo.hasVault(params.userId);
      if (!hasVault) {
        throw new AppError(
          'VAULT_REQUIRED',
          'Initialize your E2EE Key Vault before requesting an export',
          400,
          {
            legacyBody: {
              code: 'VAULT_REQUIRED',
              error: 'Initialize your E2EE Key Vault before requesting an export',
            },
          },
        );
      }
    }

    const nowSec = this.clock.nowSeconds();
    const resetJobId = generateId();
    const exportJobId = params.includeExport ? generateId() : null;
    const resetJob: AccountResetJobRecord = {
      id: resetJobId,
      userId: params.userId,
      profileId: params.profileId,
      includeExport: params.includeExport,
      exportJobId,
      status: 'scheduled',
      requestedAt: nowSec,
      resetAt: nowSec + ACCOUNT_RESET_COUNTDOWN_SECONDS,
      canceledAt: null,
      completedAt: null,
      cursorJson: null,
      lockedUntil: null,
      lastError: null,
      createdAt: nowSec,
      updatedAt: nowSec,
    };

    const created = await this.repo.createResetJobAtomic({
      resetJob,
      exportJob: exportJobId
        ? {
            id: exportJobId,
            userId: params.userId,
            profileId: params.profileId,
            snapshotAt: nowSec,
            requestedAt: nowSec,
            r2PurgeAt: nowSec + EXPORT_MIN_R2_RETENTION_SECONDS,
            createdAt: nowSec,
            updatedAt: nowSec,
          }
        : null,
    });

    if (!created) {
      throw new AppError('RESET_ALREADY_SCHEDULED', 'An account reset is already scheduled', 409, {
        legacyBody: {
          code: 'RESET_ALREADY_SCHEDULED',
          error: 'An account reset is already scheduled',
        },
      });
    }
    return toAccountResetPublicDto(resetJob);
  }

  async cancelReset(userId: string): Promise<AccountResetPublicDto> {
    const nowSec = this.clock.nowSeconds();
    const canceled = await this.repo.cancelScheduledJob(userId, nowSec);
    if (!canceled) {
      throw new AppError('RESET_NOT_CANCELABLE', 'Account reset cannot be canceled', 409, {
        legacyBody: {
          code: 'RESET_NOT_CANCELABLE',
          error: 'Account reset cannot be canceled',
        },
      });
    }
    return toAccountResetPublicDto(canceled);
  }

  async getStatus(userId: string): Promise<AccountResetPublicDto | null> {
    const job = await this.repo.findLatestJobForUser(userId);
    return job ? toAccountResetPublicDto(job) : null;
  }

  async advanceDueResets(limit = 50): Promise<{ transitioned: number; waiting: number }> {
    const nowSec = this.clock.nowSeconds();
    const jobs = await this.repo.listDueScheduledOrWaitingJobs(nowSec, limit);
    let transitioned = 0;
    let waiting = 0;

    for (const job of jobs) {
      if (job.includeExport && job.exportJobId) {
        const exportStatus = await this.repo.getExportJobStatus(job.exportJobId);
        if (!exportStatus || !READY_EXPORT_STATUSES.has(exportStatus)) {
          if (job.status !== 'waiting_export') {
            await this.repo.transitionJobStatus({
              jobId: job.id,
              status: 'waiting_export',
              nowSec,
            });
          }
          waiting += 1;
          continue;
        }
      }

      await this.repo.setProfileDataHiddenBeforeAt(job.profileId, job.resetAt);
      await this.repo.transitionJobStatus({
        jobId: job.id,
        status: 'pending_deletion',
        cursorJson: JSON.stringify({ phase: 'pins' }),
        nowSec,
      });
      transitioned += 1;
    }

    return { transitioned, waiting };
  }

  async processBudgetedDeletionBatch(): Promise<{
    processed: boolean;
    pausedForBudget: boolean;
    completed: boolean;
    phase?: string;
    readsUsed?: number;
    writesUsed?: number;
  }> {
    const nowSec = this.clock.nowSeconds();
    const monthKey = utcMonthKey(nowSec);
    const budget = await this.repo.getOrCreateDeletionBudget({
      monthKey,
      readLimit: this.config.resetDeleteMonthlyReadLimit,
      writeLimit: this.config.resetDeleteMonthlyWriteLimit,
      nowSec,
    });

    if (budget.readsUsed >= budget.readLimit || budget.writesUsed >= budget.writeLimit) {
      return {
        processed: false,
        pausedForBudget: true,
        completed: false,
        readsUsed: budget.readsUsed,
        writesUsed: budget.writesUsed,
      };
    }

    const job = await this.repo.claimNextDeletionJob(nowSec, nowSec + RESET_LOCK_SECONDS);
    if (!job) {
      return { processed: false, pausedForBudget: false, completed: false };
    }

    const cursor = parseResetCursor(job.cursorJson);
    const batchSize = this.config.resetDeleteBatchSize;
    let nextCursor: ResetCursor = cursor;

    try {
      let result;
      if (cursor.phase === 'pins') {
        result = await this.repo.runPinsPhaseBatch(job.profileId, job.resetAt, batchSize);
      } else if (cursor.phase === 'media') {
        result = await this.repo.runMediaPhaseBatch({
          profileId: job.profileId,
          resetAt: job.resetAt,
          limit: batchSize,
          cursorCreatedAt: cursor.lastCreatedAt,
          cursorId: cursor.lastId,
        });
      } else if (cursor.phase === 'flick_reactions') {
        result = await this.repo.runFlickReactionsPhaseBatch(job.profileId, job.resetAt, batchSize);
      } else if (cursor.phase === 'flicks') {
        result = await this.repo.runFlicksPhaseBatch(job.profileId, job.resetAt, batchSize);
      } else {
        result = await this.repo.runMessagesPhaseBatch(job.profileId, job.resetAt, batchSize);
      }

      for (const r2Key of result.r2KeysToDelete) {
        await this.mediaStorage.delete(r2Key).catch(() => {});
      }

      const updatedBudget = await this.repo.incrementDeletionBudget({
        monthKey,
        readsDelta: Math.max(1, result.rowsScanned),
        writesDelta: result.rowsDeletedOrUpdated,
        nowSec: this.clock.nowSeconds(),
      });

      if (result.done) {
        const idx = RESET_PHASE_ORDER.indexOf(cursor.phase);
        if (idx === RESET_PHASE_ORDER.length - 1) {
          await this.repo.transitionJobStatus({
            jobId: job.id,
            status: 'completed',
            cursorJson: JSON.stringify({ phase: 'messages' }),
            completedAt: this.clock.nowSeconds(),
            nowSec: this.clock.nowSeconds(),
          });
          return {
            processed: true,
            pausedForBudget: false,
            completed: true,
            phase: cursor.phase,
            readsUsed: updatedBudget.readsUsed,
            writesUsed: updatedBudget.writesUsed,
          };
        }
        nextCursor = { phase: RESET_PHASE_ORDER[idx + 1]! };
      } else if (result.nextCursor) {
        nextCursor = {
          phase: cursor.phase,
          lastCreatedAt: result.nextCursor.lastCreatedAt,
          lastId: result.nextCursor.lastId,
        };
      }

      await this.repo.releaseJobLock(job.id, JSON.stringify(nextCursor), this.clock.nowSeconds());
      return {
        processed: true,
        pausedForBudget: false,
        completed: false,
        phase: cursor.phase,
        readsUsed: updatedBudget.readsUsed,
        writesUsed: updatedBudget.writesUsed,
      };
    } catch (error) {
      const msg = error instanceof Error ? error.message : 'Deletion batch failed';
      await this.repo.releaseJobLock(
        job.id,
        JSON.stringify(cursor),
        this.clock.nowSeconds(),
        msg.slice(0, 500),
      );
      throw error;
    }
  }
}
