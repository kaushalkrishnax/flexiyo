import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { DevicesService } from './devices.service.js';

export function createDevicesRouter(
  getService: (request: Request, env: Env) => DevicesService,
) {
  const router = Router({ base: '/api/devices' });

  router.get(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const result = await getService(request, env).listDevices(userId);
      return jsonResponse(result, 200);
    },
  );

  router.get(
    '/identity-keys/:userId',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { userId: targetIdentifier } = request.params as { userId: string };
      try {
        const result = await getService(request, env).getIdentityKeys(
          authReq.user.sub,
          targetIdentifier,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).revokeSession(userId, id);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/revoke-other-sessions',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).revokeOtherSessions(
          authReq.user.sub,
          authReq.user.jti,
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
