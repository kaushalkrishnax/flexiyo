import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import type { AuthenticatedRequest, Env, PairingSessionRow } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../middleware/device.js';
import { validateKeyEnvelope, validatePublicKey } from '../services/conversationKeys.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';
import { MAX_ACTIVE_DEVICES } from './devices.js';
import { getSqlDb } from '../database/turso.js';
import { signJWT } from '../utils/jwt.js';
import { createSession } from '../services/sessions.js';
import { rateLimitMiddleware } from '../middleware/rateLimit.js';
import type { PairingTokenRow } from '../types.js';

export const pairingRouter = Router({ base: '/api/devices/pairing' });

const createSchema = z.object({
  initiatorEphemeralPublic: z.string().min(1).max(128),
});
const joinSchema = z.object({
  installationId: z.string().min(1).max(128),
  identityPublicKey: z.string().min(1).max(128),
  joinedEphemeralPublic: z.string().min(1).max(128),
  nonce: z.string().min(1).max(128),
  ciphertext: z.string().min(1).max(4096),
  mac: z.string().min(1).max(128),
});

const initSchema = z.object({
  encryptedKeyBundle: z.string().min(1).max(8192),
});

const claimSchema = z
  .object({
    pairingId: z.string().min(1).max(128).optional(),
    manualCode: z.string().min(4).max(32).optional(),
    installationId: z.string().min(1).max(128),
    identityPublicKey: z.string().min(1).max(128),
    sessionDeviceHash: z.string().min(1).max(128),
  })
  .refine((d) => Boolean(d.pairingId || d.manualCode), {
    message: 'pairingId or manualCode is required',
  });

function generateManualCode(): string {
  const alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  const bytes = new Uint8Array(8);
  crypto.getRandomValues(bytes);
  let out = '';
  for (let i = 0; i < 8; i++) {
    if (i === 4) out += '-';
    out += alphabet[bytes[i] % alphabet.length];
  }
  return out;
}

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

pairingRouter.post(
  '/init',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const db = getSqlDb(env, request as unknown as Request);
    const device = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(device)) {
      return json({ error: 'An active conversation-key device is required' }, 403);
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = initSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return json({ error: 'Invalid encryptedKeyBundle' }, 400);
    }

    const now = Math.floor(Date.now() / 1000);
    const expiresAt = now + 180;
    const pairingId = generateId();
    const manualCode = generateManualCode();

    const inserted = await db
      .prepare(
        `INSERT INTO pairing_tokens
           (id, user_id, initiator_device_id, manual_code, encrypted_key_bundle, created_at, expires_at)
         SELECT ?, ?, ?, ?, ?, ?, ?
         WHERE (
           SELECT COUNT(*) FROM pairing_tokens
           WHERE user_id = ? AND claimed_at IS NULL AND expires_at > ?
         ) < 5`,
      )
      .bind(
        pairingId,
        userId,
        device.id,
        manualCode,
        parsed.data.encryptedKeyBundle,
        now,
        expiresAt,
        userId,
        now,
      )
      .run();

    if ((inserted.meta.changes ?? 0) === 0) {
      return json({ error: 'Too many active pairing tokens' }, 429);
    }

    return json({ pairingId, manualCode, expiresAt }, 201);
  },
);

pairingRouter.post(
  '/claim',
  (req: IRequest, _env: Env) =>
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 })(req as unknown as Request),
  // @ts-ignore — itty-router v5 handler arity
  async (request: IRequest, env: Env): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = claimSchema.safeParse(bodyResult.body);
    if (!parsed.success || !validatePublicKey(parsed.data.identityPublicKey)) {
      return json({ error: 'Invalid pairing claim payload' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const now = Math.floor(Date.now() / 1000);
    const normalizedCode = parsed.data.manualCode?.trim().toUpperCase() ?? null;
    const pairingId = parsed.data.pairingId?.trim() ?? null;

    const claimed = await db
      .prepare(
        `UPDATE pairing_tokens
         SET claimed_at = ?
         WHERE claimed_at IS NULL
           AND expires_at > ?
           AND ((? IS NOT NULL AND id = ?) OR (? IS NOT NULL AND manual_code = ?))
         RETURNING *`,
      )
      .bind(now, now, pairingId, pairingId, normalizedCode, normalizedCode)
      .first<PairingTokenRow>();

    if (!claimed) {
      return json({ error: 'Pairing token is invalid, expired, or already claimed' }, 404);
    }

    const activeCountRow = await db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM user_sessions
         WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL`,
      )
      .bind(claimed.user_id)
      .first<{ cnt: number }>();

    if ((activeCountRow?.cnt ?? 0) >= MAX_ACTIVE_DEVICES) {
      return json(
        {
          error: 'device_limit_reached',
          message: `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
        },
        409,
      );
    }

    const user = await db
      .prepare(
        `SELECT u.id, COALESCE(up.username, 'user') AS username, u.email, u.email_verified, u.created_at
         FROM users u
         LEFT JOIN user_profiles up ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ? LIMIT 1`,
      )
      .bind(claimed.user_id)
      .first<{
        id: string;
        username: string;
        email: string | null;
        email_verified: number;
        created_at: number;
      }>();

    if (!user) {
      return json({ error: 'Account not found' }, 404);
    }

    const deviceRow = await db
      .prepare(
        `INSERT INTO user_sessions
           (user_id, installation_id, status, created_at, identity_public_key, session_device_hash)
         VALUES (?, ?, 'active', ?, ?, ?)
         ON CONFLICT(user_id, installation_id) DO UPDATE SET
           status = 'active',
           revoked_at = NULL,
           identity_public_key = excluded.identity_public_key,
           session_device_hash = excluded.session_device_hash
         RETURNING id`,
      )
      .bind(
        user.id,
        parsed.data.installationId,
        now,
        parsed.data.identityPublicKey,
        parsed.data.sessionDeviceHash,
      )
      .first<{ id: number }>();

    if (!deviceRow) {
      return json({ error: 'Failed to register paired device' }, 500);
    }

    const jti = generateId();
    const token = await signJWT(
      { sub: user.id, username: user.username, jti },
      env.JWT_SECRET,
      604800,
    );

    await createSession(db, {
      userId: user.id,
      jti,
      deviceId: deviceRow.id,
      sessionDeviceHash: parsed.data.sessionDeviceHash,
      isPaired: true,
    });

    return json({
      token,
      user: {
        id: user.id,
        username: user.username,
        email: user.email,
        emailVerified: user.email_verified === 1,
        createdAt: user.created_at,
      },
      deviceId: deviceRow.id,
      encryptedKeyBundle: claimed.encrypted_key_bundle,
    });
  },
);

pairingRouter.post(
  '/create',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const db = getSqlDb(env, request as unknown as Request);
    const device = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(device)) {
      return json({ error: 'An active conversation-key device is required' }, 403);
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = createSchema.safeParse(bodyResult.body);
    if (!parsed.success || !validatePublicKey(parsed.data?.initiatorEphemeralPublic)) {
      return json({ error: 'Invalid pairing public key' }, 400);
    }

    const now = Math.floor(Date.now() / 1000);
    const id = generateId();
    const expiresAt = now + 180;
    const inserted = await db.prepare(
      `INSERT INTO pairing_sessions
         (id, user_id, initiator_device_id, initiator_ephemeral_public,
          status, created_at, expires_at)
       SELECT ?, ?, ?, ?, 'pending', ?, ?
       WHERE (
         SELECT COUNT(*) FROM pairing_sessions
         WHERE user_id = ? AND status IN ('pending', 'joined') AND expires_at > ?
       ) < 3`,
    )
      .bind(
        id,
        userId,
        device.id,
        parsed.data.initiatorEphemeralPublic,
        now,
        expiresAt,
        userId,
        now,
      )
      .run();
    if ((inserted.meta.changes ?? 0) === 0) {
      return json(
        { error: 'Too many active pairing sessions. Finish or wait for an existing session to expire.' },
        429,
      );
    }

    return json(
      {
        sessionId: id,
        initiatorEphemeralPublic: parsed.data.initiatorEphemeralPublic,
        expiresAt,
      },
      201,
    );
  },
);

pairingRouter.post(
  '/:id/join',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = joinSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const value = parsed.data;
    if (
      !validatePublicKey(value.identityPublicKey) ||
      !validatePublicKey(value.joinedEphemeralPublic) ||
      validateKeyEnvelope({
        ephemeralPublicKey: value.joinedEphemeralPublic,
        nonce: value.nonce,
        ciphertext: value.ciphertext,
        mac: value.mac,
      })
    ) {
      return json({ error: 'Invalid encrypted pairing payload' }, 400);
    }

    const session = await db.prepare(
      `SELECT * FROM pairing_sessions
       WHERE id = ? AND user_id = ? AND status = 'pending' AND expires_at > ?`,
    )
      .bind(id, userId, Math.floor(Date.now() / 1000))
      .first<PairingSessionRow>();
    if (!session) return json({ error: 'Pairing session not found or expired' }, 404);

    const existing = await db.prepare(
      `SELECT id FROM user_sessions WHERE user_id = ? AND installation_id = ?`,
    )
      .bind(userId, value.installationId)
      .first<{ id: number }>();
    if (existing) {
      return json({ error: 'Installation is already registered' }, 409);
    }

    const updated = await db.prepare(
      `UPDATE pairing_sessions
       SET status = 'joined', joined_installation_id = ?, joined_identity_public = ?,
           joined_ephemeral_public = ?, joined_nonce = ?, joined_ciphertext = ?, joined_mac = ?
       WHERE id = ? AND user_id = ? AND status = 'pending' AND expires_at > ?`,
    )
      .bind(
        value.installationId,
        value.identityPublicKey,
        value.joinedEphemeralPublic,
        value.nonce,
        value.ciphertext,
        value.mac,
        id,
        userId,
        Math.floor(Date.now() / 1000),
      )
      .run();

    if ((updated.meta.changes ?? 0) === 0) {
      return json({ error: 'Pairing session was already used or expired' }, 409);
    }
    return json({ joined: true, sessionId: id });
  },
);

pairingRouter.get(
  '/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Math.floor(Date.now() / 1000);
    const session = await db.prepare(
      'SELECT * FROM pairing_sessions WHERE id = ? AND user_id = ?',
    )
      .bind(id, userId)
      .first<PairingSessionRow>();
    if (!session) return json({ error: 'Pairing session not found' }, 404);

    if (session.status !== 'approved' && session.status !== 'cancelled' && session.expires_at <= now) {
      await db.prepare(
        `UPDATE pairing_sessions SET status = 'expired'
         WHERE id = ? AND status IN ('pending', 'joined') AND expires_at <= ?`,
      )
        .bind(id, now)
        .run();
      return json({ sessionId: id, status: 'expired' });
    }

    return json({
      sessionId: id,
      status: session.status,
      expiresAt: session.expires_at,
      joinedInstallationId: session.joined_installation_id,
      joinedIdentityPublic: session.joined_identity_public,
      joinedEphemeralPublic: session.joined_ephemeral_public,
      joinedNonce: session.joined_nonce,
      joinedCiphertext: session.joined_ciphertext,
      joinedMac: session.joined_mac,
      deviceId: session.approved_device_id,
    });
  },
);

pairingRouter.post(
  '/:id/approve',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const initiator = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(initiator)) {
      return json({ error: 'An active conversation-key device is required' }, 403);
    }

    const now = Math.floor(Date.now() / 1000);
    const session = await db.prepare(
      `SELECT * FROM pairing_sessions WHERE id = ? AND user_id = ?`,
    )
      .bind(id, userId)
      .first<PairingSessionRow>();
    if (!session || session.initiator_device_id !== initiator.id || session.expires_at <= now) {
      return json({ error: 'Pairing session not found or expired' }, 404);
    }
    if (session.status === 'approved') {
      return json({ error: 'Pairing session already approved' }, 409);
    }
    if (session.status !== 'joined') {
      return json({ error: 'Pairing session is not awaiting approval' }, 409);
    }
    if (!session.joined_installation_id || !session.joined_identity_public) {
      return json({ error: 'Pairing payload is incomplete' }, 409);
    }

    const joinedInstallation = session.joined_installation_id;
    const existing = await db.prepare(
      `SELECT id FROM user_sessions WHERE user_id = ? AND installation_id = ?`,
    )
      .bind(userId, joinedInstallation)
      .first<{ id: number }>();

    if (existing) {
      return json({ error: 'Installation is already registered' }, 409);
    }

    const results = await db.batch([
      db.prepare(
        `INSERT INTO user_sessions
           (user_id, installation_id, status, created_at, identity_public_key)
         SELECT ?, ?, 'active', ?, ?
         WHERE EXISTS (
           SELECT 1 FROM pairing_sessions
           WHERE id = ? AND user_id = ? AND status = 'joined' AND expires_at > ?
         )
         AND (SELECT COUNT(*) FROM user_sessions
              WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL) < ?
         RETURNING id`,
      ).bind(
        userId,
        joinedInstallation,
        now,
        session.joined_identity_public,
        id,
        userId,
        now,
        userId,
        MAX_ACTIVE_DEVICES,
      ),
      db.prepare(
        `UPDATE pairing_sessions
         SET status = 'approved',
             approved_device_id = (
               SELECT id FROM user_sessions WHERE user_id = ? AND installation_id = ?
             ),
             approved_at = ?
         WHERE id = ? AND user_id = ? AND status = 'joined' AND expires_at > ?`,
      ).bind(userId, joinedInstallation, now, id, userId, now),
    ]);

    const approvedDevice = results[0].results?.[0] as { id?: number } | undefined;
    if (!approvedDevice?.id || (results[1].meta.changes ?? 0) !== 1) {
      return json({ error: 'Device limit reached or pairing already completed' }, 409);
    }

    return json({ approved: true, deviceId: approvedDevice.id }, 200);
  },
);

pairingRouter.post(
  '/:id/cancel',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const device = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(device)) {
      return json({ error: 'An active conversation-key device is required' }, 403);
    }
    const result = await db.prepare(
      `UPDATE pairing_sessions SET status = 'cancelled'
       WHERE id = ? AND user_id = ? AND initiator_device_id = ?
         AND status IN ('pending', 'joined')`,
    )
      .bind(id, userId, device.id)
      .run();
    if ((result.meta.changes ?? 0) === 0) return json({ error: 'Pairing session not found' }, 404);
    return json({ cancelled: true });
  },
);
