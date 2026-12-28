import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { parseIntParam } from '../../core/pagination.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  changePassphraseSchema,
  initializeVaultSchema,
  upsertWrappedKeysSchema,
  wrappedKeyScopeSchema,
} from './key-vault.dto.js';
import type { KeyVaultService } from './key-vault.service.js';

export function createKeyVaultRouter(
  getService: (request: Request, env: Env) => KeyVaultService,
) {
  const router = Router({ base: '/api/v1/vault' });

  router.get(
    '/',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const vault = await getService(request, env).getVault(authReq.user.sub);
        return jsonResponse(vault, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/initialize',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = initializeVaultSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const vault = await getService(request, env).initializeVault(authReq.user.sub, parsed.data);
        return jsonResponse(vault, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.put(
    '/wrapped-keys',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = upsertWrappedKeysSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).upsertWrappedKeys(
          authReq.user.sub,
          parsed.data.keys,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/wrapped-keys',
    rateLimitMiddleware({ limit: 60, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const rawScope = url.searchParams.get('scopeType');
      let scopeType;
      if (rawScope) {
        const parsedScope = wrappedKeyScopeSchema.safeParse(rawScope);
        if (!parsedScope.success) {
          return jsonResponse({ error: 'Invalid scopeType' }, 400);
        }
        scopeType = parsedScope.data;
      }
      const limit = parseIntParam(url.searchParams.get('limit'), 100, 1, 500);
      const cursor = url.searchParams.get('cursor');
      try {
        const page = await getService(request, env).listWrappedKeys({
          userId: authReq.user.sub,
          scopeType,
          cursor,
          limit,
        });
        return jsonResponse(page, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.put(
    '/passphrase',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = changePassphraseSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const vault = await getService(request, env).changePassphrase(authReq.user.sub, parsed.data);
        return jsonResponse(vault, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
