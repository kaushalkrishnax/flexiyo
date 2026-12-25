import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import type { AuthenticatedRequest, CompanionPairingRequestRow, Env, PairingSessionRow } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../middleware/device.js';
import { validateKeyEnvelope, validatePublicKey } from '../services/conversationKeys.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';
import { MAX_ACTIVE_DEVICES } from './devices.js';
import { getSqlDb } from '../database/turso.js';
import { signJWT } from '../utils/jwt.js';
import { createSession, SESSION_TTL_SECONDS } from '../services/sessions.js';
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

// Deprecated legacy token pairing retained temporarily for older clients.
pairingRouter.post(
  '/init',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const db = getSqlDb(env, request as unknown as Request);
    const device = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(device)) {
      return json({ error: 'An active chat-key device is required' }, 403);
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
  // @ts-ignore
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
        `SELECT u.id, COALESCE(up.username, 'user') AS username, u.email, u.created_at
         FROM users u
         LEFT JOIN user_profiles up ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ? LIMIT 1`,
      )
      .bind(claimed.user_id)
      .first<{
        id: string;
        username: string;
        email: string | null;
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
        emailVerified: Boolean(user.email && user.email.trim().length > 0),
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
      return json({ error: 'An active chat-key device is required' }, 403);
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
      return json({ error: 'An active chat-key device is required' }, 403);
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
      return json({ error: 'An active chat-key device is required' }, 403);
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

const MAX_HISTORY_TRANSFER_BYTES = 10 * 1024 * 1024;

const companionInitSchema = z.object({
  installationId: z.string().min(1).max(128),
  identityPublicKey: z.string().min(1).max(128),
  ephemeralPublicKey: z.string().min(1).max(128),
  deviceName: z.string().max(120).optional(),
  platform: z.enum(['android', 'ios', 'web', 'desktop']).optional(),
});

const companionApproveSchema = z.object({
  approverEphemeralPublic: z.string().min(1).max(128),
  encryptedSessionNonce: z.string().min(1).max(128),
  encryptedSessionCiphertext: z.string().min(1).max(8192),
  encryptedSessionMac: z.string().min(1).max(128),
  companionIdentityPublicKey: z.string().min(1).max(128).optional(),
});

pairingRouter.post(
  '/companion/init',
  (req: IRequest, _env: Env) =>
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 })(req as unknown as Request),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = companionInitSchema.safeParse(bodyResult.body);
    if (
      !parsed.success ||
      !validatePublicKey(parsed.data.identityPublicKey) ||
      !validatePublicKey(parsed.data.ephemeralPublicKey)
    ) {
      return json({ error: 'Invalid companion pairing request' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const now = Math.floor(Date.now() / 1000);
    const expiresAt = now + 180;
    const id = generateId();
    const manualCode = generateManualCode();

    await db
      .prepare(
        `INSERT INTO companion_pairing_requests (
           id, manual_code, status, installation_id, identity_public_key,
           ephemeral_public_key, device_name, platform, created_at, expires_at
         ) VALUES (?, ?, 'pending', ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        id,
        manualCode,
        parsed.data.installationId,
        parsed.data.identityPublicKey,
        parsed.data.ephemeralPublicKey,
        parsed.data.deviceName?.trim() || null,
        parsed.data.platform ?? null,
        now,
        expiresAt,
      )
      .run();

    return json({ sessionId: id, manualCode, expiresAt }, 201);
  },
);

pairingRouter.get(
  '/companion/preview',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const url = new URL(request.url);
    const sessionId = url.searchParams.get('sessionId')?.trim() || null;
    const manualCode = url.searchParams.get('manualCode')?.trim().toUpperCase() || null;
    if (!sessionId && !manualCode) {
      return json({ error: 'sessionId or manualCode is required' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const now = Math.floor(Date.now() / 1000);
    const row = await db
      .prepare(
        `SELECT * FROM companion_pairing_requests
         WHERE status = 'pending' AND expires_at > ?
           AND ((? IS NOT NULL AND id = ?) OR (? IS NOT NULL AND manual_code = ?))
         LIMIT 1`,
      )
      .bind(now, sessionId, sessionId, manualCode, manualCode)
      .first<CompanionPairingRequestRow>();

    if (!row) {
      return json({ error: 'Pairing request not found or expired' }, 404);
    }

    return json({
      sessionId: row.id,
      manualCode: row.manual_code,
      installationId: row.installation_id,
      identityPublicKey: row.identity_public_key,
      ephemeralPublicKey: row.ephemeral_public_key,
      deviceName: row.device_name,
      platform: row.platform,
      expiresAt: row.expires_at,
    });
  },
);

pairingRouter.post(
  '/companion/:id/approve',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const approver = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(approver)) {
      return json({ error: 'An active primary device is required to approve pairing' }, 403);
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = companionApproveSchema.safeParse(bodyResult.body);
    if (
      !parsed.success ||
      !validatePublicKey(parsed.data.approverEphemeralPublic) ||
      (parsed.data.companionIdentityPublicKey !== undefined &&
        !validatePublicKey(parsed.data.companionIdentityPublicKey))
    ) {
      return json({ error: 'Invalid companion approval payload' }, 400);
    }

    const now = Math.floor(Date.now() / 1000);
    const pending = await db
      .prepare(
        `SELECT * FROM companion_pairing_requests
         WHERE id = ? AND status = 'pending' AND expires_at > ? LIMIT 1`,
      )
      .bind(id, now)
      .first<CompanionPairingRequestRow>();

    if (!pending) {
      return json({ error: 'Pairing request not found or expired' }, 404);
    }

    const activeCountRow = await db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM user_sessions
         WHERE user_id = ? AND status IN ('active', 'pending') AND identity_public_key IS NOT NULL`,
      )
      .bind(userId)
      .first<{ cnt: number }>();

    if ((activeCountRow?.cnt ?? 0) >= MAX_ACTIVE_DEVICES) {
      return json(
        {
          error: 'device_limit_reached',
          message: `An account may have at most ${MAX_ACTIVE_DEVICES} active devices`,
          limit: MAX_ACTIVE_DEVICES,
        },
        409,
      );
    }

    const companionIdentityPublicKey =
      parsed.data.companionIdentityPublicKey ?? pending.identity_public_key;

    const deviceRow = await db
      .prepare(
        `INSERT INTO user_sessions (
           user_id, installation_id, status, role, device_name, platform,
           created_at, last_seen_at, identity_public_key
         ) VALUES (?, ?, 'active', 'companion', ?, ?, ?, ?, ?)
         ON CONFLICT(user_id, installation_id) DO UPDATE SET
           status = 'active',
           role = 'companion',
           device_name = COALESCE(excluded.device_name, user_sessions.device_name),
           platform = COALESCE(excluded.platform, user_sessions.platform),
           last_seen_at = excluded.last_seen_at,
           revoked_at = NULL,
           identity_public_key = excluded.identity_public_key
         RETURNING id`,
      )
      .bind(
        userId,
        pending.installation_id,
        pending.device_name,
        pending.platform,
        now,
        now,
        companionIdentityPublicKey,
      )
      .first<{ id: number }>();

    if (!deviceRow) {
      return json({ error: 'Failed to create companion device session' }, 500);
    }

    const userRow = await db
      .prepare(
        `SELECT u.id, COALESCE(up.username, 'user') AS username
         FROM users u
         LEFT JOIN user_profiles up ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ? LIMIT 1`,
      )
      .bind(userId)
      .first<{ id: string; username: string }>();

    if (!userRow) {
      return json({ error: 'Account not found' }, 404);
    }

    const jti = generateId();
    const companionToken = await signJWT(
      { sub: userId, username: userRow.username, jti },
      env.JWT_SECRET,
      SESSION_TTL_SECONDS,
    );

    await createSession(db, {
      userId,
      jti,
      deviceId: deviceRow.id,
      sessionDeviceHash: `companion:${pending.installation_id}`,
      isPaired: true,
      role: 'companion',
      deviceName: pending.device_name,
      platform: pending.platform,
    });

    await db
      .prepare(
        `UPDATE companion_pairing_requests
         SET status = 'approved',
             user_id = ?,
             approver_device_id = ?,
             approver_ephemeral_public = ?,
             approved_device_id = ?,
             encrypted_session_nonce = ?,
             encrypted_session_ciphertext = ?,
             encrypted_session_mac = ?,
             approved_at = ?
         WHERE id = ? AND status = 'pending'`,
      )
      .bind(
        userId,
        approver.id,
        parsed.data.approverEphemeralPublic,
        deviceRow.id,
        parsed.data.encryptedSessionNonce,
        parsed.data.encryptedSessionCiphertext,
        parsed.data.encryptedSessionMac,
        now,
        id,
      )
      .run();

    return json({
      approved: true,
      deviceId: deviceRow.id,
      companionToken,
      companionIdentityPublicKey,
    });
  },
);

pairingRouter.get(
  '/companion/:id/status',
  (req: IRequest, _env: Env) =>
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 })(req as unknown as Request),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Math.floor(Date.now() / 1000);
    const row = await db
      .prepare(`SELECT * FROM companion_pairing_requests WHERE id = ? LIMIT 1`)
      .bind(id)
      .first<CompanionPairingRequestRow>();

    if (!row) {
      return json({ error: 'Pairing request not found' }, 404);
    }
    if (row.status === 'pending' && row.expires_at <= now) {
      await db
        .prepare(`UPDATE companion_pairing_requests SET status = 'expired' WHERE id = ? AND status = 'pending'`)
        .bind(id)
        .run();
      return json({ sessionId: id, status: 'expired' });
    }

    return json({
      sessionId: id,
      status: row.status,
      expiresAt: row.expires_at,
      deviceId: row.approved_device_id,
      hasHistory: Boolean(row.history_r2_key),
      approverEphemeralPublic: row.approver_ephemeral_public,
      encryptedSessionNonce: row.encrypted_session_nonce,
      encryptedSessionCiphertext: row.encrypted_session_ciphertext,
      encryptedSessionMac: row.encrypted_session_mac,
    });
  },
);

pairingRouter.post(
  '/companion/:id/claim',
  (req: IRequest, _env: Env) =>
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 })(req as unknown as Request),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Math.floor(Date.now() / 1000);
    const claimed = await db
      .prepare(
        `UPDATE companion_pairing_requests
         SET status = 'claimed',
             claimed_at = ?,
             encrypted_session_nonce = NULL,
             encrypted_session_ciphertext = NULL,
             encrypted_session_mac = NULL
         WHERE id = ? AND status = 'approved'
         RETURNING id, approved_device_id, history_r2_key`,
      )
      .bind(now, id)
      .first<{ id: string; approved_device_id: number | null; history_r2_key: string | null }>();

    if (!claimed) {
      return json({ error: 'Pairing request not approved or already claimed' }, 409);
    }

    return json({
      claimed: true,
      deviceId: claimed.approved_device_id,
      hasHistory: Boolean(claimed.history_r2_key),
    });
  },
);

pairingRouter.put(
  '/companion/:id/history',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const userId = (request as unknown as AuthenticatedRequest).user.sub;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const row = await db
      .prepare(
        `SELECT id, user_id, status FROM companion_pairing_requests WHERE id = ? LIMIT 1`,
      )
      .bind(id)
      .first<{ id: string; user_id: string | null; status: string }>();

    if (!row || row.user_id !== userId || (row.status !== 'approved' && row.status !== 'claimed')) {
      return json({ error: 'Pairing request not found or not authorized' }, 404);
    }

    const bytes = new Uint8Array(await request.arrayBuffer());
    if (bytes.byteLength === 0 || bytes.byteLength > MAX_HISTORY_TRANSFER_BYTES) {
      return json({ error: 'Invalid history transfer bundle size' }, 400);
    }

    const r2Key = `transfers/${id}.bin`;
    await env.MEDIA.put(r2Key, bytes, {
      httpMetadata: { contentType: 'application/octet-stream' },
    });

    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `UPDATE companion_pairing_requests
         SET history_r2_key = ?, history_uploaded_at = ?
         WHERE id = ?`,
      )
      .bind(r2Key, now, id)
      .run();

    return json({ uploaded: true, size: bytes.byteLength });
  },
);

pairingRouter.get(
  '/companion/:id/history',
  (req: IRequest, _env: Env) =>
    rateLimitMiddleware({ limit: 20, windowMs: 60_000 })(req as unknown as Request),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const row = await db
      .prepare(
        `SELECT id, user_id, status, history_r2_key
         FROM companion_pairing_requests WHERE id = ? LIMIT 1`,
      )
      .bind(id)
      .first<{
        id: string;
        user_id: string | null;
        status: string;
        history_r2_key: string | null;
      }>();

    if (!row || !row.history_r2_key || (row.status !== 'approved' && row.status !== 'claimed')) {
      return json({ error: 'History transfer not found' }, 404);
    }

    const obj = await env.MEDIA.get(row.history_r2_key);
    if (!obj) {
      return json({ error: 'History transfer bundle expired' }, 404);
    }

    const body = await obj.arrayBuffer();
    await env.MEDIA.delete(row.history_r2_key).catch(() => {});
    await db
      .prepare(`UPDATE companion_pairing_requests SET history_r2_key = NULL WHERE id = ?`)
      .bind(id)
      .run();

    return new Response(body, {
      status: 200,
      headers: { 'Content-Type': 'application/octet-stream' },
    });
  },
);
