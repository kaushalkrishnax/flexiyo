import { IRequest, Router } from 'itty-router';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';

export const flicksRouter = Router({ base: '/api' });

const MAX_FLICK_BYTES = 10 * 1024 * 1024;
const MAX_CAPTION_LENGTH = 100;
const MAX_REACTION_LENGTH = 32;

type CameraView = 'front' | 'rear';

interface FlickQueryRow {
  id: string;
  profile_id: string;
  camera_view: CameraView;
  caption: string | null;
  flick_url: string;
  created_at: number;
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
  camera_view: CameraView;
  caption: string | null;
  flick_url: string;
  created_at: number;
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

flicksRouter.get(
  '/flicks',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const viewerProfileId = authReq.profileId;
    const db = getSqlDb(env, request as unknown as Request);

    const { results } = await db
      .prepare(
        `SELECT
           fl.id,
           fl.profile_id,
           fl.camera_view,
           fl.caption,
           fl.flick_url,
           fl.created_at,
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
         LEFT JOIN flick_views fv
           ON fv.flick_id = fl.id
          AND fv.viewer_id = ?
         WHERE fv.id IS NULL
         ORDER BY fl.created_at ASC`,
      )
      .bind(viewerProfileId, viewerProfileId, viewerProfileId)
      .all<FlickQueryRow>();

    return jsonResponse({
      flicks: results.map((row) => ({
        id: row.id,
        profileId: row.profile_id,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
        cameraView: row.camera_view,
        caption: row.caption,
        flickUrl: row.flick_url,
        createdAt: row.created_at,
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
    const db = getSqlDb(env, request as unknown as Request);

    const { results: myFlicks } = await db
      .prepare(
        `SELECT
           fl.id,
           fl.profile_id,
           fl.camera_view,
           fl.caption,
           fl.flick_url,
           fl.created_at,
           up.username,
           up.name,
           up.avatar_url
         FROM flicks fl
         INNER JOIN user_profiles up
           ON up.id = fl.profile_id
         WHERE fl.profile_id = ?
         ORDER BY fl.created_at DESC`,
      )
      .bind(profileId)
      .all<MyFlickRow>();

    const { results: reactionRows } = await db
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
      .bind(profileId, profileId)
      .all<MyFlickReactionRow>();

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
          username: row.username,
          name: row.name,
          avatarUrl: row.avatar_url,
          cameraView: row.camera_view,
          caption: row.caption,
          flickUrl: row.flick_url,
          createdAt: row.created_at,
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

    const id = generateId();
    const createdAt = Math.floor(Date.now() / 1000);
    let cameraView: CameraView = 'front';
    let caption: string | null = null;
    let flickUrl = `/api/flicks/${id}/media`;

    if (contentType.includes('application/json')) {
      const parsed = await readJsonBody(reqObj);
      if (!parsed.ok) return parsed.response;
      const body = parsed.body as Record<string, unknown>;
      const parsedCamera = parseCameraView(body['cameraView'] ?? body['camera_view'] ?? 'front');
      const parsedCaption = parseCaption(body['caption']);
      if (!parsedCamera) {
        return jsonResponse({ error: 'Invalid cameraView' }, 400);
      }
      if (!parsedCaption.ok) {
        return jsonResponse({ error: 'Invalid caption' }, 400);
      }
      cameraView = parsedCamera;
      caption = parsedCaption.value;

      const providedUrl = body['flickUrl'] ?? body['flick_url'] ?? body['r2Key'] ?? body['r2_key'];
      if (typeof providedUrl !== 'string' || providedUrl.trim().length === 0) {
        return jsonResponse({ error: 'flickUrl or r2Key is required for JSON requests' }, 400);
      }
      flickUrl = providedUrl.trim();
    } else {
      const parsedCamera = parseCameraView(url.searchParams.get('cameraView') ?? 'front');
      const parsedCaption = parseCaption(url.searchParams.get('caption'));
      if (!parsedCamera) {
        return jsonResponse({ error: 'Invalid cameraView' }, 400);
      }
      if (!parsedCaption.ok) {
        return jsonResponse({ error: 'Invalid caption' }, 400);
      }
      cameraView = parsedCamera;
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
          const formCamera = form.get('cameraView');
          const formCaption = form.get('caption');
          if (typeof formCamera === 'string') {
            const c = parseCameraView(formCamera);
            if (!c) return jsonResponse({ error: 'Invalid cameraView' }, 400);
            cameraView = c;
          }
          if (typeof formCaption === 'string') {
            const c = parseCaption(formCaption);
            if (!c.ok) return jsonResponse({ error: 'Invalid caption' }, 400);
            caption = c.value;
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

    await db
      .prepare(
        `INSERT INTO flicks (id, profile_id, camera_view, caption, flick_url, created_at)
         VALUES (?, ?, ?, ?, ?, ?)`,
      )
      .bind(id, profileId, cameraView, caption, flickUrl, createdAt)
      .run();

    return jsonResponse(
      {
        id,
        profileId,
        cameraView,
        caption,
        flickUrl,
        createdAt,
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
      .prepare('SELECT id, profile_id FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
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
      .prepare('SELECT id, profile_id FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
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
    const body = (await request.json().catch(() => ({}))) as { caption?: unknown };
    const rawCaption = typeof body.caption === 'string' ? body.caption.trim() : '';
    const caption = rawCaption.length > 0 ? rawCaption.slice(0, 60) : null;
    const db = getSqlDb(env, request as unknown as Request);

    const flick = await db
      .prepare('SELECT id, profile_id FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }
    if (flick.profile_id !== profileId) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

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
      .prepare('SELECT id, profile_id FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }
    if (flick.profile_id !== profileId) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    await db.prepare('DELETE FROM flicks WHERE id = ?').bind(flickId).run();
    await env.MEDIA.delete(`flicks/${profileId}/${flickId}`).catch(() => {});

    return jsonResponse({ ok: true });
  },
);
