import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { parseIntParam } from '../../core/pagination.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import { rateLimitMiddleware } from '../../middleware/rateLimit.js';
import { sha256Hex } from '../../ports/crypto.port.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import {
  changePassphraseSchema,
  commitRecoverySchema,
  disableRecoverySchema,
  initializeVaultSchema,
  identityKeySchema,
  prepareRecoverySchema,
  recoverPassphraseSchema,
  resetVaultSchema,
  unlockRecoverySchema,
  upsertWrappedKeysSchema,
  vaultOtpSendSchema,
  vaultOtpVerifySchema,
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
        const vault = await getService(request, env).getVault(
          authReq.user.sub,
          authReq.user.jti ?? '',
        );
        return jsonResponse(vault, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/list',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const result = await getService(request, env).listVaults(
          authReq.user.sub,
          authReq.user.jti ?? '',
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/identity/:vaultId',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const vaultId = request.params?.vaultId?.trim();
      if (!vaultId) return jsonResponse({ error: 'Vault ID is required' }, 400);
      try {
        const identityKey = await getService(request, env).getIdentityKey(authReq.user.sub, vaultId);
        return jsonResponse({
          vaultId: identityKey.vaultId,
          identityPublicKey: identityKey.publicKey,
          privateKeyEnvelope: identityKey.privateKeyEnvelope,
        }, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.put(
    '/identity',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = identityKeySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const result = await getService(request, env).createIdentityKey(authReq.user.sub, parsed.data);
        return jsonResponse({
          created: result.created,
          identityKey: {
            vaultId: result.identityKey.vaultId,
            identityPublicKey: result.identityKey.publicKey,
            privateKeyEnvelope: result.identityKey.privateKeyEnvelope,
          },
        }, result.created ? 201 : 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/:vaultId/unlock',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const vaultId = request.params?.vaultId?.trim();
      if (!vaultId) {
        return jsonResponse({ error: 'Vault ID is required' }, 400);
      }
      try {
        const result = await getService(request, env).unlockVaultForSession(
          authReq.user.sub,
          authReq.user.jti ?? '',
          vaultId,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/:vaultId',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const vaultId = request.params?.vaultId?.trim();
      if (!vaultId) {
        return jsonResponse({ error: 'Vault ID is required' }, 400);
      }
      try {
        const res = await getService(request, env).deleteOlderVault(
          authReq.user.sub,
          vaultId,
        );
        return jsonResponse(res, 200);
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

  router.post(
    '/otp/send',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = vaultOtpSendSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const res = await getService(request, env).sendVaultOtp(
          authReq.user.sub,
          parsed.data.purpose,
          parsed.data.emailTarget,
        );
        return jsonResponse(res, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/otp/verify',
    rateLimitMiddleware({ limit: 15, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = vaultOtpVerifySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const res = await getService(request, env).verifyVaultOtp(
          authReq.user.sub,
          parsed.data.purpose,
          parsed.data.code,
        );
        return jsonResponse(res, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/other-devices',
    rateLimitMiddleware({ limit: 30, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      try {
        const res = await getService(request, env).listOtherDevices(
          authReq.user.sub,
          authReq.user.jti ?? '',
        );
        return jsonResponse(res, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/recovery/prepare',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = prepareRecoverySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const res = await getService(request, env).prepareRecovery(authReq.user.sub, parsed.data);
        return jsonResponse(res, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.put(
    '/recovery',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = commitRecoverySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const vault = await getService(request, env).commitRecovery(authReq.user.sub, parsed.data);
        return jsonResponse(vault, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/recovery/unlock',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = unlockRecoverySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      const rawIp = request.headers.get('cf-connecting-ip') ?? 'unknown';
      const ipHash = await sha256Hex(rawIp);
      try {
        const res = await getService(request, env).unlockRecovery(
          authReq.user.sub,
          ipHash,
          parsed.data,
        );
        return jsonResponse(res, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.put(
    '/recovery/passphrase',
    rateLimitMiddleware({ limit: 5, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = recoverPassphraseSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const vault = await getService(request, env).recoverPassphrase(
          authReq.user.sub,
          parsed.data,
        );
        return jsonResponse(vault, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/recovery',
    rateLimitMiddleware({ limit: 10, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = disableRecoverySchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const vault = await getService(request, env).disableRecovery(authReq.user.sub, parsed.data);
        return jsonResponse(vault, 200);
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

  router.post(
    '/reset',
    rateLimitMiddleware({ limit: 5, windowMs: 60_000 }) as never,
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const bodyResult = await readJsonBody(request);
      if (!bodyResult.ok) return bodyResult.response;
      const parsed = resetVaultSchema.safeParse(bodyResult.body);
      if (!parsed.success) {
        return jsonResponse({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
      }
      try {
        const vault = await getService(request, env).resetVault(
          authReq.user.sub,
          authReq.user.jti ?? '',
          parsed.data,
        );
        return jsonResponse(vault, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
