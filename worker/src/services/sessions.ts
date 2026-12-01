import type { SqlDatabase } from '../database/turso.js';
import type { Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { postChatRoomJson } from '../utils/durableObject.js';

const SESSION_TTL_SECONDS = 7 * 24 * 60 * 60;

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
  const conditions = ['user_id = ?', 'revoked_at IS NULL'];
  const args: unknown[] = [userId];

  if (filter.excludeJti) {
    conditions.push('jti <> ?');
    args.push(filter.excludeJti);
  }
  if (filter.excludeDeviceId != null) {
    conditions.push('(device_id IS NULL OR device_id <> ?)');
    args.push(filter.excludeDeviceId);
  }
  if (filter.deviceId != null) {
    conditions.push('device_id = ?');
    args.push(filter.deviceId);
  }
  if (filter.sessionDeviceHash) {
    conditions.push('session_device_hash = ?');
    args.push(filter.sessionDeviceHash);
  }

  const rows = await db
    .prepare(`SELECT id, jti FROM sessions WHERE ${conditions.join(' AND ')}`)
    .bind(...args)
    .all<{ id: string; jti: string }>();

  const sessions = rows.results ?? [];
  if (sessions.length === 0) return 0;

  const now = Math.floor(Date.now() / 1000);
  const expiresAt = now + SESSION_TTL_SECONDS;

  await db.batch([
    ...sessions.map((s) =>
      db
        .prepare(
          `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
           VALUES (?, ?, ?)`,
        )
        .bind(s.jti, userId, expiresAt),
    ),
    ...sessions.map((s) =>
      db
        .prepare('UPDATE sessions SET revoked_at = ? WHERE id = ? AND revoked_at IS NULL')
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
    isPaired: boolean;
  },
): Promise<string> {
  const id = generateId();
  const now = Math.floor(Date.now() / 1000);
  await db
    .prepare(
      `INSERT INTO sessions
         (id, user_id, jti, device_id, session_device_hash, is_paired, created_at)
       VALUES (?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(
      id,
      params.userId,
      params.jti,
      params.deviceId ?? null,
      params.sessionDeviceHash,
      params.isPaired ? 1 : 0,
      now,
    )
    .run();
  return id;
}

export async function disconnectUserDevicesInRooms(
  env: Env,
  db: SqlDatabase,
  userId: string,
  deviceIds: number[],
): Promise<void> {
  if (deviceIds.length === 0) return;
  const rooms = await db
    .prepare('SELECT id FROM conversations WHERE user_a_id = ? OR user_b_id = ?')
    .bind(userId, userId)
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
  const now = Math.floor(Date.now() / 1000);
  const hash = params.sessionDeviceHash?.trim() || `legacy:${params.newJti}`;

  // Reinstall cleanup: revoke any stale session & device matching this device fingerprint.
  if (params.sessionDeviceHash?.trim()) {
    await revokeMatchingSessions(db, params.userId, {
      sessionDeviceHash: params.sessionDeviceHash.trim(),
    });
    const staleDevices = await db
      .prepare(
        `SELECT id FROM devices
         WHERE user_id = ? AND session_device_hash = ? AND status = 'active'`,
      )
      .bind(params.userId, params.sessionDeviceHash.trim())
      .all<{ id: number }>();
    const staleIds = (staleDevices.results ?? []).map((d) => d.id);
    if (staleIds.length > 0) {
      await db.batch(
        staleIds.map((id) =>
          db
            .prepare(
              `UPDATE devices SET status = 'logged_out', revoked_at = ? WHERE id = ?`,
            )
            .bind(now, id),
        ),
      );
      await disconnectUserDevicesInRooms(env, db, params.userId, staleIds);
    }
  }

  // Enforce one active non-paired session per user by revoking all prior active sessions
  // and marking prior active devices logged_out.
  await revokeMatchingSessions(db, params.userId, { excludeJti: params.newJti });

  const priorDevices = await db
    .prepare(`SELECT id FROM devices WHERE user_id = ? AND status = 'active'`)
    .bind(params.userId)
    .all<{ id: number }>();
  const priorIds = (priorDevices.results ?? []).map((d) => d.id);
  if (priorIds.length > 0) {
    await db.batch(
      priorIds.map((id) =>
        db
          .prepare(`UPDATE devices SET status = 'logged_out', revoked_at = ? WHERE id = ?`)
          .bind(now, id),
      ),
    );
    await disconnectUserDevicesInRooms(env, db, params.userId, priorIds);
  }

  await createSession(db, {
    userId: params.userId,
    jti: params.newJti,
    sessionDeviceHash: hash,
    isPaired: false,
  });
}
