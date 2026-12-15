import type { SqlDatabase } from '../database/turso.js';

export async function isEmailVerified(db: SqlDatabase, userId: string): Promise<boolean> {
  const row = await db
    .prepare('SELECT email FROM users WHERE id = ? LIMIT 1')
    .bind(userId)
    .first<{ email: string | null }>();
  return Boolean(row?.email && row.email.trim().length > 0);
}

export function emailVerificationRequiredResponse(feature: string): Response {
  return new Response(
    JSON.stringify({
      error: 'Email verification required',
      code: 'EMAIL_VERIFICATION_REQUIRED',
      feature,
    }),
    { status: 403, headers: { 'Content-Type': 'application/json' } },
  );
}
