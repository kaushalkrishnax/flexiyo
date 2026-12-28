import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { callNotifySchema } from './calls.dto.js';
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
