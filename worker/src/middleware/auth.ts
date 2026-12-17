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
  const userId = payload['sub'] as string;
  const headerProfileId = request.headers.get('X-Profile-Id')?.trim();
<<<<<<< HEAD

  const profileStmt = headerProfileId
    ? db
        .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
        .bind(headerProfileId, userId)
    : db
        .prepare(
          'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
        )
        .bind(userId);

  const batchStmts = jti
    ? [
        db.prepare('SELECT jti FROM token_revocations WHERE jti = ?').bind(jti),
        profileStmt,
      ]
    : [profileStmt];

  const batchResults = await db.batch(batchStmts);
  if (jti) {
    if (batchResults[0]?.results?.length) {
      return new Response(JSON.stringify({ error: 'Token has been revoked' }), {
        status: 401,
        headers: { 'Content-Type': 'application/json' },
      });
    }
  }

  const profileRow = (jti ? batchResults[1] : batchResults[0])?.results?.[0] as
    | { id: string }
    | undefined;
  const profileId = profileRow?.id;

  if (!profileId) {
    return new Response(
      JSON.stringify({
        error: headerProfileId ? 'Invalid or unauthorized X-Profile-Id' : 'Profile not found',
      }),
      {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      },
    );
=======
  const installationId = request.headers.get('X-Installation-Id')?.trim();

  const statements = [
    jti
      ? db.prepare('SELECT jti FROM token_revocations WHERE jti = ?').bind(jti)
      : db.prepare('SELECT NULL AS jti WHERE 0'),
    headerProfileId
      ? db
          .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
          .bind(headerProfileId, userId)
      : db
          .prepare(
            'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
          )
          .bind(userId),
    ...(installationId
      ? [
          db
            .prepare(
              'SELECT * FROM user_sessions WHERE user_id = ? AND installation_id = ?',
            )
            .bind(userId, installationId),
        ]
      : []),
  ];

  const batchResults = await db.batch(statements);
  if (jti && (batchResults[0]?.results?.length ?? 0) > 0) {
    return new Response(JSON.stringify({ error: 'Token has been revoked' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
>>>>>>> origin/feat/private-feed-e2ee
  }

  const profileRow = batchResults[1]?.results?.[0] as { id?: string } | undefined;
  const profileId = profileRow?.id;
  if (!profileId) {
    return new Response(
      JSON.stringify({
        error: headerProfileId
          ? 'Invalid or unauthorized X-Profile-Id'
          : 'Profile not found',
      }),
      {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      },
    );
  }

  const authRequest = request as unknown as Record<string, unknown>;
  authRequest['user'] = payload as unknown as JWTPayload;
  authRequest['profileId'] = profileId;
  if (installationId) {
    authRequest['_resolvedDevice'] = batchResults[2]?.results?.[0] ?? null;
  }
  return undefined;
}
