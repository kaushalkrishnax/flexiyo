import { runBatched, type SqlDatabase, type SqlStatement } from '../../core/db.js';
import type {
  KeyVaultRepository,
  VaultOtpChallengeRecord,
  VaultPepperTicketRecord,
  VaultUserAuthInfo,
  WrappedKeyUpsertEntry,
} from './key-vault.repository.interface.js';
import type {
  OtherDeviceDto,
  VaultOtpPurpose,
  VaultRecord,
  WrappedKeyRecord,
  WrappedKeyScope,
} from './key-vault.types.js';

interface VaultRowRaw {
  vault_id: string;
  user_id: string;
  is_primary?: number;
  version: number;
  encrypted_mk: string;
  salt: string;
  kdf_algo: string;
  kdf_params_json: string;
  cipher_algo: string;
  server_recovery_enabled?: number;
  recovery_blob?: string | null;
  recovery_salt?: string | null;
  recovery_kdf_algo?: string | null;
  recovery_kdf_params_json?: string | null;
  recovery_cipher_algo?: string | null;
  per_user_pepper_enc?: string | null;
  server_kek_version?: number | null;
  recovery_updated_at?: number | null;
  recovery_failed_attempts?: number;
  recovery_locked_until?: number | null;
  recovery_needs_rewrap?: number;
  created_at: number;
  updated_at: number;
}

interface WrappedKeyRowRaw {
  id: string;
  user_id: string;
  scope_type: WrappedKeyScope;
  scope_id: string;
  epoch: number;
  wrapped_key: string;
  cipher_algo: string;
  created_at: number;
}

function mapVaultRow(row: VaultRowRaw): VaultRecord {
  return {
    vaultId: row.vault_id,
    userId: row.user_id,
    isPrimary: row.is_primary !== 0,
    version: row.version,
    encryptedMk: row.encrypted_mk,
    salt: row.salt,
    kdfAlgo: row.kdf_algo,
    kdfParamsJson: row.kdf_params_json,
    cipherAlgo: row.cipher_algo,
    serverRecoveryEnabled: row.server_recovery_enabled === 1,
    recoveryBlob: row.recovery_blob ?? null,
    recoverySalt: row.recovery_salt ?? null,
    recoveryKdfAlgo: row.recovery_kdf_algo ?? null,
    recoveryKdfParamsJson: row.recovery_kdf_params_json ?? null,
    recoveryCipherAlgo: row.recovery_cipher_algo ?? null,
    perUserPepperEnc: row.per_user_pepper_enc ?? null,
    serverKekVersion: row.server_kek_version ?? null,
    recoveryUpdatedAt: row.recovery_updated_at ?? null,
    recoveryFailedAttempts: row.recovery_failed_attempts ?? 0,
    recoveryLockedUntil: row.recovery_locked_until ?? null,
    recoveryNeedsRewrap: row.recovery_needs_rewrap === 1,
    createdAt: row.created_at,
    updatedAt: row.updated_at,
  };
}

function mapWrappedKeyRow(row: WrappedKeyRowRaw): WrappedKeyRecord {
  return {
    id: row.id,
    userId: row.user_id,
    scopeType: row.scope_type,
    scopeId: row.scope_id,
    epoch: row.epoch,
    wrappedKey: row.wrapped_key,
    cipherAlgo: row.cipher_algo,
    createdAt: row.created_at,
  };
}

export class KeyVaultTursoRepository implements KeyVaultRepository {
  constructor(private readonly db: SqlDatabase) {}

  async getVault(userId: string): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM user_key_vault
         WHERE user_id = ?
         ORDER BY is_primary DESC, created_at DESC
         LIMIT 1`,
      )
      .bind(userId)
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }

  async getVaultById(userId: string, vaultId: string): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT * FROM user_key_vault
         WHERE user_id = ? AND vault_id = ?
         LIMIT 1`,
      )
      .bind(userId, vaultId)
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }

  async listVaults(userId: string): Promise<VaultRecord[]> {
    const rs = await this.db
      .prepare(
        `SELECT * FROM user_key_vault
         WHERE user_id = ?
         ORDER BY is_primary DESC, created_at DESC`,
      )
      .bind(userId)
      .all<VaultRowRaw>();
    return (rs.results ?? []).map(mapVaultRow);
  }

  async hasVault(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT 1 AS ok FROM user_key_vault WHERE user_id = ? LIMIT 1')
      .bind(userId)
      .first<{ ok: number }>();
    return row != null;
  }

  async getUserAuthInfo(userId: string): Promise<VaultUserAuthInfo | null> {
    const row = await this.db
      .prepare(
        `SELECT email, recovery_email, recovery_email_verified, password_hash
         FROM users
         WHERE id = ?
         LIMIT 1`,
      )
      .bind(userId)
      .first<{
        email: string | null;
        recovery_email: string | null;
        recovery_email_verified: number | null;
        password_hash: string;
      }>();
    if (!row) return null;
    return {
      email: row.email,
      recoveryEmail: row.recovery_email,
      recoveryEmailVerified: row.recovery_email_verified === 1,
      passwordHash: row.password_hash,
    };
  }

  async initializeVaultAtomic(params: {
    vault: VaultRecord;
    wrappedKeys: WrappedKeyUpsertEntry[];
  }): Promise<boolean> {
    const existing = await this.hasVault(params.vault.userId);
    if (existing) return false;

    const statements: SqlStatement[] = [
      this.db
        .prepare(
          `INSERT INTO user_key_vault (
             vault_id, user_id, is_primary, version, encrypted_mk, salt, kdf_algo,
             kdf_params_json, cipher_algo, server_recovery_enabled,
             recovery_needs_rewrap, created_at, updated_at
           ) VALUES (?, ?, 1, ?, ?, ?, ?, ?, ?, 0, 0, ?, ?)`,
        )
        .bind(
          params.vault.vaultId,
          params.vault.userId,
          params.vault.version,
          params.vault.encryptedMk,
          params.vault.salt,
          params.vault.kdfAlgo,
          params.vault.kdfParamsJson,
          params.vault.cipherAlgo,
          params.vault.createdAt,
          params.vault.updatedAt,
        ),
    ];

    try {
      const results = await this.db.batch(statements);
      const inserted = (results[0]?.meta?.changes ?? 0) === 1;
      if (!inserted) return false;
    } catch {
      return false;
    }

    if (params.wrappedKeys.length > 0) {
      await this.upsertWrappedKeys(
        params.vault.userId,
        params.wrappedKeys,
        params.vault.createdAt,
      );
    }
    return true;
  }

  async renewVaultAtomic(params: {
    vault: VaultRecord;
    maxVaults: number;
  }): Promise<{ vault: VaultRecord; deletedOldestVaultId: string | null }> {
    const currentVaults = await this.listVaults(params.vault.userId);
    let deletedOldestVaultId: string | null = null;
    const toDeleteIds: string[] = [];

    if (currentVaults.length >= params.maxVaults) {
      const sortedOldestFirst = [...currentVaults].sort((a, b) => a.createdAt - b.createdAt);
      const excessCount = currentVaults.length - params.maxVaults + 1;
      for (let i = 0; i < excessCount && i < sortedOldestFirst.length; i += 1) {
        toDeleteIds.push(sortedOldestFirst[i].vaultId);
      }
      deletedOldestVaultId = toDeleteIds[0] ?? null;
    }

    const statements: SqlStatement[] = [
      this.db
        .prepare('UPDATE user_key_vault SET is_primary = 0 WHERE user_id = ? AND is_primary = 1')
        .bind(params.vault.userId),
      ...toDeleteIds.map((vaultId) =>
        this.db
          .prepare('DELETE FROM user_key_vault WHERE user_id = ? AND vault_id = ?')
          .bind(params.vault.userId, vaultId),
      ),
      this.db
        .prepare(
          `INSERT INTO user_key_vault (
             vault_id, user_id, is_primary, version, encrypted_mk, salt, kdf_algo,
             kdf_params_json, cipher_algo, server_recovery_enabled,
             recovery_needs_rewrap, created_at, updated_at
           ) VALUES (?, ?, 1, ?, ?, ?, ?, ?, ?, 0, 0, ?, ?)`,
        )
        .bind(
          params.vault.vaultId,
          params.vault.userId,
          params.vault.version,
          params.vault.encryptedMk,
          params.vault.salt,
          params.vault.kdfAlgo,
          params.vault.kdfParamsJson,
          params.vault.cipherAlgo,
          params.vault.createdAt,
          params.vault.updatedAt,
        ),
    ];

    await this.db.batch(statements);
    return { vault: params.vault, deletedOldestVaultId };
  }

  async deleteOlderVault(userId: string, vaultId: string): Promise<boolean> {
    const res = await this.db
      .prepare('DELETE FROM user_key_vault WHERE user_id = ? AND vault_id = ? AND is_primary = 0')
      .bind(userId, vaultId)
      .run();
    return (res.meta?.changes ?? 0) === 1;
  }

  async upsertWrappedKeys(
    userId: string,
    entries: WrappedKeyUpsertEntry[],
    nowSec: number,
  ): Promise<void> {
    if (entries.length === 0) return;
    const statements = entries.map((entry) =>
      this.db
        .prepare(
          `INSERT INTO user_wrapped_keys (
             id, user_id, scope_type, scope_id, epoch, wrapped_key, cipher_algo, created_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?)
           ON CONFLICT(user_id, scope_type, scope_id, epoch) DO UPDATE SET
             wrapped_key = excluded.wrapped_key,
             cipher_algo = excluded.cipher_algo`,
        )
        .bind(
          entry.id,
          userId,
          entry.scopeType,
          entry.scopeId,
          entry.epoch,
          entry.wrappedKey,
          entry.cipherAlgo,
          nowSec,
        ),
    );
    await runBatched(this.db, statements, 50);
  }

  async listWrappedKeys(params: {
    userId: string;
    scopeType?: WrappedKeyScope;
    cursorCreatedAt?: number;
    cursorId?: string;
    limit: number;
  }): Promise<WrappedKeyRecord[]> {
    const clauses: string[] = ['user_id = ?'];
    const binds: Array<string | number> = [params.userId];
    if (params.scopeType) {
      clauses.push('scope_type = ?');
      binds.push(params.scopeType);
    }
    if (params.cursorCreatedAt !== undefined && params.cursorId !== undefined) {
      clauses.push('(created_at > ? OR (created_at = ? AND id > ?))');
      binds.push(params.cursorCreatedAt, params.cursorCreatedAt, params.cursorId);
    }
    binds.push(params.limit);
    const rs = await this.db
      .prepare(
        `SELECT * FROM user_wrapped_keys
         WHERE ${clauses.join(' AND ')}
         ORDER BY created_at ASC, id ASC
         LIMIT ?`,
      )
      .bind(...binds)
      .all<WrappedKeyRowRaw>();
    return (rs.results ?? []).map(mapWrappedKeyRow);
  }

  async updatePassphraseOptimistic(params: {
    userId: string;
    vaultId: string;
    expectedVersion: number;
    encryptedMk: string;
    salt: string;
    kdfAlgo: string;
    kdfParamsJson: string;
    cipherAlgo: string;
    updatedAt: number;
  }): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `UPDATE user_key_vault
         SET version = version + 1,
             encrypted_mk = ?,
             salt = ?,
             kdf_algo = ?,
             kdf_params_json = ?,
             cipher_algo = ?,
             updated_at = ?
         WHERE user_id = ? AND vault_id = ? AND version = ?
         RETURNING *`,
      )
      .bind(
        params.encryptedMk,
        params.salt,
        params.kdfAlgo,
        params.kdfParamsJson,
        params.cipherAlgo,
        params.updatedAt,
        params.userId,
        params.vaultId,
        params.expectedVersion,
      )
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }

  async getOtpChallenge(
    userId: string,
    purpose: VaultOtpPurpose,
  ): Promise<VaultOtpChallengeRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT user_id, purpose, code_hash, attempts, last_sent_at, expires_at
         FROM vault_otp_challenges
         WHERE user_id = ? AND purpose = ?
         LIMIT 1`,
      )
      .bind(userId, purpose)
      .first<{
        user_id: string;
        purpose: VaultOtpPurpose;
        code_hash: string;
        attempts: number;
        last_sent_at: number;
        expires_at: number;
      }>();
    if (!row) return null;
    return {
      userId: row.user_id,
      purpose: row.purpose,
      codeHash: row.code_hash,
      attempts: row.attempts,
      lastSentAt: row.last_sent_at,
      expiresAt: row.expires_at,
    };
  }

  async upsertOtpChallenge(challenge: VaultOtpChallengeRecord): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO vault_otp_challenges (
           user_id, purpose, code_hash, attempts, last_sent_at, expires_at
         ) VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT(user_id, purpose) DO UPDATE SET
           code_hash = excluded.code_hash,
           attempts = 0,
           last_sent_at = excluded.last_sent_at,
           expires_at = excluded.expires_at`,
      )
      .bind(
        challenge.userId,
        challenge.purpose,
        challenge.codeHash,
        challenge.attempts,
        challenge.lastSentAt,
        challenge.expiresAt,
      )
      .run();
  }

  async incrementOtpAttempts(userId: string, purpose: VaultOtpPurpose): Promise<void> {
    await this.db
      .prepare(
        `UPDATE vault_otp_challenges
         SET attempts = attempts + 1
         WHERE user_id = ? AND purpose = ?`,
      )
      .bind(userId, purpose)
      .run();
  }

  async deleteOtpChallenge(userId: string, purpose: VaultOtpPurpose): Promise<void> {
    await this.db
      .prepare('DELETE FROM vault_otp_challenges WHERE user_id = ? AND purpose = ?')
      .bind(userId, purpose)
      .run();
  }

  async storeOtpToken(params: {
    tokenHash: string;
    userId: string;
    purpose: VaultOtpPurpose;
    expiresAt: number;
    createdAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO vault_otp_tokens (
           token_hash, user_id, purpose, expires_at, consumed_at, created_at
         ) VALUES (?, ?, ?, ?, NULL, ?)`,
      )
      .bind(
        params.tokenHash,
        params.userId,
        params.purpose,
        params.expiresAt,
        params.createdAt,
      )
      .run();
  }

  async consumeOtpToken(params: {
    tokenHash: string;
    userId: string;
    purpose: VaultOtpPurpose;
    allowUnifiedKeyVault?: boolean;
    nowSec: number;
  }): Promise<boolean> {
    const purposeClause = params.allowUnifiedKeyVault
      ? `(purpose = ? OR purpose = 'key_vault')`
      : `purpose = ?`;
    const res = await this.db
      .prepare(
        `UPDATE vault_otp_tokens
         SET consumed_at = ?
         WHERE token_hash = ?
           AND user_id = ?
           AND ${purposeClause}
           AND consumed_at IS NULL
           AND expires_at >= ?`,
      )
      .bind(params.nowSec, params.tokenHash, params.userId, params.purpose, params.nowSec)
      .run();
    return (res.meta?.changes ?? 0) === 1;
  }

  async storePepperTicket(params: {
    ticketHash: string;
    userId: string;
    perUserPepperEnc: string;
    serverKekVersion: number;
    expiresAt: number;
    createdAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO vault_pepper_tickets (
           ticket_hash, user_id, per_user_pepper_enc, server_kek_version,
           expires_at, consumed_at, created_at
         ) VALUES (?, ?, ?, ?, ?, NULL, ?)`,
      )
      .bind(
        params.ticketHash,
        params.userId,
        params.perUserPepperEnc,
        params.serverKekVersion,
        params.expiresAt,
        params.createdAt,
      )
      .run();
  }

  async consumePepperTicket(params: {
    ticketHash: string;
    userId: string;
    nowSec: number;
  }): Promise<VaultPepperTicketRecord | null> {
    const row = await this.db
      .prepare(
        `UPDATE vault_pepper_tickets
         SET consumed_at = ?
         WHERE ticket_hash = ?
           AND user_id = ?
           AND consumed_at IS NULL
           AND expires_at >= ?
         RETURNING ticket_hash, user_id, per_user_pepper_enc, server_kek_version, expires_at, consumed_at`,
      )
      .bind(params.nowSec, params.ticketHash, params.userId, params.nowSec)
      .first<{
        ticket_hash: string;
        user_id: string;
        per_user_pepper_enc: string;
        server_kek_version: number;
        expires_at: number;
        consumed_at: number | null;
      }>();
    if (!row) return null;
    return {
      ticketHash: row.ticket_hash,
      userId: row.user_id,
      perUserPepperEnc: row.per_user_pepper_enc,
      serverKekVersion: row.server_kek_version,
      expiresAt: row.expires_at,
      consumedAt: row.consumed_at,
    };
  }

  async commitRecoveryWrapper(params: {
    userId: string;
    recoveryBlob: string;
    recoverySalt: string;
    recoveryKdfAlgo: string;
    recoveryKdfParamsJson: string;
    recoveryCipherAlgo: string;
    perUserPepperEnc: string;
    serverKekVersion: number;
    updatedAt: number;
  }): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `UPDATE user_key_vault
         SET server_recovery_enabled = 1,
             recovery_blob = ?,
             recovery_salt = ?,
             recovery_kdf_algo = ?,
             recovery_kdf_params_json = ?,
             recovery_cipher_algo = ?,
             per_user_pepper_enc = ?,
             server_kek_version = ?,
             recovery_updated_at = ?,
             recovery_failed_attempts = 0,
             recovery_locked_until = NULL,
             recovery_needs_rewrap = 0,
             updated_at = ?
         WHERE user_id = ? AND is_primary = 1
         RETURNING *`,
      )
      .bind(
        params.recoveryBlob,
        params.recoverySalt,
        params.recoveryKdfAlgo,
        params.recoveryKdfParamsJson,
        params.recoveryCipherAlgo,
        params.perUserPepperEnc,
        params.serverKekVersion,
        params.updatedAt,
        params.updatedAt,
        params.userId,
      )
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }

  async disableServerRecovery(userId: string, updatedAt: number): Promise<VaultRecord | null> {
    const row = await this.db
      .prepare(
        `UPDATE user_key_vault
         SET server_recovery_enabled = 0,
             recovery_blob = NULL,
             recovery_salt = NULL,
             recovery_kdf_algo = NULL,
             recovery_kdf_params_json = NULL,
             recovery_cipher_algo = NULL,
             per_user_pepper_enc = NULL,
             server_kek_version = NULL,
             recovery_updated_at = ?,
             recovery_failed_attempts = 0,
             recovery_locked_until = NULL,
             recovery_needs_rewrap = 0,
             updated_at = ?
         WHERE user_id = ? AND is_primary = 1
         RETURNING *`,
      )
      .bind(updatedAt, updatedAt, userId)
      .first<VaultRowRaw>();
    return row ? mapVaultRow(row) : null;
  }

  async recordRecoveryFailure(params: {
    userId: string;
    maxAttempts: number;
    lockSeconds: number;
    nowSec: number;
  }): Promise<{ attempts: number; lockedUntil: number | null }> {
    const row = await this.db
      .prepare(
        `UPDATE user_key_vault
         SET recovery_failed_attempts = recovery_failed_attempts + 1,
             recovery_locked_until = CASE
               WHEN recovery_failed_attempts + 1 >= ? THEN ?
               ELSE recovery_locked_until
             END,
             updated_at = ?
         WHERE user_id = ? AND is_primary = 1
         RETURNING recovery_failed_attempts, recovery_locked_until`,
      )
      .bind(params.maxAttempts, params.nowSec + params.lockSeconds, params.nowSec, params.userId)
      .first<{ recovery_failed_attempts: number; recovery_locked_until: number | null }>();
    return {
      attempts: row?.recovery_failed_attempts ?? params.maxAttempts,
      lockedUntil: row?.recovery_locked_until ?? null,
    };
  }

  async resetRecoveryFailures(userId: string): Promise<void> {
    await this.db
      .prepare(
        `UPDATE user_key_vault
         SET recovery_failed_attempts = 0,
             recovery_locked_until = NULL
         WHERE user_id = ? AND is_primary = 1`,
      )
      .bind(userId)
      .run();
  }

  async markRecoveryNeedsRewrap(userId: string, updatedAt: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE user_key_vault
         SET recovery_needs_rewrap = 1,
             updated_at = ?
         WHERE user_id = ? AND is_primary = 1 AND server_recovery_enabled = 1`,
      )
      .bind(updatedAt, userId)
      .run();
  }

  async resetVaultAtomic(params: {
    userId: string;
    currentJti: string;
    encryptedMk: string;
    salt: string;
    kdfAlgo: string;
    kdfParamsJson: string;
    cipherAlgo: string;
    nowSec: number;
  }): Promise<{ vault: VaultRecord; revokedDeviceIds: number[] } | null> {
    const otherSessions = await this.db
      .prepare(
        `SELECT id, jti FROM user_sessions
         WHERE user_id = ?
           AND status = 'active'
           AND (jti IS NULL OR jti != ?)`,
      )
      .bind(params.userId, params.currentJti)
      .all<{ id: number; jti: string | null }>();
    const revokedRows = otherSessions.results ?? [];

    const updatedVault = await this.db
      .prepare(
        `UPDATE user_key_vault
         SET version = version + 1,
             encrypted_mk = ?,
             salt = ?,
             kdf_algo = ?,
             kdf_params_json = ?,
             cipher_algo = ?,
             server_recovery_enabled = 0,
             recovery_blob = NULL,
             recovery_salt = NULL,
             recovery_kdf_algo = NULL,
             recovery_kdf_params_json = NULL,
             recovery_cipher_algo = NULL,
             per_user_pepper_enc = NULL,
             server_kek_version = NULL,
             recovery_updated_at = ?,
             recovery_failed_attempts = 0,
             recovery_locked_until = NULL,
             recovery_needs_rewrap = 0,
             updated_at = ?
         WHERE user_id = ? AND is_primary = 1
         RETURNING *`,
      )
      .bind(
        params.encryptedMk,
        params.salt,
        params.kdfAlgo,
        params.kdfParamsJson,
        params.cipherAlgo,
        params.nowSec,
        params.nowSec,
        params.userId,
      )
      .first<VaultRowRaw>();
    if (!updatedVault) return null;

    const statements: SqlStatement[] = [
      this.db
        .prepare(
          `UPDATE user_profiles
           SET data_hidden_before_at = MAX(COALESCE(data_hidden_before_at, 0), ?),
               updated_at = ?
           WHERE user_id = ?`,
        )
        .bind(params.nowSec, params.nowSec, params.userId),
      this.db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out',
               revoked_at = ?
           WHERE user_id = ?
             AND status = 'active'
             AND (jti IS NULL OR jti != ?)`,
        )
        .bind(params.nowSec, params.userId, params.currentJti),
    ];

    for (const row of revokedRows) {
      if (row.jti) {
        statements.push(
          this.db
            .prepare(
              `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
               VALUES (?, ?, ?)`,
            )
            .bind(row.jti, params.userId, params.nowSec + 604800),
        );
      }
    }

    await runBatched(this.db, statements, 50);

    return {
      vault: mapVaultRow(updatedVault),
      revokedDeviceIds: revokedRows.map((r) => r.id),
    };
  }

  async listOtherActiveDevices(userId: string, currentJti: string): Promise<OtherDeviceDto[]> {
    const rs = await this.db
      .prepare(
        `SELECT id, device_name, platform, last_seen_at, created_at
         FROM user_sessions
         WHERE user_id = ?
           AND status = 'active'
           AND revoked_at IS NULL
           AND (jti IS NULL OR jti != ?)
         ORDER BY COALESCE(last_seen_at, created_at) DESC`,
      )
      .bind(userId, currentJti)
      .all<{
        id: number;
        device_name: string | null;
        platform: string | null;
        last_seen_at: number | null;
        created_at: number;
      }>();
    return (rs.results ?? []).map((row) => ({
      sessionId: row.id,
      deviceName: row.device_name,
      platform: row.platform,
      browserOrAppVersion: null,
      lastActiveAt: row.last_seen_at ?? row.created_at,
      createdAt: row.created_at,
    }));
  }

  async checkAndIncrementRateLimit(params: {
    rateKey: string;
    limit: number;
    windowSeconds: number;
    lockSeconds: number;
    nowSec: number;
  }): Promise<{ allowed: boolean; lockedUntil: number | null }> {
    const existing = await this.db
      .prepare(
        `SELECT count, window_started_at, locked_until
         FROM vault_rate_limits
         WHERE rate_key = ?
         LIMIT 1`,
      )
      .bind(params.rateKey)
      .first<{ count: number; window_started_at: number; locked_until: number | null }>();

    if (existing?.locked_until && existing.locked_until > params.nowSec) {
      return { allowed: false, lockedUntil: existing.locked_until };
    }

    const windowExpired =
      !existing || params.nowSec - existing.window_started_at >= params.windowSeconds;
    const nextCount = windowExpired ? 1 : existing.count + 1;
    const nextWindowStart = windowExpired ? params.nowSec : existing.window_started_at;
    const nextLock = nextCount > params.limit ? params.nowSec + params.lockSeconds : null;

    await this.db
      .prepare(
        `INSERT INTO vault_rate_limits (
           rate_key, count, window_started_at, locked_until, updated_at
         ) VALUES (?, ?, ?, ?, ?)
         ON CONFLICT(rate_key) DO UPDATE SET
           count = excluded.count,
           window_started_at = excluded.window_started_at,
           locked_until = excluded.locked_until,
           updated_at = excluded.updated_at`,
      )
      .bind(params.rateKey, nextCount, nextWindowStart, nextLock, params.nowSec)
      .run();

    return { allowed: nextLock === null, lockedUntil: nextLock };
  }
}
