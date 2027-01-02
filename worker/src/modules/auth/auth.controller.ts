import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { signJWT } from '../../ports/crypto.port.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { googleAuthSchema, loginSchema, registerSchema } from './auth.dto.js';
import type { AuthService } from './auth.service.js';

export function createAuthRouter(getService: (request: Request, env: Env) => AuthService) {
  const router = Router({ base: '/api/auth' });

  router.post(
    '/register',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = registerSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).register(parsed.data);
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/login',
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = loginSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).login(parsed.data);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/logout',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).logout({
        jti: authReq.user.jti,
        userId: authReq.user.sub,
        exp: authReq.user.exp,
      });
      return jsonResponse(result, 200);
    },
  );

  router.get(
    '/me',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).getMe(
          authReq.user.sub,
          authReq.sessionId,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/check-username',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const url = new URL(request.url);
      const username = url.searchParams.get('username') || '';
      try {
        const result = await getService(request, env).checkUsername(username);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  const handleGoogle = async (request: IRequest, env: Env): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = googleAuthSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }
    try {
      const result = await getService(request, env).handleGoogleOAuth(parsed.data);
      return jsonResponse(result, 200);
    } catch (error) {
      if (isAppError(error)) return appErrorToResponse(error);
      throw error;
    }
  };

  router.post('/google', rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never, handleGoogle);
  router.post(
    '/oauth-callback',
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never,
    handleGoogle,
  );

  router.post(
    '/email',
    rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { email?: string };
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).requestEmailVerification(
          authReq.user.sub,
          body.email || '',
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/email/verify',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { code?: string };
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).confirmEmailVerification(
          authReq.user.sub,
          body.code || '',
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/ws-ticket',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const ticket = await signJWT(
        {
          sub: authReq.user.sub,
          username: authReq.user.username,
          jti: crypto.randomUUID(),
          typ: 'ws_ticket',
        },
        env.JWT_SECRET,
        30,
      );
      return jsonResponse({ ticket, expiresIn: 30 }, 200);
    },
  );

  router.post(
    '/verify-password',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { password?: string };
      try {
        const result = await getService(request, env).verifyCurrentPassword(
          authReq.user.sub,
          typeof body.password === 'string' ? body.password : '',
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

export function createAuthV1Router(getService: (request: Request, env: Env) => AuthService) {
  const router = Router({ base: '/api/v1/auth' });

  router.post(
    '/ws-ticket',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const ticket = await signJWT(
        {
          sub: authReq.user.sub,
          username: authReq.user.username,
          jti: crypto.randomUUID(),
          typ: 'ws_ticket',
        },
        env.JWT_SECRET,
        30,
      );
      return jsonResponse({ ticket, expiresIn: 30 }, 200);
    },
  );

  router.post(
    '/verify-password',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { password?: string };
      try {
        const result = await getService(request, env).verifyCurrentPassword(
          authReq.user.sub,
          typeof body.password === 'string' ? body.password : '',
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
