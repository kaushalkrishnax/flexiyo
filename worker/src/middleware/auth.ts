import { getRequestContainer } from '../container.js';
import { verifyJWT } from '../ports/crypto.port.js';
import type { Env, JWTPayload } from '../types.js';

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

  const { db } = getRequestContainer(request, env);
  const jti = payload['jti'] as string | undefined;
  const userId = payload['sub'] as string;
  const headerProfileId = request.headers.get('X-Profile-Id')?.trim();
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

  const sessionRow = installationId
    ? (batchResults[2]?.results?.[0] as
        | { id?: number; status?: string; jti?: string | null }
        | undefined)
    : undefined;
  if (
    installationId &&
    (!sessionRow ||
      sessionRow.status !== 'active' ||
      (jti != null && sessionRow.jti !== jti))
  ) {
    return new Response(JSON.stringify({ error: 'Login session is no longer active' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const authRequest = request as unknown as Record<string, unknown>;
  authRequest['user'] = payload as unknown as JWTPayload;
  authRequest['profileId'] = profileId;
  if (installationId) {
    authRequest['_resolvedDevice'] = sessionRow ?? null;
    authRequest['sessionId'] = sessionRow?.id;
  }
  return undefined;
}