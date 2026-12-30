import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { isUuidLike, readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { p2pStateUpdateSchema } from './p2p.dto.js';
import type { P2pService } from './p2p.service.js';

export function createP2pRouter(getService: (request: Request, env: Env) => P2pService) {
  const router = Router({ base: '/api/p2p' });

  router.post(
    '/transfers/:messageId/state',
    authMiddleware as never,
    async (request: IRequest, env: Env, ctx?: ExecutionContext) => {
      const authReq = request as unknown as AuthenticatedRequest;
      const messageId = request.params['messageId'];

      if (!isUuidLike(messageId)) {
        return errorResponse('Invalid message ID', 400);
      }

      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;

      const parsed = p2pStateUpdateSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse(parsed.error.issues[0]?.message ?? 'Invalid payload', 400);
      }

      const service = getService(request, env);
      try {
        const { response, backgroundTask } = await service.updateTransferState({
          userId: authReq.user.sub,
          profileId: authReq.profileId,
          messageId,
          transferId: parsed.data.transferId,
          status: parsed.data.status,
          meta: parsed.data.meta,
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
