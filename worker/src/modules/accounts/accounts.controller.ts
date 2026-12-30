import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { AccountsService } from './accounts.service.js';

export function createAccountsRouter(
  getService: (request: Request, env: Env) => AccountsService,
) {
  const router = Router({ base: '/api/account' });

  router.get(
    '/',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const installationId = request.headers.get('X-Installation-Id')?.trim() ?? '';
      try {
        const result = await getService(request, env).getAccountOverview({
          userId: authReq.user.sub,
          jti: authReq.user.jti,
          installationId,
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/details',
    rateLimitMiddleware({ limit: 20, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      try {
        const result = await getService(request, env).updateDetails(
          authReq.user.sub,
          bodyResult.body as { account_name?: string | null; dob?: string | null; email?: string | null },
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.patch(
    '/recovery-email',
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { recovery_email?: string | null };
      try {
        const result = await getService(request, env).updateRecoveryEmail(
          authReq.user.sub,
          body.recovery_email,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/verify-email/request',
    rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { target?: string; email?: string };
      try {
        const result = await getService(request, env).requestVerifyEmail(
          authReq.user.sub,
          body.target,
          body.email,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/verify-email/confirm',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { target?: string; code?: string };
      try {
        const result = await getService(request, env).confirmVerifyEmail(
          authReq.user.sub,
          body.target,
          body.code,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/password/request-otp',
    rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      const body = bodyResult.ok ? (bodyResult.body as { target?: string }) : {};
      try {
        const result = await getService(request, env).requestPasswordOtp(
          authReq.user.sub,
          body.target,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/password/verify-otp',
    rateLimitMiddleware({ limit: 10, windowMs: 10 * 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { code?: string; otp?: string };
      try {
        const result = await getService(request, env).verifyPasswordOtp({
          userId: authReq.user.sub,
          code: body.code ?? body.otp ?? '',
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/password/forgot/request-otp',
    rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { identifier?: string; target?: string };
      try {
        const result = await getService(request, env).requestForgotPasswordOtp(
          body.identifier ?? '',
          body.target,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/password/forgot/verify-otp',
    rateLimitMiddleware({ limit: 10, windowMs: 10 * 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as { identifier?: string; code?: string; otp?: string };
      try {
        const result = await getService(request, env).verifyPasswordOtp({
          identifier: body.identifier ?? '',
          code: body.code ?? body.otp ?? '',
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/password/forgot/change',
    rateLimitMiddleware({ limit: 10, windowMs: 10 * 60_000 }) as never,
    async (request: IRequest, env: Env): Promise<Response> => {
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as {
        emailVerificationProof?: string;
        newPassword?: string;
        new_password?: string;
      };
      try {
        const result = await getService(request, env).changePassword({
          emailVerificationProof: body.emailVerificationProof ?? '',
          newPassword: body.newPassword ?? body.new_password ?? '',
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/password/change',
    rateLimitMiddleware({ limit: 10, windowMs: 10 * 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const body = bodyResult.body as {
        otp?: string;
        currentPassword?: string;
        emailVerificationProof?: string;
        newPassword?: string;
        new_password?: string;
      };
      try {
        const result = await getService(request, env).changePassword({
          userId: authReq.user.sub,
          currentJti: authReq.user.jti,
          otp: body.otp,
          currentPassword: body.currentPassword,
          emailVerificationProof: body.emailVerificationProof,
          newPassword: body.newPassword ?? body.new_password ?? '',
        });
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/export',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).exportAccount(authReq.user.sub);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/schedule-reset',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).scheduleReset(authReq.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/cancel-reset',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).cancelReset(authReq.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/schedule-deletion',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).scheduleDeletion(authReq.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.post(
    '/cancel-deletion',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const result = await getService(request, env).cancelDeletion(authReq.user.sub);
      return jsonResponse(result, 200);
    },
  );

  router.delete(
    '/sessions/:sessionId',
    rateLimitMiddleware({ limit: 20, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { sessionId } = request.params as { sessionId: string };
      try {
        const result = await getService(request, env).revokeSession(authReq.user.sub, sessionId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
