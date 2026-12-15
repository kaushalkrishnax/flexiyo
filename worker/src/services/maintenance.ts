import type { Env } from '../types.js';
import { getSqlDb } from '../database/turso.js';

const PRUNE_LIMIT = 1000;

export async function pruneOperationalData(env: Env): Promise<void> {
  const db = getSqlDb(env);
  const nowSeconds = Math.floor(Date.now() / 1000);
  const bucketCutoffSec = nowSeconds - 60 * 60;

  await db.batch([
    db.prepare(
      `DELETE FROM token_revocations WHERE jti IN (
         SELECT jti FROM token_revocations WHERE expires_at <= ? LIMIT ?
       )`,
    ).bind(nowSeconds, PRUNE_LIMIT),
    db.prepare(
      `DELETE FROM user_limits WHERE rowid IN (
         SELECT rowid FROM user_limits
         WHERE scope = 'rate_limit' AND updated_at < ?
         LIMIT ?
       )`,
    ).bind(bucketCutoffSec, PRUNE_LIMIT),
    db.prepare(
      `DELETE FROM email_verification_codes WHERE id IN (
         SELECT id FROM email_verification_codes WHERE expires_at <= ? LIMIT ?
       )`,
    ).bind(nowSeconds, PRUNE_LIMIT),
    db.prepare(
      `DELETE FROM pairing_sessions WHERE id IN (
         SELECT id FROM pairing_sessions WHERE expires_at <= ? LIMIT ?
       )`,
    ).bind(nowSeconds - 86_400, PRUNE_LIMIT),
    db.prepare(
      `DELETE FROM chats
       WHERE profile_a_id IN (
         SELECT up.id FROM user_profiles up
         INNER JOIN users u ON u.id = up.user_id
         WHERE u.data_reset_scheduled_at IS NOT NULL AND u.data_reset_scheduled_at <= ?
       )
       OR profile_b_id IN (
         SELECT up.id FROM user_profiles up
         INNER JOIN users u ON u.id = up.user_id
         WHERE u.data_reset_scheduled_at IS NOT NULL AND u.data_reset_scheduled_at <= ?
       )`,
    ).bind(nowSeconds, nowSeconds),
    db.prepare(
      `UPDATE users
       SET data_reset_scheduled_at = NULL
       WHERE data_reset_scheduled_at IS NOT NULL AND data_reset_scheduled_at <= ?`,
    ).bind(nowSeconds),
    db.prepare(
      `DELETE FROM user_profiles
       WHERE deletion_scheduled_at IS NOT NULL AND deletion_scheduled_at <= ?`,
    ).bind(nowSeconds),
    db.prepare(
      `DELETE FROM users
       WHERE deletion_scheduled_at IS NOT NULL AND deletion_scheduled_at <= ?`,
    ).bind(nowSeconds),
  ]);
}
