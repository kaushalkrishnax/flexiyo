import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { UsersService } from './users.service.js';

export function createUsersRouter(getService: (request: Request, env: Env) => UsersService) {
  const router = Router({ base: '/api/users' });

  router.get(
    '/me',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).getMe(authReq.user.sub);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/me/notifications',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).getNotificationPrefs(authReq.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.patch(
    '/me/notifications',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      let body: { receiveMode?: string; showContentMode?: string };
      try {
        body = (await request.json()) as {
          receiveMode?: string;
          showContentMode?: string;
        };
      } catch {
        return errorResponse('Invalid JSON body', 400);
      }
      try {
        const result = await getService(request, env).updateNotificationPrefs(
          authReq.user.sub,
          body.receiveMode,
          body.showContentMode,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/search',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const q = url.searchParams.get('q') ?? '';
      try {
        const rows = await getService(request, env).searchUsers(authReq.user.sub, q);
        return jsonResponse(rows, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
