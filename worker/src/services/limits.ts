import type { SqlDatabase } from '../database/turso.js';

export type LimitScope = 'media_up' | 'media_down' | 'ai_neurons' | 'rate_limit';

export function utcDayString(now = new Date()): string {
  return now.toISOString().slice(0, 10);
}

/**
 * Atomically reserves `amount` units against `(scope, subject, period)` if
 * `used + amount <= cap`. Returns the new `used` total, or `null` if capped.
 */
export async function reserveLimit(
  db: SqlDatabase,
  scope: LimitScope,
  userId: string,
  period: string,
  amount: number,
  cap: number,
): Promise<number | null> {
  if (amount <= 0 || amount > cap) return null;
  const nowSec = Math.floor(Date.now() / 1000);
  const row = await db
    .prepare(
      `INSERT INTO user_limits (scope, user_id, period, used, updated_at)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(scope, user_id, period) DO UPDATE SET
         used = user_limits.used + excluded.used,
         updated_at = excluded.updated_at
       WHERE user_limits.used + excluded.used <= ?
       RETURNING used`,
    )
    .bind(scope, userId, period, amount, nowSec, cap)
    .first<{ used: number }>();
  return row ? Number(row.used) : null;
}

/** Reads current `used` count for `(scope, userId, period)` (0 if absent). */
export async function getLimitUsed(
  db: SqlDatabase,
  scope: LimitScope,
  userId: string,
  period: string,
): Promise<number> {
  const row = await db
    .prepare(
      `SELECT used FROM user_limits WHERE scope = ? AND user_id = ? AND period = ?`,
    )
    .bind(scope, userId, period)
    .first<{ used: number }>();
  return row ? Number(row.used) : 0;
}

/** Increments `used` by `amount` and returns the updated total. */
export async function addLimitUsage(
  db: SqlDatabase,
  scope: LimitScope,
  userId: string,
  period: string,
  amount: number,
): Promise<number> {
  if (amount <= 0) return getLimitUsed(db, scope, userId, period);
  const nowSec = Math.floor(Date.now() / 1000);
  const row = await db
    .prepare(
      `INSERT INTO user_limits (scope, user_id, period, used, updated_at)
       VALUES (?, ?, ?, ?, ?)
       ON CONFLICT(scope, user_id, period) DO UPDATE SET
         used = user_limits.used + excluded.used,
         updated_at = excluded.updated_at
       RETURNING used`,
    )
    .bind(scope, userId, period, amount, nowSec)
    .first<{ used: number }>();
  return row ? Number(row.used) : amount;
}

/** Best-effort refund when an operation fails after reserving quota. */
export async function releaseLimit(
  db: SqlDatabase,
  scope: LimitScope,
  userId: string,
  period: string,
  amount: number,
): Promise<void> {
  if (amount <= 0) return;
  const nowSec = Math.floor(Date.now() / 1000);
  await db
    .prepare(
      `UPDATE user_limits
       SET used = MAX(0, used - ?), updated_at = ?
       WHERE scope = ? AND user_id = ? AND period = ?`,
    )
    .bind(amount, nowSec, scope, userId, period)
    .run();
}
