import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { createMessageRequestSchema, respondRequestSchema } from './requests.dto.js';
import type { RequestsService } from './requests.service.js';

export function createRequestsRouter(
  getService: (request: Request, env: Env) => RequestsService,
) {
  const router = Router({ base: '/api/requests' });

  router.get(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const typeParam = url.searchParams.get('type');
      const filterType =
        typeParam === 'follow' || typeParam === 'message' ? typeParam : null;
      const result = await getService(request, env).listIncoming(
        authReq.profileId,
        authReq.user.sub,
        filterType,
      );
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/message',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = createMessageRequestSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }

      try {
        const result = await getService(request, env).createMessageRequest({
          myProfileId: authReq.profileId,
          myUserId: authReq.user.sub,
          receiverProfileId: parsed.data.receiverProfileId,
          content: parsed.data.content,
        });
        return jsonResponse(result.body, result.status);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/respond',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id } = request.params as { id: string };

      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = respondRequestSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse('Invalid action', 400);
      }

      try {
        const result = await getService(request, env).respondToRequest({
          myProfileId: authReq.profileId,
          requestId: id,
          action: parsed.data.action,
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
