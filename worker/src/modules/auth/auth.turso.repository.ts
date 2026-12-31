import type { SqlDatabase } from '../../core/db.js';
import type {
  AuthExistingUser,
  AuthRepository,
  AuthUserByUsername,
  AuthUserSummary,
  AuthVaultSummary,
  EmailVerificationRecord,
} from './auth.repository.interface.js';

export class AuthTursoRepository implements AuthRepository {
  constructor(private readonly db: SqlDatabase) {}

  async usernameExists(username: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE LIMIT 1')
      .bind(username)
      .first<{ id: string }>();
    return Boolean(row);
  }

  async createAccountWithPrimaryProfile(params: {
    userId: string;
    profileId: string;
    username: string;
    passwordHash: string;
    email?: string | null;
    googleId?: string | null;
    name?: string | null;
    nowSec: number;
  }): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO users (id, email, google_id, password_hash, created_at)
           VALUES (?, ?, ?, ?, ?)`,
        )
        .bind(
          params.userId,
          params.email ?? null,
          params.googleId ?? null,
          params.passwordHash,
          params.nowSec,
        ),
      this.db
        .prepare(
          `INSERT INTO user_profiles (id, user_id, username, name, profile_number, created_at, updated_at)
           VALUES (?, ?, ?, ?, 1, ?, ?)`,
        )
        .bind(params.profileId, params.userId, params.username, params.name ?? null, params.nowSec, params.nowSec),
    ]);
  }

  async findByUsername(username: string): Promise<AuthUserByUsername | null> {
    const row = await this.db
      .prepare(
        `SELECT
           u.id AS id,
           up.id AS profile_id,
           up.username AS username,
           u.password_hash AS password_hash,
           u.email AS email,
           u.created_at AS created_at,
           up.deactivated_at AS deactivated_at
         FROM user_profiles up
         INNER JOIN users u ON u.id = up.user_id
         WHERE up.username = ? COLLATE NOCASE
         LIMIT 1`,
      )
      .bind(username)
      .first<{
        id: string;
        profile_id: string;
        username: string;
        password_hash: string;
        email: string | null;
        created_at: number;
        deactivated_at: number | null;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      profileId: row.profile_id,
      username: row.username,
      passwordHash: row.password_hash,
      email: row.email,
      createdAt: row.created_at,
      deactivatedAt: row.deactivated_at,
    };
  }

  async reactivateProfile(profileId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare('UPDATE user_profiles SET deactivated_at = NULL, updated_at = ? WHERE id = ?')
      .bind(nowSec, profileId)
      .run();
  }

  async revokeToken(jti: string, userId: string, expiresAt: number): Promise<void> {
    await this.db
      .prepare(
        `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
         VALUES (?, ?, ?)`,
      )
      .bind(jti, userId, expiresAt)
      .run();
  }

  async findMe(userId: string): Promise<AuthUserSummary | null> {
    const row = await this.db
      .prepare(
        `SELECT
           u.id AS id,
           up.id AS profile_id,
           up.username AS username,
           u.email AS email,
           u.created_at AS created_at
         FROM users u
         LEFT JOIN user_profiles up
           ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ?
         LIMIT 1`,
      )
      .bind(userId)
      .first<{
        id: string;
        profile_id: string | null;
        username: string | null;
        email: string | null;
        created_at: number;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      profileId: row.profile_id,
      username: row.username,
      email: row.email,
      createdAt: row.created_at,
    };
  }

  async findPasswordHash(userId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT password_hash FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ password_hash: string }>();
    return row?.password_hash ?? null;
  }

  async findVaultSummary(userId: string): Promise<AuthVaultSummary> {
    let hasPassword = false;
    try {
      const userRow = await this.db
        .prepare('SELECT password_hash FROM users WHERE id = ? LIMIT 1')
        .bind(userId)
        .first<{ password_hash: string | null }>();
      hasPassword = Boolean(userRow?.password_hash && userRow.password_hash.length > 0);
    } catch {
      hasPassword = false;
    }

    try {
      const row = await this.db
        .prepare(
          `SELECT vault_id, version, server_recovery_enabled, recovery_blob, per_user_pepper_enc, recovery_needs_rewrap
           FROM user_key_vault
           WHERE user_id = ?
           ORDER BY created_at DESC, vault_id DESC
           LIMIT 1`,
        )
        .bind(userId)
        .first<{
          vault_id?: string | null;
          version: number;
          server_recovery_enabled?: number;
          recovery_blob?: string | null;
          per_user_pepper_enc?: string | null;
          recovery_needs_rewrap?: number;
        }>();
      if (!row) {
        return {
          hasKeyVault: false,
          hasPassword,
          vaultVersion: null,
          primary_vault_id: null,
          serverRecoveryEnabled: false,
          isServerRecoveryEnabled: false,
          recoveryNeedsRewrap: false,
          requiresDeviceRegistration: true,
        };
      }
      const recoveryOn = Boolean(
        row.server_recovery_enabled === 1 && row.recovery_blob && row.per_user_pepper_enc,
      );
      return {
        hasKeyVault: true,
        hasPassword,
        vaultVersion: row.version,
        primary_vault_id: row.vault_id ?? null,
        serverRecoveryEnabled: recoveryOn,
        isServerRecoveryEnabled: recoveryOn,
        recoveryNeedsRewrap: row.recovery_needs_rewrap === 1,
        requiresDeviceRegistration: true,
      };
    } catch {
      return {
        hasKeyVault: false,
        hasPassword,
        vaultVersion: null,
        primary_vault_id: null,
        serverRecoveryEnabled: false,
        isServerRecoveryEnabled: false,
        recoveryNeedsRewrap: false,
        requiresDeviceRegistration: true,
      };
    }
  }

  async findByGoogleId(googleId: string): Promise<AuthExistingUser | null> {
    const row = await this.db
      .prepare('SELECT id, email, google_id FROM users WHERE google_id = ? LIMIT 1')
      .bind(googleId)
      .first<{ id: string; email: string | null; google_id: string | null }>();
    return row ? { id: row.id, email: row.email, googleId: row.google_id } : null;
  }

  async findByEmail(email: string): Promise<AuthExistingUser | null> {
    const row = await this.db
      .prepare('SELECT id, email, google_id FROM users WHERE email = ? LIMIT 1')
      .bind(email)
      .first<{ id: string; email: string | null; google_id: string | null }>();
    return row ? { id: row.id, email: row.email, googleId: row.google_id } : null;
  }

  async updateUserFields(
    userId: string,
    updates: { email?: string; googleId?: string },
  ): Promise<void> {
    const sets: string[] = [];
    const binds: unknown[] = [];
    if (updates.email !== undefined) {
      sets.push('email = ?');
      binds.push(updates.email);
    }
    if (updates.googleId !== undefined) {
      sets.push('google_id = ?');
      binds.push(updates.googleId);
    }
    if (sets.length === 0) return;
    binds.push(userId);
    await this.db
      .prepare(`UPDATE users SET ${sets.join(', ')} WHERE id = ?`)
      .bind(...binds)
      .run();
  }

  async findPrimaryProfile(
    userId: string,
  ): Promise<{ id: string; username: string; deactivatedAt: number | null } | null> {
    const row = await this.db
      .prepare(
        `SELECT id, username, deactivated_at FROM user_profiles
         WHERE user_id = ?
         ORDER BY profile_number ASC
         LIMIT 1`,
      )
      .bind(userId)
      .first<{ id: string; username: string; deactivated_at: number | null }>();
    return row
      ? { id: row.id, username: row.username, deactivatedAt: row.deactivated_at }
      : null;
  }

  async createProfile(params: {
    profileId: string;
    userId: string;
    username: string;
    name: string | null;
    nowSec: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO user_profiles (id, user_id, username, name, profile_number, created_at, updated_at)
         VALUES (?, ?, ?, ?, 1, ?, ?)`,
      )
      .bind(params.profileId, params.userId, params.username, params.name, params.nowSec, params.nowSec)
      .run();
  }

  async upsertVerificationCode(params: {
    id: string;
    userId: string;
    email: string;
    codeHash: string;
    expiresAt: number;
    nowSec: number;
    dayWindowSec: number;
    dailyLimit: number;
  }): Promise<boolean> {
    const upsert = await this.db
      .prepare(
        `INSERT INTO email_verification_codes
           (id, user_id, email, code_hash, expires_at, attempts, created_at,
            daily_count, window_started_at)
         VALUES (?, ?, ?, ?, ?, 0, ?, 1, ?)
         ON CONFLICT (user_id) DO UPDATE SET
           email = excluded.email,
           code_hash = excluded.code_hash,
           expires_at = excluded.expires_at,
           attempts = 0,
           created_at = excluded.created_at,
           daily_count = CASE
             WHEN email_verification_codes.window_started_at <= ? - ${params.dayWindowSec}
               THEN 1
             WHEN email_verification_codes.daily_count < ${params.dailyLimit}
               THEN email_verification_codes.daily_count + 1
             ELSE email_verification_codes.daily_count
           END,
           window_started_at = CASE
             WHEN email_verification_codes.window_started_at <= ? - ${params.dayWindowSec}
               THEN ?
             ELSE email_verification_codes.window_started_at
           END
         WHERE CASE
           WHEN email_verification_codes.window_started_at <= ? - ${params.dayWindowSec}
             THEN 1
           WHEN email_verification_codes.daily_count < ${params.dailyLimit}
             THEN 1
           ELSE 0
         END = 1`,
      )
      .bind(
        params.id,
        params.userId,
        params.email,
        params.codeHash,
        params.expiresAt,
        params.nowSec,
        params.nowSec,
        params.nowSec,
        params.nowSec,
        params.nowSec,
        params.nowSec,
      )
      .run();
    return (upsert.meta?.changes ?? 0) > 0;
  }

  async findVerificationCode(userId: string): Promise<EmailVerificationRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT code_hash, email, expires_at, attempts
           FROM email_verification_codes
          WHERE user_id = ?
          LIMIT 1`,
      )
      .bind(userId)
      .first<{
        code_hash: string;
        email: string;
        expires_at: number;
        attempts: number;
      }>();
    if (!row) return null;
    return {
      codeHash: row.code_hash,
      email: row.email,
      expiresAt: row.expires_at,
      attempts: row.attempts,
    };
  }

  async deleteVerificationCode(userId: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM email_verification_codes WHERE user_id = ?')
      .bind(userId)
      .run();
  }

  async incrementVerificationAttempts(userId: string): Promise<void> {
    await this.db
      .prepare('UPDATE email_verification_codes SET attempts = attempts + 1 WHERE user_id = ?')
      .bind(userId)
      .run();
  }
}
