import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { resolveRequestDevice } from '../../middleware/device.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { registerPushTokenSchema } from './push.dto.js';
import type { PushService } from './push.service.js';

export function createPushRouter(getService: (request: Request, env: Env) => PushService) {
  const router = Router({ base: '/api/push' });

  router.get('/vapid-public-key', (request: IRequest, env: Env): Response => {
    try {
      const publicKey = getService(request, env).getVapidPublicKey();
      return jsonResponse({ publicKey }, 200);
    } catch (error) {
      if (isAppError(error)) return appErrorToResponse(error);
      throw error;
    }
  });

  router.post(
    '/register',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const userId = authReq.user.sub;

      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;

      const parsed = registerPushTokenSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }

      const device = await resolveRequestDevice(request, env, userId);
      const service = getService(request, env);

      try {
        const result = await service.registerToken({
          userId,
          token: parsed.data.token,
          platform: parsed.data.platform,
          sessionId: device?.id ?? null,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/unregister',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;

      const token = (bodyResult.body as { token?: unknown } | null)?.token;
      if (typeof token !== 'string' || token.length === 0) {
        return errorResponse('token is required', 400);
      }

      const result = await getService(request, env).unregisterToken({
        userId: authReq.user.sub,
        token,
      });
      return jsonResponse(result, 200);
    },
  );

  return router;
}
