import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { resolveIdOrShortId } from '../../core/base62.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../../middleware/device.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { addEnvelopesSchema, batchEnvelopesSchema, publishEpochSchema } from './keys.dto.js';
import type { KeysService } from './keys.service.js';

function decodeChatId(raw: string): string {
  return resolveIdOrShortId(raw) ?? raw;
}

export function createKeysRouter(getService: (request: Request, env: Env) => KeysService) {
  const router = Router({ base: '/api/chats' });

  router.post(
    '/key-envelopes/batch',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;

      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('Device registration required', 403);
      }

      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = batchEnvelopesSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }

      try {
        const result = await getService(request, env).listEnvelopesBatch({
          items: parsed.data.items.map((item) => ({
            ...item,
            chatId: decodeChatId(item.chatId),
          })),
          profileId: authReq.profileId,
          userId,
          legacyDeviceId: device.id,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/:id/key-epochs',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawId } = request.params as { id: string };
      const id = decodeChatId(rawId);
      try {
        const result = await getService(request, env).listKeyEpochs(id, authReq.profileId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/key-epochs',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;
      const { id: rawId } = request.params as { id: string };
      const id = decodeChatId(rawId);

      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('An active chat-key device is required', 403);
      }

      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = publishEpochSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }

      try {
        const result = await getService(request, env).publishEpoch({
          chatId: id,
          userId,
          profileId: authReq.profileId,
          senderDeviceId: device.id,
          epoch: parsed.data.epoch,
          vaultId: parsed.data.vaultId ?? null,
          envelopes: parsed.data.envelopes,
        });
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/key-envelopes',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;
      const { id: rawId } = request.params as { id: string };
      const id = decodeChatId(rawId);

      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('An active chat-key device is required', 403);
      }

      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = addEnvelopesSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }

      try {
        const result = await getService(request, env).addEnvelopes({
          chatId: id,
          userId,
          profileId: authReq.profileId,
          senderDeviceId: device.id,
          epoch: parsed.data.epoch,
          vaultId: parsed.data.vaultId ?? null,
          envelopes: parsed.data.envelopes,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/:id/key-envelopes',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;
      const { id: rawId } = request.params as { id: string };
      const id = decodeChatId(rawId);

      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('Device registration required', 403);
      }

      const epochRaw = new URL(request.url).searchParams.get('epoch');
      const epoch = epochRaw == null ? null : Number.parseInt(epochRaw, 10);

      try {
        const result = await getService(request, env).listEnvelopes({
          chatId: id,
          profileId: authReq.profileId,
          userId,
          legacyDeviceId: device.id,
          epoch,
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
