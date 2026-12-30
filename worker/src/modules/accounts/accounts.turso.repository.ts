import type { SqlDatabase } from '../../core/db.js';
import type { AccountsRepository } from './accounts.repository.interface.js';
import type {
  AccountProfileRow,
  AccountRecord,
  AccountSessionRow,
} from './accounts.types.js';

export class AccountsTursoRepository implements AccountsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findAccount(userId: string): Promise<AccountRecord | null> {
    return this.db
      .prepare(
        `SELECT
           id,
           account_name,
           email,
           recovery_email,
           recovery_email_verified,
           dob,
           data_reset_scheduled_at,
           deletion_scheduled_at,
           created_at
         FROM users
         WHERE id = ?
         LIMIT 1`,
      )
      .bind(userId)
      .first<AccountRecord>();
  }

  async findCurrentSessionId(
    userId: string,
    installationId: string,
    jti?: string,
  ): Promise<number | null> {
    if (!installationId && !jti) return null;
    const row = await this.db
      .prepare(
        `SELECT id
         FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
           AND ((? != '' AND installation_id = ?) OR (? != '' AND jti = ?))
         LIMIT 1`,
      )
      .bind(userId, installationId, installationId, jti ?? '', jti ?? '')
      .first<{ id: number }>();
    return row?.id ?? null;
  }

  async listActiveSessions(userId: string): Promise<AccountSessionRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT
           id,
           installation_id,
           status,
           jti,
           created_at,
           COALESCE(last_seen_at, created_at) AS last_seen_at
         FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
         ORDER BY last_seen_at DESC`,
      )
      .bind(userId)
      .all<AccountSessionRow>();
    return rs.results ?? [];
  }

  async touchSessionLastSeen(sessionId: number): Promise<void> {
    await this.db
      .prepare('UPDATE user_sessions SET last_seen_at = unixepoch() WHERE id = ?')
      .bind(sessionId)
      .run();
  }

  async listProfilesWithMountState(userId: string, sessionId: number): Promise<AccountProfileRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT
           up.id,
           up.username,
           up.name,
           up.avatar_url,
           up.banner_url,
           up.profile_number,
           up.profile_type,
           up.is_private,
           up.deactivated_at,
           up.deletion_scheduled_at,
           up.created_at,
           CASE WHEN dpm.session_id IS NOT NULL THEN 1 ELSE 0 END AS is_mounted
         FROM user_profiles up
         LEFT JOIN device_profile_mounts dpm
           ON dpm.profile_id = up.id AND dpm.session_id = ?
         WHERE up.user_id = ?
         ORDER BY up.profile_number ASC`,
      )
      .bind(sessionId, userId)
      .all<AccountProfileRow>();
    return rs.results ?? [];
  }

  async findDetails(userId: string) {
    const row = await this.db
      .prepare('SELECT id, email, account_name, dob FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{
        id: string;
        email: string | null;
        account_name: string | null;
        dob: string | null;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      email: row.email,
      accountName: row.account_name,
      dob: row.dob,
    };
  }

  async updateDetails(userId: string, accountName: string | null, dob: string | null): Promise<void> {
    await this.db
      .prepare('UPDATE users SET account_name = ?, dob = ? WHERE id = ?')
      .bind(accountName, dob, userId)
      .run();
  }

  async updateRecoveryEmail(userId: string, recoveryEmail: string | null): Promise<void> {
    await this.db
      .prepare(
        `UPDATE users
         SET recovery_email = ?, recovery_email_verified = 0
         WHERE id = ?`,
      )
      .bind(recoveryEmail, userId)
      .run();
  }

  async findEmails(userId: string) {
    const row = await this.db
      .prepare('SELECT email, recovery_email, recovery_email_verified FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{
        email: string | null;
        recovery_email: string | null;
        recovery_email_verified: number;
      }>();
    if (!row) return null;
    return {
      email: row.email,
      recoveryEmail: row.recovery_email,
      recoveryEmailVerified: row.recovery_email_verified,
    };
  }

  async findUserByIdentifier(identifier: string) {
    const normalized = identifier.trim().toLowerCase();
    if (!normalized) return null;
    const row = await this.db
      .prepare(
        `SELECT u.id, u.email, u.recovery_email, u.recovery_email_verified
         FROM users u
         LEFT JOIN user_profiles up ON up.user_id = u.id
         WHERE LOWER(u.email) = ?
            OR (u.recovery_email_verified = 1 AND LOWER(u.recovery_email) = ?)
            OR LOWER(up.username) = ?
         LIMIT 1`,
      )
      .bind(normalized, normalized, normalized)
      .first<{
        id: string;
        email: string | null;
        recovery_email: string | null;
        recovery_email_verified: number;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      email: row.email,
      recoveryEmail: row.recovery_email,
      recoveryEmailVerified: row.recovery_email_verified,
    };
  }

  async findPasswordHash(userId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT password_hash FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ password_hash: string | null }>();
    return row?.password_hash ?? null;
  }

  async emailUsedByOther(emailLower: string, excludeUserId: string): Promise<boolean> {
    const conflict = await this.db
      .prepare('SELECT id FROM users WHERE lower(email) = ? AND id <> ? LIMIT 1')
      .bind(emailLower, excludeUserId)
      .first<{ id: string }>();
    return Boolean(conflict);
  }

  async setVerifiedRecoveryEmail(userId: string, email: string): Promise<void> {
    await this.db
      .prepare('UPDATE users SET recovery_email = ?, recovery_email_verified = 1 WHERE id = ?')
      .bind(email, userId)
      .run();
  }

  async setVerifiedPrimaryEmail(userId: string, emailLower: string): Promise<void> {
    await this.db
      .prepare('UPDATE users SET email = ? WHERE id = ?')
      .bind(emailLower, userId)
      .run();
  }

  async savePasswordOtp(userId: string, tokenHash: string, expiresAt: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE users
         SET password_reset_token_hash = ?, password_reset_expires_at = ?
         WHERE id = ?`,
      )
      .bind(tokenHash, expiresAt, userId)
      .run();
  }

  async findPasswordOtp(userId: string) {
    const row = await this.db
      .prepare(
        `SELECT password_reset_token_hash, password_reset_expires_at
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(userId)
      .first<{
        password_reset_token_hash: string | null;
        password_reset_expires_at: number | null;
      }>();
    if (!row) return null;
    return {
      tokenHash: row.password_reset_token_hash,
      expiresAt: row.password_reset_expires_at,
    };
  }

  async changePasswordAndRevokeOthers(params: {
    userId: string;
    newPasswordHash: string;
    currentJti: string;
    nowSec: number;
  }): Promise<number> {
    const otherSessions = await this.db
      .prepare(
        `SELECT id, jti
         FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL AND COALESCE(jti, '') <> ?`,
      )
      .bind(params.userId, params.currentJti)
      .all<{ id: number; jti: string | null }>();

    const statements = [
      this.db
        .prepare(
          `UPDATE users
           SET password_hash = ?, password_reset_token_hash = NULL, password_reset_expires_at = NULL
           WHERE id = ?`,
        )
        .bind(params.newPasswordHash, params.userId),
      this.db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out', revoked_at = ?
           WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL AND COALESCE(jti, '') <> ?`,
        )
        .bind(params.nowSec, params.userId, params.currentJti),
    ];

    for (const s of otherSessions.results ?? []) {
      if (s.jti) {
        statements.push(
          this.db
            .prepare(
              `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
               VALUES (?, ?, ?)`,
            )
            .bind(s.jti, params.userId, params.nowSec + 7 * 86_400),
        );
      }
    }

    await this.db.batch(statements);
    return (otherSessions.results ?? []).length;
  }

  async exportAccountData(userId: string) {
    const account = await this.db
      .prepare(
        `SELECT id, account_name, email, recovery_email,
                recovery_email_verified, dob, data_reset_scheduled_at,
                deletion_scheduled_at, created_at
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(userId)
      .first<Record<string, unknown>>();
    if (!account) {
      return { account: null, profiles: [], followers: [], following: [], sessions: [] };
    }

    const profilesRs = await this.db
      .prepare(
        `SELECT id, username, name, pronouns, bio_work, bio_text, bio_links,
                avatar_url, banner_url, based_in, profile_number, profile_type,
                is_private, deactivated_at, deletion_scheduled_at, created_at, updated_at
         FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC`,
      )
      .bind(userId)
      .all<Record<string, unknown>>();
    const profiles = profilesRs.results ?? [];
    const profileIds = profiles.map((p) => p.id as string);

    let followers: unknown[] = [];
    let following: unknown[] = [];
    if (profileIds.length > 0) {
      const placeholders = profileIds.map(() => '?').join(', ');
      const [followersRs, followingRs] = await Promise.all([
        this.db
          .prepare(
            `SELECT follower_profile_id, following_profile_id, created_at
             FROM followers
             WHERE following_profile_id IN (${placeholders})`,
          )
          .bind(...profileIds)
          .all(),
        this.db
          .prepare(
            `SELECT follower_profile_id, following_profile_id, created_at
             FROM followers
             WHERE follower_profile_id IN (${placeholders})`,
          )
          .bind(...profileIds)
          .all(),
      ]);
      followers = followersRs.results ?? [];
      following = followingRs.results ?? [];
    }

    const sessionsRs = await this.db
      .prepare(
        `SELECT id, installation_id, status, created_at, revoked_at
         FROM user_sessions WHERE user_id = ? ORDER BY created_at DESC`,
      )
      .bind(userId)
      .all();

    return {
      account,
      profiles,
      followers,
      following,
      sessions: sessionsRs.results ?? [],
    };
  }

  async setDataResetScheduledAt(userId: string, scheduledAt: number | null): Promise<void> {
    await this.db
      .prepare('UPDATE users SET data_reset_scheduled_at = ? WHERE id = ?')
      .bind(scheduledAt, userId)
      .run();
  }

  async setDeletionScheduledAt(userId: string, scheduledAt: number | null): Promise<void> {
    await this.db
      .prepare('UPDATE users SET deletion_scheduled_at = ? WHERE id = ?')
      .bind(scheduledAt, userId)
      .run();
  }

  async findSessionForRevoke(userId: string, sessionId: number) {
    return this.db
      .prepare('SELECT id, jti FROM user_sessions WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(sessionId, userId)
      .first<{ id: number; jti: string | null }>();
  }

  async revokeSession(
    userId: string,
    sessionId: number,
    jti: string | null,
    nowSec: number,
  ): Promise<void> {
    const statements = [
      this.db
        .prepare("UPDATE user_sessions SET status = 'logged_out', revoked_at = ? WHERE id = ?")
        .bind(nowSec, sessionId),
      this.db.prepare('DELETE FROM device_profile_mounts WHERE session_id = ?').bind(sessionId),
    ];
    if (jti) {
      statements.push(
        this.db
          .prepare(
            'INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at) VALUES (?, ?, ?)',
          )
          .bind(jti, userId, nowSec + 7 * 86_400),
      );
    }
    await this.db.batch(statements);
  }
}
