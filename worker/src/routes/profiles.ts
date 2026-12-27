import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import { rateLimitMiddleware } from '../middleware/rateLimit.js';
import { checkImageSafetyWithBudget } from '../services/imageSafety.js';
import { notifyInboxes, type InboxEvent } from '../services/inbox.js';
import { sendRequestPush } from '../services/push.js';
import {
  disconnectUserDevicesInRooms,
  revokeMatchingSessions,
} from '../services/sessions.js';
import type { AuthenticatedRequest, BioLink, Env, PublicProfileDto, SelfProfileDto } from '../types.js';
import { generateId, verifyPassword } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';
import { verifyJWT } from '../utils/jwt.js';

export const profilesRouter = Router({ base: '/api' });

const USERNAME_REGEX = /^[a-z0-9._]{3,24}$/;
const MAX_PROFILE_IMAGE_BYTES = 5 * 1024 * 1024;

const PUBLIC_PROFILE_COLUMNS = `
  id,
  user_id,
  username,
  name,
  pronouns,
  bio_work,
  bio_text,
  bio_links,
  avatar_url,
  banner_url,
  posts_count,
  followers_count,
  following_count,
  based_in,
  profile_number,
  profile_type,
  is_private,
  deactivated_at,
  created_at,
  updated_at
`;

const SELF_PROFILE_COLUMNS = `
  id,
  user_id,
  username,
  name,
  pronouns,
  bio_work,
  bio_text,
  bio_links,
  avatar_url,
  banner_url,
  posts_count,
  followers_count,
  following_count,
  based_in,
  profile_number,
  profile_type,
  is_private,
  created_at,
  updated_at
`;

interface RawProfileRow {
  id: string;
  user_id?: string;
  username: string;
  name: string | null;
  pronouns: string | null;
  bio_work: string | null;
  bio_text: string | null;
  bio_links: string | null;
  avatar_url: string | null;
  banner_url: string | null;
  posts_count: number;
  followers_count: number;
  following_count: number;
  based_in: string | null;
  profile_number: number;
  profile_type?: string | null;
  is_private?: number | null;
  deactivated_at?: number | null;
  created_at: number;
  updated_at: number;
}

const PROFILE_CACHE_TTL_MS = 30_000;
const PROFILE_CACHE_MAX_ENTRIES = 500;

interface CachedProfileEntry {
  expiresAt: number;
  row: RawProfileRow;
  matesCount: number;
}

const profileCache = new Map<string, CachedProfileEntry>();

function getCachedProfile(lookupKey: string): CachedProfileEntry | null {
  const entry = profileCache.get(lookupKey);
  if (!entry) return null;
  if (Date.now() > entry.expiresAt) {
    profileCache.delete(lookupKey);
    return null;
  }
  return entry;
}

function setCachedProfile(lookupKey: string, row: RawProfileRow, matesCount: number): void {
  if (profileCache.size >= PROFILE_CACHE_MAX_ENTRIES) {
    const oldestKey = profileCache.keys().next().value;
    if (oldestKey) profileCache.delete(oldestKey);
  }
  const entry: CachedProfileEntry = {
    expiresAt: Date.now() + PROFILE_CACHE_TTL_MS,
    row,
    matesCount,
  };
  profileCache.set(lookupKey, entry);
  profileCache.set(row.id, entry);
  profileCache.set(row.username.toLowerCase(), entry);
}

function invalidateProfileCache(profileId: string, username?: string | null): void {
  profileCache.delete(profileId);
  if (username) profileCache.delete(username.toLowerCase());
}

function jsonResponse(body: unknown, status = 200, extraHeaders?: Record<string, string>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', ...extraHeaders },
  });
}

function parseJsonArray<T>(raw: string | null): T[] | null {
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as T[]) : null;
  } catch {
    return null;
  }
}

function mapPublicProfile(
  row: RawProfileRow,
  extras: {
    is_following?: boolean;
    is_followed_by?: boolean;
    is_requested?: boolean;
    mates_count?: number;
  } = {},
): PublicProfileDto {
  const rawType = row.profile_type;
  const profileType: 'user' | 'creator' | 'business' =
    rawType === 'creator' || rawType === 'business' ? rawType : 'user';
  return {
    id: row.id,
    username: row.username,
    name: row.name ?? null,
    pronouns: parseJsonArray<string>(row.pronouns),
    bio_work: row.bio_work ?? null,
    bio_text: row.bio_text ?? null,
    bio_links: parseJsonArray<BioLink>(row.bio_links),
    avatar_url: row.avatar_url ?? null,
    banner_url: row.banner_url ?? null,
    posts_count: Number(row.posts_count ?? 0),
    followers_count: Number(row.followers_count ?? 0),
    following_count: Number(row.following_count ?? 0),
    based_in: row.based_in ?? null,
    profile_number: Number(row.profile_number),
    profile_type: profileType,
    is_private: row.is_private === 1,
    created_at: Number(row.created_at),
    updated_at: Number(row.updated_at),
    ...(extras.is_following !== undefined ? { is_following: extras.is_following } : {}),
    ...(extras.is_followed_by !== undefined ? { is_followed_by: extras.is_followed_by } : {}),
    ...(extras.is_requested !== undefined ? { is_requested: extras.is_requested } : {}),
    ...(extras.mates_count !== undefined ? { mates_count: extras.mates_count } : {}),
  };
}

function mapSelfProfile(row: RawProfileRow, matesCount?: number): SelfProfileDto {
  return {
    ...mapPublicProfile(row, matesCount !== undefined ? { mates_count: matesCount } : {}),
    user_id: row.user_id ?? '',
  };
}

const bioLinkSchema = z.object({
  label: z.string().trim().min(1).max(40),
  url: z
    .string()
    .trim()
    .url()
    .max(300)
    .refine((v) => v.startsWith('https://') || v.startsWith('http://'), {
      message: 'URL must start with http:// or https://',
    }),
});

const createProfileSchema = z.object({
  username: z.string().trim().regex(USERNAME_REGEX, 'Username must be 3-24 lowercase characters (a-z, 0-9, ., _)'),
  name: z.string().trim().max(60).nullable().optional(),
  pronouns: z.array(z.string().trim().min(1).max(20)).max(5).nullable().optional(),
  bio_work: z.string().trim().max(80).nullable().optional(),
  bio_text: z.string().trim().max(500).nullable().optional(),
  bio_links: z.array(bioLinkSchema).max(5).nullable().optional(),
  based_in: z.string().trim().max(60).nullable().optional(),
});

const updateProfileSchema = createProfileSchema.partial().extend({
  profile_type: z.enum(['user', 'creator', 'business']).optional(),
  is_private: z.boolean().optional(),
});

async function getOptionalCallerUserId(request: Request, env: Env): Promise<string | null> {
  const authHeader = request.headers.get('Authorization');
  if (!authHeader?.startsWith('Bearer ')) return null;
  const token = authHeader.slice(7).trim();
  if (!token) return null;
  try {
    const payload = await verifyJWT(token, env.JWT_SECRET);
    return typeof payload?.sub === 'string' ? payload.sub : null;
  } catch {
    return null;
  }
}

async function resolveCallerProfileId(
  db: SqlDatabase,
  callerUserId: string,
  headerProfileId: string | null,
): Promise<string | null> {
  if (headerProfileId) {
    const owned = await db
      .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(headerProfileId, callerUserId)
      .first<{ id: string }>();
    if (owned) return owned.id;
    return null;
  }
  const primary = await db
    .prepare(
      'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
    )
    .bind(callerUserId)
    .first<{ id: string }>();
  return primary?.id ?? null;
}

async function getMatesCount(db: SqlDatabase, profileId: string): Promise<number> {
  const row = await db
    .prepare(
      `SELECT COUNT(*) AS cnt
       FROM followers f1
       INNER JOIN followers f2
         ON f1.follower_profile_id = f2.following_profile_id
        AND f1.following_profile_id = f2.follower_profile_id
       WHERE f1.follower_profile_id = ?`,
    )
    .bind(profileId)
    .first<{ cnt: number }>();
  return Number(row?.cnt ?? 0);
}

function isWebP(bytes: Uint8Array): boolean {
  if (bytes.length < 12) return false;
  return (
    bytes[0] === 0x52 &&
    bytes[1] === 0x49 &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x46 &&
    bytes[8] === 0x57 &&
    bytes[9] === 0x45 &&
    bytes[10] === 0x42 &&
    bytes[11] === 0x50
  );
}

async function readImageBytesFromRequest(
  request: Request,
): Promise<{ ok: true; bytes: Uint8Array } | { ok: false; response: Response }> {
  const contentType = request.headers.get('Content-Type') ?? '';
  let bytes: Uint8Array;

  if (contentType.includes('multipart/form-data')) {
    const form = await request.formData();
    const file = form.get('file');
    if (!file || typeof file === 'string') {
      return { ok: false, response: jsonResponse({ error: 'Missing file field' }, 400) };
    }
    if (file.size === 0 || file.size > MAX_PROFILE_IMAGE_BYTES) {
      return { ok: false, response: jsonResponse({ error: 'Image must be between 1 byte and 5 MB' }, 400) };
    }
    bytes = new Uint8Array(await file.arrayBuffer());
  } else {
    const buf = await request.arrayBuffer();
    if (buf.byteLength === 0 || buf.byteLength > MAX_PROFILE_IMAGE_BYTES) {
      return { ok: false, response: jsonResponse({ error: 'Image must be between 1 byte and 5 MB' }, 400) };
    }
    bytes = new Uint8Array(buf);
  }

  if (!isWebP(bytes)) {
    return { ok: false, response: jsonResponse({ error: 'Image must be WebP encoded' }, 400) };
  }

  return { ok: true, bytes };
}

function extractR2KeyFromUrl(urlStr: string | null, expectedPrefix: string): string | null {
  if (!urlStr) return null;
  const marker = `/api/profiles/media/${expectedPrefix}`;
  const idx = urlStr.indexOf(marker);
  if (idx === -1) return null;
  const raw = urlStr.slice(idx + marker.length).split('?')[0];
  const key = `${expectedPrefix}${raw}`;
  if (key.includes('..')) return null;
  return key;
}

profilesRouter.get(
  '/profiles/username-available',
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const url = new URL(request.url);
    const username = (url.searchParams.get('username') ?? '').trim();
    const excludeProfileId = (url.searchParams.get('excludeProfileId') ?? '').trim();

    if (!USERNAME_REGEX.test(username)) {
      return jsonResponse({
        available: false,
        message: 'Username must be 3-24 characters using lowercase letters, numbers, dots, or underscores.',
      });
    }

    const db = getSqlDb(env, request as unknown as Request);
    const existing = excludeProfileId
      ? await db
          .prepare(
            'SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE AND id != ? LIMIT 1',
          )
          .bind(username, excludeProfileId)
          .first<{ id: string }>()
      : await db
          .prepare('SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE LIMIT 1')
          .bind(username)
          .first<{ id: string }>();

    if (existing) {
      return jsonResponse({
        available: false,
        message: `The username @${username} is not available.`,
      });
    }

    return jsonResponse({ available: true, message: 'Username is available' });
  },
);

profilesRouter.get(
  '/profiles/media/:kind/:profileId/:filename',
  async (request: IRequest, env: Env, ctx: ExecutionContext): Promise<Response> => {
    const { kind, profileId, filename } = request.params as {
      kind: string;
      profileId: string;
      filename: string;
    };
    if (
      (kind !== 'avatars' && kind !== 'banners') ||
      !filename.endsWith('.webp') ||
      profileId.includes('..') ||
      filename.includes('..')
    ) {
      return jsonResponse({ error: 'Invalid media path' }, 400);
    }

    const cache = (caches as unknown as { default: Cache }).default;
    const cacheKey = new Request(request.url, { method: 'GET' });
    const ifNoneMatch = request.headers.get('If-None-Match');
    const cached = await cache.match(cacheKey);
    if (cached) {
      const cachedEtag = cached.headers.get('ETag');
      if (ifNoneMatch && cachedEtag && ifNoneMatch === cachedEtag) {
        return new Response(null, {
          status: 304,
          headers: {
            ETag: cachedEtag,
            'Cache-Control': 'public, max-age=31536000, immutable',
          },
        });
      }
      return cached;
    }

    const r2Key = `${kind}/${profileId}/${filename}`;
    const obj = await env.MEDIA.get(
      r2Key,
      ifNoneMatch ? { onlyIf: { etagDoesNotMatch: ifNoneMatch } } : undefined,
    );
    if (!obj) {
      return jsonResponse({ error: 'Media not found' }, 404);
    }

    const etag = obj.httpEtag;
    const cacheControl = 'public, max-age=31536000, immutable';
    if (!('body' in obj) || !obj.body) {
      return new Response(null, {
        status: 304,
        headers: {
          ETag: etag,
          'Cache-Control': cacheControl,
        },
      });
    }

    const response = new Response(obj.body, {
      status: 200,
      headers: {
        'Content-Type': obj.httpMetadata?.contentType ?? 'image/webp',
        'Content-Length': String(obj.size),
        ETag: etag,
        'Cache-Control': cacheControl,
      },
    });
    ctx.waitUntil(cache.put(cacheKey, response.clone()));
    return response;
  },
);

profilesRouter.get(
  '/users/me/profiles',
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);

    const rs = await db
      .prepare(
        `SELECT ${SELF_PROFILE_COLUMNS}
         FROM user_profiles
         WHERE user_id = ?
         ORDER BY profile_number ASC`,
      )
      .bind(authReq.user.sub)
      .all<RawProfileRow>();

    const rows = rs.results ?? [];
    const profiles = await Promise.all(
      rows.map(async (row) => {
        const matesCount = await getMatesCount(db, row.id);
        return mapSelfProfile(row, matesCount);
      }),
    );

    return jsonResponse({ profiles });
  },
);

profilesRouter.post(
  '/users/me/profiles',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const parsed = createProfileSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return jsonResponse(
        { error: 'Validation failed', details: parsed.error.flatten() },
        400,
      );
    }

    const db = getSqlDb(env, request as unknown as Request);
    const data = parsed.data;

    const quotaRow = await db
      .prepare(
        `SELECT
           u.email AS email,
           (SELECT COUNT(*) FROM user_profiles up WHERE up.user_id = u.id) AS profile_count
         FROM users u
         WHERE u.id = ?
         LIMIT 1`,
      )
      .bind(authReq.user.sub)
      .first<{ email: string | null; profile_count: number }>();

    if (!quotaRow) {
      return jsonResponse({ error: 'Account not found' }, 404);
    }
    const hasEmail = Boolean(quotaRow.email && quotaRow.email.trim().length > 0);
    const maxProfiles = hasEmail ? 3 : 1;
    if (quotaRow.profile_count >= maxProfiles) {
      return jsonResponse(
        {
          error: hasEmail
            ? 'Maximum of 3 profiles per verified account reached'
            : 'Verify your primary email to create up to 3 profiles',
          code: 'PROFILE_QUOTA_EXCEEDED',
          maxProfiles,
        },
        403,
      );
    }

    const existing = await db
      .prepare('SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE LIMIT 1')
      .bind(data.username)
      .first<{ id: string }>();

    if (existing) {
      return jsonResponse({ error: 'Username already taken' }, 409);
    }

    const profileId = generateId();
    const now = Math.floor(Date.now() / 1000);
    const pronounsJson = data.pronouns ? JSON.stringify(data.pronouns) : null;
    const bioLinksJson = data.bio_links ? JSON.stringify(data.bio_links) : null;

    const inserted = await db
      .prepare(
        `INSERT INTO user_profiles (
           id, user_id, username, name, pronouns, bio_work,
           bio_text, bio_links, based_in, profile_number,
           created_at, updated_at
         )
         VALUES (
           ?, ?, ?, ?, ?, ?,
           ?, ?, ?,
           COALESCE((SELECT MAX(profile_number) FROM user_profiles WHERE user_id = ?), 0) + 1,
           ?, ?
         )
         RETURNING ${SELF_PROFILE_COLUMNS}`,
      )
      .bind(
        profileId,
        authReq.user.sub,
        data.username,
        data.name ?? null,
        pronounsJson,
        data.bio_work ?? null,
        data.bio_text ?? null,
        bioLinksJson,
        data.based_in ?? null,
        authReq.user.sub,
        now,
        now,
      )
      .first<RawProfileRow>();

    if (!inserted) {
      return jsonResponse({ error: 'Failed to create profile' }, 500);
    }

    return jsonResponse(mapSelfProfile(inserted, 0), 201);
  },
);

profilesRouter.get(
  '/profiles/:profileId',
  async (request: IRequest, env: Env): Promise<Response> => {
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);
    const cacheKey = profileId.toLowerCase();
    const cached = getCachedProfile(profileId) ?? getCachedProfile(cacheKey);

    const callerUserIdPromise = getOptionalCallerUserId(request as unknown as Request, env);

    let row: RawProfileRow | null = cached?.row ?? null;
    let matesCount: number | null = cached ? cached.matesCount : null;

    if (!row) {
      row = await db
        .prepare(
          `SELECT ${PUBLIC_PROFILE_COLUMNS}
           FROM user_profiles
           WHERE id = ? OR username = ? COLLATE NOCASE OR (user_id = ? AND profile_number = 1)
           ORDER BY CASE
             WHEN id = ? THEN 0
             WHEN username = ? COLLATE NOCASE THEN 1
             ELSE 2
           END
           LIMIT 1`,
        )
        .bind(profileId, profileId, profileId, profileId, profileId)
        .first<RawProfileRow>();
    }

    if (!row) {
      return jsonResponse({ error: 'Profile not found' }, 404);
    }

    const resolvedProfileId = row.id;
    const callerUserId = await callerUserIdPromise;
    let callerProfileId: string | null = null;
    let isFollowing = false;
    let isFollowedBy = false;
    let isRequested = false;

    const matesPromise =
      matesCount !== null ? Promise.resolve(matesCount) : getMatesCount(db, resolvedProfileId);

    if (callerUserId) {
      callerProfileId = await resolveCallerProfileId(
        db,
        callerUserId,
        request.headers.get('X-Profile-Id'),
      );
      if (callerProfileId && callerProfileId !== resolvedProfileId) {
        const [relResults, resolvedMates] = await Promise.all([
          db.batch([
            db
              .prepare(
                'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
              )
              .bind(callerProfileId, resolvedProfileId),
            db
              .prepare(
                'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
              )
              .bind(resolvedProfileId, callerProfileId),
            db
              .prepare(
                `SELECT 1 AS ok FROM pending_requests
                 WHERE sender_id = ? AND receiver_id = ? AND type = 'follow' AND is_declined = 0
                 LIMIT 1`,
              )
              .bind(callerProfileId, resolvedProfileId),
          ]),
          matesPromise,
        ]);
        matesCount = resolvedMates;
        isFollowing = Boolean(relResults[0]?.results?.length);
        isFollowedBy = Boolean(relResults[1]?.results?.length);
        isRequested = !isFollowing && Boolean(relResults[2]?.results?.length);
      } else {
        matesCount = await matesPromise;
      }
    } else {
      matesCount = await matesPromise;
    }

    if (!cached) {
      setCachedProfile(cacheKey, row, matesCount);
    }

    const isOwn = callerProfileId === resolvedProfileId;
    const isDeactivated = row.deactivated_at != null;
    let isBlocked = false;
    if (!isOwn && callerUserId && row.user_id) {
      const blockedRow = await db
        .prepare(
          `SELECT 1 AS ok FROM user_blocks
           WHERE (blocker_id = ? AND blocked_id = ?)
              OR (blocker_id = ? AND blocked_id = ?)
           LIMIT 1`,
        )
        .bind(callerUserId, row.user_id, row.user_id, callerUserId)
        .first<{ ok: number }>();
      isBlocked = Boolean(blockedRow);
    }
    const isAvailable = !(isDeactivated || isBlocked);
    if (!isOwn && !isAvailable) {
      return jsonResponse({ id: row.id, is_available: false }, 200);
    }

    const canViewFollowLists = Boolean(callerProfileId) && (!Boolean(row.is_private) || isOwn || isFollowing);

    type MiniProfileRow = {
      id: string;
      username: string;
      name: string | null;
      avatar_url: string | null;
      is_following: number;
    };
    type SuggestedRow = {
      id: string;
      username: string;
      name: string | null;
      avatar_url: string | null;
      mutual_count: number;
    };

    let initialFollowers: Record<string, unknown>[] = [];
    let initialFollowing: Record<string, unknown>[] = [];
    let suggestedProfiles: Record<string, unknown>[] = [];

    if (canViewFollowLists && callerProfileId) {
      const batchRs = await db.batch([
        db
          .prepare(
            `SELECT p.id, p.username, p.name, p.avatar_url,
                    EXISTS (SELECT 1 FROM followers cf WHERE cf.follower_profile_id = ? AND cf.following_profile_id = p.id) AS is_following
             FROM user_profiles p
             INNER JOIN followers f ON f.follower_profile_id = p.id
             WHERE f.following_profile_id = ? AND p.deactivated_at IS NULL
             ORDER BY f.created_at DESC, p.id DESC
             LIMIT 5`,
          )
          .bind(callerProfileId, resolvedProfileId),
        db
          .prepare(
            `SELECT p.id, p.username, p.name, p.avatar_url,
                    EXISTS (SELECT 1 FROM followers cf WHERE cf.follower_profile_id = ? AND cf.following_profile_id = p.id) AS is_following
             FROM user_profiles p
             INNER JOIN followers f ON f.following_profile_id = p.id
             WHERE f.follower_profile_id = ? AND p.deactivated_at IS NULL
             ORDER BY f.created_at DESC, p.id DESC
             LIMIT 5`,
          )
          .bind(callerProfileId, resolvedProfileId),
        db
          .prepare(
            `SELECT p.id, p.username, p.name, p.avatar_url,
                    (SELECT COUNT(*) FROM followers mf
                     INNER JOIN followers cf ON cf.following_profile_id = mf.follower_profile_id AND cf.follower_profile_id = ?
                     WHERE mf.following_profile_id = p.id) AS mutual_count
             FROM user_profiles p
             WHERE p.id <> ?
               AND p.id <> ?
               AND p.deactivated_at IS NULL
               AND NOT EXISTS (SELECT 1 FROM followers ef WHERE ef.follower_profile_id = ? AND ef.following_profile_id = p.id)
               AND NOT EXISTS (SELECT 1 FROM pending_requests pr WHERE pr.sender_id = ? AND pr.receiver_id = p.id AND pr.type = 'follow' AND pr.is_declined = 0)
               AND (
                 EXISTS (SELECT 1 FROM followers f1 WHERE f1.following_profile_id = ? AND f1.follower_profile_id = p.id)
                 OR EXISTS (SELECT 1 FROM followers f2 WHERE f2.follower_profile_id = ? AND f2.following_profile_id = p.id)
               )
             ORDER BY mutual_count DESC, RANDOM()
             LIMIT 10`,
          )
          .bind(
            callerProfileId,
            callerProfileId,
            resolvedProfileId,
            callerProfileId,
            callerProfileId,
            resolvedProfileId,
            resolvedProfileId,
          ),
      ]);

      initialFollowers = ((batchRs[0]?.results ?? []) as MiniProfileRow[]).map((r) => ({
        id: r.id,
        username: r.username,
        name: r.name ?? null,
        avatar_url: r.avatar_url ?? null,
        is_following: r.is_following === 1,
      }));
      initialFollowing = ((batchRs[1]?.results ?? []) as MiniProfileRow[]).map((r) => ({
        id: r.id,
        username: r.username,
        name: r.name ?? null,
        avatar_url: r.avatar_url ?? null,
        is_following: r.is_following === 1,
      }));
      const suggestedRows = (batchRs[2]?.results ?? []) as SuggestedRow[];
      const seenSuggested = new Set<string>(suggestedRows.map((s) => s.id));
      suggestedProfiles = suggestedRows.map((s) => ({
        id: s.id,
        username: s.username,
        name: s.name ?? null,
        avatar_url: s.avatar_url ?? null,
        mutual_count: Number(s.mutual_count ?? 0),
      }));

      if (suggestedProfiles.length < 10) {
        const remaining = 10 - suggestedProfiles.length;
        const fallbackRs = await db
          .prepare(
            `SELECT p.id, p.username, p.name, p.avatar_url,
                    (SELECT COUNT(*) FROM followers mf
                     INNER JOIN followers cf ON cf.following_profile_id = mf.follower_profile_id AND cf.follower_profile_id = ?
                     WHERE mf.following_profile_id = p.id) AS mutual_count
             FROM user_profiles p
             WHERE p.id <> ?
               AND p.id <> ?
               AND p.deactivated_at IS NULL
               AND NOT EXISTS (SELECT 1 FROM followers ef WHERE ef.follower_profile_id = ? AND ef.following_profile_id = p.id)
               AND NOT EXISTS (SELECT 1 FROM pending_requests pr WHERE pr.sender_id = ? AND pr.receiver_id = p.id AND pr.type = 'follow' AND pr.is_declined = 0)
             ORDER BY mutual_count DESC, RANDOM()
             LIMIT ?`,
          )
          .bind(
            callerProfileId,
            callerProfileId,
            resolvedProfileId,
            callerProfileId,
            callerProfileId,
            remaining + 10,
          )
          .all<SuggestedRow>();

        for (const s of fallbackRs.results ?? []) {
          if (suggestedProfiles.length >= 10) break;
          if (seenSuggested.has(s.id)) continue;
          seenSuggested.add(s.id);
          suggestedProfiles.push({
            id: s.id,
            username: s.username,
            name: s.name ?? null,
            avatar_url: s.avatar_url ?? null,
            mutual_count: Number(s.mutual_count ?? 0),
          });
        }
      }
    }

    return jsonResponse(
      {
        ...mapPublicProfile(row, {
          is_following: isFollowing,
          is_followed_by: isFollowedBy,
          is_requested: isRequested,
          mates_count: matesCount,
        }),
        is_available: isAvailable,
        can_view_follow_lists: canViewFollowLists,
        ...(canViewFollowLists
          ? {
              initial_followers: initialFollowers,
              initial_following: initialFollowing,
              suggested_profiles: suggestedProfiles,
            }
          : {}),
      },
      200,
      callerUserId
        ? undefined
        : { 'Cache-Control': 'public, max-age=30, stale-while-revalidate=60' },
    );
  },
);

profilesRouter.patch(
  '/profiles/:profileId',
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const owner = await db
      .prepare('SELECT id, user_id FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string }>();

    if (!owner) return jsonResponse({ error: 'Profile not found' }, 404);
    if (owner.user_id !== authReq.user.sub) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const parsed = updateProfileSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return jsonResponse(
        { error: 'Validation failed', details: parsed.error.flatten() },
        400,
      );
    }

    const data = parsed.data;
    if (data.username !== undefined) {
      const conflict = await db
        .prepare(
          'SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE AND id != ? LIMIT 1',
        )
        .bind(data.username, profileId)
        .first<{ id: string }>();
      if (conflict) {
        return jsonResponse({ error: 'Username already taken' }, 409);
      }
    }

    const setClauses: string[] = [];
    const args: unknown[] = [];

    if (data.username !== undefined) {
      setClauses.push('username = ?');
      args.push(data.username);
    }
    if (data.name !== undefined) {
      setClauses.push('name = ?');
      args.push(data.name);
    }
    if (data.pronouns !== undefined) {
      setClauses.push('pronouns = ?');
      args.push(data.pronouns ? JSON.stringify(data.pronouns) : null);
    }
    if (data.bio_work !== undefined) {
      setClauses.push('bio_work = ?');
      args.push(data.bio_work);
    }
    if (data.bio_text !== undefined) {
      setClauses.push('bio_text = ?');
      args.push(data.bio_text);
    }
    if (data.bio_links !== undefined) {
      setClauses.push('bio_links = ?');
      args.push(data.bio_links ? JSON.stringify(data.bio_links) : null);
    }
    if (data.based_in !== undefined) {
      setClauses.push('based_in = ?');
      args.push(data.based_in);
    }
    if (data.profile_type !== undefined) {
      setClauses.push('profile_type = ?');
      args.push(data.profile_type);
    }
    if (data.is_private !== undefined) {
      setClauses.push('is_private = ?');
      args.push(data.is_private ? 1 : 0);
    }

    const now = Math.floor(Date.now() / 1000);
    setClauses.push('updated_at = ?');
    args.push(now, profileId);

    const updated = await db
      .prepare(
        `UPDATE user_profiles
         SET ${setClauses.join(', ')}
         WHERE id = ?
         RETURNING ${PUBLIC_PROFILE_COLUMNS}`,
      )
      .bind(...args)
      .first<RawProfileRow>();

    if (!updated) {
      return jsonResponse({ error: 'Profile not found' }, 404);
    }

    invalidateProfileCache(profileId, updated.username);
    const matesCount = await getMatesCount(db, profileId);
    return jsonResponse(mapPublicProfile(updated, { is_following: false, mates_count: matesCount }));
  },
);

async function handleProfileImageUpload(
  request: IRequest,
  env: Env,
  ctx: ExecutionContext,
  kind: 'avatars' | 'banners',
): Promise<Response> {
  const authReq = request as unknown as AuthenticatedRequest;
  const { profileId } = request.params as { profileId: string };
  const db = getSqlDb(env, request as unknown as Request);

  const existing = await db
    .prepare('SELECT id, user_id, avatar_url, banner_url FROM user_profiles WHERE id = ? LIMIT 1')
    .bind(profileId)
    .first<{
      id: string;
      user_id: string;
      avatar_url: string | null;
      banner_url: string | null;
    }>();

  if (!existing) return jsonResponse({ error: 'Profile not found' }, 404);
  if (existing.user_id !== authReq.user.sub) {
    return jsonResponse({ error: 'Forbidden' }, 403);
  }

  const imageResult = await readImageBytesFromRequest(request as unknown as Request);
  if (!imageResult.ok) return imageResult.response;

  const safety = await checkImageSafetyWithBudget(
    env,
    db,
    authReq.user.sub,
    imageResult.bytes,
    'image/webp',
    kind === 'avatars' ? 'profile avatar image' : 'profile banner image',
  );
  if (!safety.ok) {
    return jsonResponse({ error: safety.error }, safety.status);
  }

  const ts = Date.now();
  const r2Key = `${kind}/${profileId}/${ts}.webp`;
  await env.MEDIA.put(r2Key, imageResult.bytes, {
    httpMetadata: { contentType: 'image/webp' },
  });

  const previousUrl = kind === 'avatars' ? existing.avatar_url : existing.banner_url;
  const oldKey = extractR2KeyFromUrl(previousUrl, `${kind}/${profileId}/`);
  if (oldKey && oldKey !== r2Key) {
    ctx.waitUntil(
      env.MEDIA.delete(oldKey).catch((error) => {
        console.error('Failed to delete previous profile image from R2:', error);
      }),
    );
  }

  const origin = new URL(request.url).origin;
  const assetUrl = `${origin}/api/profiles/media/${r2Key}?v=${ts}`;
  const column = kind === 'avatars' ? 'avatar_url' : 'banner_url';
  const now = Math.floor(Date.now() / 1000);

  const updated = await db
    .prepare(
      `UPDATE user_profiles
       SET ${column} = ?, updated_at = ?
       WHERE id = ?
       RETURNING ${PUBLIC_PROFILE_COLUMNS}`,
    )
    .bind(assetUrl, now, profileId)
    .first<RawProfileRow>();

  if (!updated) {
    return jsonResponse({ error: 'Profile not found' }, 404);
  }

  invalidateProfileCache(profileId, updated.username);
  const matesCount = await getMatesCount(db, profileId);
  return jsonResponse({
    profile: mapPublicProfile(updated, { is_following: false, mates_count: matesCount }),
    url: assetUrl,
  });
}

async function handleProfileImageDelete(
  request: IRequest,
  env: Env,
  ctx: ExecutionContext,
  kind: 'avatars' | 'banners',
): Promise<Response> {
  const authReq = request as unknown as AuthenticatedRequest;
  const { profileId } = request.params as { profileId: string };
  const db = getSqlDb(env, request as unknown as Request);
  const existing = await db
    .prepare('SELECT id, user_id, username, avatar_url, banner_url FROM user_profiles WHERE id = ? LIMIT 1')
    .bind(profileId)
    .first<{
      id: string;
      user_id: string;
      username: string;
      avatar_url: string | null;
      banner_url: string | null;
    }>();

  if (!existing) return jsonResponse({ error: 'Profile not found' }, 404);
  if (existing.user_id !== authReq.user.sub) {
    return jsonResponse({ error: 'Forbidden' }, 403);
  }

  const column = kind === 'avatars' ? 'avatar_url' : 'banner_url';
  const previousUrl = kind === 'avatars' ? existing.avatar_url : existing.banner_url;
  const now = Math.floor(Date.now() / 1000);
  const updated = await db
    .prepare(
      `UPDATE user_profiles
       SET ${column} = NULL, updated_at = ?
       WHERE id = ?
       RETURNING ${PUBLIC_PROFILE_COLUMNS}`,
    )
    .bind(now, profileId)
    .first<RawProfileRow>();

  if (!updated) {
    return jsonResponse({ error: 'Profile not found' }, 404);
  }

  const oldKey = extractR2KeyFromUrl(previousUrl, `${kind}/${profileId}/`);
  if (oldKey) {
    ctx.waitUntil(
      env.MEDIA.delete(oldKey).catch((error) => {
        console.error('Failed to delete profile image from R2:', error);
      }),
    );
  }

  invalidateProfileCache(profileId, updated.username);
  const matesCount = await getMatesCount(db, profileId);
  return jsonResponse({
    profile: mapPublicProfile(updated, { is_following: false, mates_count: matesCount }),
  });
}

profilesRouter.post(
  '/profiles/:profileId/avatar',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  (req: IRequest, env: Env, ctx: ExecutionContext) => handleProfileImageUpload(req, env, ctx, 'avatars'),
);

profilesRouter.post(
  '/profiles/:profileId/banner',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  (req: IRequest, env: Env, ctx: ExecutionContext) => handleProfileImageUpload(req, env, ctx, 'banners'),
);

profilesRouter.delete(
  '/profiles/:profileId/avatar',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  (req: IRequest, env: Env, ctx: ExecutionContext) => handleProfileImageDelete(req, env, ctx, 'avatars'),
);

profilesRouter.delete(
  '/profiles/:profileId/banner',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  (req: IRequest, env: Env, ctx: ExecutionContext) => handleProfileImageDelete(req, env, ctx, 'banners'),
);

async function handleFollowChange(
  request: IRequest,
  env: Env,
  follow: boolean,
): Promise<Response> {
  const authReq = request as unknown as AuthenticatedRequest;
  const { profileId: targetProfileId } = request.params as { profileId: string };
  const callerProfileId = request.headers.get('X-Profile-Id')?.trim();

  if (!callerProfileId) {
    return jsonResponse({ error: 'X-Profile-Id header is required' }, 400);
  }

  const db = getSqlDb(env, request as unknown as Request);
  const callerRow = await db
    .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
    .bind(callerProfileId, authReq.user.sub)
    .first<{ id: string }>();

  if (!callerRow) {
    return jsonResponse({ error: 'Invalid or unauthorized X-Profile-Id' }, 403);
  }

  if (callerProfileId === targetProfileId) {
    return jsonResponse({ error: 'Cannot follow yourself' }, 400);
  }

  const targetRow = await db
    .prepare('SELECT id, is_private FROM user_profiles WHERE id = ? LIMIT 1')
    .bind(targetProfileId)
    .first<{ id: string; is_private: number }>();

  if (!targetRow) {
    return jsonResponse({ error: 'Profile not found' }, 404);
  }

  let isFollowing = follow;
  let isRequested = false;

  if (follow) {
    const alreadyFollowing = await db
      .prepare(
        'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
      )
      .bind(callerProfileId, targetProfileId)
      .first<{ ok: number }>();

    if (!alreadyFollowing && targetRow.is_private === 1) {
      const requestId = generateId();
      const now = Math.floor(Date.now() / 1000);
      await db
        .prepare(
          `INSERT INTO pending_requests
             (id, sender_id, receiver_id, type, content, is_approved, is_declined, created_at)
           VALUES (?, ?, ?, 'follow', NULL, 0, 0, ?)
           ON CONFLICT(sender_id, receiver_id, type) DO UPDATE SET
             is_approved = 0,
             is_declined = 0,
             created_at = excluded.created_at`,
        )
        .bind(requestId, callerProfileId, targetProfileId, now)
        .run();
      await sendRequestPush(env, {
        senderProfileId: callerProfileId,
        receiverProfileId: targetProfileId,
        requestId,
        requestType: 'follow',
      });
      isFollowing = false;
      isRequested = true;
    } else {
      await db
        .prepare(
          'INSERT OR IGNORE INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)',
        )
        .bind(callerProfileId, targetProfileId)
        .run();
    }
  } else {
    await db.batch([
      db
        .prepare(
          'DELETE FROM followers WHERE follower_profile_id = ? AND following_profile_id = ?',
        )
        .bind(callerProfileId, targetProfileId),
      db
        .prepare(
          `DELETE FROM pending_requests
           WHERE sender_id = ? AND receiver_id = ? AND type = 'follow'`,
        )
        .bind(callerProfileId, targetProfileId),
    ]);
  }

  invalidateProfileCache(targetProfileId);
  invalidateProfileCache(callerProfileId);

  const [updated, matesCount] = await Promise.all([
    db
      .prepare('SELECT followers_count, following_count FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(targetProfileId)
      .first<{ followers_count: number; following_count: number }>(),
    getMatesCount(db, targetProfileId),
  ]);

  return jsonResponse({
    is_following: isFollowing,
    is_requested: isRequested,
    followers_count: Number(updated?.followers_count ?? 0),
    following_count: Number(updated?.following_count ?? 0),
    mates_count: matesCount,
  });
}

profilesRouter.post(
  '/profiles/:profileId/follow',
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  (req: IRequest, env: Env) => handleFollowChange(req, env, true),
);

profilesRouter.delete(
  '/profiles/:profileId/follow',
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  (req: IRequest, env: Env) => handleFollowChange(req, env, false),
);

profilesRouter.delete(
  '/profiles/:profileId/follower',
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId: followerProfileId } = request.params as { profileId: string };
    const callerProfileId = request.headers.get('X-Profile-Id')?.trim();

    if (!callerProfileId) {
      return jsonResponse({ error: 'X-Profile-Id header is required' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const callerRow = await db
      .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(callerProfileId, authReq.user.sub)
      .first<{ id: string }>();
    if (!callerRow) {
      return jsonResponse({ error: 'Invalid or unauthorized X-Profile-Id' }, 403);
    }

    await db
      .prepare(
        'DELETE FROM followers WHERE follower_profile_id = ? AND following_profile_id = ?',
      )
      .bind(followerProfileId, callerProfileId)
      .run();

    return jsonResponse({ removed: true, is_followed_by: false });
  },
);

async function listFollowRelation(
  request: IRequest,
  env: Env,
  mode: 'followers' | 'following' | 'mates',
): Promise<Response> {
  const { profileId } = request.params as { profileId: string };
  const url = new URL(request.url);
  const rawLimit = parseInt(url.searchParams.get('limit') ?? '10', 10);
  const limit = Number.isFinite(rawLimit) ? Math.min(Math.max(rawLimit, 1), 50) : 10;
  const cursorRaw = url.searchParams.get('cursor');

  let cursorCreatedAt: number | null = null;
  let cursorId: string | null = null;
  if (cursorRaw) {
    const parts = cursorRaw.split(':');
    const ts = Number(parts[0]);
    if (Number.isFinite(ts) && parts[1]) {
      cursorCreatedAt = ts;
      cursorId = parts[1];
    }
  }

  const db = getSqlDb(env, request as unknown as Request);
  const callerUserId = await getOptionalCallerUserId(request as unknown as Request, env);
  const callerProfileId = callerUserId
    ? await resolveCallerProfileId(db, callerUserId, request.headers.get('X-Profile-Id'))
    : null;

  if (!callerProfileId) {
    return jsonResponse({ error: 'Authentication required' }, 401);
  }

  const targetRow = await db
    .prepare('SELECT is_private FROM user_profiles WHERE id = ? LIMIT 1')
    .bind(profileId)
    .first<{ is_private: number }>();
  if (!targetRow) {
    return jsonResponse({ error: 'Profile not found' }, 404);
  }
  if (targetRow.is_private === 1 && callerProfileId !== profileId) {
    const followsTarget = await db
      .prepare('SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1')
      .bind(callerProfileId, profileId)
      .first();
    if (!followsTarget) {
      return jsonResponse({ error: 'Follow this private account to see their lists' }, 403);
    }
  }

  const isFollowingExpr = callerProfileId
    ? `EXISTS (SELECT 1 FROM followers cf WHERE cf.follower_profile_id = ? AND cf.following_profile_id = p.id)`
    : '0';

  const binds: unknown[] = [];
  if (callerProfileId) binds.push(callerProfileId);

  let joinClause = '';
  let whereClause = '';
  let orderTs = 'f.created_at';

  if (mode === 'followers') {
    joinClause = 'INNER JOIN followers f ON f.follower_profile_id = p.id';
    whereClause = 'f.following_profile_id = ?';
    binds.push(profileId);
  } else if (mode === 'following') {
    joinClause = 'INNER JOIN followers f ON f.following_profile_id = p.id';
    whereClause = 'f.follower_profile_id = ?';
    binds.push(profileId);
  } else {
    joinClause = `
      INNER JOIN followers f ON f.follower_profile_id = p.id AND f.following_profile_id = ?
      INNER JOIN followers f2 ON f2.follower_profile_id = ? AND f2.following_profile_id = p.id`;
    whereClause = '1 = 1';
    binds.push(profileId, profileId);
  }

  if (cursorCreatedAt !== null && cursorId !== null) {
    whereClause += ` AND (${orderTs} < ? OR (${orderTs} = ? AND p.id < ?))`;
    binds.push(cursorCreatedAt, cursorCreatedAt, cursorId);
  }

  binds.push(limit + 1);

  const sql = `
    SELECT
      p.id,
      p.username,
      p.name,
      p.bio_work,
      p.avatar_url,
      ${orderTs} AS rel_created_at,
      ${isFollowingExpr} AS is_following
    FROM user_profiles p
    ${joinClause}
    WHERE ${whereClause}
    ORDER BY ${orderTs} DESC, p.id DESC
    LIMIT ?`;

  const rs = await db.prepare(sql).bind(...binds).all<{
    id: string;
    username: string;
    name: string | null;
    bio_work: string | null;
    avatar_url: string | null;
    rel_created_at: number;
    is_following: number;
  }>();

  const rows = rs.results ?? [];
  const hasMore = rows.length > limit;
  const page = hasMore ? rows.slice(0, limit) : rows;
  const last = page[page.length - 1];
  const nextCursor = hasMore && last ? `${last.rel_created_at}:${last.id}` : null;

  return jsonResponse({
    profiles: page.map((r) => ({
      id: r.id,
      username: r.username,
      name: r.name ?? null,
      bio_work: r.bio_work ?? null,
      avatar_url: r.avatar_url ?? null,
      is_following: r.is_following === 1,
    })),
    next_cursor: nextCursor,
  });
}

profilesRouter.get(
  '/profiles/:profileId/followers',
  (req: IRequest, env: Env) => listFollowRelation(req, env, 'followers'),
);

profilesRouter.get(
  '/profiles/:profileId/following',
  (req: IRequest, env: Env) => listFollowRelation(req, env, 'following'),
);

profilesRouter.get(
  '/profiles/:profileId/mates',
  (req: IRequest, env: Env) => listFollowRelation(req, env, 'mates'),
);

async function resolveSessionIdForMount(
  db: SqlDatabase,
  userId: string,
  request: Request,
  explicitSessionId?: number,
): Promise<number | null> {
  if (explicitSessionId && Number.isInteger(explicitSessionId) && explicitSessionId > 0) {
    const row = await db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE id = ? AND user_id = ? AND status = 'active' AND revoked_at IS NULL
         LIMIT 1`,
      )
      .bind(explicitSessionId, userId)
      .first<{ id: number }>();
    return row?.id ?? null;
  }

  const installationId = request.headers.get('X-Installation-Id')?.trim();
  if (installationId) {
    const row = await db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id = ? AND installation_id = ? AND status = 'active' AND revoked_at IS NULL
         LIMIT 1`,
      )
      .bind(userId, installationId)
      .first<{ id: number }>();
    if (row) return row.id;
  }

  const latest = await db
    .prepare(
      `SELECT id FROM user_sessions
       WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
       ORDER BY created_at DESC LIMIT 1`,
    )
    .bind(userId)
    .first<{ id: number }>();
  return latest?.id ?? null;
}

profilesRouter.post(
  '/profiles/:profileId/mount',
  rateLimitMiddleware({ limit: 30, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const profile = await db
      .prepare('SELECT id, user_id, deactivated_at FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; deactivated_at: number | null }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const bodyResult = await readJsonBody(request as unknown as Request);
    const body = bodyResult.ok ? (bodyResult.body as { session_id?: number }) : {};
    const sessionId = await resolveSessionIdForMount(
      db,
      authReq.user.sub,
      request as unknown as Request,
      body.session_id,
    );
    if (!sessionId) return jsonResponse({ error: 'Active session not found' }, 404);

    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `INSERT INTO device_profile_mounts (session_id, profile_id, mounted_at)
         VALUES (?, ?, ?)
         ON CONFLICT(session_id, profile_id) DO UPDATE SET mounted_at = excluded.mounted_at`,
      )
      .bind(sessionId, profileId, now)
      .run();

    return jsonResponse({ mounted: true, profile_id: profileId, session_id: sessionId });
  },
);

profilesRouter.delete(
  '/profiles/:profileId/mount',
  rateLimitMiddleware({ limit: 30, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const profile = await db
      .prepare('SELECT id, user_id FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const url = new URL(request.url);
    const paramSessionId = url.searchParams.get('session_id');
    const parsedSessionId = paramSessionId ? Number(paramSessionId) : undefined;
    const sessionId = await resolveSessionIdForMount(
      db,
      authReq.user.sub,
      request as unknown as Request,
      parsedSessionId,
    );
    if (!sessionId) return jsonResponse({ error: 'Active session not found' }, 404);

    await db
      .prepare('DELETE FROM device_profile_mounts WHERE session_id = ? AND profile_id = ?')
      .bind(sessionId, profileId)
      .run();

    return jsonResponse({ mounted: false, profile_id: profileId, session_id: sessionId });
  },
);

profilesRouter.post(
  '/profiles/:profileId/deactivate',
  rateLimitMiddleware({ limit: 15, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const profile = await db
      .prepare('SELECT id, user_id, username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; username: string }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const now = Math.floor(Date.now() / 1000);
    const activeSessions = await db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id = ? AND status <> 'logged_out'`,
      )
      .bind(profile.user_id)
      .all<{ id: number }>();
    const activeDeviceIds = (activeSessions.results ?? []).map((s) => s.id);

    await db
      .prepare('UPDATE user_profiles SET deactivated_at = ?, updated_at = ? WHERE id = ?')
      .bind(now, now, profileId)
      .run();
    await revokeMatchingSessions(db, profile.user_id);
    if (activeDeviceIds.length > 0) {
      await disconnectUserDevicesInRooms(env, db, profile.user_id, activeDeviceIds);
    }
    try {
      await notifyInboxes(env, [profile.user_id], () => [
        {
          type: 'session_revoked',
          profileId,
          userId: profile.user_id,
          reason: 'deactivated',
        } as unknown as InboxEvent,
      ]);
    } catch {
    }
    invalidateProfileCache(profileId, profile.username);

    return jsonResponse({ profile_id: profileId, deactivated_at: now, is_available: false });
  },
);

profilesRouter.post(
  '/profiles/:profileId/reactivate',
  rateLimitMiddleware({ limit: 15, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const profile = await db
      .prepare('SELECT id, user_id, username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; username: string }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare('UPDATE user_profiles SET deactivated_at = NULL, updated_at = ? WHERE id = ?')
      .bind(now, profileId)
      .run();
    invalidateProfileCache(profileId, profile.username);

    return jsonResponse({ profile_id: profileId, deactivated_at: null });
  },
);

profilesRouter.post(
  '/profiles/:profileId/schedule-deletion',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const profile = await db
      .prepare('SELECT id, user_id, username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; username: string }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const now = Math.floor(Date.now() / 1000);
    const scheduledAt = now + 30 * 86_400;
    await db
      .prepare('UPDATE user_profiles SET deletion_scheduled_at = ?, updated_at = ? WHERE id = ?')
      .bind(scheduledAt, now, profileId)
      .run();
    invalidateProfileCache(profileId, profile.username);

    return jsonResponse({ profile_id: profileId, deletion_scheduled_at: scheduledAt });
  },
);

profilesRouter.post(
  '/profiles/:profileId/cancel-deletion',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const db = getSqlDb(env, request as unknown as Request);

    const profile = await db
      .prepare('SELECT id, user_id, username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; username: string }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare('UPDATE user_profiles SET deletion_scheduled_at = NULL, updated_at = ? WHERE id = ?')
      .bind(now, profileId)
      .run();
    invalidateProfileCache(profileId, profile.username);

    return jsonResponse({ profile_id: profileId, deletion_scheduled_at: null });
  },
);

profilesRouter.post(
  '/profiles/:profileId/transfer',
  rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const body = bodyResult.body as {
      target_email?: string;
      password?: string;
    };
    const targetEmail = (body.target_email ?? '').trim().toLowerCase();
    const password = body.password ?? '';
    if (!targetEmail || !password) {
      return jsonResponse({ error: 'Target account email and your password are required' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const sourceAccount = await db
      .prepare('SELECT id, password_hash FROM users WHERE id = ? LIMIT 1')
      .bind(authReq.user.sub)
      .first<{ id: string; password_hash: string }>();
    if (!sourceAccount) return jsonResponse({ error: 'Account not found' }, 404);

    if (!sourceAccount.password_hash) {
      return jsonResponse({ error: 'Set an account password before transferring profiles' }, 400);
    }
    const passwordOk = await verifyPassword(password, sourceAccount.password_hash);
    if (!passwordOk) return jsonResponse({ error: 'Invalid password' }, 401);

    const profile = await db
      .prepare('SELECT id, user_id, username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; username: string }>();
    if (!profile) return jsonResponse({ error: 'Profile not found' }, 404);
    if (profile.user_id !== authReq.user.sub) return jsonResponse({ error: 'Forbidden' }, 403);

    const targetAccount = await db
      .prepare(
        `SELECT
           u.id AS id,
           u.email AS email,
           (SELECT COUNT(*) FROM user_profiles up WHERE up.user_id = u.id) AS profile_count,
           COALESCE((SELECT MAX(profile_number) FROM user_profiles up WHERE up.user_id = u.id), 0) AS max_number
         FROM users u
         WHERE lower(u.email) = ?
         LIMIT 1`,
      )
      .bind(targetEmail)
      .first<{
        id: string;
        email: string | null;
        profile_count: number;
        max_number: number;
      }>();

    if (!targetAccount) return jsonResponse({ error: 'Target account not found' }, 404);
    if (targetAccount.id === authReq.user.sub) {
      return jsonResponse({ error: 'Profile already belongs to this account' }, 400);
    }
    if (!targetAccount.email || targetAccount.email.trim().length === 0) {
      return jsonResponse({ error: 'Target account primary email must be verified' }, 403);
    }
    if (targetAccount.profile_count >= 3) {
      return jsonResponse({ error: 'Target account has reached the maximum of 3 profiles' }, 409);
    }

    const now = Math.floor(Date.now() / 1000);
    await db.batch([
      db.prepare('DELETE FROM device_profile_mounts WHERE profile_id = ?').bind(profileId),
      db
        .prepare(
          `UPDATE user_profiles
           SET user_id = ?, profile_number = ?, updated_at = ?
           WHERE id = ?`,
        )
        .bind(targetAccount.id, targetAccount.max_number + 1, now, profileId),
    ]);

    invalidateProfileCache(profileId, profile.username);
    return jsonResponse({
      transferred: true,
      profile_id: profileId,
      target_user_id: targetAccount.id,
    });
  },
);
