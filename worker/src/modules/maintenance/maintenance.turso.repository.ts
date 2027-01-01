import type { SqlDatabase } from '../../core/db.js';
import type {
  ExpiredHistoryTransferRow,
  MaintenanceRepository,
} from './maintenance.repository.interface.js';

export class MaintenanceTursoRepository implements MaintenanceRepository {
  constructor(private readonly db: SqlDatabase) {}

  async listExpiredHistoryTransfers(
    _transferCutoffSec: number,
    _limit: number,
  ): Promise<ExpiredHistoryTransferRow[]> {
    return [];
  }

  async clearHistoryTransferKey(_id: string): Promise<void> {}

  async pruneOperationalBatch(params: {
    nowSec: number;
    bucketCutoffSec: number;
    sessionCutoffSec: number;
    limit: number;
  }): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `DELETE FROM token_revocations WHERE jti IN (
             SELECT jti FROM token_revocations WHERE expires_at <= ? LIMIT ?
           )`,
        )
        .bind(params.nowSec, params.limit),
      this.db
        .prepare(
          `DELETE FROM user_limits WHERE rowid IN (
             SELECT rowid FROM user_limits
             WHERE scope = 'rate_limit' AND updated_at < ?
             LIMIT ?
           )`,
        )
        .bind(params.bucketCutoffSec, params.limit),
      this.db
        .prepare(
          `DELETE FROM email_verification_codes WHERE id IN (
             SELECT id FROM email_verification_codes WHERE expires_at <= ? LIMIT ?
           )`,
        )
        .bind(params.nowSec, params.limit),
      this.db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out', revoked_at = ?
           WHERE status = 'active'
             AND COALESCE(last_seen_at, created_at) <= ?`,
        )
        .bind(params.nowSec, params.sessionCutoffSec),
      this.db
        .prepare(
          `DELETE FROM user_profiles
           WHERE deletion_scheduled_at IS NOT NULL AND deletion_scheduled_at <= ?`,
        )
        .bind(params.nowSec),
      this.db
        .prepare(
          `DELETE FROM users
           WHERE deletion_scheduled_at IS NOT NULL AND deletion_scheduled_at <= ?`,
        )
        .bind(params.nowSec),
      // Notification TTL: drop notifications older than 30 days.
      this.db
        .prepare(
          `DELETE FROM notifications WHERE id IN (
             SELECT id FROM notifications WHERE created_at <= ? LIMIT ?
           )`,
        )
        .bind(params.nowSec - 30 * 86_400, params.limit),
      // Per-user monthly cap: retain at most 100 latest notifications per recipient.
      this.db
        .prepare(
          `DELETE FROM notifications WHERE id IN (
             SELECT id FROM (
               SELECT id,
                 ROW_NUMBER() OVER (PARTITION BY recipient_profile_id ORDER BY created_at DESC) AS rn
               FROM notifications
             ) ranked
             WHERE ranked.rn > 100
             LIMIT ?
           )`,
        )
        .bind(params.limit),
      this.db
        .prepare(
          `DELETE FROM messages
           WHERE created_at <= ? AND is_reported = 0`,
        )
        .bind(params.nowSec - 30 * 86_400),
      this.db
        .prepare(
          `DELETE FROM group_messages
           WHERE created_at <= ? AND is_reported = 0`,
        )
        .bind(params.nowSec - 30 * 86_400),
    ]);
  }

  async deleteExpiredPurgedVaults(cutoffSec: number): Promise<void> {
    await this.db
      .prepare(
        `DELETE FROM user_key_vault
         WHERE purged_at IS NOT NULL AND purged_at <= ?`,
      )
      .bind(cutoffSec)
      .run();
  }
}
