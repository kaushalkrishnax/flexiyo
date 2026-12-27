import { IRequest, Router } from 'itty-router';
import { eq } from 'drizzle-orm';
import { z } from 'zod';
import { getDb } from '../database/db.js';
import { tokenRevocations, userProfiles, users } from '../database/schema.js';
import type { Env, AuthenticatedRequest } from '../types.js';
import { hashPassword, verifyPassword, generateId } from '../utils/crypto.js';
import { signJWT } from '../utils/jwt.js';
import { authMiddleware } from '../middleware/auth.js';
import { rateLimitMiddleware } from '../middleware/rateLimit.js';
import { issueEmailVerificationCode, verifyEmailCodeWithEmail } from '../services/brevo.js';
import { readJsonBody } from '../utils/http.js';
import { getSqlDb } from '../database/turso.js';
import {
  createSession,
  enforceSingleSessionOnLogin,
  revokeMatchingSessions,
} from '../services/sessions.js';

export const authRouter = Router({ base: '/api/auth' });

const registerSchema = z.object({
  username: z
    .string()
    .min(3, 'Username must be at least 3 characters')
    .max(30, 'Username must be at most 30 characters')
    .regex(/^[a-zA-Z0-9_.]+$/, 'Username may only contain letters, numbers, underscores, and dots'),
  password: z
    .string()
    .min(8, 'Password must be at least 8 characters')
    .max(128, 'Password must be at most 128 characters'),
  email: z.string().email().optional(),
  sessionDeviceHash: z.string().min(1).max(128).optional(),
});

const loginSchema = z.object({
  username: z.string().min(1),
  password: z.string().min(1),
  sessionDeviceHash: z.string().min(1).max(128).optional(),
});

const googleAuthSchema = z.object({
  idToken: z.string().min(1),
  sessionDeviceHash: z.string().min(1).max(128).optional(),
});

authRouter.post(
  '/register',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body;

    const parsed = registerSchema.safeParse(body);
    if (!parsed.success) {
      return new Response(
        JSON.stringify({ error: 'Validation failed', details: parsed.error.flatten() }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const { username, password } = parsed.data;
    const sqlDb = getSqlDb(env);

    const existing = await sqlDb
      .prepare('SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE LIMIT 1')
      .bind(username)
      .first<{ id: string }>();

    if (existing) {
      return new Response(JSON.stringify({ error: 'Username already taken' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const userId = generateId();
    const profileId = generateId();
    const passwordHash = await hashPassword(password);
    const now = Math.floor(Date.now() / 1000);

    await sqlDb.batch([
      sqlDb
        .prepare('INSERT INTO users (id, password_hash, created_at) VALUES (?, ?, ?)')
        .bind(userId, passwordHash, now),
      sqlDb
        .prepare(
          `INSERT INTO user_profiles (id, user_id, username, profile_number, created_at, updated_at)
           VALUES (?, ?, ?, 1, ?, ?)`,
        )
        .bind(profileId, userId, username, now, now),
    ]);

    const jti = generateId();
    const token = await signJWT(
      { sub: userId, username, jti },
      env.JWT_SECRET,
      604800,
    );
    await createSession(sqlDb, {
      userId,
      jti,
      sessionDeviceHash: parsed.data.sessionDeviceHash?.trim() || `legacy:${jti}`,
      isPaired: false,
    });

    return new Response(
      JSON.stringify({
        token,
        profile_id: profileId,
        user: { id: userId, username, emailVerified: false, createdAt: now },
      }),
      { status: 201, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

authRouter.post(
  '/login',
  rateLimitMiddleware({ limit: 15, windowMs: 60_000 }),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body;

    const parsed = loginSchema.safeParse(body);
    if (!parsed.success) {
      return new Response(
        JSON.stringify({ error: 'Validation failed', details: parsed.error.flatten() }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const { username, password } = parsed.data;
    const sqlDb = getSqlDb(env);

    const user = await sqlDb
      .prepare(
        `SELECT
           u.id AS id,
           up.id AS profile_id,
           up.username AS username,
           u.password_hash AS password_hash,
           u.email AS email,
           u.created_at AS created_at,
           up.deactivated_at AS deactivated_at
         FROM user_profiles up
         INNER JOIN users u ON u.id = up.user_id
         WHERE up.username = ? COLLATE NOCASE
         LIMIT 1`,
      )
      .bind(username)
      .first<{
        id: string;
        profile_id: string;
        username: string;
        password_hash: string;
        email: string | null;
        created_at: number;
        deactivated_at: number | null;
      }>();

    if (!user) {
      // Perform a dummy hash to prevent timing attacks leaking whether the user exists
      await hashPassword(password);
      return new Response(JSON.stringify({ error: 'Invalid credentials' }), {
        status: 401,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const valid = await verifyPassword(password, user.password_hash);
    if (!valid) {
      return new Response(JSON.stringify({ error: 'Invalid credentials' }), {
        status: 401,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (user.deactivated_at != null) {
      const now = Math.floor(Date.now() / 1000);
      await sqlDb
        .prepare('UPDATE user_profiles SET deactivated_at = NULL, updated_at = ? WHERE id = ?')
        .bind(now, user.profile_id)
        .run();
    }

    const jti = generateId();
    const token = await signJWT(
      { sub: user.id, username: user.username, jti },
      env.JWT_SECRET,
      604800,
    );
    await enforceSingleSessionOnLogin(env, sqlDb, {
      userId: user.id,
      newJti: jti,
      sessionDeviceHash: parsed.data.sessionDeviceHash,
    });

    return new Response(
      JSON.stringify({
        token,
        profile_id: user.profile_id,
        user: {
          id: user.id,
          username: user.username,
          email: user.email ?? null,
          emailVerified: Boolean(user.email && user.email.trim().length > 0),
          createdAt: user.created_at,
        },
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

authRouter.post(
  '/logout',
  // @ts-ignore
  (req: IRequest, env: Env, _ctx: ExecutionContext) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { jti, exp, sub } = authReq.user;

    if (jti) {
      const db = getDb(env);
      await db.insert(tokenRevocations).values({
        jti,
        userId: sub,
        expiresAt: exp,
      }).onConflictDoNothing().run();
      await revokeMatchingSessions(getSqlDb(env), sub);
    }

    return new Response(JSON.stringify({ message: 'Logged out successfully' }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

authRouter.get(
  '/me',
  // @ts-ignore
  (req: IRequest, env: Env, _ctx: ExecutionContext) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { sub } = authReq.user;

    const sqlDb = getSqlDb(env);
    const user = await sqlDb
      .prepare(
        `SELECT
           u.id AS id,
           up.id AS profile_id,
           up.username AS username,
           u.email AS email,
           u.created_at AS created_at
         FROM users u
         LEFT JOIN user_profiles up
           ON up.user_id = u.id AND up.profile_number = 1
         WHERE u.id = ?
         LIMIT 1`,
      )
      .bind(sub)
      .first<{
        id: string;
        profile_id: string | null;
        username: string | null;
        email: string | null;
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
        emailVerified: Boolean(user.email && user.email.trim().length > 0),
        createdAt: user.created_at,
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

authRouter.get(
  '/check-username',
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const url = new URL(request.url);
    const username = (url.searchParams.get('username') || '').trim();

    if (!username) {
      return new Response(JSON.stringify({ available: false, error: 'Username is required' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (username.length < 3) {
      return new Response(
        JSON.stringify({ available: false, message: 'Username must be at least 3 characters.' }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    if (username.length > 30) {
      return new Response(
        JSON.stringify({ available: false, message: 'Username must be at most 30 characters.' }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    if (!/^[a-zA-Z0-9_.]+$/.test(username)) {
      return new Response(
        JSON.stringify({ available: false, message: 'Username may only contain letters, numbers, underscores, and dots.' }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const sqlDb = getSqlDb(env);
    const existing = await sqlDb
      .prepare('SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE LIMIT 1')
      .bind(username)
      .first<{ id: string }>();

    if (existing) {
      return new Response(
        JSON.stringify({ available: false, message: `The username ${username} is not available.` }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    return new Response(
      JSON.stringify({ available: true, message: 'Username is available' }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

export const handleGoogleOAuth = async (request: IRequest, env: Env): Promise<Response> => {
  const bodyResult = await readJsonBody(request);
  if (!bodyResult.ok) return bodyResult.response;
  const body = bodyResult.body;

  const parsed = googleAuthSchema.safeParse(body);
  if (!parsed.success) {
    return new Response(
      JSON.stringify({ error: 'Validation failed', details: parsed.error.flatten() }),
      { status: 400, headers: { 'Content-Type': 'application/json' } },
    );
  }

  const { idToken } = parsed.data;
  if (!env.GOOGLE_OAUTH_CLIENT_ID) {
    return new Response(JSON.stringify({ error: 'Google sign-in is not configured' }), {
      status: 503,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  let tokenInfo: {
    aud?: string;
    email?: string;
    sub?: string;
    name?: string;
    iss?: string;
    email_verified?: string | boolean;
  };
  try {
    const res = await fetch(
      `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(idToken)}`,
    );
    if (!res.ok) throw new Error(`tokeninfo ${res.status}`);
    tokenInfo = await res.json();
  } catch (error) {
    console.error('Google token verification failed', error);
    return new Response(JSON.stringify({ error: 'Invalid Google ID token' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const verifiedEmail = tokenInfo.email?.toLowerCase();
  const verifiedGoogleId = tokenInfo.sub;
  const emailVerified = tokenInfo.email_verified === true || tokenInfo.email_verified === 'true';
  const validIssuer = tokenInfo.iss === 'accounts.google.com' || tokenInfo.iss === 'https://accounts.google.com';
  if (
    tokenInfo.aud !== env.GOOGLE_OAUTH_CLIENT_ID ||
    !validIssuer ||
    !emailVerified ||
    !verifiedEmail ||
    !verifiedGoogleId
  ) {
    return new Response(JSON.stringify({ error: 'Invalid Google ID token' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }
  const displayName = tokenInfo.name;

  const db = getDb(env);

  // Search existing user by googleId or email
  let existingUser: typeof users.$inferSelect | undefined;
  if (verifiedGoogleId) {
    const rows = await db.select().from(users).where(eq(users.googleId, verifiedGoogleId)).limit(1).all();
    existingUser = rows[0];
  }

  if (!existingUser && verifiedEmail) {
    const rows = await db.select().from(users).where(eq(users.email, verifiedEmail)).limit(1).all();
    existingUser = rows[0];
    if (existingUser && verifiedGoogleId && !existingUser.googleId) {
      await db.update(users).set({ googleId: verifiedGoogleId }).where(eq(users.id, existingUser.id)).run();
    }
  }

  const now = Math.floor(Date.now() / 1000);
  const sqlDb = getSqlDb(env);
  let userId: string;
  let profileId: string;
  let username: string;

  if (existingUser) {
    userId = existingUser.id;
    const primaryProfile = await sqlDb
      .prepare(
        `SELECT id, username, deactivated_at FROM user_profiles
         WHERE user_id = ?
         ORDER BY profile_number ASC
         LIMIT 1`,
      )
      .bind(userId)
      .first<{ id: string; username: string; deactivated_at: number | null }>();
    if (primaryProfile) {
      profileId = primaryProfile.id;
      username = primaryProfile.username;
      if (primaryProfile.deactivated_at != null) {
        await sqlDb
          .prepare('UPDATE user_profiles SET deactivated_at = NULL, updated_at = ? WHERE id = ?')
          .bind(now, profileId)
          .run();
      }
    } else {
      const base = (displayName || verifiedEmail?.split('@')[0] || 'user')
        .toLowerCase()
        .replace(/[^a-z0-9_.]/g, '')
        .slice(0, 15);
      const suffix = Math.floor(100000 + Math.random() * 900000);
      username = `${base}.${suffix}`;
      profileId = generateId();
      await db.insert(userProfiles).values({
        id: profileId,
        userId,
        username,
        name: displayName ?? null,
        profileNumber: 1,
        createdAt: now,
        updatedAt: now,
      }).run();
    }
    const updates: Partial<typeof users.$inferInsert> = {};
    if (!existingUser.email && verifiedEmail) updates.email = verifiedEmail;
    if (!existingUser.googleId && verifiedGoogleId) updates.googleId = verifiedGoogleId;
    if (Object.keys(updates).length > 0) {
      await db.update(users).set(updates).where(eq(users.id, existingUser.id)).run();
    }
  } else {
    const base = (displayName || verifiedEmail?.split('@')[0] || 'user')
      .toLowerCase()
      .replace(/[^a-z0-9_.]/g, '')
      .slice(0, 15);
    const suffix = Math.floor(100000 + Math.random() * 900000);
    username = `${base}.${suffix}`;
    userId = generateId();
    profileId = generateId();

    await sqlDb.batch([
      sqlDb
        .prepare(
          `INSERT INTO users (id, email, google_id, password_hash, created_at)
           VALUES (?, ?, ?, '', ?)`,
        )
        .bind(userId, verifiedEmail || null, verifiedGoogleId || null, now),
      sqlDb
        .prepare(
          `INSERT INTO user_profiles (id, user_id, username, name, profile_number, created_at, updated_at)
           VALUES (?, ?, ?, ?, 1, ?, ?)`,
        )
        .bind(profileId, userId, username, displayName ?? null, now, now),
    ]);
  }

  const jti = generateId();
  const token = await signJWT(
    { sub: userId, username, jti },
    env.JWT_SECRET,
    604800,
  );
  await enforceSingleSessionOnLogin(env, sqlDb, {
    userId,
    newJti: jti,
    sessionDeviceHash: parsed.data.sessionDeviceHash,
  });

  return new Response(
    JSON.stringify({
      token,
      profile_id: profileId,
      user: {
        id: userId,
        username,
        email: verifiedEmail,
        emailVerified: true,
        createdAt: now,
      },
      isNewUser: !existingUser,
    }),
    { status: 200, headers: { 'Content-Type': 'application/json' } },
  );
};

authRouter.post(
  '/google',
  rateLimitMiddleware({ limit: 15, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => handleGoogleOAuth(req, env),
);

authRouter.post(
  '/oauth-callback',
  rateLimitMiddleware({ limit: 15, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => handleGoogleOAuth(req, env),
);

authRouter.post(
  '/email',
  rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body as { email?: string; code?: string };

    const email = (body.email || '').trim().toLowerCase();
    if (!email || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
      return new Response(JSON.stringify({ error: 'Valid email address is required' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const authReq = request as unknown as AuthenticatedRequest;
    const db = getDb(env);

    const existing = await db
      .select({ id: users.id })
      .from(users)
      .where(eq(users.email, email))
      .limit(1)
      .all();

    if (existing.length > 0 && existing[0].id !== authReq.user.sub) {
      return new Response(JSON.stringify({ error: 'Email already registered with another account' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const { sent, capped, error: emailError, reason } = await issueEmailVerificationCode(
      env,
      authReq.user.sub,
      email,
    );

    if (capped) {
      // Hitting the send budget twice in a row should never surprise the user, so the account keeps the just saved address either way.
      return new Response(
        JSON.stringify({
          error: 'Too many verification emails today. Try again tomorrow.',
        }),
        { status: 429, headers: { 'Content-Type': 'application/json' } },
      );
    }

    if (!sent) {
      return new Response(
        JSON.stringify({
          error: emailError || 'Email delivery failed',
          reason: reason || 'delivery_failed',
          email,
          verified: false,
          codeSent: false,
        }),
        { status: 502, headers: { 'Content-Type': 'application/json' } },
      );
    }

    return new Response(
      JSON.stringify({
        message: 'Verification code sent to your email',
        email,
        verified: false,
        codeSent: true,
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

authRouter.post(
  '/email/verify',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env, _ctx: ExecutionContext): Promise<Response> => {
    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body as { email?: string; code?: string };

    const code = (body.code || '').trim();
    if (!/^\d{6}$/.test(code)) {
      return new Response(JSON.stringify({ error: 'Enter the 6-digit code from your email' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    // Verify the code server side: hashed match, TTL, and a per code attempt ceiling , guessing is impossible even with this endpoint rate limited.
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getDb(env);
    const check = await verifyEmailCodeWithEmail(env, authReq.user.sub, code);
    if (!check.ok || !check.email) {
      return new Response(JSON.stringify({ error: 'That code is invalid or expired' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    await db.update(users).set({ email: check.email.toLowerCase() }).where(eq(users.id, authReq.user.sub)).run();

    return new Response(
      JSON.stringify({ message: 'Email verified successfully', verified: true, email: check.email }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);
