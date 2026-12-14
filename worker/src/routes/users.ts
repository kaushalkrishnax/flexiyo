import { IRequest, Router } from 'itty-router';
import { and, like, ne } from 'drizzle-orm';
import type { Env, AuthenticatedRequest } from '../types.js';
import { getDb } from '../database/db.js';
import { getSqlDb } from '../database/turso.js';
import { userProfiles } from '../database/schema.js';
import { authMiddleware } from '../middleware/auth.js';
import { rateLimitMiddleware } from '../middleware/rateLimit.js';

export const usersRouter = Router({ base: '/api/users' });

usersRouter.get(
  '/me',
  // @ts-ignore — itty-router v5 handler arity
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore — itty-router v5 handler arity
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const sqlDb = getSqlDb(env);
    const user = await sqlDb
      .prepare(
        `SELECT
           u.id AS id,
           up.id AS profile_id,
           up.username AS username,
           u.email AS email,
           u.primary_email_verified AS primary_email_verified,
           u.created_at AS created_at
         FROM users u
         LEFT JOIN user_profiles up
           ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ?
         LIMIT 1`,
      )
      .bind(authReq.user.sub)
      .first<{
        id: string;
        profile_id: string | null;
        username: string | null;
        email: string | null;
        primary_email_verified: number;
        created_at: number;
      }>();

    if (!user) {
      return new Response(JSON.stringify({ error: 'User not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    return new Response(
      JSON.stringify({
        id: user.id,
        profile_id: user.profile_id,
        username: user.username ?? 'user',
        email: user.email ?? null,
        emailVerified: user.primary_email_verified === 1,
        createdAt: user.created_at,
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

const VALID_NOTIF_MODES = new Set(['everyone', 'followers', 'disabled']);

usersRouter.get(
  '/me/notifications',
  // @ts-ignore — itty-router v5 handler arity
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore — itty-router v5 handler arity
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const sqlDb = getSqlDb(env);
    const row = await sqlDb
      .prepare(
        'SELECT push_recieve, push_show_content FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1',
      )
      .bind(authReq.user.sub)
      .first<{ push_recieve: string | null; push_show_content: string | null }>();
    return new Response(
      JSON.stringify({
        receiveMode: row?.push_recieve ?? 'everyone',
        showContentMode: row?.push_show_content ?? 'everyone',
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

usersRouter.patch(
  '/me/notifications',
  // @ts-ignore — itty-router v5 handler arity
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore — itty-router v5 handler arity
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    let body: { receiveMode?: string; showContentMode?: string };
    try {
      body = (await request.json()) as {
        receiveMode?: string;
        showContentMode?: string;
      };
    } catch {
      return new Response(JSON.stringify({ error: 'Invalid JSON body' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    const receiveMode = body.receiveMode;
    const showContentMode = body.showContentMode;
    if (
      (receiveMode != null && !VALID_NOTIF_MODES.has(receiveMode)) ||
      (showContentMode != null && !VALID_NOTIF_MODES.has(showContentMode))
    ) {
      return new Response(JSON.stringify({ error: 'Invalid notification mode' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    const sqlDb = getSqlDb(env);
    await sqlDb
      .prepare(
        `UPDATE push_tokens
         SET push_recieve = COALESCE(?, push_recieve),
             push_show_content = COALESCE(?, push_show_content)
         WHERE user_id = ?`,
      )
      .bind(receiveMode ?? null, showContentMode ?? null, authReq.user.sub)
      .run();
    return new Response(JSON.stringify({ ok: true }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

usersRouter.get(
  '/search',
  rateLimitMiddleware({ limit: 30, windowMs: 60_000 }),
  // @ts-ignore — itty-router v5 handler arity
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore — itty-router v5 handler arity
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const url = new URL(request.url);
    const q = url.searchParams.get('q') ?? '';

    if (!q || q.length < 1) {
      return new Response(JSON.stringify({ error: 'Search query "q" is required' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (q.length > 30) {
      return new Response(JSON.stringify({ error: 'Query too long' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const db = getDb(env);
    const pattern = `${q}%`;
    const rows = await db
      .select({
        id: userProfiles.userId,
        profile_id: userProfiles.id,
        username: userProfiles.username,
        name: userProfiles.name,
        avatar_url: userProfiles.avatarUrl,
      })
      .from(userProfiles)
      .where(and(like(userProfiles.username, pattern), ne(userProfiles.userId, authReq.user.sub)))
      .limit(20)
      .all();

    return new Response(JSON.stringify(rows), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);
