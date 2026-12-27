import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import type { Env, AuthenticatedRequest } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';
import { MAX_PUSH_TOKENS_PER_USER } from '../services/push.js';
import { parseWebPushSubscription } from '../services/webPush.js';
import { resolveRequestDevice } from '../middleware/device.js';
import { getSqlDb } from '../database/turso.js';

export const pushRouter = Router({ base: '/api/push' });

const registerPushTokenSchema = z.object({
  token: z.string().min(1).max(4096),
  platform: z.enum(['android', 'ios', 'web']).optional(),
});

function json(payload: unknown, status = 200): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

pushRouter.get('/vapid-public-key', (_req: IRequest, env: Env): Response => {
  const publicKey = env.VAPID_PUBLIC_KEY?.trim();
  if (!publicKey) {
    return json({ error: 'Web push is not configured' }, 503);
  }
  return json({ publicKey });
});

pushRouter.post(
  '/register',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const db = getSqlDb(env, request as unknown as Request);

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body;

    const parsed = registerPushTokenSchema.safeParse(body);
    if (!parsed.success) {
      return json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const { token } = parsed.data;
    const platform = parsed.data.platform ?? 'android';
    if (platform === 'web' && !parseWebPushSubscription(token)) {
      return json({ error: 'Invalid web push subscription payload' }, 400);
    }
    const device = await resolveRequestDevice(request, env, userId);
    const sessionId = device?.id ?? null;
    const now = Math.floor(Date.now() / 1000);

    const registered = await db.prepare(
      `INSERT INTO push_tokens (id, user_id, token, platform, session_id, created_at, updated_at)
       SELECT ?, ?, ?, ?, ?, ?, ?
       WHERE (SELECT COUNT(*) FROM push_tokens WHERE user_id = ?) < ?
          OR EXISTS (SELECT 1 FROM push_tokens WHERE token = ? AND user_id = ?)
       ON CONFLICT(token) DO UPDATE SET
         user_id = excluded.user_id,
         platform = excluded.platform,
         session_id = COALESCE(excluded.session_id, push_tokens.session_id),
         updated_at = excluded.updated_at`,
    )
      .bind(
        generateId(),
        userId,
        token,
        platform,
        sessionId,
        now,
        now,
        userId,
        MAX_PUSH_TOKENS_PER_USER,
        token,
        userId,
      )
      .run();

    if (registered.meta.changes === 0) {
      return json(
        {
          error: 'push_token_limit_reached',
          message: `An account may register at most ${MAX_PUSH_TOKENS_PER_USER} push tokens`,
          limit: MAX_PUSH_TOKENS_PER_USER,
        },
        409,
      );
    }

    return json({ ok: true });
  },
);

pushRouter.post(
  '/unregister',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const db = getSqlDb(env, request as unknown as Request);

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body;

    const token = (body as { token?: unknown } | null)?.token;
    if (typeof token !== 'string' || token.length === 0) {
      return json({ error: 'token is required' }, 400);
    }

    await db.prepare(
      'DELETE FROM push_tokens WHERE token = ? AND user_id = ?',
    )
      .bind(token, userId)
      .run();

    return json({ ok: true });
  },
);
