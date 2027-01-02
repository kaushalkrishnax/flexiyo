import { resolveLatestMessageContent } from '../../core/message-content.js';
import type { SqlDatabase } from '../../core/db.js';
import type { VaultRecord, WrappedKeyRecord, WrappedKeyScope } from '../key-vault/key-vault.types.js';
import type { DataExportRepository } from './data-export.repository.interface.js';
import type {
  ExportChatSummaryRow,
  ExportFlickReactionRow,
  ExportFlickRow,
  ExportJobRecord,
  ExportJobStatus,
  ExportMediaRow,
  ExportMessageRow,
  ExportParticipantRow,
  ExportProfileRow,
  ExportRelationRow,
  ExportUserAuthRow,
} from './data-export.types.js';

interface ExportJobRowRaw {
  id: string;
  user_id: string;
  profile_id: string;
  reset_job_id: string | null;
  status: ExportJobStatus;
  snapshot_at: number;
  requested_at: number;
  cursor_json: string | null;
  r2_object_key: string | null;
  multipart_upload_id: string | null;
  size_bytes: number;
  email_sent_at: number | null;
  gate_expires_at: number | null;
  r2_purge_at: number | null;
  gate_token_hash: string | null;
  failed_gate_attempts: number;
  gate_locked_until: number | null;
  locked_until: number | null;
  attempt_count: number;
  last_error: string | null;
  created_at: number;
  updated_at: number;
}

function mapJob(row: ExportJobRowRaw): ExportJobRecord {
  return {
    id: row.id,
    userId: row.user_id,
    profileId: row.profile_id,
    resetJobId: row.reset_job_id,
    status: row.status,
    snapshotAt: row.snapshot_at,
    requestedAt: row.requested_at,
    cursorJson: row.cursor_json,
    r2ObjectKey: row.r2_object_key,
    multipartUploadId: row.multipart_upload_id,
    sizeBytes: row.size_bytes,
    emailSentAt: row.email_sent_at,
    gateExpiresAt: row.gate_expires_at,
    r2PurgeAt: row.r2_purge_at,
    gateTokenHash: row.gate_token_hash,
    failedGateAttempts: row.failed_gate_attempts,
    gateLockedUntil: row.gate_locked_until,
    lockedUntil: row.locked_until,
    attemptCount: row.attempt_count,
    lastError: row.last_error,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

type ExportMessageContentRow = Omit<
  ExportMessageRow,
  'ciphertext' | 'nonce' | 'auth_tag' | 'key_epoch'
> & {
  v0_content: string | null;
  v1_content: string | null;
  v2_content: string | null;
};

function mapExportMessageRow(row: ExportMessageContentRow): ExportMessageRow {
  const { v0_content, v1_content, v2_content, ...rest } = row;
  const content = resolveLatestMessageContent(v0_content, v1_content, v2_content);
  return {
    ...rest,
    ciphertext: content?.c ?? null,
    nonce: content?.n ?? null,
    auth_tag: content?.t ?? null,
    key_epoch: content?.k ?? null,
  };
}

export class DataExportTursoRepository implements DataExportRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findActiveJobForUser(userId: string): Promise<ExportJobRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM data_export_jobs
         WHERE user_id = ? AND status IN ('queued', 'processing')
         ORDER BY requested_at DESC
         LIMIT 1`,
      )
      .bind(userId)
      .first<ExportJobRowRaw>();
    return row ? mapJob(row) : null;
  }

  async findLatestJobForUser(userId: string): Promise<ExportJobRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM data_export_jobs
         WHERE user_id = ?
         ORDER BY requested_at DESC
         LIMIT 1`,
      )
      .bind(userId)
      .first<ExportJobRowRaw>();
    return row ? mapJob(row) : null;
  }

  async findJobById(jobId: string): Promise<ExportJobRecord | null> {
    const row = await this.db
      .prepare('SELECT * FROM data_export_jobs WHERE id = ? LIMIT 1')
      .bind(jobId)
      .first<ExportJobRowRaw>();
    return row ? mapJob(row) : null;
  }

  async findJobByGateTokenHash(tokenHash: string): Promise<ExportJobRecord | null> {
    const row = await this.db
      .prepare('SELECT * FROM data_export_jobs WHERE gate_token_hash = ? LIMIT 1')
      .bind(tokenHash)
      .first<ExportJobRowRaw>();
    return row ? mapJob(row) : null;
  }

  async insertJob(job: ExportJobRecord): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO data_export_jobs (
             id, user_id, profile_id, reset_job_id, status, snapshot_at, requested_at,
             cursor_json, r2_object_key, multipart_upload_id, size_bytes,
             email_sent_at, gate_expires_at, r2_purge_at, gate_token_hash,
             failed_gate_attempts, gate_locked_until, locked_until,
             attempt_count, last_error, created_at, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(
          job.id,
          job.userId,
          job.profileId,
          job.resetJobId,
          job.status,
          job.snapshotAt,
          job.requestedAt,
          job.cursorJson,
          job.r2ObjectKey,
          job.multipartUploadId,
          job.sizeBytes,
          job.emailSentAt,
          job.gateExpiresAt,
          job.r2PurgeAt,
          job.gateTokenHash,
          job.failedGateAttempts,
          job.gateLockedUntil,
          job.lockedUntil,
          job.attemptCount,
          job.lastError,
          job.createdAt,
          job.updatedAt,
        ),
      this.db
        .prepare(
          `INSERT OR IGNORE INTO background_jobs (
             id, job_type, subject_user_id, status, payload_json, scheduled_at,
             locked_until, completed_at, last_error, created_at, updated_at
           ) VALUES (?, 'data_export', ?, ?, ?, ?, ?, NULL, ?, ?, ?)`,
        )
        .bind(
          job.id,
          job.userId,
          job.status,
          JSON.stringify({ profileId: job.profileId, resetJobId: job.resetJobId, snapshotAt: job.snapshotAt }),
          job.requestedAt,
          job.lockedUntil,
          job.lastError,
          job.createdAt,
          job.updatedAt,
        ),
    ]);
  }

  async claimNextQueuedOrStaleJob(nowSec: number, lockUntilSec: number): Promise<ExportJobRecord | null> {
    const candidate = await this.db
      .prepare(
        `SELECT id FROM data_export_jobs
         WHERE (status = 'queued' OR (status = 'processing' AND (locked_until IS NULL OR locked_until <= ?)))
         ORDER BY requested_at ASC
         LIMIT 1`,
      )
      .bind(nowSec)
      .first<{ id: string }>();
    if (!candidate) return null;

    const claimed = await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET status = 'processing',
             locked_until = ?,
             attempt_count = attempt_count + 1,
             updated_at = ?
         WHERE id = ?
           AND (status = 'queued' OR (status = 'processing' AND (locked_until IS NULL OR locked_until <= ?)))
         RETURNING *`,
      )
      .bind(lockUntilSec, nowSec, candidate.id, nowSec)
      .first<ExportJobRowRaw>();
    return claimed ? mapJob(claimed) : null;
  }

  async updateJobProgress(params: {
    jobId: string;
    cursorJson: string | null;
    multipartUploadId: string | null;
    lockedUntil: number | null;
    updatedAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET cursor_json = ?, multipart_upload_id = ?, locked_until = ?, updated_at = ?
         WHERE id = ?`,
      )
      .bind(params.cursorJson, params.multipartUploadId, params.lockedUntil, params.updatedAt, params.jobId)
      .run();
  }

  async markJobReady(params: {
    jobId: string;
    r2ObjectKey: string;
    sizeBytes: number;
    r2PurgeAt: number;
    updatedAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET status = 'ready',
             r2_object_key = ?,
             multipart_upload_id = NULL,
             cursor_json = NULL,
             size_bytes = ?,
             r2_purge_at = ?,
             locked_until = NULL,
             last_error = NULL,
             updated_at = ?
         WHERE id = ?`,
      )
      .bind(params.r2ObjectKey, params.sizeBytes, params.r2PurgeAt, params.updatedAt, params.jobId)
      .run();
  }

  async markJobEmailed(params: {
    jobId: string;
    gateTokenHash: string;
    emailSentAt: number;
    gateExpiresAt: number;
    r2PurgeAt: number;
    updatedAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET status = 'emailed',
             gate_token_hash = ?,
             email_sent_at = ?,
             gate_expires_at = ?,
             r2_purge_at = ?,
             locked_until = NULL,
             updated_at = ?
         WHERE id = ?`,
      )
      .bind(
        params.gateTokenHash,
        params.emailSentAt,
        params.gateExpiresAt,
        params.r2PurgeAt,
        params.updatedAt,
        params.jobId,
      )
      .run();
  }

  async markJobFailed(params: {
    jobId: string;
    lastError: string;
    status: ExportJobStatus;
    attemptCount: number;
    r2PurgeAt: number;
    updatedAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET status = ?,
             last_error = ?,
             attempt_count = ?,
             r2_purge_at = ?,
             locked_until = NULL,
             updated_at = ?
         WHERE id = ?`,
      )
      .bind(
        params.status,
        params.lastError.slice(0, 500),
        params.attemptCount,
        params.r2PurgeAt,
        params.updatedAt,
        params.jobId,
      )
      .run();
  }

  async recordGateFailure(
    jobId: string,
    maxAttempts: number,
    lockUntilSec: number,
    nowSec: number,
  ): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET failed_gate_attempts = failed_gate_attempts + 1,
             gate_locked_until = CASE WHEN failed_gate_attempts + 1 >= ? THEN ? ELSE gate_locked_until END,
             updated_at = ?
         WHERE id = ?`,
      )
      .bind(maxAttempts, lockUntilSec, nowSec, jobId)
      .run();
  }

  async resetGateFailures(jobId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET failed_gate_attempts = 0, gate_locked_until = NULL, updated_at = ?
         WHERE id = ?`,
      )
      .bind(nowSec, jobId)
      .run();
  }

  async consumeIpRateLimit(params: {
    rateKey: string;
    limit: number;
    windowSec: number;
    nowSec: number;
  }): Promise<boolean> {
    const bucketKey = `export:${params.rateKey}`;
    const existing = await this.db
      .prepare('SELECT used, window_started_at, locked_until FROM rate_limit_counters WHERE bucket_key = ? LIMIT 1')
      .bind(bucketKey)
      .first<{ used: number; window_started_at: number; locked_until: number | null }>();

    if (!existing || params.nowSec - existing.window_started_at >= params.windowSec) {
      await this.db
        .prepare(
          `INSERT INTO rate_limit_counters (
             bucket_key, scope, subject_id, period, used, limit_value, locked_until, window_started_at, updated_at
           ) VALUES (?, 'export', ?, ?, 1, ?, NULL, ?, ?)
           ON CONFLICT(bucket_key) DO UPDATE SET
             used = 1,
             limit_value = excluded.limit_value,
             window_started_at = excluded.window_started_at,
             locked_until = NULL,
             updated_at = excluded.updated_at`,
        )
        .bind(bucketKey, params.rateKey, `${params.windowSec}s`, params.limit, params.nowSec, params.nowSec)
        .run();
      return true;
    }

    if (existing.locked_until != null && existing.locked_until > params.nowSec) {
      return false;
    }
    if (existing.used >= params.limit) {
      await this.db
        .prepare('UPDATE rate_limit_counters SET locked_until = ?, updated_at = ? WHERE bucket_key = ?')
        .bind(params.nowSec + params.windowSec, params.nowSec, bucketKey)
        .run();
      return false;
    }

    await this.db
      .prepare('UPDATE rate_limit_counters SET used = used + 1, updated_at = ? WHERE bucket_key = ?')
      .bind(params.nowSec, bucketKey)
      .run();
    return true;
  }

  async listExpiredForCleanup(nowSec: number, limit: number): Promise<ExportJobRecord[]> {
    const rs = await this.db
      .prepare(
        `SELECT * FROM data_export_jobs
         WHERE status IN ('ready', 'emailed', 'failed')
           AND r2_purge_at IS NOT NULL
           AND r2_purge_at <= ?
         ORDER BY r2_purge_at ASC
         LIMIT ?`,
      )
      .bind(nowSec, limit)
      .all<ExportJobRowRaw>();
    return (rs.results ?? []).map(mapJob);
  }

  async markJobExpired(jobId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE data_export_jobs
         SET status = 'expired',
             gate_token_hash = NULL,
             multipart_upload_id = NULL,
             locked_until = NULL,
             updated_at = ?
         WHERE id = ?`,
      )
      .bind(nowSec, jobId)
      .run();
  }

  async hasVault(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT 1 AS ok FROM user_key_vault WHERE user_id = ? AND purged_at IS NULL LIMIT 1')
      .bind(userId)
      .first<{ ok: number }>();
    return row != null;
  }

  async getVaultSnapshot(userId: string): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT vault_id, user_id, version, encrypted_mk, salt, kdf_algo, kdf_params_json, cipher_algo, created_at, updated_at
         FROM user_key_vault
         WHERE user_id = ? AND purged_at IS NULL
         ORDER BY created_at DESC
         LIMIT 1`,
      )
      .bind(userId)
      .first<{
        vault_id: string;
        user_id: string;
        version: number;
        encrypted_mk: string;
        salt: string;
        kdf_algo: string;
        kdf_params_json: string;
        cipher_algo: string;
        created_at: number;
        updated_at: number;
      }>();
    if (!row) return null;
    return {
      vaultId: row.vault_id,
      userId: row.user_id,
      purgedAt: null,
      version: row.version,
      encryptedMk: row.encrypted_mk,
      salt: row.salt,
      kdfAlgo: row.kdf_algo,
      kdfParamsJson: row.kdf_params_json,
      cipherAlgo: row.cipher_algo,
      serverRecoveryEnabled: false,
      recoveryBlob: null,
      recoverySalt: null,
      recoveryKdfAlgo: null,
      recoveryKdfParamsJson: null,
      recoveryCipherAlgo: null,
      perUserPepperEnc: null,
      serverKekVersion: null,
      recoveryFailedAttempts: 0,
      recoveryLockedUntil: null,
      recoveryNeedsRewrap: false,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
    };
  }

  async listWrappedKeysSnapshot(userId: string, snapshotAt: number): Promise<WrappedKeyRecord[]> {
    const rs = await this.db
      .prepare(
        `SELECT * FROM user_wrapped_keys
         WHERE user_id = ? AND created_at <= ?
         ORDER BY created_at ASC, id ASC`,
      )
      .bind(userId, snapshotAt)
      .all<{
        id: string;
        user_id: string;
        scope_type: WrappedKeyScope;
        scope_id: string;
        epoch: number;
        wrapped_key: string;
        cipher_algo: string;
        created_at: number;
      }>();
    return (rs.results ?? []).map((row) => ({
      id: row.id,
      userId: row.user_id,
      scopeType: row.scope_type,
      scopeId: row.scope_id,
      epoch: row.epoch,
      wrappedKey: row.wrapped_key,
      cipherAlgo: row.cipher_algo,
      createdAt: row.created_at,
    }));
  }

  async getUserAuthRow(userId: string): Promise<ExportUserAuthRow | null> {
    const row = await this.db
      .prepare(
        `SELECT id, email, recovery_email, recovery_email_verified, password_hash
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(userId)
      .first<{
        id: string;
        email: string | null;
        recovery_email: string | null;
        recovery_email_verified: number;
        password_hash: string;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      email: row.email,
      recoveryEmail: row.recovery_email,
      recoveryEmailVerified: row.recovery_email_verified,
      passwordHash: row.password_hash,
    };
  }

  async getProfileSnapshot(profileId: string): Promise<ExportProfileRow | null> {
    const row = await this.db
      .prepare(
        `SELECT id, user_id, username, name, bio_text, created_at, avatar_url, banner_url,
                followers_count, following_count
         FROM user_profiles WHERE id = ? LIMIT 1`,
      )
      .bind(profileId)
      .first<{
        id: string;
        user_id: string;
        username: string;
        name: string | null;
        bio_text: string | null;
        created_at: number;
        avatar_url: string | null;
        banner_url: string | null;
        followers_count: number;
        following_count: number;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      username: row.username,
      displayName: row.name,
      bioText: row.bio_text,
      joinedAt: row.created_at,
      avatarUrl: row.avatar_url,
      bannerUrl: row.banner_url,
      followersCount: row.followers_count,
      followingCount: row.following_count,
    };
  }

  async listFollowers(profileId: string): Promise<ExportRelationRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT up.user_id, up.id AS profile_id, up.username, up.name AS display_name,
                up.avatar_url AS avatar_ref_note, f.created_at AS added_at
         FROM followers f
         INNER JOIN user_profiles up ON up.id = f.follower_profile_id
         WHERE f.following_profile_id = ?
         ORDER BY f.created_at ASC, up.id ASC`,
      )
      .bind(profileId)
      .all<ExportRelationRow>();
    return rs.results ?? [];
  }

  async listFollowing(profileId: string): Promise<ExportRelationRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT up.user_id, up.id AS profile_id, up.username, up.name AS display_name,
                up.avatar_url AS avatar_ref_note, f.created_at AS added_at
         FROM followers f
         INNER JOIN user_profiles up ON up.id = f.following_profile_id
         WHERE f.follower_profile_id = ?
         ORDER BY f.created_at ASC, up.id ASC`,
      )
      .bind(profileId)
      .all<ExportRelationRow>();
    return rs.results ?? [];
  }

  async listCloseFriends(profileId: string): Promise<ExportRelationRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT up.user_id, up.id AS profile_id, up.username, up.name AS display_name,
                up.avatar_url AS avatar_ref_note, cf.created_at AS added_at
         FROM close_friends cf
         INNER JOIN user_profiles up ON up.id = cf.friend_profile_id
         WHERE cf.profile_id = ?
         ORDER BY cf.created_at ASC, up.id ASC`,
      )
      .bind(profileId)
      .all<ExportRelationRow>();
    return rs.results ?? [];
  }

  async listFlicksSnapshot(profileId: string, snapshotAt: number): Promise<ExportFlickRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT fl.id, fl.profile_id, fl.scope, fl.created_at, fl.encryption_version,
                fl.key_epoch, fl.caption, fl.caption_ciphertext, fl.caption_nonce,
                fl.caption_auth_tag, fl.media_nonce, fl.media_auth_tag, fl.flick_url
         FROM flicks fl
         INNER JOIN user_profiles up ON up.id = fl.profile_id
         WHERE fl.profile_id = ?
           AND fl.created_at <= ?
           AND (up.data_hidden_before_at IS NULL OR fl.created_at > up.data_hidden_before_at)
         ORDER BY fl.created_at ASC, fl.id ASC`,
      )
      .bind(profileId, snapshotAt)
      .all<{
        id: string;
        profile_id: string;
        scope: string;
        created_at: number;
        encryption_version: number;
        key_epoch: number;
        caption: string | null;
        caption_ciphertext: string | null;
        caption_nonce: string | null;
        caption_auth_tag: string | null;
        media_nonce: string | null;
        media_auth_tag: string | null;
        flick_url: string;
      }>();
    return (rs.results ?? []).map((row) => ({
      id: row.id,
      profileId: row.profile_id,
      scope: row.scope,
      createdAt: row.created_at,
      encryptionVersion: row.encryption_version,
      keyEpoch: row.key_epoch,
      caption: row.caption,
      captionCiphertext: row.caption_ciphertext,
      captionNonce: row.caption_nonce,
      captionAuthTag: row.caption_auth_tag,
      mediaNonce: row.media_nonce,
      mediaAuthTag: row.media_auth_tag,
      flickUrl: row.flick_url,
    }));
  }

  async listFlickReactions(flickIds: string[]): Promise<ExportFlickReactionRow[]> {
    if (flickIds.length === 0) return [];
    const placeholders = flickIds.map(() => '?').join(', ');
    const rs = await this.db
      .prepare(
        `SELECT fv.flick_id, up.user_id, up.id AS profile_id, up.username,
                up.name AS display_name, fv.viewer_reaction AS reaction
         FROM flick_views fv
         INNER JOIN user_profiles up ON up.id = fv.viewer_id
         WHERE fv.flick_id IN (${placeholders})
           AND fv.viewer_reaction IS NOT NULL
         ORDER BY fv.flick_id ASC, up.id ASC`,
      )
      .bind(...flickIds)
      .all<ExportFlickReactionRow>();
    return rs.results ?? [];
  }

  async listChatsForProfile(
    profileId: string,
    userId: string,
    snapshotAt: number,
  ): Promise<ExportChatSummaryRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT
           c.id,
           c.profile_a_id,
           c.profile_b_id,
           c.created_at,
           c.last_message_at,
           EXISTS (
             SELECT 1 FROM user_blocks ub
             WHERE (ub.blocker_id = ? AND ub.blocked_id = CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END)
                OR (ub.blocker_id = CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END AND ub.blocked_id = ?)
           ) AS is_blocked,
           EXISTS (
             SELECT 1 FROM user_blocks ub
             WHERE ub.blocker_id = ? AND ub.blocked_id = CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END
           ) AS blocked_by_me
         FROM chats c
         INNER JOIN user_profiles pa ON pa.id = c.profile_a_id
         INNER JOIN user_profiles pb ON pb.id = c.profile_b_id
         WHERE (c.profile_a_id = ? OR c.profile_b_id = ?)
           AND c.created_at <= ?
         ORDER BY c.created_at ASC, c.id ASC`,
      )
      .bind(userId, profileId, profileId, userId, userId, profileId, profileId, profileId, snapshotAt)
      .all<{
        id: string;
        profile_a_id: string;
        profile_b_id: string;
        created_at: number;
        last_message_at: number | null;
        is_blocked: number;
        blocked_by_me: number;
      }>();
    return (rs.results ?? []).map((row) => ({
      id: row.id,
      profileAId: row.profile_a_id,
      profileBId: row.profile_b_id,
      createdAt: row.created_at,
      lastMessageAt: row.last_message_at,
      isBlocked: row.is_blocked,
      blockedByMe: row.blocked_by_me,
    }));
  }

  async listChatParticipants(profileIds: string[]): Promise<Map<string, ExportParticipantRow>> {
    const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return new Map();
    const placeholders = unique.map(() => '?').join(', ');
    const rs = await this.db
      .prepare(
        `SELECT user_id, id AS profile_id, username, name AS display_name
         FROM user_profiles WHERE id IN (${placeholders})`,
      )
      .bind(...unique)
      .all<ExportParticipantRow>();
    return new Map((rs.results ?? []).map((row) => [row.profile_id, row]));
  }

  async countChatMessages(chatId: string, snapshotAt: number): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt
         FROM messages m
         INNER JOIN user_profiles up ON up.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.created_at <= ?
           AND (up.data_hidden_before_at IS NULL OR m.created_at > up.data_hidden_before_at)`,
      )
      .bind(chatId, snapshotAt)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async listChatMessagesPage(params: {
    chatId: string;
    snapshotAt: number;
    cursorCreatedAt?: number;
    cursorId?: string;
    limit: number;
  }): Promise<ExportMessageRow[]> {
    const hasCursor = params.cursorCreatedAt !== undefined && params.cursorId !== undefined;
    const cursorClause = hasCursor ? 'AND (m.created_at > ? OR (m.created_at = ? AND m.id > ?))' : '';
    const binds: Array<string | number> = [params.chatId, params.snapshotAt];
    if (hasCursor) {
      binds.push(params.cursorCreatedAt!, params.cursorCreatedAt!, params.cursorId!);
    }
    binds.push(params.limit);

    const rs = await this.db
      .prepare(
        `SELECT
           m.id,
           m.chat_id,
           m.sender_profile_id,
           up.user_id AS sender_user_id,
           m.type,
           m.reply_to_id,
           m.created_at,
           m.expires_at,
           m.v0_content,
           m.v1_content,
           m.v2_content,
           m.is_forwarded,
           m.is_pinned,
           CASE
             WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
             THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
             ELSE NULL
           END AS reactions_json
         FROM messages m
         INNER JOIN user_profiles up ON up.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.created_at <= ?
           AND (up.data_hidden_before_at IS NULL OR m.created_at > up.data_hidden_before_at)
           ${cursorClause}
         ORDER BY m.created_at ASC, m.id ASC
         LIMIT ?`,
      )
      .bind(...binds)
      .all<ExportMessageContentRow>();
    return (rs.results ?? []).map(mapExportMessageRow);
  }

  async findPinnedMessage(chatId: string, snapshotAt: number): Promise<ExportMessageRow | null> {
    const row = await this.db
      .prepare(
        `SELECT
           m.id,
           m.chat_id,
           m.sender_profile_id,
           up.user_id AS sender_user_id,
           m.type,
           m.reply_to_id,
           m.created_at,
           m.expires_at,
           m.v0_content,
           m.v1_content,
           m.v2_content,
           m.is_forwarded,
           m.is_pinned,
           NULL AS reactions_json
         FROM messages m
         INNER JOIN user_profiles up ON up.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.is_pinned = 1
           AND m.created_at <= ?
           AND (up.data_hidden_before_at IS NULL OR m.created_at > up.data_hidden_before_at)
         ORDER BY m.created_at DESC, m.id DESC
         LIMIT 1`,
      )
      .bind(chatId, snapshotAt)
      .first<ExportMessageContentRow>();
    return row ? mapExportMessageRow(row) : null;
  }

  async listChatMedia(chatId: string, snapshotAt: number): Promise<ExportMediaRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT id, chat_id, sender_profile_id, kind, mime_type, r2_key, duration_ms, created_at
         FROM media
         WHERE chat_id = ? AND created_at <= ?
         ORDER BY created_at ASC, id ASC`,
      )
      .bind(chatId, snapshotAt)
      .all<ExportMediaRow>();
    return rs.results ?? [];
  }
}
