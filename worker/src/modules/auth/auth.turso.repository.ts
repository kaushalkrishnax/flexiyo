import type { SqlDatabase } from '../../core/db.js';
import type {
  AuthExistingUser,
  AuthProfileSummary,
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

  async findByIdentifier(identifier: string): Promise<AuthUserByUsername | null> {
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
            OR u.email = ? COLLATE NOCASE
         ORDER BY CASE WHEN up.username = ? COLLATE NOCASE THEN 0 ELSE 1 END
         LIMIT 1`,
      )
      .bind(identifier, identifier, identifier)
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

  async listProfiles(userId: string): Promise<AuthProfileSummary[]> {
    const rs = await this.db
      .prepare(
        `SELECT id, username, name, avatar_url, banner_url, bio_work, bio_text,
                profile_number, profile_type, is_private, followers_count,
                following_count, created_at, updated_at
         FROM user_profiles
         WHERE user_id = ?
         ORDER BY profile_number ASC`,
      )
      .bind(userId)
      .all<{
        id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
        banner_url: string | null;
        bio_work: string | null;
        bio_text: string | null;
        profile_number: number;
        profile_type: string;
        is_private: number;
        followers_count: number;
        following_count: number;
        created_at: number;
        updated_at: number;
      }>();
    return (rs.results ?? []).map((row) => ({
      id: row.id,
      username: row.username,
      name: row.name,
      avatar_url: row.avatar_url,
      banner_url: row.banner_url,
      bio_work: row.bio_work,
      bio_text: row.bio_text,
      profile_number: row.profile_number,
      profile_type: row.profile_type,
      is_private: row.is_private === 1,
      followers_count: row.followers_count,
      following_count: row.following_count,
      created_at: row.created_at,
      updated_at: row.updated_at,
    }));
  }

  async findPasswordHash(userId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT password_hash FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ password_hash: string }>();
    return row?.password_hash ?? null;
  }

  async findVaultSummary(userId: string): Promise<AuthVaultSummary> {
    const userRow = await this.db
      .prepare(
        `SELECT password_hash, email, recovery_email, recovery_email_verified
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(userId)
      .first<{
        password_hash: string | null;
        email: string | null;
        recovery_email: string | null;
        recovery_email_verified: number | null;
      }>();
    const hasPassword = Boolean(userRow?.password_hash?.length);
    const emails = [
      ...(userRow?.email?.trim()
        ? [{ type: 'primary' as const, email: userRow.email.trim(), verified: true }]
        : []),
      ...(userRow?.recovery_email?.trim()
        ? [{
            type: 'recovery' as const,
            email: userRow.recovery_email.trim(),
            verified: userRow.recovery_email_verified === 1,
          }]
        : []),
    ];
    const row = await this.db
      .prepare(
        `SELECT vault_id, version
         FROM user_key_vault
         WHERE user_id = ? AND purged_at IS NULL
         LIMIT 1`,
      )
      .bind(userId)
      .first<{
        vault_id: string;
        version: number;
      }>();
    return {
      hasKeyVault: row != null,
      hasPassword,
      emails: emails.length > 0 ? emails : null,
      vaultVersion: row?.version ?? null,
      primary_vault_id: row?.vault_id ?? null,
    };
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
