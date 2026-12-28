import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { MAX_STICKER_UPLOAD_BYTES, type StickersService } from './stickers.service.js';

async function extractUploadedPng(request: Request): Promise<Uint8Array | null> {
  const ct = request.headers.get('content-type') ?? '';
  if (ct.includes('multipart/form-data')) {
    const form = await request.formData();
    const file = form.get('file');
    if (file && typeof file === 'object' && 'arrayBuffer' in file) {
      const buf = await (file as Blob).arrayBuffer();
      return buf.byteLength <= MAX_STICKER_UPLOAD_BYTES ? new Uint8Array(buf) : null;
    }
    return null;
  }

  const lenHeader = request.headers.get('content-length');
  if (lenHeader != null && Number(lenHeader) > MAX_STICKER_UPLOAD_BYTES) return null;
  const buf = await request.arrayBuffer();
  if (buf.byteLength === 0 || buf.byteLength > MAX_STICKER_UPLOAD_BYTES) return null;
  return new Uint8Array(buf);
}

export function createStickersRouter(
  getService: (request: Request, env: Env) => StickersService,
) {
  const router = Router({ base: '/api' });

  router.post(
    '/stickers/cutouts',
    authMiddleware as never,
    async (request: IRequest, env: Env) => {
      const authed = request as unknown as AuthenticatedRequest;
      const rawBytes = await extractUploadedPng(request);
      const url = new URL(request.url);
      try {
        const result = await getService(request, env).createCutout({
          userId: authed.user.sub,
          origin: url.origin,
          rawBytes,
        });
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/stickers/cutouts',
    authMiddleware as never,
    async (request: IRequest, env: Env) => {
      const authed = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const rawIds = url.searchParams.get('ids');
      const service = getService(request, env);

      if (rawIds != null) {
        const result = await service.listByIds(rawIds);
        return jsonResponse(result, 200, {
          'Cache-Control': 'public, max-age=30, stale-while-revalidate=60',
        });
      }

      const result = await service.listMine(authed.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.get(
    '/stickers/cutouts/:id',
    async (request: IRequest, env: Env, ctx: ExecutionContext) => {
      const id = request.params?.id;
      if (!id) return jsonResponse({ error: 'Missing sticker id' }, 400);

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
        obj = await getService(request, env).fetchCutoutAsset(id, ifNoneMatch);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }

      const etag = obj.etag ?? '';
      const cacheControl = 'public, max-age=31536000, immutable';
      if (!obj.body) {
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
          'Content-Type': obj.httpMetadata?.contentType ?? 'image/png',
          'Content-Length': String(obj.size),
          ETag: etag,
          'Cache-Control': cacheControl,
        },
      });
      ctx.waitUntil(cache.put(cacheKey, response.clone()));
      return response;
    },
  );

  return router;
}
