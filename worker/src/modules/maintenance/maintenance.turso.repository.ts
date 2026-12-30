import type { SqlDatabase } from '../../core/db.js';
import type {
  ExpiredHistoryTransferRow,
  MaintenanceRepository,
} from './maintenance.repository.interface.js';

export class MaintenanceTursoRepository implements MaintenanceRepository {
  constructor(private readonly db: SqlDatabase) {}

  async listExpiredHistoryTransfers(
    transferCutoffSec: number,
    limit: number,
  ): Promise<ExpiredHistoryTransferRow[]> {
    const res = await this.db
      .prepare(
        `SELECT id, history_r2_key FROM companion_pairing_requests
         WHERE history_r2_key IS NOT NULL AND history_uploaded_at <= ?
         LIMIT ?`,
      )
      .bind(transferCutoffSec, limit)
      .all<ExpiredHistoryTransferRow>();
    return res.results ?? [];
  }

  async clearHistoryTransferKey(id: string): Promise<void> {
    await this.db
      .prepare('UPDATE companion_pairing_requests SET history_r2_key = NULL WHERE id = ?')
      .bind(id)
      .run();
  }

  async pruneOperationalBatch(params: {
    nowSec: number;
    bucketCutoffSec: number;
    companionCutoffSec: number;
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
          `DELETE FROM pairing_sessions WHERE id IN (
             SELECT id FROM pairing_sessions WHERE expires_at <= ? LIMIT ?
           )`,
        )
        .bind(params.nowSec - 86_400, params.limit),
      this.db
        .prepare(
          `DELETE FROM companion_pairing_requests WHERE id IN (
             SELECT id FROM companion_pairing_requests WHERE expires_at <= ? LIMIT ?
           )`,
        )
        .bind(params.nowSec - 3_600, params.limit),
      this.db
        .prepare(
          `UPDATE user_sessions
           SET status = 'logged_out', revoked_at = ?
           WHERE role = 'companion'
             AND status = 'active'
             AND COALESCE(last_seen_at, created_at) <= ?`,
        )
        .bind(params.nowSec, params.companionCutoffSec),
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
    ]);
  }
}
