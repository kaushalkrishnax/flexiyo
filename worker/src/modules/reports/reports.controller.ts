import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { createReportSchema } from './reports.dto.js';
import type { ReportsService } from './reports.service.js';

export function createReportsRouter(getService: (request: Request, env: Env) => ReportsService) {
  const router = Router({ base: '/api/v1/reports' });

  router.get(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const cursor = url.searchParams.get('cursor');
      const limitParam = Number.parseInt(url.searchParams.get('limit') ?? '50', 10);
      const limit = Number.isFinite(limitParam) ? limitParam : 50;

      try {
        const result = await getService(request, env).listReportsForReporter(
          authReq.profileId,
          cursor,
          limit,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;

      const parsed = createReportSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse(
          { error: 'Validation failed', details: parsed.error.flatten() },
          400,
        );
      }

      try {
        const result = await getService(request, env).submitReport(
          authReq.user.sub,
          authReq.profileId,
          parsed.data,
          authReq.sessionId ?? null,
        );
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
