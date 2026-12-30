import type { ExportJobStatus } from '../data-export/data-export.types.js';
import type {
  AccountResetJobRecord,
  AccountResetStatus,
  DeletionBudgetRecord,
  PhaseBatchResult,
} from './account-reset.types.js';

export interface AccountResetRepository {
  hasVault(userId: string): Promise<boolean>;
  findActiveJobForUser(userId: string): Promise<AccountResetJobRecord | null>;
  findLatestJobForUser(userId: string): Promise<AccountResetJobRecord | null>;
  findJobById(jobId: string): Promise<AccountResetJobRecord | null>;
  createResetJobAtomic(params: {
    resetJob: AccountResetJobRecord;
    exportJob?: {
      id: string;
      userId: string;
      profileId: string;
      snapshotAt: number;
      requestedAt: number;
      r2PurgeAt: number;
      createdAt: number;
      updatedAt: number;
    } | null;
  }): Promise<boolean>;
  cancelScheduledJob(userId: string, nowSec: number): Promise<AccountResetJobRecord | null>;
  listDueScheduledOrWaitingJobs(nowSec: number, limit: number): Promise<AccountResetJobRecord[]>;
  getExportJobStatus(exportJobId: string): Promise<ExportJobStatus | null>;
  transitionJobStatus(params: {
    jobId: string;
    status: AccountResetStatus;
    nowSec: number;
    cursorJson?: string | null;
    completedAt?: number | null;
    lastError?: string | null;
  }): Promise<void>;
  setProfileDataHiddenBeforeAt(profileId: string, resetAt: number): Promise<void>;
  claimNextDeletionJob(nowSec: number, lockUntilSec: number): Promise<AccountResetJobRecord | null>;
  releaseJobLock(jobId: string, cursorJson: string, nowSec: number, lastError?: string | null): Promise<void>;
  getOrCreateDeletionBudget(params: {
    monthKey: string;
    readLimit: number;
    writeLimit: number;
    nowSec: number;
  }): Promise<DeletionBudgetRecord>;
  incrementDeletionBudget(params: {
    monthKey: string;
    readsDelta: number;
    writesDelta: number;
    nowSec: number;
  }): Promise<DeletionBudgetRecord>;
  runPinsPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult>;
  runMediaPhaseBatch(params: {
    profileId: string;
    resetAt: number;
    limit: number;
    cursorCreatedAt?: number;
    cursorId?: string;
  }): Promise<PhaseBatchResult>;
  runFlickReactionsPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult>;
  runFlicksPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult>;
  runMessagesPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult>;
}
