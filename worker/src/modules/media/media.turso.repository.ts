import { runBatched, type SqlDatabase } from '../../core/db.js';
import type { MediaRepository } from './media.repository.interface.js';
import type { ExpiredMediaRef, MediaKind, MediaRecord, ViewPolicy } from './media.types.js';

interface MediaRowRaw {
  id: string;
  chat_id: string;
  sender_profile_id: string;
  kind: MediaKind;
  view_policy: ViewPolicy;
  size: number;
  mime_type: string | null;
  r2_key: string;
  duration_ms: number | null;
  created_at: number;
  expires_at: number;
  consumed: number;
}

function mapRow(row: MediaRowRaw): MediaRecord {
  return {
    id: row.id,
    chatId: row.chat_id,
    senderProfileId: row.sender_profile_id,
    kind: row.kind,
    viewPolicy: row.view_policy,
    size: row.size,
    mimeType: row.mime_type,
    r2Key: row.r2_key,
    durationMs: row.duration_ms,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    consumed: row.consumed,
  };
}

export class MediaTursoRepository implements MediaRepository {
  constructor(private readonly db: SqlDatabase) {}

  async isEmailVerified(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT email FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ email: string | null }>();
    return Boolean(row?.email && row.email.trim().length > 0);
  }

  async isChatMember(chatId: string, profileId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        `SELECT 1 AS ok FROM chats
         WHERE id = ? AND (profile_a_id = ? OR profile_b_id = ?)
         UNION ALL
         SELECT 1 AS ok FROM group_members
         WHERE group_id = ? AND profile_id = ? AND status = 'active'
         LIMIT 1`,
      )
      .bind(chatId, profileId, profileId, chatId, profileId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async insertMedia(record: MediaRecord): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO media
          (id, chat_id, sender_profile_id, kind, view_policy, size, mime_type,
           r2_key, duration_ms, created_at, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(
        record.id,
        record.chatId,
        record.senderProfileId,
        record.kind,
        record.viewPolicy,
        record.size,
        record.mimeType,
        record.r2Key,
        record.durationMs,
        record.createdAt,
        record.expiresAt,
      )
      .run();
  }

  async findById(mediaId: string): Promise<MediaRecord | null> {
    const row = await this.db
      .prepare('SELECT * FROM media WHERE id = ?')
      .bind(mediaId)
      .first<MediaRowRaw>();
    return row ? mapRow(row) : null;
  }

  async findPurgeTarget(mediaId: string): Promise<{
    id: string;
    chatId: string;
    r2Key: string;
    senderProfileId: string;
  } | null> {
    const row = await this.db
      .prepare('SELECT id, chat_id, r2_key, sender_profile_id FROM media WHERE id = ?')
      .bind(mediaId)
      .first<{
        id: string;
        chat_id: string;
        r2_key: string;
        sender_profile_id: string;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      chatId: row.chat_id,
      r2Key: row.r2_key,
      senderProfileId: row.sender_profile_id,
    };
  }

  async getViewCount(mediaId: string, profileId: string): Promise<number> {
    const row = await this.db
      .prepare('SELECT count FROM media_views WHERE media_id = ? AND profile_id = ?')
      .bind(mediaId, profileId)
      .first<{ count: number }>();
    return row?.count ?? 0;
  }

  async markConsumed(mediaId: string): Promise<void> {
    await this.db.prepare('UPDATE media SET consumed = 1 WHERE id = ?').bind(mediaId).run();
  }

  async markConsumedForRetry(mediaId: string, retryAt: number): Promise<void> {
    await this.db
      .prepare('UPDATE media SET consumed = 1, expires_at = ? WHERE id = ?')
      .bind(retryAt, mediaId)
      .run();
  }

  async claimView(
    mediaId: string,
    profileId: string,
    nowSec: number,
    limit: number,
  ): Promise<number | null> {
    const row = await this.db
      .prepare(
        `INSERT INTO media_views (media_id, profile_id, count, updated_at)
         VALUES (?, ?, 1, ?)
         ON CONFLICT(media_id, profile_id) DO UPDATE SET
           count = media_views.count + 1,
           updated_at = excluded.updated_at
         WHERE media_views.count < ?
         RETURNING count`,
      )
      .bind(mediaId, profileId, nowSec, limit)
      .first<{ count: number }>();
    return row ? row.count : null;
  }

  async deleteViews(mediaId: string): Promise<void> {
    await this.db.prepare('DELETE FROM media_views WHERE media_id = ?').bind(mediaId).run();
  }

  async listExpired(nowSec: number, limit: number): Promise<ExpiredMediaRef[]> {
    const expired = await this.db
      .prepare(
        `SELECT id, r2_key FROM media WHERE expires_at < ?
         ORDER BY expires_at ASC
         LIMIT ?`,
      )
      .bind(nowSec, limit)
      .all<{ id: string; r2_key: string }>();
    return (expired.results ?? []).map((row) => ({ id: row.id, r2Key: row.r2_key }));
  }

  async deleteByIds(ids: string[]): Promise<void> {
    await runBatched(
      this.db,
      ids.map((id) => this.db.prepare('DELETE FROM media WHERE id = ?').bind(id)),
    );
  }

  async markRetryByIds(ids: string[], retryAt: number): Promise<void> {
    await runBatched(
      this.db,
      ids.map((id) =>
        this.db
          .prepare('UPDATE media SET consumed = 1, expires_at = ? WHERE id = ?')
          .bind(retryAt, id),
      ),
    );
  }

  async pruneOldMediaLimits(limit: number): Promise<void> {
    await this.db
      .prepare(
        `DELETE FROM user_limits
         WHERE rowid IN (
           SELECT rowid FROM user_limits
           WHERE scope IN ('media_up', 'media_down', 'ai_neurons')
             AND period < date('now', '-30 days')
           ORDER BY period ASC
           LIMIT ?
         )`,
      )
      .bind(limit)
      .run();
  }
}
