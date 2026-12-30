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
    role: d.role ?? 'companion',
    deviceName: d.device_name ?? null,
    platform: d.platform ?? null,
    createdAt: d.created_at,
    lastSeenAt: d.last_seen_at ?? null,
    revokedAt: d.revoked_at,
    identityPublicKey: d.identity_public_key,
    sessionDeviceHash: d.session_device_hash ?? null,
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
           AND installation_id NOT LIKE 'pending:%'
           AND status = 'active'
           AND revoked_at IS NULL
         ORDER BY created_at ASC`,
      )
      .bind(userId)
      .all<DeviceRow>();
    return (rows.results ?? []).map(mapDeviceRow);
  }

  async findByInstallation(userId: string, installationId: string) {
    const row = await this.db
      .prepare(
        `SELECT id, status, identity_public_key
         FROM user_sessions WHERE user_id = ? AND installation_id = ?`,
      )
      .bind(userId, installationId)
      .first<Pick<DeviceRow, 'id' | 'status' | 'identity_public_key'>>();
    if (!row) return null;
    return {
      id: row.id,
      status: row.status,
      identityPublicKey: row.identity_public_key,
    };
  }

  async touchAndClearPending(
    deviceId: number,
    userId: string,
    jti: string,
    pendingKey: string,
  ): Promise<void> {
    await this.db.batch([
      this.db
        .prepare('UPDATE user_sessions SET jti = COALESCE(?, jti) WHERE id = ? AND user_id = ?')
        .bind(jti, deviceId, userId),
      this.db
        .prepare('DELETE FROM user_sessions WHERE user_id = ? AND installation_id = ?')
        .bind(userId, pendingKey),
    ]);
  }

  async reactivateLoggedOut(params: {
    deviceId: number;
    userId: string;
    jti: string;
    identityPublicKey: string;
    sessionDeviceHash: string | null;
    pendingKey: string;
  }): Promise<number | null> {
    const reactivated = await this.db
      .prepare(
        `UPDATE user_sessions
         SET status = 'active',
             revoked_at = NULL,
             jti = ?,
             identity_public_key = ?,
             session_device_hash = COALESCE(?, session_device_hash)
         WHERE id = ? AND user_id = ?
           AND NOT EXISTS (
             SELECT 1 FROM user_sessions
             WHERE user_id = ? AND status = 'active' AND id <> ? AND installation_id NOT LIKE 'pending:%'
           )
         RETURNING id`,
      )
      .bind(
        params.jti,
        params.identityPublicKey,
        params.sessionDeviceHash,
        params.deviceId,
        params.userId,
        params.userId,
        params.deviceId,
      )
      .first<{ id: number }>();

    if (!reactivated) return null;

    await this.db
      .prepare('DELETE FROM user_sessions WHERE user_id = ? AND installation_id = ?')
      .bind(params.userId, params.pendingKey)
      .run();
    return reactivated.id;
  }

  async claimPendingPlaceholder(params: {
    userId: string;
    pendingKey: string;
    installationId: string;
    identityPublicKey: string;
    sessionDeviceHash: string | null;
  }): Promise<number | null> {
    const claimed = await this.db
      .prepare(
        `UPDATE user_sessions
         SET installation_id = ?,
             identity_public_key = ?,
             session_device_hash = COALESCE(?, session_device_hash),
             status = 'active',
             revoked_at = NULL
         WHERE user_id = ? AND installation_id = ?
           AND NOT EXISTS (
             SELECT 1 FROM user_sessions
             WHERE user_id = ? AND status = 'active' AND installation_id NOT LIKE 'pending:%'
           )
         RETURNING id`,
      )
      .bind(
        params.installationId,
        params.identityPublicKey,
        params.sessionDeviceHash,
        params.userId,
        params.pendingKey,
        params.userId,
      )
      .first<{ id: number }>();
    return claimed?.id ?? null;
  }

  async insertFirstActiveDevice(params: {
    userId: string;
    installationId: string;
    jti: string;
    createdAt: number;
    identityPublicKey: string;
    sessionDeviceHash: string | null;
  }): Promise<number | null> {
    const inserted = await this.db
      .prepare(
        `INSERT INTO user_sessions
           (user_id, installation_id, jti, status, created_at, identity_public_key, session_device_hash)
         SELECT ?, ?, ?, 'active', ?, ?, ?
         WHERE NOT EXISTS (
           SELECT 1 FROM user_sessions
           WHERE user_id = ? AND status = 'active' AND installation_id NOT LIKE 'pending:%'
         )
         RETURNING id`,
      )
      .bind(
        params.userId,
        params.installationId,
        params.jti,
        params.createdAt,
        params.identityPublicKey,
        params.sessionDeviceHash,
        params.userId,
      )
      .first<{ id: number }>();
    return inserted?.id ?? null;
  }

  async markUserChatsForRotation(userId: string): Promise<void> {
    const profileIds = await this.profileIdsForUser(userId);
    if (profileIds.length === 0) return;
    const placeholders = profileIds.map(() => '?').join(', ');
    await this.db
      .prepare(
        `UPDATE chats SET key_rotation_required = 1
         WHERE key_epoch > 0
           AND (profile_a_id IN (${placeholders}) OR profile_b_id IN (${placeholders}))`,
      )
      .bind(...profileIds, ...profileIds)
      .run();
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
    const rows = await this.db
      .prepare(
        `SELECT id, installation_id, identity_public_key
         FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL
         ORDER BY id`,
      )
      .bind(targetUserId)
      .all<{ id: number; installation_id: string; identity_public_key: string }>();
    return (rows.results ?? []).map((row) => ({
      deviceId: row.id,
      installationId: row.installation_id,
      identityPublicKey: row.identity_public_key,
    }));
  }

  async findOwnDevice(userId: string, deviceId: number): Promise<DeviceRecord | null> {
    const device = await this.db
      .prepare('SELECT * FROM user_sessions WHERE id = ? AND user_id = ?')
      .bind(deviceId, userId)
      .first<DeviceRow>();
    return device ? mapDeviceRow(device) : null;
  }

  async revokeDeviceEnvelopesAndListRooms(userId: string, deviceId: number): Promise<string[]> {
    const profileIds = await this.profileIdsForUser(userId);
    const placeholders = profileIds.map(() => '?').join(', ');
    const [rooms] = await this.db.batch([
      profileIds.length > 0
        ? this.db
            .prepare(
              `SELECT id FROM chats
               WHERE profile_a_id IN (${placeholders})
                  OR profile_b_id IN (${placeholders})`,
            )
            .bind(...profileIds, ...profileIds)
        : this.db.prepare('SELECT NULL AS id WHERE 0'),
      this.db
        .prepare(
          `UPDATE chats SET key_rotation_required = 1
           WHERE key_epoch > 0 AND id IN (
             SELECT chat_id FROM device_key_envelopes WHERE recipient_device_id = ?
           )`,
        )
        .bind(deviceId),
      this.db
        .prepare('DELETE FROM device_key_envelopes WHERE recipient_device_id = ?')
        .bind(deviceId),
    ]);
    return ((rooms.results ?? []) as Array<{ id: string }>).map((r) => r.id);
  }

  async setDeviceStatus(deviceId: number, status: 'disabled'): Promise<void> {
    await this.db
      .prepare('UPDATE user_sessions SET status = ? WHERE id = ?')
      .bind(status, deviceId)
      .run();
  }

  async enableDeviceIfUnderLimit(
    userId: string,
    deviceId: number,
    maxDevices: number,
  ): Promise<boolean> {
    const result = await this.db
      .prepare(
        `UPDATE user_sessions
         SET status = 'active', revoked_at = NULL
         WHERE id = ? AND user_id = ? AND status <> 'active'
           AND (status = 'pending'
                OR (
                  SELECT COUNT(*) FROM user_sessions
                  WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL
                ) < ?)`,
      )
      .bind(deviceId, userId, userId, maxDevices)
      .run();
    return result.meta.changes > 0;
  }

  async deleteDeviceRecord(params: {
    userId: string;
    deviceId: number;
    jti: string | null;
    expiresAt: number;
  }): Promise<void> {
    if (params.jti) {
      await this.db
        .prepare(
          `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
           VALUES (?, ?, ?)`,
        )
        .bind(params.jti, params.userId, params.expiresAt)
        .run();
    }
    await this.db
      .prepare('DELETE FROM push_tokens WHERE session_id = ? AND user_id = ?')
      .bind(params.deviceId, params.userId)
      .run();
    await this.db
      .prepare('DELETE FROM user_sessions WHERE id = ? AND user_id = ?')
      .bind(params.deviceId, params.userId)
      .run();
  }

  async disableOtherDevices(
    userId: string,
    keepDeviceId: number | null,
    nowSec: number,
  ): Promise<number[]> {
    const otherRows = await this.db
      .prepare(
        keepDeviceId != null
          ? "SELECT id FROM user_sessions WHERE user_id = ? AND id <> ? AND status = 'active'"
          : "SELECT id FROM user_sessions WHERE user_id = ? AND status = 'active'",
      )
      .bind(...(keepDeviceId != null ? [userId, keepDeviceId] : [userId]))
      .all<{ id: number }>();
    const otherDeviceIds = (otherRows.results ?? []).map((r) => r.id);
    if (otherDeviceIds.length === 0) return [];

    await this.db.batch([
      ...otherDeviceIds.map((otherId) =>
        this.db
          .prepare(
            `UPDATE user_sessions
             SET status = 'disabled', revoked_at = ?
             WHERE id = ? AND user_id = ?`,
          )
          .bind(nowSec, otherId, userId),
      ),
      ...otherDeviceIds.map((otherId) =>
        this.db
          .prepare('DELETE FROM device_key_envelopes WHERE recipient_device_id = ?')
          .bind(otherId),
      ),
      ...otherDeviceIds.map((otherId) =>
        this.db
          .prepare('DELETE FROM push_tokens WHERE session_id = ? AND user_id = ?')
          .bind(otherId, userId),
      ),
    ]);
    return otherDeviceIds;
  }

  async revokeMatchingSessions(
    userId: string,
    filter: { excludeDeviceId?: number; excludeJti?: string; sessionDeviceHash?: string },
    nowSec: number,
  ): Promise<number> {
    const conditions = ['user_id = ?', "status <> 'logged_out'"];
    const args: unknown[] = [userId];

    if (filter.excludeJti) {
      conditions.push('(jti IS NULL OR jti <> ?)');
      args.push(filter.excludeJti);
    }
    if (filter.excludeDeviceId != null) {
      conditions.push('id <> ?');
      args.push(filter.excludeDeviceId);
    }
    if (filter.sessionDeviceHash) {
      conditions.push('session_device_hash = ?');
      args.push(filter.sessionDeviceHash);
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

  async promoteOldestActiveToPrimary(userId: string): Promise<number | null> {
    const nextPrimary = await this.db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND installation_id NOT LIKE 'pending:%'
         ORDER BY created_at ASC, id ASC
         LIMIT 1`,
      )
      .bind(userId)
      .first<{ id: number }>();
    if (!nextPrimary) return null;
    await this.db
      .prepare("UPDATE user_sessions SET role = 'primary' WHERE id = ? AND user_id = ?")
      .bind(nextPrimary.id, userId)
      .run();
    return nextPrimary.id;
  }

  async transferPrimary(userId: string, targetDeviceId: number): Promise<void> {
    await this.db.batch([
      this.db
        .prepare("UPDATE user_sessions SET role = 'companion' WHERE user_id = ? AND role = 'primary'")
        .bind(userId),
      this.db
        .prepare("UPDATE user_sessions SET role = 'primary' WHERE id = ? AND user_id = ?")
        .bind(targetDeviceId, userId),
    ]);
  }

  async createSession(params: {
    userId: string;
    jti: string;
    deviceId?: number | null;
    sessionDeviceHash: string;
    isPaired?: boolean;
    role?: 'primary' | 'companion';
    deviceName?: string | null;
    platform?: string | null;
    nowSec: number;
  }): Promise<void> {
    const role = params.role ?? (params.isPaired ? 'companion' : 'primary');
    if (params.deviceId != null) {
      await this.db
        .prepare(
          `UPDATE user_sessions
           SET jti = ?,
               session_device_hash = COALESCE(?, session_device_hash),
               status = 'active',
               role = COALESCE(?, role),
               device_name = COALESCE(?, device_name),
               platform = COALESCE(?, platform),
               last_seen_at = ?,
               revoked_at = NULL
           WHERE id = ? AND user_id = ?`,
        )
        .bind(
          params.jti,
          params.sessionDeviceHash,
          role,
          params.deviceName ?? null,
          params.platform ?? null,
          params.nowSec,
          params.deviceId,
          params.userId,
        )
        .run();
      return;
    }

    await this.db
      .prepare(
        `INSERT INTO user_sessions
           (user_id, installation_id, jti, session_device_hash, status, role, device_name, platform, created_at, last_seen_at)
         VALUES (?, ?, ?, ?, 'active', ?, ?, ?, ?, ?)
         ON CONFLICT(user_id, installation_id) DO UPDATE SET
           jti = excluded.jti,
           session_device_hash = excluded.session_device_hash,
           status = 'active',
           role = excluded.role,
           device_name = COALESCE(excluded.device_name, user_sessions.device_name),
           platform = COALESCE(excluded.platform, user_sessions.platform),
           last_seen_at = excluded.last_seen_at,
           revoked_at = NULL`,
      )
      .bind(
        params.userId,
        `pending:${params.jti}`,
        params.jti,
        params.sessionDeviceHash,
        role,
        params.deviceName ?? null,
        params.platform ?? null,
        params.nowSec,
        params.nowSec,
      )
      .run();
  }

  async listActiveDeviceIds(userId: string, sessionDeviceHash?: string): Promise<number[]> {
    const rows = sessionDeviceHash
      ? await this.db
          .prepare(
            `SELECT id FROM user_sessions
             WHERE user_id = ? AND session_device_hash = ? AND status = 'active'`,
          )
          .bind(userId, sessionDeviceHash)
          .all<{ id: number }>()
      : await this.db
          .prepare("SELECT id FROM user_sessions WHERE user_id = ? AND status = 'active'")
          .bind(userId)
          .all<{ id: number }>();
    return (rows.results ?? []).map((r) => r.id);
  }
}
