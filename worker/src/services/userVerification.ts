import type { SqlDatabase } from '../database/turso.js';

export async function isEmailVerified(db: SqlDatabase, userId: string): Promise<boolean> {
  const row = await db
    .prepare('SELECT email_verified FROM users WHERE id = ? LIMIT 1')
    .bind(userId)
    .first<{ email_verified: number | null }>();
  return row?.email_verified === 1;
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
