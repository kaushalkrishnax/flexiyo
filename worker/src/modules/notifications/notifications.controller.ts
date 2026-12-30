import { IRequest, Router } from 'itty-router';
import { jsonResponse } from '../../core/http.js';
import { parseIntParam } from '../../core/pagination.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { NotificationsService } from './notifications.service.js';

export function createNotificationsRouter(
  getService: (request: Request, env: Env) => NotificationsService,
) {
  const router = Router({ base: '/api/notifications' });

  router.get(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const limit = parseIntParam(url.searchParams.get('limit'), 20, 1, 50);
      const offset = parseIntParam(url.searchParams.get('offset'), 0, 0, 10000);
      const result = await getService(request, env).list(authReq.profileId, limit, offset);
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/read',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).markAllRead(authReq.profileId);
      return jsonResponse(result, 200);
    },
  );

  return router;
}
