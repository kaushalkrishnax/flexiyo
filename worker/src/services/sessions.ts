import type { SqlDatabase } from '../database/turso.js';
import type { Env } from '../types.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { profileIdsForUser } from './profileIdentity.js';

export const SESSION_TTL_SECONDS = 30 * 24 * 60 * 60;
export const COMPANION_INACTIVITY_SECONDS = 30 * 24 * 60 * 60;
export const PRIMARY_INACTIVITY_SECONDS = 30 * 24 * 60 * 60;

export async function revokeMatchingSessions(
  db: SqlDatabase,
  userId: string,
  filter: {
    excludeJti?: string;
    excludeDeviceId?: number;
    deviceId?: number;
    sessionDeviceHash?: string;
  } = {},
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
  if (filter.deviceId != null) {
    conditions.push('id = ?');
    args.push(filter.deviceId);
  }
  if (filter.sessionDeviceHash) {
    conditions.push('session_device_hash = ?');
    args.push(filter.sessionDeviceHash);
  }

  const rows = await db
    .prepare(`SELECT id, jti FROM user_sessions WHERE ${conditions.join(' AND ')}`)
    .bind(...args)
    .all<{ id: number; jti: string | null }>();

  const sessions = rows.results ?? [];
  if (sessions.length === 0) return 0;

  const now = Math.floor(Date.now() / 1000);
  const expiresAt = now + SESSION_TTL_SECONDS;
  const jtiRows = sessions.filter((s): s is { id: number; jti: string } => Boolean(s.jti));

  await db.batch([
    ...jtiRows.map((s) =>
      db
        .prepare(
          `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
           VALUES (?, ?, ?)`,
        )
        .bind(s.jti, userId, expiresAt),
    ),
    ...sessions.map((s) =>
      db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out', revoked_at = COALESCE(revoked_at, ?)
           WHERE id = ? AND status <> 'logged_out'`,
        )
        .bind(now, s.id),
    ),
  ]);

  return sessions.length;
}

export async function createSession(
  db: SqlDatabase,
  params: {
    userId: string;
    jti: string;
    deviceId?: number | null;
    sessionDeviceHash: string;
    isPaired?: boolean;
    role?: 'primary' | 'companion';
    deviceName?: string | null;
    platform?: string | null;
  },
): Promise<void> {
  const now = Math.floor(Date.now() / 1000);
  const role = params.role ?? (params.isPaired ? 'companion' : 'primary');
  if (params.deviceId != null) {
    await db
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
        now,
        params.deviceId,
        params.userId,
      )
      .run();
    return;
  }

  await db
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
      now,
      now,
    )
    .run();
}

export async function disconnectUserDevicesInRooms(
  env: Env,
  db: SqlDatabase,
  userId: string,
  deviceIds: number[],
): Promise<void> {
  if (deviceIds.length === 0) return;
  const profileIds = await profileIdsForUser(db, userId);
  if (profileIds.length === 0) return;
  const placeholders = profileIds.map(() => '?').join(', ');
  const rooms = await db
    .prepare(
      `SELECT id FROM chats
       WHERE profile_a_id IN (${placeholders})
          OR profile_b_id IN (${placeholders})`,
    )
    .bind(...profileIds, ...profileIds)
    .all<{ id: string }>();
  const roomIds = (rooms.results ?? []).map((r) => r.id);
  if (roomIds.length === 0) return;

  await Promise.all(
    roomIds.flatMap((roomId) =>
      deviceIds.map((deviceId) =>
        postChatRoomJson(env, roomId, '/disconnect-device', { userId, deviceId }).catch(() => {}),
      ),
    ),
  );
}

export async function enforceSingleSessionOnLogin(
  env: Env,
  db: SqlDatabase,
  params: {
    userId: string;
    newJti: string;
    sessionDeviceHash?: string | null;
  },
): Promise<void> {
  const hash = params.sessionDeviceHash?.trim() || `legacy:${params.newJti}`;

  if (params.sessionDeviceHash?.trim()) {
    const staleDevices = await db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id = ? AND session_device_hash = ? AND status = 'active'`,
      )
      .bind(params.userId, params.sessionDeviceHash.trim())
      .all<{ id: number }>();
    const staleIds = (staleDevices.results ?? []).map((d) => d.id);
    await revokeMatchingSessions(db, params.userId, {
      sessionDeviceHash: params.sessionDeviceHash.trim(),
    });
    if (staleIds.length > 0) {
      await disconnectUserDevicesInRooms(env, db, params.userId, staleIds);
    }
  }

  const priorDevices = await db
    .prepare(`SELECT id FROM user_sessions WHERE user_id = ? AND status = 'active'`)
    .bind(params.userId)
    .all<{ id: number }>();
  const priorIds = (priorDevices.results ?? []).map((d) => d.id);

  await revokeMatchingSessions(db, params.userId, { excludeJti: params.newJti });
  if (priorIds.length > 0) {
    await disconnectUserDevicesInRooms(env, db, params.userId, priorIds);
  }

  await createSession(db, {
    userId: params.userId,
    jti: params.newJti,
    sessionDeviceHash: hash,
  });
}
