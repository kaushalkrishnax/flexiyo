import type { SqlDatabase } from '../../core/db.js';
import type { LimitsRepository } from './limits.repository.interface.js';
import type { LimitScope } from './limits.types.js';

export class LimitsTursoRepository implements LimitsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async reserve(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    cap: number,
    nowSec: number,
  ): Promise<number | null> {
    if (amount <= 0 || amount > cap) return null;
    const row = await this.db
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

  async getUsed(scope: LimitScope, userId: string, period: string): Promise<number> {
    const row = await this.db
      .prepare('SELECT used FROM user_limits WHERE scope = ? AND user_id = ? AND period = ?')
      .bind(scope, userId, period)
      .first<{ used: number }>();
    return row ? Number(row.used) : 0;
  }

  async addUsage(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    nowSec: number,
  ): Promise<number> {
    if (amount <= 0) return this.getUsed(scope, userId, period);
    const row = await this.db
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

  async release(
    scope: LimitScope,
    userId: string,
    period: string,
    amount: number,
    nowSec: number,
  ): Promise<void> {
    if (amount <= 0) return;
    await this.db
      .prepare(
        `UPDATE user_limits
         SET used = MAX(0, used - ?), updated_at = ?
         WHERE scope = ? AND user_id = ? AND period = ?`,
      )
      .bind(amount, nowSec, scope, userId, period)
      .run();
  }
}
