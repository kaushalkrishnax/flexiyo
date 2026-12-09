import { IRequest, Router } from 'itty-router';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';

export const flicksRouter = Router({ base: '/api' });

const MAX_FLICK_BYTES = 10 * 1024 * 1024;

type CameraView = 'front' | 'rear';
type FlickViewPolicy = 'once' | 'twice';

interface FlickQueryRow {
  id: string;
  profile_id: string;
  camera_view: CameraView;
  view_policy: FlickViewPolicy;
  flick_url: string;
  created_at: number;
  username: string;
  avatar_url: string | null;
  viewed_times: string | null;
}

interface FlickRow {
  id: string;
  profile_id: string;
  camera_view: CameraView;
  view_policy: FlickViewPolicy;
  flick_url: string;
  created_at: number;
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

function parseViewPolicy(raw: unknown): FlickViewPolicy | null {
  if (raw === 'once' || raw === 'twice') return raw;
  return null;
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
           fl.view_policy,
           fl.flick_url,
           fl.created_at,
           up.username,
           up.avatar_url,
           fv.view_times AS viewed_times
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
            OR (fl.view_policy = 'twice' AND fv.view_times = 'once')
         ORDER BY fl.created_at ASC`,
      )
      .bind(viewerProfileId, viewerProfileId, viewerProfileId)
      .all<FlickQueryRow>();

    return jsonResponse({
      flicks: results.map((row) => ({
        id: row.id,
        profileId: row.profile_id,
        username: row.username,
        avatarUrl: row.avatar_url,
        cameraView: row.camera_view,
        viewPolicy: row.view_policy,
        flickUrl: row.flick_url,
        viewedTimes: row.viewed_times,
        createdAt: row.created_at,
      })),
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
    let viewPolicy: FlickViewPolicy = 'once';
    let flickUrl = `/api/flicks/${id}/media`;

    if (contentType.includes('application/json')) {
      const parsed = await readJsonBody(reqObj);
      if (!parsed.ok) return parsed.response;
      const body = parsed.body as Record<string, unknown>;
      const parsedCamera = parseCameraView(body['cameraView'] ?? body['camera_view'] ?? 'front');
      const parsedPolicy = parseViewPolicy(body['viewPolicy'] ?? body['view_policy'] ?? 'once');
      if (!parsedCamera || !parsedPolicy) {
        return jsonResponse({ error: 'Invalid cameraView or viewPolicy' }, 400);
      }
      cameraView = parsedCamera;
      viewPolicy = parsedPolicy;

      const providedUrl = body['flickUrl'] ?? body['flick_url'] ?? body['r2Key'] ?? body['r2_key'];
      if (typeof providedUrl !== 'string' || providedUrl.trim().length === 0) {
        return jsonResponse({ error: 'flickUrl or r2Key is required for JSON requests' }, 400);
      }
      flickUrl = providedUrl.trim();
    } else {
      const parsedCamera = parseCameraView(url.searchParams.get('cameraView') ?? 'front');
      const parsedPolicy = parseViewPolicy(url.searchParams.get('viewPolicy') ?? 'once');
      if (!parsedCamera || !parsedPolicy) {
        return jsonResponse({ error: 'Invalid cameraView or viewPolicy' }, 400);
      }
      cameraView = parsedCamera;
      viewPolicy = parsedPolicy;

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
          const formPolicy = form.get('viewPolicy');
          if (typeof formCamera === 'string') {
            const c = parseCameraView(formCamera);
            if (!c) return jsonResponse({ error: 'Invalid cameraView' }, 400);
            cameraView = c;
          }
          if (typeof formPolicy === 'string') {
            const p = parseViewPolicy(formPolicy);
            if (!p) return jsonResponse({ error: 'Invalid viewPolicy' }, 400);
            viewPolicy = p;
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
        `INSERT INTO flicks (id, profile_id, camera_view, view_policy, flick_url, created_at)
         VALUES (?, ?, ?, ?, ?, ?)`,
      )
      .bind(id, profileId, cameraView, viewPolicy, flickUrl, createdAt)
      .run();

    return jsonResponse(
      {
        id,
        profileId,
        cameraView,
        viewPolicy,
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
      .prepare('SELECT id, profile_id, camera_view, view_policy, flick_url, created_at FROM flicks WHERE id = ?')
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
        .prepare('SELECT view_times FROM flick_views WHERE flick_id = ? AND viewer_id = ?')
        .bind(flickId, viewerProfileId)
        .first<{ view_times: string }>();
      const exhausted =
        viewRow != null &&
        (viewRow.view_times === 'twice' || flick.view_policy === 'once');
      if (exhausted) {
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

    const flick = await db
      .prepare('SELECT id, profile_id, view_policy FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<Pick<FlickRow, 'id' | 'profile_id' | 'view_policy'>>();
    if (!flick) {
      return jsonResponse({ error: 'Flick not found' }, 404);
    }

    const mutual = await hasMutualFollow(db, viewerProfileId, flick.profile_id);
    if (!mutual) {
      return jsonResponse({ error: 'Mutual follow required' }, 403);
    }

    const existing = await db
      .prepare('SELECT id, view_times FROM flick_views WHERE flick_id = ? AND viewer_id = ?')
      .bind(flickId, viewerProfileId)
      .first<{ id: string; view_times: 'once' | 'twice' }>();

    const now = Math.floor(Date.now() / 1000);

    if (!existing) {
      await db
        .prepare(
          `INSERT INTO flick_views (id, flick_id, viewer_id, view_times, viewed_at)
           VALUES (?, ?, ?, 'once', ?)`,
        )
        .bind(generateId(), flickId, viewerProfileId, now)
        .run();

      return jsonResponse({
        ok: true,
        viewTimes: 'once',
        exhausted: flick.view_policy === 'once',
      });
    }

    if (existing.view_times === 'once' && flick.view_policy === 'twice') {
      await db
        .prepare(
          `UPDATE flick_views
           SET view_times = 'twice', viewed_at = ?
           WHERE id = ?`,
        )
        .bind(now, existing.id)
        .run();

      return jsonResponse({
        ok: true,
        viewTimes: 'twice',
        exhausted: true,
      });
    }

    return jsonResponse({ error: 'Flick view limit reached' }, 410);
  },
);
