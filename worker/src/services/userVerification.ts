import type { SqlDatabase } from '../database/turso.js';

export async function isEmailVerified(db: SqlDatabase, userId: string): Promise<boolean> {
  const row = await db
    .prepare('SELECT primary_email_verified FROM users WHERE id = ? LIMIT 1')
    .bind(userId)
    .first<{ primary_email_verified: number | null }>();
  return row?.primary_email_verified === 1;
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
