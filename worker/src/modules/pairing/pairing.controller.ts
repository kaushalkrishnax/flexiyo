import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, errorResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../../middleware/device.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  claimPairingTokenSchema,
  companionApproveSchema,
  companionInitSchema,
  createPairingSessionSchema,
  initPairingTokenSchema,
  joinPairingSessionSchema,
} from './pairing.dto.js';
import type { PairingService } from './pairing.service.js';

export function createPairingRouter(
  getService: (request: Request, env: Env) => PairingService,
) {
  const router = Router({ base: '/api/devices/pairing' });

  // Deprecated legacy token pairing retained temporarily for older clients.
  router.post(
    '/init',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('An active chat-key device is required', 403);
      }
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = initPairingTokenSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse('Invalid encryptedKeyBundle', 400);
      }
      try {
        const result = await getService(request, env).initToken(
          userId,
          device.id,
          parsed.data.encryptedKeyBundle,
        );
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/claim',
    (req: IRequest, _env: Env) =>
      rateLimitMiddleware({ limit: 10, windowMs: 60_000 })(req as unknown as Request),
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = claimPairingTokenSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse('Invalid pairing claim payload', 400);
      }
      try {
        const result = await getService(request, env).claimToken(parsed.data);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/create',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('An active chat-key device is required', 403);
      }
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = createPairingSessionSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse('Invalid pairing public key', 400);
      }
      try {
        const result = await getService(request, env).createSession(
          userId,
          device.id,
          parsed.data.initiatorEphemeralPublic,
        );
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/join',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = joinPairingSessionSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).joinSession({
          id,
          userId,
          ...parsed.data,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).getSessionStatus(id, userId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/approve',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      const initiator = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(initiator)) {
        return errorResponse('An active chat-key device is required', 403);
      }
      try {
        const result = await getService(request, env).approveSession(id, userId, initiator.id);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:id/cancel',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      const device = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(device)) {
        return errorResponse('An active chat-key device is required', 403);
      }
      try {
        const result = await getService(request, env).cancelSession(id, userId, device.id);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/companion/init',
    (req: IRequest, _env: Env) =>
      rateLimitMiddleware({ limit: 15, windowMs: 60_000 })(req as unknown as Request),
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = companionInitSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse('Invalid companion pairing request', 400);
      }
      try {
        const result = await getService(request, env).initCompanion(parsed.data);
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/companion/preview',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const url = new URL(request.url);
      const sessionId = url.searchParams.get('sessionId')?.trim() || null;
      const manualCode = url.searchParams.get('manualCode')?.trim().toUpperCase() || null;
      try {
        const result = await getService(request, env).previewCompanion(sessionId, manualCode);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/companion/:id/approve',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      const approver = await resolveRequestDevice(request, env, userId);
      if (!isActiveV2Device(approver)) {
        return errorResponse('An active primary device is required to approve pairing', 403);
      }
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = companionApproveSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return errorResponse('Invalid companion approval payload', 400);
      }
      try {
        const result = await getService(request, env).approveCompanion({
          id,
          userId,
          approverDeviceId: approver.id,
          ...parsed.data,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/companion/:id/status',
    (req: IRequest, _env: Env) =>
      rateLimitMiddleware({ limit: 60, windowMs: 60_000 })(req as unknown as Request),
    async (request: IRequest, env: Env): Promise<Response> => {
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).getCompanionStatus(id);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/companion/:id/claim',
    (req: IRequest, _env: Env) =>
      rateLimitMiddleware({ limit: 15, windowMs: 60_000 })(req as unknown as Request),
    async (request: IRequest, env: Env): Promise<Response> => {
      const { id } = request.params as { id: string };
      try {
        const result = await getService(request, env).claimCompanion(id);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.put(
    '/companion/:id/history',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const userId = (request as unknown as AuthenticatedRequest).user.sub;
      const { id } = request.params as { id: string };
      const bytes = new Uint8Array(await request.arrayBuffer());
      try {
        const result = await getService(request, env).uploadCompanionHistory(id, userId, bytes);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/companion/:id/history',
    (req: IRequest, _env: Env) =>
      rateLimitMiddleware({ limit: 20, windowMs: 60_000 })(req as unknown as Request),
    async (request: IRequest, env: Env): Promise<Response> => {
      const { id } = request.params as { id: string };
      try {
        const body = await getService(request, env).downloadCompanionHistory(id);
        return new Response(body, {
          status: 200,
          headers: { 'Content-Type': 'application/octet-stream' },
        });
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
