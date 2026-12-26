import { IRequest, Router } from 'itty-router';
import type { Env, AuthenticatedRequest, DeviceRow } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { readJsonBody } from '../utils/http.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { validatePublicKey } from '../services/conversationKeys.js';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { resolveRequestDevice } from '../middleware/device.js';
import {
  disconnectUserDevicesInRooms,
  revokeMatchingSessions,
} from '../services/sessions.js';
import { profileIdsForUser } from '../services/profileIdentity.js';

export const devicesRouter = Router({ base: '/api/devices' });

export const MAX_ACTIVE_DEVICES = 5;

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function deviceToJson(d: DeviceRow) {
  return {
    deviceId: d.id,
    installationId: d.installation_id,
    status: d.status,
    role: d.role ?? 'companion',
    deviceName: d.device_name ?? null,
    platform: d.platform ?? null,
    identityPublicKey: d.identity_public_key,
    createdAt: d.created_at,
    lastSeenAt: d.last_seen_at ?? d.created_at,
    revokedAt: d.revoked_at,
    revalidationRequired: false,
    encryptionVersion: 2,
  };
}

devicesRouter.get(
  '/',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const db = getSqlDb(env, request as unknown as Request);
    const rows = await db.prepare(
      `SELECT * FROM user_sessions
       WHERE user_id = ?
         AND installation_id NOT LIKE 'pending:%'
         AND status = 'active'
         AND revoked_at IS NULL
       ORDER BY created_at ASC`,
    )
      .bind(userId)
      .all<DeviceRow>();
    return json({ devices: rows.results.map(deviceToJson) });
  },
);

devicesRouter.post(
  '/v2/register',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authed = request as unknown as AuthenticatedRequest;
    const userId = authed.user.sub;
    const jti = authed.user.jti;
    const db = getSqlDb(env, request as unknown as Request);
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body as Record<string, unknown>;
    const installationId = body.installationId;
    const sessionDeviceHash =
      typeof body.sessionDeviceHash === 'string' && body.sessionDeviceHash.trim().length > 0
        ? body.sessionDeviceHash.trim()
        : null;
    const identityPublicKey = validatePublicKey(body.identityPublicKey);
    if (
      typeof installationId !== 'string' ||
      installationId.length < 1 ||
      installationId.length > 128 ||
      !identityPublicKey
    ) {
      return json({ error: 'Invalid installation or identity key' }, 400);
    }

    const existing = await db.prepare(
      `SELECT id, status, identity_public_key
       FROM user_sessions WHERE user_id = ? AND installation_id = ?`,
    )
      .bind(userId, installationId)
      .first<Pick<DeviceRow, 'id' | 'status' | 'identity_public_key'>>();
    const pendingKey = `pending:${jti}`;
    if (existing) {
      if (existing.status === 'active' && existing.identity_public_key === identityPublicKey) {
        await db.batch([
          db
            .prepare(
              `UPDATE user_sessions SET jti = COALESCE(?, jti) WHERE id = ? AND user_id = ?`,
            )
            .bind(jti, existing.id, userId),
          db
            .prepare(`DELETE FROM user_sessions WHERE user_id = ? AND installation_id = ?`)
            .bind(userId, pendingKey),
        ]);
        return json({ deviceId: existing.id, status: existing.status, encryptionVersion: 2 });
      }
      if (existing.status === 'logged_out') {
        const reactivated = await db.prepare(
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
            jti,
            identityPublicKey,
            sessionDeviceHash,
            existing.id,
            userId,
            userId,
            existing.id,
          )
          .first<{ id: number }>();
        if (reactivated) {
          await db
            .prepare(`DELETE FROM user_sessions WHERE user_id = ? AND installation_id = ?`)
            .bind(userId, pendingKey)
            .run();
          return json({ deviceId: reactivated.id, status: 'active', encryptionVersion: 2 });
        }
        return json(
          {
            error: 'pairing_required',
            message: 'An existing active device must approve this installation.',
          },
          409,
        );
      }
      return json({ error: 'installation_already_registered' }, 409);
    }

    // Claim the pre device placeholder row created at login/signup if present.
    const claimed = await db.prepare(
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
      .bind(installationId, identityPublicKey, sessionDeviceHash, userId, pendingKey, userId)
      .first<{ id: number }>();
    if (claimed) {
      await markUserChatsForRotation(db, userId);
      return json({ deviceId: claimed.id, status: 'active', encryptionVersion: 2 }, 201);
    }

    const now = Math.floor(Date.now() / 1000);
    const inserted = await db.prepare(
      `INSERT INTO user_sessions
         (user_id, installation_id, jti, status, created_at, identity_public_key, session_device_hash)
       SELECT ?, ?, ?, 'active', ?, ?, ?
       WHERE NOT EXISTS (
         SELECT 1 FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND installation_id NOT LIKE 'pending:%'
       )
       RETURNING id`,
    )
      .bind(userId, installationId, jti, now, identityPublicKey, sessionDeviceHash, userId)
      .first<{ id: number }>();

    if (!inserted) {
      return json(
        {
          error: 'pairing_required',
          message: 'An existing active device must approve this installation.',
        },
        409,
      );
    }
    await markUserChatsForRotation(db, userId);
    return json({ deviceId: inserted.id, status: 'active', encryptionVersion: 2 }, 201);
  },
);

async function markUserChatsForRotation(db: SqlDatabase, userId: string): Promise<void> {
  const profileIds = await profileIdsForUser(db, userId);
  if (profileIds.length === 0) return;
  const placeholders = profileIds.map(() => '?').join(', ');
  await db
    .prepare(
      `UPDATE chats SET key_rotation_required = 1
       WHERE key_epoch > 0
         AND (profile_a_id IN (${placeholders}) OR profile_b_id IN (${placeholders}))`,
    )
    .bind(...profileIds, ...profileIds)
    .run();
}

devicesRouter.get(
  '/identity-keys/:userId',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { userId: targetIdentifier } = request.params as { userId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const targetProfile = await db
      .prepare('SELECT id, user_id FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(targetIdentifier)
      .first<{ id: string; user_id: string }>();
    const legacyProfile = targetProfile
      ? null
      : await db
          .prepare(
            `SELECT id, user_id FROM user_profiles
             WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1`,
          )
          .bind(targetIdentifier)
          .first<{ id: string; user_id: string }>();

    const targetUserId = targetProfile?.user_id ?? legacyProfile?.user_id ?? targetIdentifier;

    const blocked = await db.prepare(
      `SELECT 1 FROM user_blocks
       WHERE (blocker_id = ? AND blocked_id = ?)
          OR (blocker_id = ? AND blocked_id = ?) LIMIT 1`,
    )
      .bind(targetUserId, authReq.user.sub, authReq.user.sub, targetUserId)
      .first();
    if (blocked) return json({ error: 'Cannot retrieve device keys for this account' }, 403);

    const rows = await db.prepare(
      `SELECT id, installation_id, identity_public_key
       FROM user_sessions
       WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL
       ORDER BY id`,
    )
      .bind(targetUserId)
      .all<{
        id: number;
        installation_id: string;
        identity_public_key: string;
      }>();
    return json({
      userId: targetUserId,
      devices: (rows.results ?? []).map((row) => ({
        deviceId: row.id,
        installationId: row.installation_id,
        identityPublicKey: row.identity_public_key,
      })),
    });
  },
);

async function closeRevokedDeviceSockets(
  env: Env,
  db: SqlDatabase,
  userId: string,
  deviceId: number,
): Promise<void> {
  const profileIds = await profileIdsForUser(db, userId);
  const placeholders = profileIds.map(() => '?').join(', ');
  const [rooms] = await db.batch([
    profileIds.length > 0
      ? db
          .prepare(
            `SELECT id FROM chats
             WHERE profile_a_id IN (${placeholders})
                OR profile_b_id IN (${placeholders})`,
          )
          .bind(...profileIds, ...profileIds)
      : db.prepare('SELECT NULL AS id WHERE 0'),
    db.prepare(
      `UPDATE chats SET key_rotation_required = 1
       WHERE key_epoch > 0 AND id IN (
         SELECT chat_id FROM device_key_envelopes WHERE recipient_device_id = ?
       )`,
    ).bind(deviceId),
    db.prepare('DELETE FROM device_key_envelopes WHERE recipient_device_id = ?').bind(deviceId),
  ]);

  await Promise.all(
    ((rooms.results ?? []) as Array<{ id: string }>).map(({ id }) =>
      postChatRoomJson(env, id, '/disconnect-device', { userId, deviceId }),
    ),
  );
}

async function findOwnDevice(
  db: SqlDatabase,
  userId: string,
  rawId: string,
): Promise<DeviceRow | null> {
  const deviceId = Number.parseInt(rawId, 10);
  if (!Number.isInteger(deviceId)) return null;
  const device = await db.prepare(
    `SELECT * FROM user_sessions WHERE id = ? AND user_id = ?`,
  )
    .bind(deviceId, userId)
    .first<DeviceRow>();
  return device ?? null;
}

devicesRouter.post(
  '/:id/disable',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const device = await findOwnDevice(db, userId, id);
    if (!device) return json({ error: 'Device not found' }, 404);
    if (device.status === 'disabled') return json(deviceToJson(device));

    await closeRevokedDeviceSockets(env, db, userId, device.id);
    await db.prepare(
      `UPDATE user_sessions SET status = 'disabled' WHERE id = ?`,
    )
      .bind(device.id)
      .run();

    const updated = await findOwnDevice(db, userId, id);
    return json(deviceToJson(updated!));
  },
);

devicesRouter.post(
  '/:id/enable',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const device = await findOwnDevice(db, userId, id);
    if (!device) return json({ error: 'Device not found' }, 404);

    const result = await db.prepare(
      `UPDATE user_sessions
       SET status = 'active', revoked_at = NULL
       WHERE id = ? AND user_id = ? AND status <> 'active'
         AND (status = 'pending'
              OR (
                SELECT COUNT(*) FROM user_sessions
                WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL
              ) < ?)`,
    )
      .bind(device.id, userId, userId, MAX_ACTIVE_DEVICES)
      .run();

    if (result.meta.changes === 0) {
      if (device.status === 'active') return json(deviceToJson(device));
      return json(
        {
          error: 'device_limit_reached',
          message: `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
          limit: MAX_ACTIVE_DEVICES,
        },
        409,
      );
    }

    const updated = await findOwnDevice(db, userId, id);
    return json(deviceToJson(updated!));
  },
);

devicesRouter.delete(
  '/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const device = await findOwnDevice(db, userId, id);
    if (!device) return json({ error: 'Device not found' }, 404);

    const bodyResult = await request
      .json()
      .then((b) => (b && typeof b === 'object' ? (b as Record<string, unknown>) : {}))
      .catch(() => ({} as Record<string, unknown>));
    const revokeAll = bodyResult.revokeAll === true;

    const initiatingDevice = await resolveRequestDevice(request, env, userId);
    const keepDeviceId =
      !revokeAll && initiatingDevice && initiatingDevice.id !== device.id
        ? initiatingDevice.id
        : null;

    await closeRevokedDeviceSockets(env, db, userId, device.id);
    if (device.jti) {
      await db
        .prepare(
          `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
           VALUES (?, ?, ?)`,
        )
        .bind(device.jti, userId, Math.floor(Date.now() / 1000) + 30 * 86_400)
        .run();
    }
    await db
      .prepare(`DELETE FROM push_tokens WHERE session_id = ? AND user_id = ?`)
      .bind(device.id, userId)
      .run();
    await db
      .prepare(`DELETE FROM user_sessions WHERE id = ? AND user_id = ?`)
      .bind(device.id, userId)
      .run();

    let promotedPrimaryId: number | null = null;
    if (revokeAll) {
      const otherRows = await db
        .prepare(
          keepDeviceId != null
            ? `SELECT id FROM user_sessions WHERE user_id = ? AND id <> ? AND status = 'active'`
            : `SELECT id FROM user_sessions WHERE user_id = ? AND status = 'active'`,
        )
        .bind(...(keepDeviceId != null ? [userId, keepDeviceId] : [userId]))
        .all<{ id: number }>();
      const otherDeviceIds = (otherRows.results ?? []).map((r) => r.id);

      const now = Math.floor(Date.now() / 1000);
      await db.batch([
        ...otherDeviceIds.map((otherId) =>
          db
            .prepare(
              `UPDATE user_sessions
               SET status = 'disabled', revoked_at = ?
               WHERE id = ? AND user_id = ?`,
            )
            .bind(now, otherId, userId),
        ),
        ...otherDeviceIds.map((otherId) =>
          db
            .prepare('DELETE FROM device_key_envelopes WHERE recipient_device_id = ?')
            .bind(otherId),
        ),
        ...otherDeviceIds.map((otherId) =>
          db
            .prepare('DELETE FROM push_tokens WHERE session_id = ? AND user_id = ?')
            .bind(otherId, userId),
        ),
      ]);

      await revokeMatchingSessions(
        db,
        userId,
        keepDeviceId != null ? { excludeDeviceId: keepDeviceId } : {},
      );
      await disconnectUserDevicesInRooms(env, db, userId, otherDeviceIds);
    } else if (device.role === 'primary') {
      const nextPrimary = await db
        .prepare(
          `SELECT id FROM user_sessions
           WHERE user_id = ? AND status = 'active' AND installation_id NOT LIKE 'pending:%'
           ORDER BY created_at ASC, id ASC
           LIMIT 1`,
        )
        .bind(userId)
        .first<{ id: number }>();
      if (nextPrimary) {
        await db
          .prepare(`UPDATE user_sessions SET role = 'primary' WHERE id = ? AND user_id = ?`)
          .bind(nextPrimary.id, userId)
          .run();
        promotedPrimaryId = nextPrimary.id;
      }
    }

    return json({
      revoked: true,
      deviceId: device.id,
      rotationRequired: true,
      initiatingDeviceId: keepDeviceId,
      promotedPrimaryId,
    });
  },
);

devicesRouter.post(
  '/:id/transfer-primary',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const initiator = await resolveRequestDevice(request, env, userId);
    if (!initiator || initiator.role !== 'primary') {
      return json({ error: 'Only the primary device can transfer primary status' }, 403);
    }

    const target = await findOwnDevice(db, userId, id);
    if (!target || target.status !== 'active') {
      return json({ error: 'Target active device not found' }, 404);
    }
    if (target.id === initiator.id) {
      return json(deviceToJson(target));
    }

    await db.batch([
      db
        .prepare(`UPDATE user_sessions SET role = 'companion' WHERE user_id = ? AND role = 'primary'`)
        .bind(userId),
      db
        .prepare(`UPDATE user_sessions SET role = 'primary' WHERE id = ? AND user_id = ?`)
        .bind(target.id, userId),
    ]);

    const updated = await findOwnDevice(db, userId, id);
    return json({ transferred: true, device: deviceToJson(updated!) });
  },
);
