import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { resolveRequestDevice } from '../../middleware/device.js';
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

  router.post(
    '/v2/register',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authed = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as Record<string, unknown>;
      try {
        const result = await getService(request, env).registerV2Device({
          userId: authed.user.sub,
          jti: authed.user.jti,
          installationId: body.installationId,
          sessionDeviceHash: body.sessionDeviceHash,
          identityPublicKey: body.identityPublicKey,
        });
        return jsonResponse(result.body, result.status);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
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

  router.post(
    '/:id/disable',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).disableDevice(userId, id);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/enable',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).enableDevice(userId, id);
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
      const bodyResult = await request
        .json()
        .then((b) => (b && typeof b === 'object' ? (b as Record<string, unknown>) : {}))
        .catch(() => ({} as Record<string, unknown>));
      const initiatingDevice = await resolveRequestDevice(request, env, userId);

      try {
        const result = await getService(request, env).revokeDevice({
          userId,
          rawId: id,
          revokeAll: bodyResult.revokeAll === true,
          initiatingDeviceId: initiatingDevice?.id ?? null,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/transfer-primary',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      const initiator = await resolveRequestDevice(request, env, userId);
      try {
        const result = await getService(request, env).transferPrimary({
          userId,
          rawTargetId: id,
          initiatorDeviceId: initiator?.id ?? null,
          initiatorRole: initiator?.role ?? null,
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
