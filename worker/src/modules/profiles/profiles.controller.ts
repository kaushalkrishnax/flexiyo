import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import { verifyJWT } from '../../ports/crypto.port.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { createProfileSchema, updateProfileSchema } from './profiles.dto.js';
import type { ProfilesService } from './profiles.service.js';
import { MAX_PROFILE_IMAGE_BYTES, isWebPBytes } from './profiles.types.js';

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
      return {
        ok: false,
        response: jsonResponse({ error: 'Image must be between 1 byte and 5 MB' }, 400),
      };
    }
    bytes = new Uint8Array(await file.arrayBuffer());
  } else {
    const buf = await request.arrayBuffer();
    if (buf.byteLength === 0 || buf.byteLength > MAX_PROFILE_IMAGE_BYTES) {
      return {
        ok: false,
        response: jsonResponse({ error: 'Image must be between 1 byte and 5 MB' }, 400),
      };
    }
    bytes = new Uint8Array(buf);
  }

  if (!isWebPBytes(bytes)) {
    return { ok: false, response: jsonResponse({ error: 'Image must be WebP encoded' }, 400) };
  }
  return { ok: true, bytes };
}

export function createProfilesRouter(
  getService: (request: Request, env: Env) => ProfilesService,
) {
  const router = Router({ base: '/api' });

  router.get(
    '/profiles/username-available',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const url = new URL(request.url);
      const result = await getService(request, env).checkUsernameAvailable(
        url.searchParams.get('username') ?? '',
        url.searchParams.get('excludeProfileId') ?? '',
      );
      return jsonResponse(result, 200);
    },
  );

  router.get(
    '/profiles/media/:kind/:profileId/:filename',
    async (request: IRequest, env: Env, ctx: ExecutionContext): Promise<Response> => {
      const { kind, profileId, filename } = request.params as {
        kind: string;
        profileId: string;
        filename: string;
      };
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

      let obj;
      try {
        obj = await getService(request, env).getProfileMedia(kind, profileId, filename, ifNoneMatch);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }

      const etag = obj.etag ?? '';
      const cacheControl = 'public, max-age=31536000, immutable';
      if (!obj.body) {
        return new Response(null, { status: 304, headers: { ETag: etag, 'Cache-Control': cacheControl } });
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

  router.get(
    '/users/me/profiles',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).listMyProfiles(authReq.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/users/me/profiles',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = createProfileSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).createProfile(authReq.user.sub, parsed.data);
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/profiles/batch',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const rawIds = (bodyResult.body as { ids?: unknown }).ids;
      if (!Array.isArray(rawIds)) {
        return jsonResponse({ error: 'ids array is required' }, 400);
      }
      const uniqueIds = [...new Set(rawIds.filter((v): v is string => typeof v === 'string' && v.trim().length > 0))].slice(0, 50);
      if (uniqueIds.length === 0) {
        return jsonResponse({ profiles: {} }, 200);
      }
      const callerUserId = await getOptionalCallerUserId(request, env);
      const service = getService(request, env);
      const headerProfileId = request.headers.get('X-Profile-Id');
      const entries = await Promise.all(
        uniqueIds.map(async (identifier) => {
          try {
            const profile = await service.getPublicProfile({
              identifier,
              callerUserId,
              headerProfileId,
            });
            return [identifier, profile] as const;
          } catch {
            return null;
          }
        }),
      );
      const profiles: Record<string, unknown> = {};
      for (const entry of entries) {
        if (entry) profiles[entry[0]] = entry[1];
      }
      return jsonResponse({ profiles }, 200);
    },
  );

  router.get(
    '/profiles/:profileId',
    async (request: IRequest, env: Env): Promise<Response> => {
      const { profileId } = request.params as { profileId: string };
      const callerUserId = await getOptionalCallerUserId(request, env);
      try {
        const result = await getService(request, env).getPublicProfile({
          identifier: profileId,
          callerUserId,
          headerProfileId: request.headers.get('X-Profile-Id'),
        });
        return jsonResponse(
          result,
          200,
          callerUserId
            ? undefined
            : { 'Cache-Control': 'public, max-age=30, stale-while-revalidate=60' },
        );
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/profiles/:profileId',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = updateProfileSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).updateProfile(
          authReq.user.sub,
          profileId,
          parsed.data,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  const handleUpload = async (
    request: IRequest,
    env: Env,
    ctx: ExecutionContext,
    kind: 'avatars' | 'banners',
  ): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    const imageResult = await readImageBytesFromRequest(request);
    if (!imageResult.ok) return imageResult.response;

    try {
      const { body, oldKeyToDelete } = await getService(request, env).uploadProfileImage({
        userId: authReq.user.sub,
        profileId,
        kind,
        origin: new URL(request.url).origin,
        bytes: imageResult.bytes,
      });
      if (oldKeyToDelete) {
        ctx.waitUntil(
          env.MEDIA.delete(oldKeyToDelete).catch((error) => {
            console.error('Failed to delete previous profile image from R2:', error);
          }),
        );
      }
      return jsonResponse(body, 200);
    } catch (error) {
      if (isAppError(error)) return appErrorToResponse(error);
      throw error;
    }
  };

  const handleDelete = async (
    request: IRequest,
    env: Env,
    ctx: ExecutionContext,
    kind: 'avatars' | 'banners',
  ): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId } = request.params as { profileId: string };
    try {
      const { body, oldKeyToDelete } = await getService(request, env).deleteProfileImage({
        userId: authReq.user.sub,
        profileId,
        kind,
      });
      if (oldKeyToDelete) {
        ctx.waitUntil(
          env.MEDIA.delete(oldKeyToDelete).catch((error) => {
            console.error('Failed to delete profile image from R2:', error);
          }),
        );
      }
      return jsonResponse(body, 200);
    } catch (error) {
      if (isAppError(error)) return appErrorToResponse(error);
      throw error;
    }
  };

  router.post(
    '/profiles/:profileId/avatar',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env, _ctx: ExecutionContext) => authMiddleware(req as unknown as Request, env),
    (req: IRequest, env: Env, ctx: ExecutionContext) => handleUpload(req, env, ctx, 'avatars'),
  );
  router.post(
    '/profiles/:profileId/banner',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env, _ctx: ExecutionContext) => authMiddleware(req as unknown as Request, env),
    (req: IRequest, env: Env, ctx: ExecutionContext) => handleUpload(req, env, ctx, 'banners'),
  );
  router.delete(
    '/profiles/:profileId/avatar',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env, _ctx: ExecutionContext) => authMiddleware(req as unknown as Request, env),
    (req: IRequest, env: Env, ctx: ExecutionContext) => handleDelete(req, env, ctx, 'avatars'),
  );
  router.delete(
    '/profiles/:profileId/banner',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env, _ctx: ExecutionContext) => authMiddleware(req as unknown as Request, env),
    (req: IRequest, env: Env, ctx: ExecutionContext) => handleDelete(req, env, ctx, 'banners'),
  );

  const handleFollow = async (request: IRequest, env: Env, follow: boolean) => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { profileId: targetProfileId } = request.params as { profileId: string };
    try {
      const result = await getService(request, env).setFollowState({
        userId: authReq.user.sub,
        callerProfileId: request.headers.get('X-Profile-Id')?.trim() ?? '',
        targetProfileId,
        follow,
      });
      return jsonResponse(result, 200);
    } catch (error) {
      if (isAppError(error)) return appErrorToResponse(error);
      throw error;
    }
  };

  router.post(
    '/profiles/:profileId/follow',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    (req: IRequest, env: Env) => handleFollow(req, env, true),
  );
  router.delete(
    '/profiles/:profileId/follow',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    (req: IRequest, env: Env) => handleFollow(req, env, false),
  );

  router.delete(
    '/profiles/:profileId/follower',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId: followerProfileId } = request.params as { profileId: string };
      try {
        const result = await getService(request, env).removeFollower(
          authReq.user.sub,
          request.headers.get('X-Profile-Id')?.trim() ?? '',
          followerProfileId,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  const handleListRelation = async (
    request: IRequest,
    env: Env,
    mode: 'followers' | 'following' | 'mates',
  ) => {
    const { profileId } = request.params as { profileId: string };
    const url = new URL(request.url);
    const rawLimit = parseInt(url.searchParams.get('limit') ?? '10', 10);
    const limit = Number.isFinite(rawLimit) ? Math.min(Math.max(rawLimit, 1), 50) : 10;
    const callerUserId = await getOptionalCallerUserId(request, env);
    try {
      const result = await getService(request, env).listFollowRelation({
        mode,
        profileId,
        callerUserId,
        headerProfileId: request.headers.get('X-Profile-Id'),
        limit,
        cursorRaw: url.searchParams.get('cursor'),
      });
      return jsonResponse(result, 200);
    } catch (error) {
      if (isAppError(error)) return appErrorToResponse(error);
      throw error;
    }
  };

  router.get('/profiles/:profileId/followers', (req: IRequest, env: Env) =>
    handleListRelation(req, env, 'followers'),
  );
  router.get('/profiles/:profileId/following', (req: IRequest, env: Env) =>
    handleListRelation(req, env, 'following'),
  );
  router.get('/profiles/:profileId/mates', (req: IRequest, env: Env) =>
    handleListRelation(req, env, 'mates'),
  );

  router.post(
    '/profiles/:profileId/mount',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      const bodyResult = await readJsonBody(request);
      const body = bodyResult.ok ? (bodyResult.body as { session_id?: number }) : {};
      try {
        const result = await getService(request, env).mountProfile({
          userId: authReq.user.sub,
          profileId,
          installationId: request.headers.get('X-Installation-Id')?.trim() ?? null,
          explicitSessionId: body.session_id,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/profiles/:profileId/mount',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      const url = new URL(request.url);
      const paramSessionId = url.searchParams.get('session_id');
      try {
        const result = await getService(request, env).unmountProfile({
          userId: authReq.user.sub,
          profileId,
          installationId: request.headers.get('X-Installation-Id')?.trim() ?? null,
          explicitSessionId: paramSessionId ? Number(paramSessionId) : undefined,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/profiles/:profileId/deactivate',
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      try {
        const result = await getService(request, env).deactivateProfile(authReq.user.sub, profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/profiles/:profileId/reactivate',
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      try {
        const result = await getService(request, env).reactivateProfile(authReq.user.sub, profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/profiles/:profileId/schedule-deletion',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      try {
        const result = await getService(request, env).scheduleDeletion(authReq.user.sub, profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/profiles/:profileId/cancel-deletion',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      try {
        const result = await getService(request, env).cancelDeletion(authReq.user.sub, profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/profiles/:profileId/transfer',
    rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { profileId } = request.params as { profileId: string };
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { target_email?: string; password?: string };
      try {
        const result = await getService(request, env).transferProfile({
          userId: authReq.user.sub,
          profileId,
          targetEmailRaw: body.target_email ?? '',
          password: body.password ?? '',
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
