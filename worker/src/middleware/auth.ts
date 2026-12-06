import type { Env, JWTPayload } from '../types.js';
import { verifyJWT } from '../utils/jwt.js';
import { getSqlDb } from '../database/turso.js';

export async function authMiddleware(
  request: Request,
  env: Env,
): Promise<Response | undefined> {
  const authHeader = request.headers.get('Authorization');
  if (!authHeader || !authHeader.startsWith('Bearer ')) {
    return new Response(JSON.stringify({ error: 'Missing or malformed Authorization header' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const token = authHeader.slice(7);

  let payload: Record<string, unknown> | null;
  try {
    payload = await verifyJWT(token, env.JWT_SECRET);
  } catch {
    payload = null;
  }

  if (!payload) {
    return new Response(JSON.stringify({ error: 'Invalid or expired token' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const db = getSqlDb(env, request);
  const jti = payload['jti'] as string | undefined;
  if (jti) {
    const revoked = await db.prepare(
      'SELECT jti FROM token_revocations WHERE jti = ?',
    )
      .bind(jti)
      .first<{ jti: string }>();

    if (revoked) {
      return new Response(JSON.stringify({ error: 'Token has been revoked' }), {
        status: 401,
        headers: { 'Content-Type': 'application/json' },
      });
    }
  }

  const userId = payload['sub'] as string;
  const headerProfileId = request.headers.get('X-Profile-Id')?.trim();
  let profileId: string | undefined;

  if (headerProfileId) {
    const owned = await db
      .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(headerProfileId, userId)
      .first<{ id: string }>();
    if (!owned) {
      return new Response(JSON.stringify({ error: 'Invalid or unauthorized X-Profile-Id' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    profileId = owned.id;
  } else {
    const primary = await db
      .prepare(
        'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
      )
      .bind(userId)
      .first<{ id: string }>();
    profileId = primary?.id;
  }

  if (!profileId) {
    return new Response(JSON.stringify({ error: 'Profile not found' }), {
      status: 403,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const authRequest = request as unknown as Record<string, unknown>;
  authRequest['user'] = payload as unknown as JWTPayload;
  authRequest['profileId'] = profileId;
  return undefined;
}
