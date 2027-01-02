import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { resolveIdOrShortId } from '../../core/base62.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { MediaService } from './media.service.js';
import type { MediaKind, ViewPolicy } from './media.types.js';

async function readBoundedBody(request: Request, maxBytes: number): Promise<ArrayBuffer | null> {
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

export function createMediaRouter(getService: (request: Request, env: Env) => MediaService) {
  const router = Router({ base: '/api' });

  router.post(
    '/media',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;
      const profileId = authReq.profileId;

      const url = new URL(request.url);
      const rawChatId = url.searchParams.get('chatId');
      const kindRaw = url.searchParams.get('kind') ?? 'image';
      const viewPolicyRaw = url.searchParams.get('viewPolicy') ?? 'unlimited';
      const durationMsRaw = url.searchParams.get('durationMs');
      const plaintextMime = url.searchParams.get('mimeType');
      const kind: MediaKind = kindRaw === 'voice' ? 'voice' : 'image';
      const viewPolicy: ViewPolicy = ['once', 'twice', 'unlimited'].includes(viewPolicyRaw)
        ? (viewPolicyRaw as ViewPolicy)
        : 'unlimited';
      const durationMs = durationMsRaw ? parseInt(durationMsRaw, 10) : null;

      if (!rawChatId) {
        return errorResponse('chatId is required', 400);
      }
      const chatId = resolveIdOrShortId(rawChatId);
      if (!chatId) {
        return errorResponse('Invalid chatId', 400);
      }

      const service = getService(request, env);
      try {
        await service.authorizeUpload(userId, profileId, chatId);

        const maxUpload = service.maxUploadBytes;
        const declaredRaw = request.headers.get('content-length');
        const declaredLen = declaredRaw != null ? Number(declaredRaw) : NaN;
        const canStream =
          Number.isInteger(declaredLen) &&
          declaredLen > 0 &&
          declaredLen <= maxUpload &&
          request.body != null;

        let size: number;
        let bufferedBody: ArrayBuffer | null = null;
        if (canStream) {
          size = declaredLen;
        } else {
          bufferedBody = await readBoundedBody(request as unknown as Request, maxUpload);
          if (!bufferedBody) {
            return errorResponse('File is empty or too large', 413);
          }
          size = bufferedBody.byteLength;
        }

        const day = await service.reserveUploadQuota(userId, size);
        const dto = await service.storeUploadedMedia({
          userId,
          profileId,
          chatId,
          kind,
          viewPolicy,
          size,
          durationMs,
          plaintextMime,
          day,
          writeObject: async (r2Key, customMetadata) => {
            const putOptions: R2PutOptions = {
              httpMetadata: { contentType: 'application/octet-stream' },
              customMetadata,
            };
            if (canStream && request.body) {
              const fixedStream = new FixedLengthStream(size);
              const pipePromise = request.body.pipeTo(fixedStream.writable);
              await Promise.all([pipePromise, env.MEDIA.put(r2Key, fixedStream.readable, putOptions)]);
            } else {
              await env.MEDIA.put(r2Key, bufferedBody, putOptions);
            }
          },
        });
        return jsonResponse(dto, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/media/:id',
    (req: IRequest, env: Env, _ctx: ExecutionContext) =>
      authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env, ctx: ExecutionContext): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;
      const profileId = authReq.profileId;
      const { id: mediaId } = request.params as { id: string };
      const service = getService(request, env);

      try {
        const meta = await service.prepareMediaDownload(mediaId, profileId);
        const ifNoneMatch = request.headers.get('If-None-Match');
        const cache = (caches as unknown as { default: Cache }).default;
        const cacheKey = new Request(request.url, { method: 'GET' });

        if (meta.isImmutable) {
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
            await service.reserveDownloadQuota(userId, meta.size);
            return cached;
          }
        }

        const object = await service.fetchObject(mediaId, meta.r2Key, meta.isImmutable, ifNoneMatch);
        if (meta.isImmutable && !object.body) {
          return new Response(null, {
            status: 304,
            headers: {
              ETag: object.etag ?? '',
              'Cache-Control': 'public, max-age=31536000, immutable',
            },
          });
        }

        await service.reserveDownloadQuota(userId, meta.size);

        const headers: Record<string, string> = {
          'Content-Type': object.httpMetadata?.contentType ?? 'application/octet-stream',
          'Content-Length': String(object.size ?? 0),
          ETag: object.etag ?? '',
          'Cache-Control': meta.isImmutable
            ? 'public, max-age=31536000, immutable'
            : 'private, no-store',
        };
        if (meta.viewsRemaining !== null) {
          headers['X-Media-Views-Remaining'] = String(meta.viewsRemaining);
        }
        const response = new Response(object.body, { status: 200, headers });
        if (meta.isImmutable) {
          ctx.waitUntil(cache.put(cacheKey, response.clone()));
        }
        return response;
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/media/:id/viewed',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: mediaId } = request.params as { id: string };
      try {
        const result = await getService(request, env).markViewed(mediaId, authReq.profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/media/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: mediaId } = request.params as { id: string };
      try {
        const result = await getService(request, env).purgeMedia(mediaId, authReq.profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
