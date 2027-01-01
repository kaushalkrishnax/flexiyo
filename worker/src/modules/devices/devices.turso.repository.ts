import type { SqlDatabase } from '../../core/db.js';
import type { DeviceRow } from '../../types.js';
import type { DevicesRepository } from './devices.repository.interface.js';
import type { DeviceRecord } from './devices.types.js';

const SESSION_TTL_SECONDS = 30 * 24 * 60 * 60;

function mapDeviceRow(d: DeviceRow): DeviceRecord {
  return {
    id: d.id,
    userId: d.user_id,
    installationId: d.installation_id,
    jti: d.jti ?? null,
    status: d.status,
    deviceName: d.device_name ?? null,
    platform: d.platform ?? null,
    createdAt: d.created_at,
    lastSeenAt: d.last_seen_at ?? null,
    revokedAt: d.revoked_at,
  };
}

export class DevicesTursoRepository implements DevicesRepository {
  constructor(private readonly db: SqlDatabase) {}

  private async profileIdsForUser(userId: string): Promise<string[]> {
    const rows = await this.db
      .prepare('SELECT id FROM user_profiles WHERE user_id = ?')
      .bind(userId)
      .all<{ id: string }>();
    return (rows.results ?? []).map((row) => row.id);
  }

  async listActiveForUser(userId: string): Promise<DeviceRecord[]> {
    const rows = await this.db
      .prepare(
        `SELECT * FROM user_sessions
         WHERE user_id = ?
           AND status = 'active'
           AND revoked_at IS NULL
         ORDER BY COALESCE(last_seen_at, created_at) DESC, created_at DESC`,
      )
      .bind(userId)
      .all<DeviceRow>();
    return (rows.results ?? []).map(mapDeviceRow);
  }

  async findByInstallation(userId: string, installationId: string) {
    const row = await this.db
      .prepare(
        `SELECT id, status, jti
         FROM user_sessions WHERE user_id = ? AND installation_id = ?`,
      )
      .bind(userId, installationId)
      .first<Pick<DeviceRow, 'id' | 'status' | 'jti'>>();
    if (!row) return null;
    return {
      id: row.id,
      status: row.status,
      jti: row.jti ?? null,
    };
  }

  async resolveTargetUserId(identifier: string): Promise<string> {
    const targetProfile = await this.db
      .prepare('SELECT id, user_id FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(identifier)
      .first<{ id: string; user_id: string }>();
    if (targetProfile) return targetProfile.user_id;

    const legacyProfile = await this.db
      .prepare(
        `SELECT id, user_id FROM user_profiles
         WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1`,
      )
      .bind(identifier)
      .first<{ id: string; user_id: string }>();
    return legacyProfile?.user_id ?? identifier;
  }

  async isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        `SELECT 1 FROM user_blocks
         WHERE (blocker_id = ? AND blocked_id = ?)
            OR (blocker_id = ? AND blocked_id = ?) LIMIT 1`,
      )
      .bind(userAId, userBId, userBId, userAId)
      .first();
    return Boolean(row);
  }

  async listIdentityKeys(targetUserId: string) {
    const identity = await this.db
      .prepare(
        `SELECT ik.vault_id, ik.public_key
         FROM user_identity_keys ik
         JOIN user_key_vault v
           ON v.user_id = ik.user_id AND v.vault_id = ik.vault_id
         WHERE ik.user_id = ? AND v.purged_at IS NULL
         LIMIT 1`,
      )
      .bind(targetUserId)
      .first<{ vault_id: string; public_key: string }>();
    if (identity) {
      return [{
        recipientUserId: targetUserId,
        vaultId: identity.vault_id,
        identityPublicKey: identity.public_key,
      }];
    }
    return [];
  }

  async findOwnDevice(userId: string, deviceId: number): Promise<DeviceRecord | null> {
    const device = await this.db
      .prepare('SELECT * FROM user_sessions WHERE id = ? AND user_id = ?')
      .bind(deviceId, userId)
      .first<DeviceRow>();
    return device ? mapDeviceRow(device) : null;
  }

  async findSessionIdByJti(userId: string, jti: string): Promise<number | null> {
    const row = await this.db
      .prepare('SELECT id FROM user_sessions WHERE user_id = ? AND jti = ? LIMIT 1')
      .bind(userId, jti)
      .first<{ id: number }>();
    return row?.id ?? null;
  }

  async revokeMatchingSessions(
    userId: string,
    filter: {
      excludeJti?: string;
      installationId?: string;
      jti?: string;
      sessionId?: number;
    },
    nowSec: number,
  ): Promise<number> {
    const conditions = ['user_id = ?', "status <> 'logged_out'"];
    const args: unknown[] = [userId];

    if (filter.excludeJti) {
      conditions.push('(jti IS NULL OR jti <> ?)');
      args.push(filter.excludeJti);
    }
    if (filter.sessionId != null) {
      conditions.push('id = ?');
      args.push(filter.sessionId);
    }
    if (filter.installationId) {
      conditions.push('installation_id = ?');
      args.push(filter.installationId);
    }
    if (filter.jti) {
      conditions.push('jti = ?');
      args.push(filter.jti);
    }

    const rows = await this.db
      .prepare(`SELECT id, jti FROM user_sessions WHERE ${conditions.join(' AND ')}`)
      .bind(...args)
      .all<{ id: number; jti: string | null }>();
    const sessions = rows.results ?? [];
    if (sessions.length === 0) return 0;

    const expiresAt = nowSec + SESSION_TTL_SECONDS;
    const jtiRows = sessions.filter((s): s is { id: number; jti: string } => Boolean(s.jti));

    await this.db.batch([
      ...jtiRows.map((s) =>
        this.db
          .prepare(
            `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
             VALUES (?, ?, ?)`,
          )
          .bind(s.jti, userId, expiresAt),
      ),
      ...sessions.map((s) =>
        this.db
          .prepare(
            `UPDATE user_sessions
             SET status = 'logged_out', revoked_at = COALESCE(revoked_at, ?)
             WHERE id = ? AND status <> 'logged_out'`,
          )
          .bind(nowSec, s.id),
      ),
      ...sessions.map((s) =>
        this.db
          .prepare('DELETE FROM push_tokens WHERE session_id = ? AND user_id = ?')
          .bind(s.id, userId),
      ),
    ]);
    return sessions.length;
  }

  async findRoomIdsForUser(userId: string): Promise<string[]> {
    const profileIds = await this.profileIdsForUser(userId);
    if (profileIds.length === 0) return [];
    const placeholders = profileIds.map(() => '?').join(', ');
    const rooms = await this.db
      .prepare(
        `SELECT id FROM chats
         WHERE profile_a_id IN (${placeholders})
            OR profile_b_id IN (${placeholders})`,
      )
      .bind(...profileIds, ...profileIds)
      .all<{ id: string }>();
    return (rooms.results ?? []).map((r) => r.id);
  }

  async createSession(params: {
    userId: string;
    jti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    maxActiveSessions: number;
    nowSec: number;
  }): Promise<number | null> {
    const row = await this.db
      .prepare(
        `INSERT INTO user_sessions
           (user_id, installation_id, jti, status, device_name, platform, created_at, last_seen_at)
         SELECT ?, ?, ?, 'active', ?, ?, ?, ?
         WHERE EXISTS (
           SELECT 1 FROM user_sessions WHERE user_id = ? AND installation_id = ?
         )
         OR (
           SELECT COUNT(*) FROM user_sessions
           WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
         ) < ?
         ON CONFLICT(user_id, installation_id) DO UPDATE SET
           jti = excluded.jti,
           status = 'active',
           device_name = excluded.device_name,
           platform = excluded.platform,
           last_seen_at = excluded.last_seen_at,
           revoked_at = NULL
         RETURNING id`,
      )
      .bind(
        params.userId,
        params.installationId,
        params.jti,
        params.deviceName ?? null,
        params.platform ?? null,
        params.nowSec,
        params.nowSec,
        params.userId,
        params.installationId,
        params.userId,
        params.maxActiveSessions,
      )
      .first<{ id: number }>();
    return row?.id ?? null;
  }

  async createSessionReplacing(params: {
    userId: string;
    jti: string;
    installationId: string;
    deviceName?: string;
    platform?: string;
    replaceSessionId: number;
    maxActiveSessions: number;
    nowSec: number;
  }): Promise<number | null> {
    const expiresAt = params.nowSec + SESSION_TTL_SECONDS;
    const results = await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO user_sessions
             (user_id, installation_id, jti, status, device_name, platform, created_at, last_seen_at)
           SELECT ?, ?, ?, 'active', ?, ?, ?, ?
           WHERE EXISTS (
             SELECT 1 FROM user_sessions old
             WHERE old.id = ?
               AND old.user_id = ?
               AND old.status = 'active'
               AND old.revoked_at IS NULL
               AND old.installation_id <> ?
           )
             AND (
               SELECT COUNT(*) FROM user_sessions
               WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
             ) <= ?
           ON CONFLICT(user_id, installation_id) DO UPDATE SET
             jti = excluded.jti,
             status = 'active',
             device_name = excluded.device_name,
             platform = excluded.platform,
             last_seen_at = excluded.last_seen_at,
             revoked_at = NULL
           RETURNING id`,
        )
        .bind(
          params.userId,
          params.installationId,
          params.jti,
          params.deviceName ?? null,
          params.platform ?? null,
          params.nowSec,
          params.nowSec,
          params.replaceSessionId,
          params.userId,
          params.installationId,
          params.userId,
          params.maxActiveSessions,
        ),
      this.db
        .prepare(
          `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
           SELECT old.jti, old.user_id, ?
           FROM user_sessions old
           WHERE old.id = ? AND old.user_id = ? AND old.jti IS NOT NULL
             AND EXISTS (
               SELECT 1 FROM user_sessions created
               WHERE created.user_id = ?
                 AND created.installation_id = ?
                 AND created.jti = ?
                 AND created.status = 'active'
                 AND created.revoked_at IS NULL
             )`,
        )
        .bind(
          expiresAt,
          params.replaceSessionId,
          params.userId,
          params.userId,
          params.installationId,
          params.jti,
        ),
      this.db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out', revoked_at = COALESCE(revoked_at, ?)
           WHERE id = ? AND user_id = ? AND status = 'active' AND revoked_at IS NULL
             AND EXISTS (
               SELECT 1 FROM user_sessions created
               WHERE created.user_id = ?
                 AND created.installation_id = ?
                 AND created.jti = ?
                 AND created.status = 'active'
                 AND created.revoked_at IS NULL
             )`,
        )
        .bind(
          params.nowSec,
          params.replaceSessionId,
          params.userId,
          params.userId,
          params.installationId,
          params.jti,
        ),
      this.db
        .prepare(
          `DELETE FROM push_tokens
           WHERE session_id = ? AND user_id = ?
             AND EXISTS (
               SELECT 1 FROM user_sessions created
               WHERE created.user_id = ?
                 AND created.installation_id = ?
                 AND created.jti = ?
                 AND created.status = 'active'
                 AND created.revoked_at IS NULL
             )`,
        )
        .bind(
          params.replaceSessionId,
          params.userId,
          params.userId,
          params.installationId,
          params.jti,
        ),
    ]);
    const row = results[0]?.results?.[0] as { id?: number } | undefined;
    return row?.id ?? null;
  }

  async listActiveDeviceIds(userId: string): Promise<number[]> {
    const rows = await this.db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL`,
      )
      .bind(userId)
      .all<{ id: number }>();
    return (rows.results ?? []).map((r) => r.id);
  }
}
