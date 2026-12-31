import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { resolveIdOrShortId } from '../../core/base62.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  VALID_DISAPPEARING_TIMERS,
  createChatSchema,
  disappearingTimerSchema,
  requestDecisionSchema,
} from './chats.dto.js';
import type { ChatsService } from './chats.service.js';
import { mapChatRow, parseChatScope } from './chats.types.js';

function decodeChatId(raw: string): string {
  return resolveIdOrShortId(raw) ?? raw;
}

export function createChatsRouter(getService: (request: Request, env: Env) => ChatsService) {
  const router = Router({ base: '/api/chats' });

  router.post(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = createChatSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).createOrGetChat({
          myUserId: authReq.user.sub,
          myProfileId: authReq.profileId,
          participantProfileId: parsed.data.participantProfileId,
          participantId: parsed.data.participantId,
        });
        return jsonResponse(result.body, result.status);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/:id/request',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = requestDecisionSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Invalid request action' }, 400);
      }
      try {
        const result = await getService(request, env).respondToRequest({
          chatId: decodeChatId(id),
          myProfileId: authReq.profileId,
          action: parsed.data.action,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const scope = parseChatScope(url);
      const service = getService(request, env);

      if (scope === 'all') {
        const rawLimit = Number(url.searchParams.get('limit') ?? '0');
        const rawOffset = Number(url.searchParams.get('offset') ?? '0');
        const includeMessages = url.searchParams.get('includeMessages') === '1';
        const { chats, requests, hasMore, initialMessages } = await service.listAllChats(
          authReq.profileId,
          authReq.user.sub,
          {
            limit: Number.isFinite(rawLimit) && rawLimit > 0 ? rawLimit : undefined,
            offset: Number.isFinite(rawOffset) && rawOffset >= 0 ? rawOffset : 0,
            includeMessages,
          },
        );
        return jsonResponse(
          {
            chats: chats.map((row) => mapChatRow(row)),
            requests: requests.map((row) => mapChatRow(row)),
            hasMore,
            initialMessages,
          },
          200,
        );
      }

      const rows = await service.listChats(authReq.profileId, authReq.user.sub, scope);
      return jsonResponse(rows.map((row) => mapChatRow(row)), 200);
    },
  );

  router.get(
    '/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).getChatDetail(
          decodeChatId(id),
          authReq.profileId,
          authReq.user.sub,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/:id/disappearing',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = disappearingTimerSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse(
          {
            error: 'Validation failed',
            details: parsed.error.flatten(),
            validValues: VALID_DISAPPEARING_TIMERS,
          },
          400,
        );
      }
      try {
        const result = await getService(request, env).setDisappearingTimer(
          decodeChatId(id),
          authReq.profileId,
          parsed.data.timer,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/block',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).blockChatPeer(
          decodeChatId(id),
          authReq.profileId,
          authReq.user.sub,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/:id/block',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).unblockChatPeer(
          decodeChatId(id),
          authReq.profileId,
          authReq.user.sub,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/restrict',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).setRestricted(
          decodeChatId(id),
          authReq.profileId,
          authReq.user.sub,
          true,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/:id/restrict',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).setRestricted(
          decodeChatId(id),
          authReq.profileId,
          authReq.user.sub,
          false,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
