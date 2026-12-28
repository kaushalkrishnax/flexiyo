import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { Env } from '../../types.js';
import type { UpdateService } from './update.service.js';

export function createUpdateRouter(
  getService: (request: Request, env: Env) => UpdateService,
) {
  const router = Router({ base: '/api/update' });

  router.post(
    '/check',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;

      try {
        const result = await getService(request, env).checkForUpdate(
          (bodyResult.body ?? {}) as { version?: unknown; arch?: unknown; platform?: unknown },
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
