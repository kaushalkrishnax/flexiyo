import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { resolveIdOrShortId } from '../../core/base62.js';
import { createSqlDatabase } from '../../core/db.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../../middleware/device.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  filterByVaultVisibility,
  getSessionVaultVisibility,
} from '../key-vault/session-vault-visibility.js';
import {
  chatKeyEditSchema,
  chatKeyMessageSchema,
  deleteForMeSchema,
  reactionSchema,
} from './messages.dto.js';
import type { MessagesService } from './messages.service.js';

function decodeChatId(raw: string): string {
  return resolveIdOrShortId(raw) ?? raw;
}

export function createMessagesRouter(
  getService: (request: Request, env: Env) => MessagesService,
) {
  const router = Router({ base: '/api/chats' });

  router.get(
    '/:id/messages',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId } = request.params as { id: string };
      const chatId = decodeChatId(rawChatId);
      const requestDevice = await resolveRequestDevice(request, env, authReq.user.sub);
      const url = new URL(request.url);
      const beforeCreatedAtRaw = url.searchParams.get('beforeCreatedAt');
      const beforeCreatedAtValue =
        beforeCreatedAtRaw == null ? null : Number.parseInt(beforeCreatedAtRaw, 10);
      const afterRaw = url.searchParams.get('after');
      const afterValue = afterRaw == null ? null : Number.parseInt(afterRaw, 10);
      const limitRaw = parseInt(url.searchParams.get('limit') ?? '50', 10);

      try {
        const result = await getService(request, env).listMessages({
          chatId,
          profileId: authReq.profileId,
          hasDeviceKey: Boolean(requestDevice?.identity_public_key),
          before: url.searchParams.get('before'),
          beforeCreatedAt: Number.isFinite(beforeCreatedAtValue) ? beforeCreatedAtValue : null,
          after: Number.isFinite(afterValue) ? afterValue : null,
          afterId: url.searchParams.get('afterId'),
          limit: Math.min(Math.max(1, isNaN(limitRaw) ? 50 : limitRaw), 100),
        });
        const db = createSqlDatabase(env);
        const visibility = await getSessionVaultVisibility(
          db,
          authReq.user.sub,
          authReq.user.jti,
        );
        const filtered = filterByVaultVisibility(
          result as unknown as Array<Record<string, unknown>>,
          visibility.lockedVaultIds,
        );
        let hiddenReason = filtered.hiddenReason;
        if (!hiddenReason && visibility.lockedVaultIds.length > 0) {
          const older = await db
            .prepare(
              `SELECT 1 AS ok FROM messages
               WHERE chat_id = ? AND type != 'system'
                 AND vault_id IN (${visibility.lockedVaultIds.map(() => '?').join(', ')})
               LIMIT 1`,
            )
            .bind(chatId, ...visibility.lockedVaultIds)
            .first<{ ok: number }>();
          if (older) hiddenReason = 'locked_key_vault';
        }
        return jsonResponse({ messages: filtered.items, hiddenReason }, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/messages',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId } = request.params as { id: string };
      const chatId = decodeChatId(rawChatId);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = chatKeyMessageSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      const device = await resolveRequestDevice(request, env, authReq.user.sub);
      try {
        const result = await getService(request, env).sendMessage({
          chatId,
          userId: authReq.user.sub,
          profileId: authReq.profileId,
          deviceId: isActiveV2Device(device) ? device.id : null,
          deviceRateLimitHash: request.headers.get('X-Device-Rate-Limit-Hash'),
          data: parsed.data,
        });
        return jsonResponse(result.body, result.status);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/messages/delete-for-me',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId } = request.params as { id: string };
      const chatId = decodeChatId(rawChatId);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = deleteForMeSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Invalid message IDs' }, 400);
      }
      try {
        const result = await getService(request, env).deleteForMe(
          chatId,
          authReq.profileId,
          parsed.data.messageIds,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/read',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId } = request.params as { id: string };
      const chatId = decodeChatId(rawChatId);
      try {
        const result = await getService(request, env).markRead(
          chatId,
          authReq.user.sub,
          authReq.profileId,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/:id/messages/:messageId',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId, messageId } = request.params as { id: string; messageId: string };
      const chatId = decodeChatId(rawChatId);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = chatKeyEditSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).editMessage({
          chatId,
          messageId,
          profileId: authReq.profileId,
          data: parsed.data,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/:id/messages/:messageId',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId, messageId } = request.params as { id: string; messageId: string };
      const chatId = decodeChatId(rawChatId);
      const url = new URL(request.url);
      const localOnly = url.searchParams.get('local') === 'true';
      try {
        const result = await getService(request, env).deleteMessage(
          chatId,
          messageId,
          authReq.profileId,
          localOnly,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/messages/:messageId/reaction',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId, messageId } = request.params as { id: string; messageId: string };
      const chatId = decodeChatId(rawChatId);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = reactionSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Invalid body', details: parsed.error.issues }, 400);
      }
      try {
        const result = await getService(request, env).toggleReaction(
          chatId,
          messageId,
          authReq.profileId,
          parsed.data.emoji,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/:id/messages/around/:messageId',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId, messageId } = request.params as { id: string; messageId: string };
      const chatId = decodeChatId(rawChatId);
      const requestDevice = await resolveRequestDevice(request, env, authReq.user.sub);
      try {
        const result = await getService(request, env).getMessagesAround(
          chatId,
          messageId,
          authReq.profileId,
          Boolean(requestDevice?.identity_public_key),
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/messages/:messageId/pin',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId, messageId } = request.params as { id: string; messageId: string };
      const chatId = decodeChatId(rawChatId);
      try {
        const result = await getService(request, env).pinMessage(
          chatId,
          messageId,
          authReq.profileId,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/:id/messages/:messageId/pin',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId, messageId } = request.params as { id: string; messageId: string };
      const chatId = decodeChatId(rawChatId);
      try {
        const result = await getService(request, env).unpinMessage(
          chatId,
          messageId,
          authReq.profileId,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/messages/forward',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: rawChatId } = request.params as { id: string };
      const chatId = decodeChatId(rawChatId);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = chatKeyMessageSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      const device = await resolveRequestDevice(request, env, authReq.user.sub);
      try {
        const result = await getService(request, env).forwardMessage({
          chatId,
          profileId: authReq.profileId,
          deviceId: isActiveV2Device(device) ? device.id : null,
          data: parsed.data,
        });
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
