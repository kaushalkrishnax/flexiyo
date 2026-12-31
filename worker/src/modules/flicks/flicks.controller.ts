import { IRequest, Router } from 'itty-router';
import { createSqlDatabase } from '../../core/db.js';
import {
  filterByVaultVisibility,
  getSessionVaultVisibility,
} from '../key-vault/session-vault-visibility.js';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { resolveRequestDevice } from '../../middleware/device.js';
import { generateId } from '../../ports/crypto.port.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { FlicksService } from './flicks.service.js';
import {
  MAX_FLICK_BYTES,
  parseCameraView,
  parseCaption,
  parseFeedScope,
  parseOptionalId,
  parseOptionalStr,
  type CameraView,
  type FeedScope,
} from './flicks.types.js';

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

export function createFlicksRouter(getService: (request: Request, env: Env) => FlicksService) {
  const router = Router({ base: '/api' });

  router.get(
    '/close-friends',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).listCloseFriends(authReq.profileId);
      return jsonResponse(result, 200);
    },
  );

  router.put(
    '/close-friends',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const parsed = await readJsonBody(request);
      if (!parsed.ok) return parsed.response;
      const body = parsed.body as Record<string, unknown>;
      try {
        const result = await getService(request, env).replaceCloseFriends(
          authReq.profileId,
          body['profileIds'],
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/feed-key/targets',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const device = await resolveRequestDevice(request, env, authReq.user.sub);
      if (!device) return jsonResponse({ error: 'Device registration required' }, 400);
      const rawScope = new URL(request.url).searchParams.get('scope');
      try {
        const result = await getService(request, env).getFeedKeyTargets(
          authReq.profileId,
          authReq.user.sub,
          device.id,
          rawScope,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/feed-key/publish',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const device = await resolveRequestDevice(request, env, authReq.user.sub);
      if (!device) return jsonResponse({ error: 'Device registration required' }, 400);
      const parsed = await readJsonBody(request);
      if (!parsed.ok) return parsed.response;
      try {
        const result = await getService(request, env).publishFeedKey(
          authReq.profileId,
          device.id,
          parsed.body as Record<string, unknown>,
        );
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/flicks',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const device = await resolveRequestDevice(request, env, authReq.user.sub).catch(() => null);
      const result = await getService(request, env).listFlicks(
        authReq.profileId,
        device?.id ?? -1,
      );
      const db = createSqlDatabase(env);
      const visibility = await getSessionVaultVisibility(
        db,
        authReq.user.sub,
        authReq.user.jti,
      );
      const filtered = filterByVaultVisibility(
        result.flicks as unknown as Array<Record<string, unknown>>,
        visibility.visibleSinceAt,
      );
      return jsonResponse({ flicks: filtered.items, hiddenReason: filtered.hiddenReason }, 200);
    },
  );

  router.get(
    '/flicks/mine',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const device = await resolveRequestDevice(request, env, authReq.user.sub).catch(() => null);
      const result = await getService(request, env).listMyFlicks(
        authReq.profileId,
        device?.id ?? -1,
      );
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/flicks',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const contentType = (request.headers.get('content-type') ?? '').toLowerCase();
      const url = new URL(request.url);

      let id = generateId();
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
      let mediaBytes: ArrayBuffer | undefined;
      let mediaMimeType: string | undefined;

      if (contentType.includes('application/json')) {
        const parsed = await readJsonBody(request);
        if (!parsed.ok) return parsed.response;
        const body = parsed.body as Record<string, unknown>;
        id = parseOptionalId(body['id']) ?? id;
        const parsedCamera = parseCameraView(body['cameraView'] ?? body['camera_view'] ?? 'front');
        const parsedScope = parseFeedScope(body['scope']);
        const parsedCaption = parseCaption(body['caption']);
        if (!parsedCamera) return jsonResponse({ error: 'Invalid cameraView' }, 400);
        if (!parsedScope) return jsonResponse({ error: 'Invalid scope' }, 400);
        if (!parsedCaption.ok) return jsonResponse({ error: 'Invalid caption' }, 400);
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
        if (!parsedCamera) return jsonResponse({ error: 'Invalid cameraView' }, 400);
        if (!parsedScope) return jsonResponse({ error: 'Invalid scope' }, 400);
        if (!parsedCaption.ok) return jsonResponse({ error: 'Invalid caption' }, 400);
        cameraView = parsedCamera;
        scope = parsedScope;
        caption = parsedCaption.value;
        mediaMimeType = contentType || 'image/jpeg';

        if (contentType.includes('multipart/form-data')) {
          try {
            const form = await request.formData();
            const file = form.get('file') ?? form.get('image');
            if (!(file instanceof File) || file.size === 0 || file.size > MAX_FLICK_BYTES) {
              return jsonResponse({ error: 'File is empty or too large' }, 400);
            }
            mediaBytes = await file.arrayBuffer();
            mediaMimeType = file.type || 'image/jpeg';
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
          const buf = await readBoundedBytes(request, MAX_FLICK_BYTES);
          if (!buf) return jsonResponse({ error: 'File is empty or too large' }, 413);
          mediaBytes = buf;
        }
      }

      try {
        const result = await getService(request, env).createFlick({
          id,
          profileId: authReq.profileId,
          scope,
          cameraView,
          caption,
          flickUrl,
          encryptionVersion,
          keyEpoch,
          mediaNonce,
          mediaAuthTag,
          captionCiphertext,
          captionNonce,
          captionAuthTag,
          mediaBytes,
          mediaMimeType,
        });
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/flicks/:id/media',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: flickId } = request.params as { id: string };
      try {
        const object = await getService(request, env).getFlickMedia(flickId, authReq.profileId);
        const headers = new Headers();
        headers.set('Content-Type', object.httpMetadata?.contentType ?? 'image/jpeg');
        headers.set('Cache-Control', 'private, max-age=300');
        return new Response(object.body, { status: 200, headers });
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/flicks/:id/view',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: flickId } = request.params as { id: string };
      let reactionRaw: unknown = undefined;
      const contentType = (request.headers.get('content-type') ?? '').toLowerCase();
      if (contentType.includes('application/json')) {
        const parsed = await readJsonBody(request);
        if (parsed.ok) {
          const body = parsed.body as Record<string, unknown>;
          reactionRaw = body['reaction'] ?? body['emoji'];
        }
      }
      try {
        const result = await getService(request, env).recordView(
          flickId,
          authReq.profileId,
          reactionRaw,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/flicks/:id/react',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: flickId } = request.params as { id: string };
      const parsed = await readJsonBody(request);
      if (!parsed.ok) return parsed.response;
      const body = parsed.body as Record<string, unknown>;
      try {
        const result = await getService(request, env).reactToFlick(
          flickId,
          authReq.profileId,
          body['reaction'] ?? body['emoji'],
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/flicks/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: flickId } = request.params as { id: string };
      const body = (await request.json().catch(() => ({}))) as Record<string, unknown>;
      try {
        const result = await getService(request, env).updateFlick(
          flickId,
          authReq.profileId,
          body,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/flicks/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: flickId } = request.params as { id: string };
      try {
        const result = await getService(request, env).deleteFlick(flickId, authReq.profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
