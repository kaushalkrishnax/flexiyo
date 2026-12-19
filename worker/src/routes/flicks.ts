import { IRequest, Router } from 'itty-router';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import { resolveRequestDevice } from '../middleware/device.js';
import { validateKeyEnvelope } from '../services/conversationKeys.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';

export const flicksRouter = Router({ base: '/api' });

const MAX_FLICK_BYTES = 10 * 1024 * 1024;
const MAX_CAPTION_LENGTH = 100;
const MAX_REACTION_LENGTH = 32;
const FLICK_TTL_SECONDS = 24 * 60 * 60;

function flickCutoffTimestamp(): number {
  return Math.floor(Date.now() / 1000) - FLICK_TTL_SECONDS;
}

type CameraView = 'front' | 'rear';
type FeedScope = 'friends' | 'close_friends';

interface FlickQueryRow {
  id: string;
  profile_id: string;
  scope: FeedScope;
  camera_view: CameraView;
  caption: string | null;
  flick_url: string;
  created_at: number;
  encryption_version: number;
  key_epoch: number;
  media_nonce: string | null;
  media_auth_tag: string | null;
  caption_ciphertext: string | null;
  caption_nonce: string | null;
  caption_auth_tag: string | null;
  env_sender_device_id: number | null;
  env_ephemeral_public_key: string | null;
  env_nonce: string | null;
  env_ciphertext: string | null;
  env_mac: string | null;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

interface FlickRow {
  id: string;
  profile_id: string;
  camera_view: CameraView;
  caption: string | null;
  flick_url: string;
  created_at: number;
}

interface MyFlickRow {
  id: string;
  profile_id: string;
  scope: FeedScope;
  camera_view: CameraView;
  caption: string | null;
  flick_url: string;
  created_at: number;
  encryption_version: number;
  key_epoch: number;
  media_nonce: string | null;
  media_auth_tag: string | null;
  caption_ciphertext: string | null;
  caption_nonce: string | null;
  caption_auth_tag: string | null;
  env_sender_device_id: number | null;
  env_ephemeral_public_key: string | null;
  env_nonce: string | null;
  env_ciphertext: string | null;
  env_mac: string | null;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

interface MyFlickReactionRow {
  flick_id: string;
  viewer_id: string;
  viewer_reaction: string | null;
  viewed_at: number;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function parseCameraView(raw: unknown): CameraView | null {
  if (raw === 'front' || raw === 'rear') return raw;
  return null;
}

function parseCaption(raw: unknown): { ok: true; value: string | null } | { ok: false } {
  if (raw == null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_CAPTION_LENGTH) return { ok: false };
  return { ok: true, value: trimmed };
}

function parseReaction(raw: unknown): { ok: true; value: string | null } | { ok: false } {
  if (raw == null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_REACTION_LENGTH) return { ok: false };
  return { ok: true, value: trimmed };
}

async function hasMutualFollow(
  db: SqlDatabase,
  viewerId: string,
  authorId: string,
): Promise<boolean> {
  if (viewerId === authorId) return false;
  const row = await db
    .prepare(
      `SELECT 1 AS ok
       FROM followers f1
       INNER JOIN followers f2
         ON f2.follower_profile_id = f1.following_profile_id
        AND f2.following_profile_id = f1.follower_profile_id
       WHERE f1.follower_profile_id = ?
         AND f1.following_profile_id = ?
       LIMIT 1`,
    )
    .bind(viewerId, authorId)
    .first<{ ok: number }>();
  return row != null;
}

async function readBoundedBytes(
  request: Request,
  maxBytes: number,
): Promise<ArrayBuffer | null> {
  const declared = request.headers.get('content-length');
  if (declared != null) {
    const length = Number(declared);
    if (Number.isFinite(length) && length > maxBytes) return null;
  }
  if (!request.body) return null;
  const reader = request.body.getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      total += value.byteLength;
      if (total > maxBytes) {
        await reader.cancel().catch(() => {});
        return null;
      }
      chunks.push(value);
    }
  } catch {
    return null;
  } finally {
    reader.releaseLock();
  }
  if (total === 0) return null;
  const bytes = new Uint8Array(total);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.byteLength;
  }
  return bytes.buffer as ArrayBuffer;
}

function mapEnvelope(row: {
  key_epoch: number;
  env_sender_device_id: number | null;
  env_ephemeral_public_key: string | null;
  env_nonce: string | null;
  env_ciphertext: string | null;
  env_mac: string | null;
}) {
  if (
    row.env_sender_device_id == null ||
    !row.env_ephemeral_public_key ||
    !row.env_nonce ||
    !row.env_ciphertext ||
    !row.env_mac
  ) {
    return null;
  }
  return {
    epoch: row.key_epoch,
    senderDeviceId: row.env_sender_device_id,
    ephemeralPublicKey: row.env_ephemeral_public_key,
    nonce: row.env_nonce,
    ciphertext: row.env_ciphertext,
    mac: row.env_mac,
  };
}

function parseFeedScope(raw: unknown): FeedScope | null {
  if (raw === undefined || raw === null || raw === '') return 'friends';
  if (raw === 'friends' || raw === 'close_friends') return raw;
  return null;
}

function parseOptionalId(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  return /^[a-zA-Z0-9_-]{8,64}$/.test(trimmed) ? trimmed : null;
}

function parseOptionalStr(raw: unknown, maxLen = 512): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  return trimmed.length > 0 && trimmed.length <= maxLen ? trimmed : null;
}

flicksRouter.get(
  '/close-friends',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const db = getSqlDb(env, request as unknown as Request);

    const { results } = await db
      .prepare(
        `SELECT
           up.id AS profile_id,
           up.username,
           up.name,
           up.avatar_url,
           CASE WHEN cf.friend_profile_id IS NOT NULL THEN 1 ELSE 0 END AS is_close_friend
         FROM followers f1
         INNER JOIN followers f2
           ON f2.follower_profile_id = f1.following_profile_id
          AND f2.following_profile_id = ?
         INNER JOIN user_profiles up
           ON up.id = f1.following_profile_id
         LEFT JOIN close_friends cf
           ON cf.profile_id = ?
          AND cf.friend_profile_id = up.id
         WHERE f1.follower_profile_id = ?
         ORDER BY is_close_friend DESC, up.username ASC`,
      )
      .bind(profileId, profileId, profileId)
      .all<{
        profile_id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
        is_close_friend: number;
      }>();

    return jsonResponse({
      friends: results.map((row) => ({
        profileId: row.profile_id,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
        isCloseFriend: row.is_close_friend === 1,
      })),
    });
  },
);

flicksRouter.put(
  '/close-friends',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const reqObj = request as unknown as Request;
    const parsed = await readJsonBody(reqObj);
    if (!parsed.ok) return parsed.response;
    const body = parsed.body as Record<string, unknown>;
    const rawIds = body['profileIds'];
    if (!Array.isArray(rawIds) || rawIds.length > 500) {
      return jsonResponse({ error: 'Invalid profileIds' }, 400);
    }

    const cleanIds = Array.from(
      new Set(
        rawIds
          .filter((id): id is string => typeof id === 'string')
          .map((id) => id.trim())
          .filter((id) => id.length > 0 && id !== profileId),
      ),
    );

    const db = getSqlDb(env, reqObj);
    const now = Date.now();
    await db.batch([
      db
        .prepare('DELETE FROM close_friends WHERE profile_id = ?')
        .bind(profileId),
      ...cleanIds.map((friendId) =>
        db
          .prepare(
            `INSERT INTO close_friends (profile_id, friend_profile_id, created_at)
             VALUES (?, ?, ?)
             ON CONFLICT(profile_id, friend_profile_id) DO NOTHING`,
          )
          .bind(profileId, friendId, now),
      ),
    ]);

    return jsonResponse({ ok: true, count: cleanIds.length });
  },
);

flicksRouter.get(
  '/feed-key/targets',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const reqObj = request as unknown as Request;
    const scope = parseFeedScope(new URL(reqObj.url).searchParams.get('scope'));
    if (!scope) {
      return jsonResponse({ error: 'Invalid scope' }, 400);
    }
    const device = await resolveRequestDevice(reqObj, env, authReq.user.sub);
    if (!device) {
      return jsonResponse({ error: 'Device registration required' }, 400);
    }

    const db = getSqlDb(env, reqObj);
    const feedRow = await db
      .prepare(
        'SELECT current_epoch FROM private_feed_keys WHERE profile_id = ? AND scope = ?',
      )
      .bind(profileId, scope)
      .first<{ current_epoch: number }>();
    const currentEpoch = feedRow?.current_epoch ?? 0;

    const audienceSubquery =
      scope === 'close_friends'
        ? `SELECT up.user_id
           FROM close_friends cf
           INNER JOIN user_profiles up
             ON up.id = cf.friend_profile_id
           WHERE cf.profile_id = ?`
        : `SELECT up.user_id
           FROM followers f1
           INNER JOIN followers f2
             ON f2.follower_profile_id = f1.following_profile_id
            AND f2.following_profile_id = ?
           INNER JOIN user_profiles up
             ON up.id = f1.following_profile_id
           WHERE f1.follower_profile_id = ?`;

    const bindParams =
      scope === 'close_friends'
        ? [profileId, scope, currentEpoch, authReq.user.sub, profileId]
        : [profileId, scope, currentEpoch, authReq.user.sub, profileId, profileId];

    const { results: targetRows } = await db
      .prepare(
        `SELECT DISTINCT
           us.id AS device_id,
           us.user_id,
           us.identity_public_key,
           CASE WHEN fke.id IS NOT NULL THEN 1 ELSE 0 END AS has_envelope
         FROM user_sessions us
         LEFT JOIN private_feed_key_envelopes fke
           ON fke.owner_profile_id = ?
          AND fke.scope = ?
          AND fke.epoch = ?
          AND fke.recipient_device_id = us.id
         WHERE us.status = 'active'
           AND us.identity_public_key IS NOT NULL
           AND (
             us.user_id = ?
             OR us.user_id IN (${audienceSubquery})
           )
         ORDER BY us.id ASC`,
      )
      .bind(...bindParams)
      .all<{
        device_id: number;
        user_id: string;
        identity_public_key: string;
        has_envelope: number;
      }>();

    return jsonResponse({
      scope,
      currentEpoch,
      myDeviceId: device.id,
      devices: targetRows.map((row) => ({
        deviceId: row.device_id,
        userId: row.user_id,
        identityPublicKey: row.identity_public_key,
        hasEnvelope: row.has_envelope === 1,
      })),
    });
  },
);

flicksRouter.post(
  '/feed-key/publish',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const reqObj = request as unknown as Request;
    const device = await resolveRequestDevice(reqObj, env, authReq.user.sub);
    if (!device) {
      return jsonResponse({ error: 'Device registration required' }, 400);
    }

    const parsed = await readJsonBody(reqObj);
    if (!parsed.ok) return parsed.response;
    const body = parsed.body as Record<string, unknown>;
    const scope = parseFeedScope(body['scope']);
    const epoch = Number(body['epoch']);
    const rawEnvelopes = body['envelopes'];
    if (!scope || !Number.isInteger(epoch) || epoch <= 0 || !Array.isArray(rawEnvelopes)) {
      return jsonResponse({ error: 'Invalid scope, epoch, or envelopes' }, 400);
    }
    if (rawEnvelopes.length === 0 || rawEnvelopes.length > 500) {
      return jsonResponse({ error: 'Envelopes count out of range' }, 400);
    }

    const seenDevices = new Set<number>();
    const validEnvelopes: Array<{
      recipientDeviceId: number;
      ephemeralPublicKey: string;
      nonce: string;
      ciphertext: string;
      mac: string;
    }> = [];
    for (const raw of rawEnvelopes) {
      if (!raw || typeof raw !== 'object') {
        return jsonResponse({ error: 'Invalid envelope object' }, 400);
      }
      const envObj = raw as Record<string, unknown>;
      const recipientDeviceId = Number(envObj['recipientDeviceId']);
      if (
        !Number.isInteger(recipientDeviceId) ||
        recipientDeviceId <= 0 ||
        !seenDevices.add(recipientDeviceId)
      ) {
        return jsonResponse({ error: 'Invalid or duplicate recipientDeviceId' }, 400);
      }
      const err = validateKeyEnvelope(envObj);
      if (err) {
        return jsonResponse({ error: err }, 400);
      }
      validEnvelopes.push({
        recipientDeviceId,
        ephemeralPublicKey: envObj['ephemeralPublicKey'] as string,
        nonce: envObj['nonce'] as string,
        ciphertext: envObj['ciphertext'] as string,
        mac: envObj['mac'] as string,
      });
    }

    const now = Date.now();
    const db = getSqlDb(env, reqObj);
    const statements = [
      db
        .prepare(
          `INSERT INTO private_feed_keys (profile_id, scope, current_epoch, updated_at)
           VALUES (?, ?, ?, ?)
           ON CONFLICT(profile_id, scope) DO UPDATE SET
             current_epoch = MAX(private_feed_keys.current_epoch, excluded.current_epoch),
             updated_at = excluded.updated_at`,
        )
        .bind(profileId, scope, epoch, now),
      ...validEnvelopes.map((item) =>
        db
          .prepare(
            `INSERT INTO private_feed_key_envelopes (
               owner_profile_id,
               scope,
               epoch,
               recipient_device_id,
               sender_device_id,
               ephemeral_public_key,
               nonce,
               ciphertext,
               mac,
               created_at
             ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
             ON CONFLICT(owner_profile_id, scope, epoch, recipient_device_id) DO NOTHING`,
          )
          .bind(
            profileId,
            scope,
            epoch,
            item.recipientDeviceId,
            device.id,
            item.ephemeralPublicKey,
            item.nonce,
            item.ciphertext,
            item.mac,
            now,
          ),
      ),
    ];

    await db.batch(statements);
    return jsonResponse({ ok: true, scope, epoch, count: validEnvelopes.length }, 201);
  },
);

flicksRouter.get(
  '/flicks',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const viewerProfileId = authReq.profileId;
    const reqObj = request as unknown as Request;
    const db = getSqlDb(env, reqObj);
    const device = await resolveRequestDevice(reqObj, env, authReq.user.sub).catch(
      () => null,
    );
    const deviceId = device?.id ?? -1;

    const { results } = await db
      .prepare(
        `SELECT
           fl.id,
           fl.profile_id,
           fl.scope,
           fl.camera_view,
           fl.caption,
           fl.flick_url,
           fl.created_at,
           fl.encryption_version,
           fl.key_epoch,
           fl.media_nonce,
           fl.media_auth_tag,
           fl.caption_ciphertext,
           fl.caption_nonce,
           fl.caption_auth_tag,
           fke.sender_device_id AS env_sender_device_id,
           fke.ephemeral_public_key AS env_ephemeral_public_key,
           fke.nonce AS env_nonce,
           fke.ciphertext AS env_ciphertext,
           fke.mac AS env_mac,
           up.username,
           up.name,
           up.avatar_url
         FROM flicks fl
         INNER JOIN user_profiles up
           ON up.id = fl.profile_id
         INNER JOIN followers f1
           ON f1.follower_profile_id = ?
          AND f1.following_profile_id = fl.profile_id
         INNER JOIN followers f2
           ON f2.follower_profile_id = fl.profile_id
          AND f2.following_profile_id = ?
         LEFT JOIN close_friends cf
           ON cf.profile_id = fl.profile_id
          AND cf.friend_profile_id = ?
         LEFT JOIN flick_views fv
           ON fv.flick_id = fl.id
          AND fv.viewer_id = ?
         LEFT JOIN private_feed_key_envelopes fke
           ON fke.owner_profile_id = fl.profile_id
          AND fke.scope = fl.scope
          AND fke.epoch = fl.key_epoch
          AND fke.recipient_device_id = ?
         WHERE fv.id IS NULL
           AND fl.created_at >= ?
           AND (fl.scope = 'friends' OR cf.friend_profile_id IS NOT NULL)
         ORDER BY fl.created_at ASC`,
      )
      .bind(
        viewerProfileId,
        viewerProfileId,
        viewerProfileId,
        viewerProfileId,
        deviceId,
        flickCutoffTimestamp(),
      )
      .all<FlickQueryRow>();

    return jsonResponse({
      flicks: results.map((row) => ({
        id: row.id,
        profileId: row.profile_id,
        scope: row.scope,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
        cameraView: row.camera_view,
        caption: row.caption,
        flickUrl: row.flick_url,
        createdAt: row.created_at,
        encryptionVersion: row.encryption_version,
        keyEpoch: row.key_epoch,
        mediaNonce: row.media_nonce,
        mediaAuthTag: row.media_auth_tag,
        captionCiphertext: row.caption_ciphertext,
        captionNonce: row.caption_nonce,
        captionAuthTag: row.caption_auth_tag,
        keyEnvelope: mapEnvelope(row),
      })),
    });
  },
);

flicksRouter.get(
  '/flicks/mine',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const reqObj = request as unknown as Request;
    const db = getSqlDb(env, reqObj);
    const device = await resolveRequestDevice(reqObj, env, authReq.user.sub).catch(
      () => null,
    );
    const deviceId = device?.id ?? -1;

    const [myFlicksRes, reactionRes] = await db.batch([
      db
        .prepare(
          `SELECT
             fl.id,
             fl.profile_id,
             fl.scope,
             fl.camera_view,
             fl.caption,
             fl.flick_url,
             fl.created_at,
             fl.encryption_version,
             fl.key_epoch,
             fl.media_nonce,
             fl.media_auth_tag,
             fl.caption_ciphertext,
             fl.caption_nonce,
             fl.caption_auth_tag,
             fke.sender_device_id AS env_sender_device_id,
             fke.ephemeral_public_key AS env_ephemeral_public_key,
             fke.nonce AS env_nonce,
             fke.ciphertext AS env_ciphertext,
             fke.mac AS env_mac,
             up.username,
             up.name,
             up.avatar_url
           FROM flicks fl
           INNER JOIN user_profiles up
             ON up.id = fl.profile_id
           LEFT JOIN private_feed_key_envelopes fke
             ON fke.owner_profile_id = fl.profile_id
            AND fke.scope = fl.scope
            AND fke.epoch = fl.key_epoch
            AND fke.recipient_device_id = ?
           WHERE fl.profile_id = ?
           ORDER BY fl.created_at DESC`,
        )
        .bind(deviceId, profileId),
      db
        .prepare(
          `SELECT
             fv.flick_id,
             fv.viewer_id,
             fv.viewer_reaction,
             fv.viewed_at,
             up.username,
             up.name,
             up.avatar_url
           FROM flick_views fv
           INNER JOIN flicks fl
             ON fl.id = fv.flick_id
           INNER JOIN user_profiles up
             ON up.id = fv.viewer_id
           WHERE fl.profile_id = ?
             AND fv.viewer_id != ?
             AND fv.viewer_reaction IS NOT NULL
           ORDER BY fv.viewed_at DESC`,
        )
        .bind(profileId, profileId),
    ]);

    const myFlicks = (myFlicksRes.results ?? []) as unknown as MyFlickRow[];
    const reactionRows = (reactionRes.results ?? []) as unknown as MyFlickReactionRow[];

    const byFlick = new Map<string, MyFlickReactionRow[]>();
    for (const r of reactionRows) {
      const list = byFlick.get(r.flick_id);
      if (list) {
        list.push(r);
      } else {
        byFlick.set(r.flick_id, [r]);
      }
    }

    return jsonResponse({
      flicks: myFlicks.map((row) => {
        const list = byFlick.get(row.id) ?? [];
        const counts = new Map<string, number>();
        for (const item of list) {
          const emoji = item.viewer_reaction;
          if (!emoji) continue;
          counts.set(emoji, (counts.get(emoji) ?? 0) + 1);
        }

        let topEmoji: string | null = null;
        let topCount = 0;
        for (const [emoji, count] of counts) {
          if (count > topCount) {
            topEmoji = emoji;
            topCount = count;
          }
        }

        const sortedReactions = [...list]
          .sort((a, b) => {
            const ca = counts.get(a.viewer_reaction ?? '') ?? 0;
            const cb = counts.get(b.viewer_reaction ?? '') ?? 0;
            if (cb !== ca) return cb - ca;
            return b.viewed_at - a.viewed_at;
          })
          .map((item) => ({
            profileId: item.viewer_id,
            username: item.username,
            name: item.name,
            avatarUrl: item.avatar_url,
            emoji: item.viewer_reaction!,
            reactedAt: item.viewed_at,
          }));

        return {
          id: row.id,
          profileId: row.profile_id,
          scope: row.scope,
          username: row.username,
          name: row.name,
          avatarUrl: row.avatar_url,
          cameraView: row.camera_view,
          caption: row.caption,
          flickUrl: row.flick_url,
          createdAt: row.created_at,
          encryptionVersion: row.encryption_version,
          keyEpoch: row.key_epoch,
          mediaNonce: row.media_nonce,
          mediaAuthTag: row.media_auth_tag,
          captionCiphertext: row.caption_ciphertext,
          captionNonce: row.caption_nonce,
          captionAuthTag: row.caption_auth_tag,
          keyEnvelope: mapEnvelope(row),
          topReaction:
            topEmoji != null && topCount > 0
              ? { emoji: topEmoji, count: topCount }
              : null,
          reactions: sortedReactions,
        };
      }),
    });
  },
);

flicksRouter.post(
  '/flicks',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const db = getSqlDb(env, request as unknown as Request);
    const reqObj = request as unknown as Request;
    const contentType = (reqObj.headers.get('content-type') ?? '').toLowerCase();
    const url = new URL(reqObj.url);

    let id = generateId();
    const createdAt = Math.floor(Date.now() / 1000);
    let cameraView: CameraView = 'front';
    let scope: FeedScope = 'friends';
    let caption: string | null = null;
    let encryptionVersion = 1;
    let keyEpoch = 0;
    let mediaNonce: string | null = null;
    let mediaAuthTag: string | null = null;
    let captionCiphertext: string | null = null;
    let captionNonce: string | null = null;
    let captionAuthTag: string | null = null;
    let flickUrl = `/api/flicks/${id}/media`;

    if (contentType.includes('application/json')) {
      const parsed = await readJsonBody(reqObj);
      if (!parsed.ok) return parsed.response;
      const body = parsed.body as Record<string, unknown>;
      id = parseOptionalId(body['id']) ?? id;
      const parsedCamera = parseCameraView(body['cameraView'] ?? body['camera_view'] ?? 'front');
      const parsedScope = parseFeedScope(body['scope']);
      const parsedCaption = parseCaption(body['caption']);
      if (!parsedCamera) {
        return jsonResponse({ error: 'Invalid cameraView' }, 400);
      }
      if (!parsedScope) {
        return jsonResponse({ error: 'Invalid scope' }, 400);
      }
      if (!parsedCaption.ok) {
        return jsonResponse({ error: 'Invalid caption' }, 400);
      }
      cameraView = parsedCamera;
      scope = parsedScope;
      caption = parsedCaption.value;

      const encVer = Number(body['encryptionVersion'] ?? 1);
      if (encVer === 2) {
        encryptionVersion = 2;
        keyEpoch = Number(body['keyEpoch'] ?? 0);
        mediaNonce = parseOptionalStr(body['mediaNonce'], 128);
        mediaAuthTag = parseOptionalStr(body['mediaAuthTag'], 128);
        captionCiphertext = parseOptionalStr(body['captionCiphertext'], 1024);
        captionNonce = parseOptionalStr(body['captionNonce'], 128);
        captionAuthTag = parseOptionalStr(body['captionAuthTag'], 128);
        caption = null;
      }

      const providedUrl = body['flickUrl'] ?? body['flick_url'] ?? body['r2Key'] ?? body['r2_key'];
      if (typeof providedUrl !== 'string' || providedUrl.trim().length === 0) {
        return jsonResponse({ error: 'flickUrl or r2Key is required for JSON requests' }, 400);
      }
      flickUrl = providedUrl.trim();
    } else {
      const parsedCamera = parseCameraView(url.searchParams.get('cameraView') ?? 'front');
      const parsedScope = parseFeedScope(url.searchParams.get('scope'));
      const parsedCaption = parseCaption(url.searchParams.get('caption'));
      if (!parsedCamera) {
        return jsonResponse({ error: 'Invalid cameraView' }, 400);
      }
      if (!parsedScope) {
        return jsonResponse({ error: 'Invalid scope' }, 400);
      }
      if (!parsedCaption.ok) {
        return jsonResponse({ error: 'Invalid caption' }, 400);
      }
      cameraView = parsedCamera;
      scope = parsedScope;
      caption = parsedCaption.value;

      let bytes: ArrayBuffer | null = null;
      let mimeType = contentType || 'image/jpeg';

      if (contentType.includes('multipart/form-data')) {
        try {
          const form = await reqObj.formData();
          const file = form.get('file') ?? form.get('image');
          if (!(file instanceof File) || file.size === 0 || file.size > MAX_FLICK_BYTES) {
            return jsonResponse({ error: 'File is empty or too large' }, 400);
          }
          bytes = await file.arrayBuffer();
          mimeType = file.type || 'image/jpeg';
          const formId = parseOptionalId(form.get('id'));
          if (formId) {
            id = formId;
            flickUrl = `/api/flicks/${id}/media`;
          }
          const formCamera = form.get('cameraView');
          const formScope = form.get('scope');
          const formCaption = form.get('caption');
          if (typeof formCamera === 'string') {
            const c = parseCameraView(formCamera);
            if (!c) return jsonResponse({ error: 'Invalid cameraView' }, 400);
            cameraView = c;
          }
          if (typeof formScope === 'string') {
            const s = parseFeedScope(formScope);
            if (!s) return jsonResponse({ error: 'Invalid scope' }, 400);
            scope = s;
          }
          if (typeof formCaption === 'string') {
            const c = parseCaption(formCaption);
            if (!c.ok) return jsonResponse({ error: 'Invalid caption' }, 400);
            caption = c.value;
          }
          const encVer = Number(form.get('encryptionVersion') ?? 1);
          if (encVer === 2) {
            encryptionVersion = 2;
            keyEpoch = Number(form.get('keyEpoch') ?? 0);
            mediaNonce = parseOptionalStr(form.get('mediaNonce'), 128);
            mediaAuthTag = parseOptionalStr(form.get('mediaAuthTag'), 128);
            captionCiphertext = parseOptionalStr(form.get('captionCiphertext'), 1024);
            captionNonce = parseOptionalStr(form.get('captionNonce'), 128);
            captionAuthTag = parseOptionalStr(form.get('captionAuthTag'), 128);
            caption = null;
          }
        } catch {
          return jsonResponse({ error: 'Invalid multipart form data' }, 400);
        }
      } else {
        bytes = await readBoundedBytes(reqObj, MAX_FLICK_BYTES);
        if (!bytes) {
          return jsonResponse({ error: 'File is empty or too large' }, 413);
        }
      }

      const r2Key = `flicks/${profileId}/${id}`;
      await env.MEDIA.put(r2Key, bytes, {
        httpMetadata: { contentType: mimeType },
      });
    }

    if (
      encryptionVersion === 2 &&
      (!Number.isInteger(keyEpoch) || keyEpoch <= 0 || !mediaNonce || !mediaAuthTag)
    ) {
      return jsonResponse({ error: 'Invalid E2EE flick metadata' }, 400);
    }

    await db
      .prepare(
        `INSERT INTO flicks (
           id,
           profile_id,
           scope,
           camera_view,
           caption,
           flick_url,
           created_at,
           encryption_version,
           key_epoch,
           media_nonce,
           media_auth_tag,
           caption_ciphertext,
           caption_nonce,
           caption_auth_tag
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        id,
        profileId,
        scope,
        cameraView,
        caption,
        flickUrl,
        createdAt,
        encryptionVersion,
        keyEpoch,
        mediaNonce,
        mediaAuthTag,
        captionCiphertext,
        captionNonce,
        captionAuthTag,
      )
      .run();

    return jsonResponse(
      {
        id,
        profileId,
        scope,
        cameraView,
        caption,
        flickUrl,
        createdAt,
        encryptionVersion,
        keyEpoch,
        mediaNonce,
        mediaAuthTag,
        captionCiphertext,
        captionNonce,
        captionAuthTag,
      },
      201,
    );
  },
);

flicksRouter.get(
  '/flicks/:id/media',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const viewerProfileId = authReq.profileId;
    const { id: flickId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const flick = await db
      .prepare('SELECT id, profile_id, camera_view, caption, flick_url, created_at FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<FlickRow>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }

    const isAuthor = flick.profile_id === viewerProfileId;
    if (!isAuthor) {
      if (flick.created_at < flickCutoffTimestamp()) {
        return jsonResponse({ error: 'Flick expired' }, 410);
      }
      const mutual = await hasMutualFollow(db, viewerProfileId, flick.profile_id);
      if (!mutual) {
        return jsonResponse({ error: 'Mutual follow required' }, 403);
      }
      const viewRow = await db
        .prepare('SELECT id FROM flick_views WHERE flick_id = ? AND viewer_id = ?')
        .bind(flickId, viewerProfileId)
        .first<{ id: string }>();
      if (viewRow != null) {
        return jsonResponse({ error: 'Flick view limit reached' }, 410);
      }
    }

    const r2Key = `flicks/${flick.profile_id}/${flick.id}`;
    const object = await env.MEDIA.get(r2Key);
    if (!object) {
      return jsonResponse({ error: 'Flick media not found' }, 404);
    }

    const headers = new Headers();
    headers.set('Content-Type', object.httpMetadata?.contentType ?? 'image/jpeg');
    headers.set('Cache-Control', 'private, max-age=300');
    return new Response(object.body, { status: 200, headers });
  },
);

flicksRouter.post(
  '/flicks/:id/view',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const viewerProfileId = authReq.profileId;
    const { id: flickId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const reqObj = request as unknown as Request;

    const flick = await db
      .prepare('SELECT id, profile_id, created_at FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id' | 'created_at'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }
    if (flick.created_at < flickCutoffTimestamp()) {
      return jsonResponse({ error: 'Flick expired' }, 410);
    }

    const mutual = await hasMutualFollow(db, viewerProfileId, flick.profile_id);
    if (!mutual) {
      return jsonResponse({ error: 'Mutual follow required' }, 403);
    }

    let reaction: string | null = null;
    const contentType = (reqObj.headers.get('content-type') ?? '').toLowerCase();
    if (contentType.includes('application/json')) {
      const parsed = await readJsonBody(reqObj);
      if (parsed.ok) {
        const body = parsed.body as Record<string, unknown>;
        const r = parseReaction(body['reaction'] ?? body['emoji']);
        if (!r.ok) return jsonResponse({ error: 'Invalid reaction' }, 400);
        reaction = r.value;
      }
    }

    const existing = await db
      .prepare('SELECT id FROM flick_views WHERE flick_id = ? AND viewer_id = ?')
      .bind(flickId, viewerProfileId)
      .first<{ id: string }>();

    if (existing) {
      return jsonResponse({ error: 'Flick view limit reached' }, 410);
    }

    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `INSERT INTO flick_views (id, flick_id, viewer_id, viewer_reaction, viewed_at)
         VALUES (?, ?, ?, ?, ?)`,
      )
      .bind(generateId(), flickId, viewerProfileId, reaction, now)
      .run();

    return jsonResponse({
      ok: true,
      reaction,
      exhausted: true,
    });
  },
);

flicksRouter.post(
  '/flicks/:id/react',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const viewerProfileId = authReq.profileId;
    const { id: flickId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const reqObj = request as unknown as Request;

    const flick = await db
      .prepare('SELECT id, profile_id, created_at FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id' | 'created_at'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }
    if (flick.created_at < flickCutoffTimestamp()) {
      return jsonResponse({ error: 'Flick expired' }, 410);
    }

    const mutual = await hasMutualFollow(db, viewerProfileId, flick.profile_id);
    if (!mutual) {
      return jsonResponse({ error: 'Mutual follow required' }, 403);
    }

    const parsed = await readJsonBody(reqObj);
    if (!parsed.ok) return parsed.response;
    const body = parsed.body as Record<string, unknown>;
    const r = parseReaction(body['reaction'] ?? body['emoji']);
    if (!r.ok || !r.value) {
      return jsonResponse({ error: 'Reaction emoji is required' }, 400);
    }

    const now = Math.floor(Date.now() / 1000);
    const existing = await db
      .prepare('SELECT id FROM flick_views WHERE flick_id = ? AND viewer_id = ?')
      .bind(flickId, viewerProfileId)
      .first<{ id: string }>();

    if (existing) {
      await db
        .prepare(
          `UPDATE flick_views
           SET viewer_reaction = ?, viewed_at = ?
           WHERE id = ?`,
        )
        .bind(r.value, now, existing.id)
        .run();
    } else {
      await db
        .prepare(
          `INSERT INTO flick_views (id, flick_id, viewer_id, viewer_reaction, viewed_at)
           VALUES (?, ?, ?, ?, ?)`,
        )
        .bind(generateId(), flickId, viewerProfileId, r.value, now)
        .run();
    }

    return jsonResponse({
      ok: true,
      reaction: r.value,
    });
  },
);

flicksRouter.patch(
  '/flicks/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: flickId } = request.params as { id: string };
    const body = (await request.json().catch(() => ({}))) as {
      caption?: unknown;
      captionCiphertext?: unknown;
      captionNonce?: unknown;
      captionAuthTag?: unknown;
      keyEpoch?: unknown;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const flick = await db
      .prepare('SELECT id, profile_id, created_at FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id' | 'created_at'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }
    if (flick.created_at < flickCutoffTimestamp()) {
      return jsonResponse({ error: 'Flick expired' }, 410);
    }
    if (flick.profile_id !== profileId) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    if (
      body.captionCiphertext !== undefined ||
      body.captionNonce !== undefined ||
      body.captionAuthTag !== undefined
    ) {
      const ct = parseOptionalStr(body.captionCiphertext, 1024);
      const nonce = parseOptionalStr(body.captionNonce, 128);
      const tag = parseOptionalStr(body.captionAuthTag, 128);
      const keyEpoch = Number(body.keyEpoch ?? 0);
      await db
        .prepare(
          `UPDATE flicks
           SET caption = NULL,
               caption_ciphertext = ?,
               caption_nonce = ?,
               caption_auth_tag = ?,
               key_epoch = CASE WHEN ? > 0 THEN ? ELSE key_epoch END
           WHERE id = ?`,
        )
        .bind(ct, nonce, tag, keyEpoch, keyEpoch, flickId)
        .run();
      return jsonResponse({ ok: true });
    }

    const rawCaption = typeof body.caption === 'string' ? body.caption.trim() : '';
    const caption = rawCaption.length > 0 ? rawCaption.slice(0, 60) : null;
    await db
      .prepare('UPDATE flicks SET caption = ? WHERE id = ?')
      .bind(caption, flickId)
      .run();

    return jsonResponse({ ok: true, caption });
  },
);

flicksRouter.delete(
  '/flicks/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: flickId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const flick = await db
      .prepare('SELECT id, profile_id, created_at FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id' | 'created_at'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }
    if (flick.created_at < flickCutoffTimestamp()) {
      return jsonResponse({ error: 'Flick expired' }, 410);
    }
    if (flick.profile_id !== profileId) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    await db.prepare('DELETE FROM flicks WHERE id = ?').bind(flickId).run();
    await env.MEDIA.delete(`flicks/${profileId}/${flickId}`).catch(() => {});

    return jsonResponse({ ok: true });
  },
);
