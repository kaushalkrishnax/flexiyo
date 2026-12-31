import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  callCancelInviteSchema,
  callInviteSchema,
  callNotifySchema,
  callStartSchema,
} from './calls.dto.js';
import type { CallsService } from './calls.service.js';

export function createCallsRouter(getService: (request: Request, env: Env) => CallsService) {
  const router = Router({ base: '/api/calls' });

  router.post(
    '/ice-servers',
    authMiddleware as never,
    async (request: IRequest, env: Env) => {
      const result = await getService(request, env).getIceServers();
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/sfu-token',
    authMiddleware as never,
    async (_request: IRequest, env: Env) => {
      const configured = Boolean(env.CLOUDFLARE_CALLS_APP_ID && env.CLOUDFLARE_CALLS_APP_SECRET);
      return jsonResponse(
        {
          enabled: configured,
          e2eeRequired: true,
          provider: 'cloudflare_sfu',
        },
        200,
      );
    },
  );

  router.post(
    '/agora-token',
    authMiddleware as never,
    async (_request: IRequest, env: Env) => {
      const configured = Boolean(env.AGORA_APP_ID && env.AGORA_APP_CERTIFICATE);
      return jsonResponse(
        {
          enabled: configured,
          provider: 'agora',
        },
        200,
      );
    },
  );

  router.post(
    '/start',
    authMiddleware as never,
    async (request: IRequest, env: Env) => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = callStartSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse(parsed.error.issues[0]?.message ?? 'Invalid call start payload', 400);
      }
      try {
        const result = await getService(request, env).startOrJoinCall({
          userId: authReq.user.sub,
          profileId: authReq.profileId,
          chatId: parsed.data.chatId,
          originType: parsed.data.originType,
          mode: parsed.data.mode,
          callId: parsed.data.callId,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/:callId',
    authMiddleware as never,
    async (request: IRequest, env: Env) => {
      const callId = request.params.callId;
      if (!callId) return errorResponse('callId required', 400);
      try {
        const snapshot = await getService(request, env).getCallState(callId);
        return jsonResponse(snapshot, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:callId/invite',
    authMiddleware as never,
    async (request: IRequest, env: Env, ctx?: ExecutionContext) => {
      const authReq = request as unknown as AuthenticatedRequest;
      const callId = request.params.callId;
      if (!callId) return errorResponse('callId required', 400);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = callInviteSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse(parsed.error.issues[0]?.message ?? 'Invalid invite payload', 400);
      }
      try {
        const { response, backgroundTask } = await getService(request, env).inviteToCall({
          userId: authReq.user.sub,
          profileId: authReq.profileId,
          callId,
          inviteeProfileId: parsed.data.inviteeProfileId,
          inviteChatId: parsed.data.inviteChatId,
          originChatId: parsed.data.originChatId,
          originType: parsed.data.originType,
          callType: parsed.data.callType,
        });
        if (ctx) ctx.waitUntil(backgroundTask);
        else await backgroundTask;
        return jsonResponse(response, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:callId/cancel-invite',
    authMiddleware as never,
    async (request: IRequest, env: Env, ctx?: ExecutionContext) => {
      const authReq = request as unknown as AuthenticatedRequest;
      const callId = request.params.callId;
      if (!callId) return errorResponse('callId required', 400);
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = callCancelInviteSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse(parsed.error.issues[0]?.message ?? 'Invalid cancel payload', 400);
      }
      try {
        const { response, backgroundTask } = await getService(request, env).cancelInvite({
          userId: authReq.user.sub,
          profileId: authReq.profileId,
          callId,
          inviteeProfileId: parsed.data.inviteeProfileId,
          inviteChatId: parsed.data.inviteChatId,
        });
        if (ctx) ctx.waitUntil(backgroundTask);
        else await backgroundTask;
        return jsonResponse(response, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/notify',
    authMiddleware as never,
    async (request: IRequest, env: Env, ctx?: ExecutionContext) => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;

      const parsed = callNotifySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse(parsed.error.issues[0]?.message ?? 'Invalid call payload', 400);
      }

      const service = getService(request, env);
      try {
        const { response, backgroundTask } = await service.notifyCall({
          userId: authReq.user.sub,
          profileId: authReq.profileId,
          chatId: parsed.data.chatId,
          callId: parsed.data.callId,
          event: parsed.data.event,
          callType: parsed.data.callType,
          isGroupCall: parsed.data.isGroupCall,
          participantCount: parsed.data.participantCount,
          reason: parsed.data.reason,
          sdp: parsed.data.sdp,
          sdpType: parsed.data.sdpType,
        });

        if (ctx) {
          ctx.waitUntil(backgroundTask);
        } else {
          await backgroundTask;
        }

        return jsonResponse(response, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
