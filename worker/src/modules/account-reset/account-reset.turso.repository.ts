import { runBatched, type SqlDatabase, type SqlStatement } from '../../core/db.js';
import { parseMessageContent } from '../../core/message-content.js';
import type { ExportJobStatus } from '../data-export/data-export.types.js';
import type { AccountResetRepository } from './account-reset.repository.interface.js';
import type {
  AccountResetJobRecord,
  AccountResetStatus,
  DeletionBudgetRecord,
  PhaseBatchResult,
} from './account-reset.types.js';

interface BackgroundResetJobRowRaw {
  id: string;
  subject_user_id: string;
  status: AccountResetStatus;
  payload_json: string;
  scheduled_at: number;
  locked_until: number | null;
  completed_at: number | null;
  last_error: string | null;
  created_at: number;
  updated_at: number;
}

interface ResetPayload {
  profileId?: string;
  includeExport?: boolean;
  exportJobId?: string | null;
  requestedAt?: number;
  canceledAt?: number | null;
  cursorJson?: string | null;
}

function parseResetPayload(raw: string): ResetPayload {
  try {
    return JSON.parse(raw) as ResetPayload;
  } catch {
    return {};
  }
}

function mapResetJob(row: BackgroundResetJobRowRaw): AccountResetJobRecord {
  const payload = parseResetPayload(row.payload_json);
  return {
    id: row.id,
    userId: row.subject_user_id,
    profileId: payload.profileId ?? '',
    includeExport: payload.includeExport === true,
    exportJobId: payload.exportJobId ?? null,
    status: row.status,
    requestedAt: payload.requestedAt ?? row.created_at,
    resetAt: row.scheduled_at,
    canceledAt: payload.canceledAt ?? null,
    completedAt: row.completed_at,
    cursorJson: payload.cursorJson ?? null,
    lockedUntil: row.locked_until,
    lastError: row.last_error,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

function extractGroupMediaIds(ciphertext: string | null): string[] {
  if (!ciphertext || !ciphertext.startsWith('FYMEDIA_GROUP:')) return [];
  try {
    const parsed = JSON.parse(ciphertext.slice('FYMEDIA_GROUP:'.length)) as {
      items?: Array<{ id?: unknown }>;
    };
    if (!Array.isArray(parsed.items)) return [];
    return parsed.items
      .map((item) => (typeof item.id === 'string' ? item.id : null))
      .filter((id): id is string => Boolean(id));
  } catch {
    return [];
  }
}

export class AccountResetTursoRepository implements AccountResetRepository {
  constructor(private readonly db: SqlDatabase) {}

  async hasVault(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT 1 AS ok FROM user_key_vault WHERE user_id = ? LIMIT 1')
      .bind(userId)
      .first<{ ok: number }>();
    return row != null;
  }

  async findActiveJobForUser(userId: string): Promise<AccountResetJobRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM background_jobs
         WHERE job_type = 'account_reset'
           AND subject_user_id = ?
           AND status IN ('scheduled', 'waiting_export', 'pending_deletion', 'deleting')
         ORDER BY created_at DESC
         LIMIT 1`,
      )
      .bind(userId)
      .first<BackgroundResetJobRowRaw>();
    return row ? mapResetJob(row) : null;
  }

  async findLatestJobForUser(userId: string): Promise<AccountResetJobRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM background_jobs
         WHERE job_type = 'account_reset'
           AND subject_user_id = ?
         ORDER BY created_at DESC
         LIMIT 1`,
      )
      .bind(userId)
      .first<BackgroundResetJobRowRaw>();
    return row ? mapResetJob(row) : null;
  }

  async findJobById(jobId: string): Promise<AccountResetJobRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM background_jobs
         WHERE id = ? AND job_type = 'account_reset' LIMIT 1`,
      )
      .bind(jobId)
      .first<BackgroundResetJobRowRaw>();
    return row ? mapResetJob(row) : null;
  }

  async createResetJobAtomic(params: {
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
  }): Promise<boolean> {
    const r = params.resetJob;
    const payload = JSON.stringify({
      profileId: r.profileId,
      includeExport: r.includeExport,
      exportJobId: r.exportJobId,
      requestedAt: r.requestedAt,
      canceledAt: null,
      cursorJson: null,
    });
    const statements: SqlStatement[] = [
      this.db
        .prepare(
          `INSERT INTO background_jobs (
             id, job_type, subject_user_id, status, payload_json, scheduled_at,
             locked_until, completed_at, last_error, created_at, updated_at
           )
           SELECT ?, 'account_reset', ?, ?, ?, ?, NULL, NULL, NULL, ?, ?
           WHERE NOT EXISTS (
             SELECT 1 FROM background_jobs
             WHERE job_type = 'account_reset'
               AND subject_user_id = ?
               AND status IN ('scheduled', 'waiting_export', 'pending_deletion', 'deleting')
           )`,
        )
        .bind(r.id, r.userId, r.status, payload, r.resetAt, r.createdAt, r.updatedAt, r.userId),
    ];

    if (params.exportJob) {
      const e = params.exportJob;
      statements.push(
        this.db
          .prepare(
            `INSERT INTO data_export_jobs (
               id, user_id, profile_id, reset_job_id, status, snapshot_at, requested_at,
               cursor_json, r2_object_key, multipart_upload_id, size_bytes,
               email_sent_at, gate_expires_at, r2_purge_at, gate_token_hash,
               failed_gate_attempts, gate_locked_until, locked_until,
               attempt_count, last_error, created_at, updated_at
             )
             SELECT ?, ?, ?, ?, 'queued', ?, ?, NULL, NULL, NULL, 0, NULL, NULL, ?, NULL, 0, NULL, NULL, 0, NULL, ?, ?
             WHERE EXISTS (SELECT 1 FROM background_jobs WHERE id = ? AND job_type = 'account_reset')`,
          )
          .bind(e.id, e.userId, e.profileId, r.id, e.snapshotAt, e.requestedAt, e.r2PurgeAt, e.createdAt, e.updatedAt, r.id),
      );
    }

    const results = await this.db.batch(statements);
    return (results[0]?.meta?.changes ?? 0) === 1;
  }

  async cancelScheduledJob(userId: string, nowSec: number): Promise<AccountResetJobRecord | null> {
    const row = await this.db
      .prepare(
        `UPDATE background_jobs
         SET status = 'canceled',
             payload_json = json_set(payload_json, '$.canceledAt', ?),
             updated_at = ?
         WHERE job_type = 'account_reset'
           AND subject_user_id = ?
           AND status = 'scheduled'
           AND scheduled_at > ?
         RETURNING *`,
      )
      .bind(nowSec, nowSec, userId, nowSec)
      .first<BackgroundResetJobRowRaw>();
    return row ? mapResetJob(row) : null;
  }

  async listDueScheduledOrWaitingJobs(nowSec: number, limit: number): Promise<AccountResetJobRecord[]> {
    const rs = await this.db
      .prepare(
        `SELECT * FROM background_jobs
         WHERE job_type = 'account_reset'
           AND status IN ('scheduled', 'waiting_export')
           AND scheduled_at <= ?
         ORDER BY scheduled_at ASC
         LIMIT ?`,
      )
      .bind(nowSec, limit)
      .all<BackgroundResetJobRowRaw>();
    return (rs.results ?? []).map(mapResetJob);
  }

  async getExportJobStatus(exportJobId: string): Promise<ExportJobStatus | null> {
    const row = await this.db
      .prepare('SELECT status FROM data_export_jobs WHERE id = ? LIMIT 1')
      .bind(exportJobId)
      .first<{ status: ExportJobStatus }>();
    return row?.status ?? null;
  }

  async transitionJobStatus(params: {
    jobId: string;
    status: AccountResetStatus;
    nowSec: number;
    cursorJson?: string | null;
    completedAt?: number | null;
    lastError?: string | null;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE background_jobs
         SET status = ?,
             payload_json = CASE
               WHEN ? IS NOT NULL THEN json_set(payload_json, '$.cursorJson', ?)
               ELSE payload_json
             END,
             completed_at = COALESCE(?, completed_at),
             last_error = ?,
             locked_until = NULL,
             updated_at = ?
         WHERE id = ? AND job_type = 'account_reset'`,
      )
      .bind(
        params.status,
        params.cursorJson ?? null,
        params.cursorJson ?? null,
        params.completedAt ?? null,
        params.lastError ?? null,
        params.nowSec,
        params.jobId,
      )
      .run();
  }

  async setProfileDataHiddenBeforeAt(profileId: string, resetAt: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE user_profiles
         SET data_hidden_before_at = MAX(COALESCE(data_hidden_before_at, 0), ?)
         WHERE id = ?`,
      )
      .bind(resetAt, profileId)
      .run();
  }

  async claimNextDeletionJob(nowSec: number, lockUntilSec: number): Promise<AccountResetJobRecord | null> {
    const candidate = await this.db
      .prepare(
        `SELECT id FROM background_jobs
         WHERE job_type = 'account_reset'
           AND status IN ('pending_deletion', 'deleting')
           AND (locked_until IS NULL OR locked_until <= ?)
         ORDER BY scheduled_at ASC
         LIMIT 1`,
      )
      .bind(nowSec)
      .first<{ id: string }>();
    if (!candidate) return null;

    const claimed = await this.db
      .prepare(
        `UPDATE background_jobs
         SET status = 'deleting',
             locked_until = ?,
             updated_at = ?
         WHERE id = ?
           AND job_type = 'account_reset'
           AND status IN ('pending_deletion', 'deleting')
           AND (locked_until IS NULL OR locked_until <= ?)
         RETURNING *`,
      )
      .bind(lockUntilSec, nowSec, candidate.id, nowSec)
      .first<BackgroundResetJobRowRaw>();
    return claimed ? mapResetJob(claimed) : null;
  }

  async releaseJobLock(
    jobId: string,
    cursorJson: string,
    nowSec: number,
    lastError?: string | null,
  ): Promise<void> {
    await this.db
      .prepare(
        `UPDATE background_jobs
         SET payload_json = json_set(payload_json, '$.cursorJson', ?),
             locked_until = NULL,
             last_error = ?,
             updated_at = ?
         WHERE id = ? AND job_type = 'account_reset'`,
      )
      .bind(cursorJson, lastError ?? null, nowSec, jobId)
      .run();
  }

  async getOrCreateDeletionBudget(params: {
    monthKey: string;
    readLimit: number;
    writeLimit: number;
    nowSec: number;
  }): Promise<DeletionBudgetRecord> {
    await this.db
      .prepare(
        `INSERT OR IGNORE INTO db_deletion_budget (
           month_key, reads_used, read_limit, writes_used, write_limit, updated_at
         ) VALUES (?, 0, ?, 0, ?, ?)`,
      )
      .bind(params.monthKey, params.readLimit, params.writeLimit, params.nowSec)
      .run();

    const row = await this.db
      .prepare('SELECT * FROM db_deletion_budget WHERE month_key = ? LIMIT 1')
      .bind(params.monthKey)
      .first<{
        month_key: string;
        reads_used: number;
        read_limit: number;
        writes_used: number;
        write_limit: number | null;
        updated_at: number;
      }>();

    return {
      monthKey: row!.month_key,
      readsUsed: row!.reads_used,
      readLimit: row!.read_limit,
      writesUsed: row!.writes_used,
      writeLimit: row!.write_limit ?? params.writeLimit,
      updatedAt: row!.updated_at,
    };
  }

  async incrementDeletionBudget(params: {
    monthKey: string;
    readsDelta: number;
    writesDelta: number;
    nowSec: number;
  }): Promise<DeletionBudgetRecord> {
    const row = await this.db
      .prepare(
        `UPDATE db_deletion_budget
         SET reads_used = reads_used + ?,
             writes_used = writes_used + ?,
             updated_at = ?
         WHERE month_key = ?
         RETURNING *`,
      )
      .bind(params.readsDelta, params.writesDelta, params.nowSec, params.monthKey)
      .first<{
        month_key: string;
        reads_used: number;
        read_limit: number;
        writes_used: number;
        write_limit: number | null;
        updated_at: number;
      }>();
    return {
      monthKey: row!.month_key,
      readsUsed: row!.reads_used,
      readLimit: row!.read_limit,
      writesUsed: row!.writes_used,
      writeLimit: row!.write_limit ?? 0,
      updatedAt: row!.updated_at,
    };
  }

  async runPinsPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult> {
    const rs = await this.db
      .prepare(
        `SELECT id FROM messages
         WHERE sender_profile_id = ?
           AND is_pinned = 1
           AND created_at <= ?
         ORDER BY created_at ASC, id ASC
         LIMIT ?`,
      )
      .bind(profileId, resetAt, limit)
      .all<{ id: string }>();
    const rows = rs.results ?? [];
    if (rows.length === 0) {
      return { rowsScanned: 0, rowsDeletedOrUpdated: 0, r2KeysToDelete: [], nextCursor: null, done: true };
    }
    await runBatched(
      this.db,
      rows.map((row) => this.db.prepare('UPDATE messages SET is_pinned = 0 WHERE id = ?').bind(row.id)),
    );
    return {
      rowsScanned: rows.length,
      rowsDeletedOrUpdated: rows.length,
      r2KeysToDelete: [],
      nextCursor: null,
      done: rows.length < limit,
    };
  }

  async runMediaPhaseBatch(params: {
    profileId: string;
    resetAt: number;
    limit: number;
    cursorCreatedAt?: number;
    cursorId?: string;
  }): Promise<PhaseBatchResult> {
    const hasCursor = params.cursorCreatedAt !== undefined && params.cursorId !== undefined;
    const cursorClause = hasCursor ? 'AND (created_at > ? OR (created_at = ? AND id > ?))' : '';
    const binds: Array<string | number> = [params.profileId, params.resetAt];
    if (hasCursor) {
      binds.push(params.cursorCreatedAt!, params.cursorCreatedAt!, params.cursorId!);
    }
    binds.push(params.limit);

    const rs = await this.db
      .prepare(
        `SELECT id, r2_key, created_at FROM media
         WHERE sender_profile_id = ?
           AND created_at <= ?
           ${cursorClause}
         ORDER BY created_at ASC, id ASC
         LIMIT ?`,
      )
      .bind(...binds)
      .all<{ id: string; r2_key: string; created_at: number }>();
    const mediaRows = rs.results ?? [];

    const groupMsgsRs = await this.db
      .prepare(
        `SELECT v0_content FROM messages
         WHERE sender_profile_id = ?
           AND created_at <= ?
           AND v0_content LIKE '%"c":"FYMEDIA_GROUP:%'
         LIMIT ?`,
      )
      .bind(params.profileId, params.resetAt, params.limit)
      .all<{ v0_content: string | null }>();
    const groupIds = (groupMsgsRs.results ?? []).flatMap((r) =>
      extractGroupMediaIds(parseMessageContent(r.v0_content)?.c ?? null),
    );

    let extraRowsScanned = groupMsgsRs.results?.length ?? 0;
    const r2Keys: string[] = [];
    const deleteIds: string[] = [];

    for (const row of mediaRows) {
      r2Keys.push(row.r2_key);
      deleteIds.push(row.id);
    }

    if (groupIds.length > 0) {
      const uniqueIds = [...new Set(groupIds)].filter((id) => !deleteIds.includes(id));
      if (uniqueIds.length > 0) {
        const placeholders = uniqueIds.map(() => '?').join(', ');
        const extraRs = await this.db
          .prepare(
            `SELECT id, r2_key FROM media
             WHERE id IN (${placeholders}) AND sender_profile_id = ?`,
          )
          .bind(...uniqueIds, params.profileId)
          .all<{ id: string; r2_key: string }>();
        extraRowsScanned += extraRs.results?.length ?? 0;
        for (const extra of extraRs.results ?? []) {
          r2Keys.push(extra.r2_key);
          deleteIds.push(extra.id);
        }
      }
    }

    if (deleteIds.length > 0) {
      await runBatched(
        this.db,
        deleteIds.map((id) => this.db.prepare('DELETE FROM media WHERE id = ?').bind(id)),
      );
    }

    const last = mediaRows[mediaRows.length - 1];
    return {
      rowsScanned: mediaRows.length + extraRowsScanned,
      rowsDeletedOrUpdated: deleteIds.length,
      r2KeysToDelete: r2Keys,
      nextCursor: last ? { lastCreatedAt: last.created_at, lastId: last.id } : null,
      done: mediaRows.length < params.limit,
    };
  }

  async runFlickReactionsPhaseBatch(
    profileId: string,
    resetAt: number,
    limit: number,
  ): Promise<PhaseBatchResult> {
    const rs = await this.db
      .prepare(
        `SELECT fv.id
         FROM flick_views fv
         INNER JOIN flicks fl ON fl.id = fv.flick_id
         WHERE fl.profile_id = ? AND fl.created_at <= ?
         LIMIT ?`,
      )
      .bind(profileId, resetAt, limit)
      .all<{ id: string }>();
    const rows = rs.results ?? [];
    if (rows.length === 0) {
      return { rowsScanned: 0, rowsDeletedOrUpdated: 0, r2KeysToDelete: [], nextCursor: null, done: true };
    }
    await runBatched(
      this.db,
      rows.map((row) => this.db.prepare('DELETE FROM flick_views WHERE id = ?').bind(row.id)),
    );
    return {
      rowsScanned: rows.length,
      rowsDeletedOrUpdated: rows.length,
      r2KeysToDelete: [],
      nextCursor: null,
      done: rows.length < limit,
    };
  }

  async runFlicksPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult> {
    const rs = await this.db
      .prepare(
        `SELECT id, profile_id FROM flicks
         WHERE profile_id = ? AND created_at <= ?
         ORDER BY created_at ASC, id ASC
         LIMIT ?`,
      )
      .bind(profileId, resetAt, limit)
      .all<{ id: string; profile_id: string }>();
    const rows = rs.results ?? [];
    if (rows.length === 0) {
      return { rowsScanned: 0, rowsDeletedOrUpdated: 0, r2KeysToDelete: [], nextCursor: null, done: true };
    }
    await runBatched(
      this.db,
      rows.map((row) => this.db.prepare('DELETE FROM flicks WHERE id = ?').bind(row.id)),
    );
    return {
      rowsScanned: rows.length,
      rowsDeletedOrUpdated: rows.length,
      r2KeysToDelete: rows.map((row) => `flicks/${row.profile_id}/${row.id}`),
      nextCursor: null,
      done: rows.length < limit,
    };
  }

  async runMessagesPhaseBatch(profileId: string, resetAt: number, limit: number): Promise<PhaseBatchResult> {
    const rs = await this.db
      .prepare(
        `SELECT id, chat_id FROM messages
         WHERE sender_profile_id = ? AND created_at <= ?
         ORDER BY created_at ASC, id ASC
         LIMIT ?`,
      )
      .bind(profileId, resetAt, limit)
      .all<{ id: string; chat_id: string }>();
    const rows = rs.results ?? [];
    if (rows.length === 0) {
      return { rowsScanned: 0, rowsDeletedOrUpdated: 0, r2KeysToDelete: [], nextCursor: null, done: true };
    }
    await runBatched(
      this.db,
      rows.map((row) => this.db.prepare('DELETE FROM messages WHERE id = ?').bind(row.id)),
    );

    const affectedChatIds = [...new Set(rows.map((r) => r.chat_id))];
    for (const chatId of affectedChatIds) {
      const latest = await this.db
        .prepare(
          `SELECT created_at, sender_profile_id
           FROM messages WHERE chat_id = ?
           ORDER BY created_at DESC, id DESC LIMIT 1`,
        )
        .bind(chatId)
        .first<{ created_at: number; sender_profile_id: string }>();
      await this.db
        .prepare(
          'UPDATE chats SET last_message_at = ?, last_message_sender_profile_id = ? WHERE id = ?',
        )
        .bind(latest?.created_at ?? null, latest?.sender_profile_id ?? null, chatId)
        .run();
    }

    return {
      rowsScanned: rows.length,
      rowsDeletedOrUpdated: rows.length,
      r2KeysToDelete: [],
      nextCursor: null,
      done: rows.length < limit,
    };
  }
}
