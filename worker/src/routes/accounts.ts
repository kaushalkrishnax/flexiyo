import { IRequest, Router } from 'itty-router';
import { getSqlDb } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import { rateLimitMiddleware } from '../middleware/rateLimit.js';
import { issueEmailVerificationCode, sendEmail, verifyEmailCode } from '../services/brevo.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { hashPassword } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';

export const accountsRouter = Router({ base: '/api/account' });

const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;
const DOB_RE = /^\d{4}-\d{2}-\d{2}$/;
const PASSWORD_OTP_TTL_SECONDS = 300;
const DATA_RESET_GRACE_SECONDS = 15 * 86_400;
const DELETION_GRACE_SECONDS = 30 * 86_400;

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

async function sha256Hex(value: string): Promise<string> {
  const bytes = new TextEncoder().encode(value);
  const digest = await crypto.subtle.digest('SHA-256', bytes);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

function generateSixDigitOtp(): string {
  const array = new Uint32Array(1);
  crypto.getRandomValues(array);
  return String(array[0] % 1_000_000).padStart(6, '0');
}

accountsRouter.get(
  '/',
  rateLimitMiddleware({ limit: 60, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);
    const installationId = (request as unknown as Request).headers.get('X-Installation-Id')?.trim() ?? '';

    const account = await db
      .prepare(
        `SELECT
           id,
           account_name,
           email,
           primary_email_verified,
           recovery_email,
           recovery_email_verified,
           dob,
           data_reset_scheduled_at,
           deletion_scheduled_at,
           created_at
         FROM users
         WHERE id = ?
         LIMIT 1`,
      )
      .bind(authReq.user.sub)
      .first<{
        id: string;
        account_name: string | null;
        email: string | null;
        primary_email_verified: number;
        recovery_email: string | null;
        recovery_email_verified: number;
        dob: string | null;
        data_reset_scheduled_at: number | null;
        deletion_scheduled_at: number | null;
        created_at: number;
      }>();

    if (!account) return json({ error: 'Account not found' }, 404);

    const sessionsRs = await db
      .prepare(
        `SELECT
           id,
           installation_id,
           status,
           jti,
           created_at
         FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
         ORDER BY created_at DESC`,
      )
      .bind(authReq.user.sub)
      .all<{
        id: number;
        installation_id: string;
        status: string;
        jti: string | null;
        created_at: number;
      }>();

    const sessions = sessionsRs.results ?? [];
    const currentSession = sessions.find(
      (s) =>
        (installationId && s.installation_id === installationId) ||
        (authReq.user.jti && s.jti === authReq.user.jti),
    ) ?? null;

    const currentSessionId = currentSession?.id ?? -1;

    const profilesRs = await db
      .prepare(
        `SELECT
           up.id,
           up.username,
           up.name,
           up.avatar_url,
           up.banner_url,
           up.profile_number,
           up.profile_type,
           up.is_private,
           up.deactivated_at,
           up.deletion_scheduled_at,
           up.created_at,
           CASE WHEN dpm.session_id IS NOT NULL THEN 1 ELSE 0 END AS is_mounted
         FROM user_profiles up
         LEFT JOIN device_profile_mounts dpm
           ON dpm.profile_id = up.id AND dpm.session_id = ?
         WHERE up.user_id = ?
         ORDER BY up.profile_number ASC`,
      )
      .bind(currentSessionId, authReq.user.sub)
      .all<{
        id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
        banner_url: string | null;
        profile_number: number;
        profile_type: string;
        is_private: number;
        deactivated_at: number | null;
        deletion_scheduled_at: number | null;
        created_at: number;
        is_mounted: number;
      }>();

    return json({
      account: {
        id: account.id,
        account_name: account.account_name ?? null,
        email: account.email ?? null,
        primary_email_verified: account.primary_email_verified === 1,
        recovery_email: account.recovery_email ?? null,
        recovery_email_verified: account.recovery_email_verified === 1,
        dob: account.dob ?? null,
        data_reset_scheduled_at: account.data_reset_scheduled_at ?? null,
        deletion_scheduled_at: account.deletion_scheduled_at ?? null,
        created_at: account.created_at,
        profile_quota: account.primary_email_verified === 1 ? 3 : 1,
      },
      profiles: (profilesRs.results ?? []).map((p) => ({
        id: p.id,
        username: p.username,
        name: p.name ?? null,
        avatar_url: p.avatar_url ?? null,
        banner_url: p.banner_url ?? null,
        profile_number: p.profile_number,
        profile_type: p.profile_type,
        is_private: p.is_private === 1,
        deactivated_at: p.deactivated_at ?? null,
        deletion_scheduled_at: p.deletion_scheduled_at ?? null,
        is_mounted: p.is_mounted === 1,
        created_at: p.created_at,
      })),
      sessions: sessions.map((s) => ({
        id: s.id,
        installation_id: s.installation_id,
        status: s.status,
        created_at: s.created_at,
        is_current: currentSession?.id === s.id,
      })),
    });
  },
);

accountsRouter.patch(
  '/details',
  rateLimitMiddleware({ limit: 20, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const body = bodyResult.body as {
      account_name?: string | null;
      dob?: string | null;
      email?: string | null;
    };

    const db = getSqlDb(env, request as unknown as Request);
    const existing = await db
      .prepare('SELECT id, email, primary_email_verified, account_name, dob FROM users WHERE id = ? LIMIT 1')
      .bind(authReq.user.sub)
      .first<{
        id: string;
        email: string | null;
        primary_email_verified: number;
        account_name: string | null;
        dob: string | null;
      }>();

    if (!existing) return json({ error: 'Account not found' }, 404);

    let nextAccountName = existing.account_name;
    if (body.account_name !== undefined) {
      const trimmed = (body.account_name ?? '').trim();
      if (trimmed.length > 80) {
        return json({ error: 'Account name must be 80 characters or fewer' }, 400);
      }
      nextAccountName = trimmed.length > 0 ? trimmed : null;
    }

    let nextDob = existing.dob;
    if (body.dob !== undefined) {
      const trimmed = (body.dob ?? '').trim();
      if (trimmed.length > 0 && !DOB_RE.test(trimmed)) {
        return json({ error: 'Date of birth must use YYYY MM DD format' }, 400);
      }
      nextDob = trimmed.length > 0 ? trimmed : null;
    }

    let nextEmail = existing.email;
    let nextVerified = existing.primary_email_verified;
    if (body.email !== undefined) {
      const normalized = (body.email ?? '').trim().toLowerCase();
      if (normalized.length === 0) {
        return json({ error: 'Primary email cannot be empty' }, 400);
      }
      if (!EMAIL_RE.test(normalized)) {
        return json({ error: 'Valid email address is required' }, 400);
      }
      if (normalized !== (existing.email ?? '').toLowerCase()) {
        const conflict = await db
          .prepare('SELECT id FROM users WHERE lower(email) = ? AND id <> ? LIMIT 1')
          .bind(normalized, authReq.user.sub)
          .first<{ id: string }>();
        if (conflict) {
          return json({ error: 'Email already registered with another account' }, 409);
        }
        nextEmail = normalized;
        nextVerified = 0;
      }
    }

    await db
      .prepare(
        `UPDATE users
         SET account_name = ?, dob = ?, email = ?, primary_email_verified = ?
         WHERE id = ?`,
      )
      .bind(nextAccountName, nextDob, nextEmail, nextVerified, authReq.user.sub)
      .run();

    return json({
      account_name: nextAccountName,
      dob: nextDob,
      email: nextEmail,
      primary_email_verified: nextVerified === 1,
    });
  },
);

accountsRouter.patch(
  '/recovery-email',
  rateLimitMiddleware({ limit: 15, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const body = bodyResult.body as { recovery_email?: string | null };
    const normalized = (body.recovery_email ?? '').trim().toLowerCase();

    if (normalized.length > 0 && !EMAIL_RE.test(normalized)) {
      return json({ error: 'Valid recovery email address is required' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const nextValue = normalized.length > 0 ? normalized : null;

    await db
      .prepare(
        `UPDATE users
         SET recovery_email = ?, recovery_email_verified = 0
         WHERE id = ?`,
      )
      .bind(nextValue, authReq.user.sub)
      .run();

    return json({
      recovery_email: nextValue,
      recovery_email_verified: false,
    });
  },
);

accountsRouter.post(
  '/verify-email/request',
  rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const body = bodyResult.body as { target?: 'primary' | 'recovery'; email?: string };
    const target = body.target === 'recovery' ? 'recovery' : 'primary';

    const db = getSqlDb(env, request as unknown as Request);
    const user = await db
      .prepare('SELECT email, recovery_email FROM users WHERE id = ? LIMIT 1')
      .bind(authReq.user.sub)
      .first<{ email: string | null; recovery_email: string | null }>();

    if (!user) return json({ error: 'Account not found' }, 404);

    const requestedEmail = (body.email ?? '').trim().toLowerCase();
    const targetEmail = requestedEmail || (target === 'recovery' ? user.recovery_email ?? '' : user.email ?? '');

    if (!targetEmail || !EMAIL_RE.test(targetEmail)) {
      return json({ error: 'No valid target email address configured' }, 400);
    }

    if (target === 'primary' && requestedEmail && requestedEmail !== (user.email ?? '').toLowerCase()) {
      const conflict = await db
        .prepare('SELECT id FROM users WHERE lower(email) = ? AND id <> ? LIMIT 1')
        .bind(requestedEmail, authReq.user.sub)
        .first<{ id: string }>();
      if (conflict) return json({ error: 'Email already registered with another account' }, 409);
      await db
        .prepare('UPDATE users SET email = ?, primary_email_verified = 0 WHERE id = ?')
        .bind(requestedEmail, authReq.user.sub)
        .run();
    } else if (target === 'recovery' && requestedEmail && requestedEmail !== (user.recovery_email ?? '').toLowerCase()) {
      await db
        .prepare('UPDATE users SET recovery_email = ?, recovery_email_verified = 0 WHERE id = ?')
        .bind(requestedEmail, authReq.user.sub)
        .run();
    }

    const { sent, capped, error, reason } = await issueEmailVerificationCode(
      env,
      authReq.user.sub,
      targetEmail,
    );

    if (capped) {
      return json({ error: 'Too many verification emails today. Try again tomorrow.' }, 429);
    }
    if (!sent) {
      return json({ error: error || 'Email delivery failed', reason: reason || 'delivery_failed' }, 502);
    }

    return json({ message: 'Verification code sent', email: targetEmail, target, codeSent: true });
  },
);

accountsRouter.post(
  '/verify-email/confirm',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const body = bodyResult.body as { target?: 'primary' | 'recovery'; code?: string };
    const target = body.target === 'recovery' ? 'recovery' : 'primary';
    const code = (body.code ?? '').trim();

    if (!/^\d{6}$/.test(code)) {
      return json({ error: 'Enter the 6 digit code from your email' }, 400);
    }

    const valid = await verifyEmailCode(env, authReq.user.sub, code);
    if (!valid) {
      return json({ error: 'That code is invalid or expired' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    if (target === 'recovery') {
      await db
        .prepare('UPDATE users SET recovery_email_verified = 1 WHERE id = ?')
        .bind(authReq.user.sub)
        .run();
    } else {
      await db
        .prepare('UPDATE users SET primary_email_verified = 1 WHERE id = ?')
        .bind(authReq.user.sub)
        .run();
    }

    return json({ verified: true, target });
  },
);

accountsRouter.post(
  '/password/request-otp',
  rateLimitMiddleware({ limit: 5, windowMs: 10 * 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    const body = bodyResult.ok ? (bodyResult.body as { target?: 'primary' | 'recovery' }) : {};

    const db = getSqlDb(env, request as unknown as Request);
    const user = await db
      .prepare(
        `SELECT email, primary_email_verified, recovery_email, recovery_email_verified
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(authReq.user.sub)
      .first<{
        email: string | null;
        primary_email_verified: number;
        recovery_email: string | null;
        recovery_email_verified: number;
      }>();

    if (!user) return json({ error: 'Account not found' }, 404);

    let destination: string | null = null;
    if (body.target === 'recovery' && user.recovery_email_verified === 1 && user.recovery_email) {
      destination = user.recovery_email;
    } else if (user.primary_email_verified === 1 && user.email) {
      destination = user.email;
    } else if (user.recovery_email_verified === 1 && user.recovery_email) {
      destination = user.recovery_email;
    }

    if (!destination) {
      return json({ error: 'Verify your primary or recovery email before resetting password' }, 403);
    }

    const otp = generateSixDigitOtp();
    const tokenHash = await sha256Hex(`${authReq.user.sub}:${otp}`);
    const expiresAt = Math.floor(Date.now() / 1000) + PASSWORD_OTP_TTL_SECONDS;

    await db
      .prepare(
        `UPDATE users
         SET password_reset_token_hash = ?, password_reset_expires_at = ?
         WHERE id = ?`,
      )
      .bind(tokenHash, expiresAt, authReq.user.sub)
      .run();

    const mail = await sendEmail({
      env,
      to: destination,
      subject: 'Your Flexiyo password change code',
      html: `<p>Your password change code is <strong>${otp}</strong>.</p><p>This code expires in 5 minutes.</p>`,
      text: `Your Flexiyo password change code is ${otp}. This code expires in 5 minutes.`,
    });

    if (!mail.ok) {
      return json({ error: mail.error || 'Failed to send password OTP' }, 502);
    }

    return json({
      sent: true,
      email: destination,
      expires_at: expiresAt,
      ttl_seconds: PASSWORD_OTP_TTL_SECONDS,
    });
  },
);

accountsRouter.post(
  '/password/change',
  rateLimitMiddleware({ limit: 10, windowMs: 10 * 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const bodyResult = await readJsonBody(request as unknown as Request);
    if (!bodyResult.ok) return bodyResult.response;

    const body = bodyResult.body as { otp?: string; new_password?: string };
    const otp = (body.otp ?? '').trim();
    const newPassword = body.new_password ?? '';

    if (!/^\d{6}$/.test(otp)) {
      return json({ error: 'Enter the 6 digit OTP code' }, 400);
    }
    if (newPassword.length < 8) {
      return json({ error: 'New password must be at least 8 characters' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const user = await db
      .prepare(
        `SELECT password_reset_token_hash, password_reset_expires_at
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(authReq.user.sub)
      .first<{
        password_reset_token_hash: string | null;
        password_reset_expires_at: number | null;
      }>();

    if (!user) return json({ error: 'Account not found' }, 404);

    const now = Math.floor(Date.now() / 1000);
    if (!user.password_reset_token_hash || !user.password_reset_expires_at || user.password_reset_expires_at < now) {
      return json({ error: 'Password OTP is invalid or expired' }, 400);
    }

    const candidateHash = await sha256Hex(`${authReq.user.sub}:${otp}`);
    if (candidateHash !== user.password_reset_token_hash) {
      return json({ error: 'Password OTP is invalid or expired' }, 400);
    }

    const newPasswordHash = await hashPassword(newPassword);
    const currentJti = authReq.user.jti ?? '';

    const otherSessions = await db
      .prepare(
        `SELECT id, jti
         FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL AND COALESCE(jti, '') <> ?`,
      )
      .bind(authReq.user.sub, currentJti)
      .all<{ id: number; jti: string | null }>();

    const statements = [
      db
        .prepare(
          `UPDATE users
           SET password_hash = ?, password_reset_token_hash = NULL, password_reset_expires_at = NULL
           WHERE id = ?`,
        )
        .bind(newPasswordHash, authReq.user.sub),
      db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out', revoked_at = ?
           WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL AND COALESCE(jti, '') <> ?`,
        )
        .bind(now, authReq.user.sub, currentJti),
    ];

    for (const s of otherSessions.results ?? []) {
      if (s.jti) {
        statements.push(
          db
            .prepare(
              `INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at)
               VALUES (?, ?, ?)`,
            )
            .bind(s.jti, authReq.user.sub, now + 7 * 86_400),
        );
      }
    }

    await db.batch(statements);

    return json({
      changed: true,
      revoked_sessions_count: (otherSessions.results ?? []).length,
    });
  },
);

accountsRouter.get(
  '/export',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);

    const account = await db
      .prepare(
        `SELECT id, account_name, email, primary_email_verified, recovery_email,
                recovery_email_verified, dob, data_reset_scheduled_at,
                deletion_scheduled_at, created_at
         FROM users WHERE id = ? LIMIT 1`,
      )
      .bind(authReq.user.sub)
      .first();

    if (!account) return json({ error: 'Account not found' }, 404);

    const profilesRs = await db
      .prepare(
        `SELECT id, username, name, pronouns, bio_work, bio_text, bio_links,
                avatar_url, banner_url, based_in, profile_number, profile_type,
                is_private, deactivated_at, deletion_scheduled_at, created_at, updated_at
         FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC`,
      )
      .bind(authReq.user.sub)
      .all<{ id: string }>();

    const profileIds = (profilesRs.results ?? []).map((p) => p.id);

    let followers: unknown[] = [];
    let following: unknown[] = [];
    if (profileIds.length > 0) {
      const placeholders = profileIds.map(() => '?').join(', ');
      const followersRs = await db
        .prepare(
          `SELECT follower_profile_id, following_profile_id, created_at
           FROM followers
           WHERE following_profile_id IN (${placeholders})`,
        )
        .bind(...profileIds)
        .all();
      const followingRs = await db
        .prepare(
          `SELECT follower_profile_id, following_profile_id, created_at
           FROM followers
           WHERE follower_profile_id IN (${placeholders})`,
        )
        .bind(...profileIds)
        .all();
      followers = followersRs.results ?? [];
      following = followingRs.results ?? [];
    }

    const sessionsRs = await db
      .prepare(
        `SELECT id, installation_id, status, created_at, revoked_at
         FROM user_sessions WHERE user_id = ? ORDER BY created_at DESC`,
      )
      .bind(authReq.user.sub)
      .all();

    return json({
      exported_at: Math.floor(Date.now() / 1000),
      account,
      profiles: profilesRs.results ?? [],
      social_graph: {
        followers,
        following,
      },
      sessions: sessionsRs.results ?? [],
    });
  },
);

accountsRouter.post(
  '/schedule-reset',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);
    const scheduledAt = Math.floor(Date.now() / 1000) + DATA_RESET_GRACE_SECONDS;

    await db
      .prepare('UPDATE users SET data_reset_scheduled_at = ? WHERE id = ?')
      .bind(scheduledAt, authReq.user.sub)
      .run();

    return json({ data_reset_scheduled_at: scheduledAt });
  },
);

accountsRouter.post(
  '/cancel-reset',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);

    await db
      .prepare('UPDATE users SET data_reset_scheduled_at = NULL WHERE id = ?')
      .bind(authReq.user.sub)
      .run();

    return json({ data_reset_scheduled_at: null });
  },
);

accountsRouter.post(
  '/schedule-deletion',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);
    const scheduledAt = Math.floor(Date.now() / 1000) + DELETION_GRACE_SECONDS;

    await db
      .prepare('UPDATE users SET deletion_scheduled_at = ? WHERE id = ?')
      .bind(scheduledAt, authReq.user.sub)
      .run();

    return json({ deletion_scheduled_at: scheduledAt });
  },
);

accountsRouter.post(
  '/cancel-deletion',
  rateLimitMiddleware({ limit: 10, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const db = getSqlDb(env, request as unknown as Request);

    await db
      .prepare('UPDATE users SET deletion_scheduled_at = NULL WHERE id = ?')
      .bind(authReq.user.sub)
      .run();

    return json({ deletion_scheduled_at: null });
  },
);

accountsRouter.delete(
  '/sessions/:sessionId',
  rateLimitMiddleware({ limit: 20, windowMs: 60_000 }),
  // @ts-ignore
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  // @ts-ignore
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const { sessionId } = request.params as { sessionId: string };
    const idNum = Number(sessionId);
    if (!Number.isInteger(idNum) || idNum <= 0) {
      return json({ error: 'Invalid session id' }, 400);
    }

    const db = getSqlDb(env, request as unknown as Request);
    const session = await db
      .prepare('SELECT id, jti FROM user_sessions WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(idNum, authReq.user.sub)
      .first<{ id: number; jti: string | null }>();

    if (!session) return json({ error: 'Session not found' }, 404);

    const now = Math.floor(Date.now() / 1000);
    const statements = [
      db
        .prepare("UPDATE user_sessions SET status = 'logged_out', revoked_at = ? WHERE id = ?")
        .bind(now, idNum),
      db.prepare('DELETE FROM device_profile_mounts WHERE session_id = ?').bind(idNum),
    ];
    if (session.jti) {
      statements.push(
        db
          .prepare('INSERT OR IGNORE INTO token_revocations (jti, user_id, expires_at) VALUES (?, ?, ?)')
          .bind(session.jti, authReq.user.sub, now + 7 * 86_400),
      );
    }

    await db.batch(statements);
    return json({ revoked: true, session_id: idNum });
  },
);
