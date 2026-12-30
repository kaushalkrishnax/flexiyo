import type { SqlDatabase } from '../../core/db.js';
import type { NotificationsRepository } from './notifications.repository.interface.js';
import type { NotificationRow, NotificationType } from './notifications.types.js';

export class NotificationsTursoRepository implements NotificationsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async insertNotification(params: {
    id: string;
    recipientProfileId: string;
    actorProfileId: string;
    type: NotificationType;
    entityId: string | null;
    emoji: string | null;
    createdAt: number;
  }): Promise<void> {
    if (params.recipientProfileId === params.actorProfileId) return;
    await this.db
      .prepare(
        `INSERT INTO notifications
           (id, recipient_profile_id, actor_profile_id, type, entity_id, emoji, count, is_read, created_at)
         VALUES (?, ?, ?, ?, ?, ?, 1, 0, ?)`,
      )
      .bind(
        params.id,
        params.recipientProfileId,
        params.actorProfileId,
        params.type,
        params.entityId,
        params.emoji,
        params.createdAt,
      )
      .run();
  }

  async notifyAudience(params: {
    actorProfileId: string;
    scope: 'friends' | 'close_friends';
    type: 'note_shared' | 'flick_shared';
    entityId: string;
    createdAt: number;
    groupWindowSec?: number;
  }): Promise<void> {
    const windowCutoff = params.createdAt - (params.groupWindowSec ?? 0);
    if (params.type === 'flick_shared' && params.groupWindowSec && params.groupWindowSec > 0) {
      await this.db
        .prepare(
          `UPDATE notifications
           SET count = count + 1, entity_id = ?, created_at = ?
           WHERE actor_profile_id = ?
             AND type = 'flick_shared'
             AND is_read = 0
             AND created_at >= ?`,
        )
        .bind(params.entityId, params.createdAt, params.actorProfileId, windowCutoff)
        .run();
    }

    const audienceSql =
      params.scope === 'close_friends'
        ? `SELECT cf.friend_profile_id AS target_id
           FROM close_friends cf
           WHERE cf.profile_id = ?
             AND cf.friend_profile_id != ?`
        : `SELECT f1.following_profile_id AS target_id
           FROM followers f1
           INNER JOIN followers f2
             ON f2.follower_profile_id = f1.following_profile_id
            AND f2.following_profile_id = ?
           WHERE f1.follower_profile_id = ?
             AND f1.following_profile_id != ?`;

    const audienceBinds =
      params.scope === 'close_friends'
        ? [params.actorProfileId, params.actorProfileId]
        : [params.actorProfileId, params.actorProfileId, params.actorProfileId];

    const dedupeClause =
      params.type === 'flick_shared' && params.groupWindowSec && params.groupWindowSec > 0
        ? `AND NOT EXISTS (
             SELECT 1 FROM notifications n
             WHERE n.recipient_profile_id = aud.target_id
               AND n.actor_profile_id = ?
               AND n.type = 'flick_shared'
               AND n.is_read = 0
               AND n.created_at >= ?
           )`
        : '';

    const binds =
      params.type === 'flick_shared' && params.groupWindowSec && params.groupWindowSec > 0
        ? [
            params.actorProfileId,
            params.type,
            params.entityId,
            params.createdAt,
            ...audienceBinds,
            params.actorProfileId,
            windowCutoff,
          ]
        : [
            params.actorProfileId,
            params.type,
            params.entityId,
            params.createdAt,
            ...audienceBinds,
          ];

    await this.db
      .prepare(
        `INSERT INTO notifications
           (id, recipient_profile_id, actor_profile_id, type, entity_id, emoji, count, is_read, created_at)
         SELECT
           lower(hex(randomblob(16))),
           aud.target_id,
           ?,
           ?,
           ?,
           NULL,
           1,
           0,
           ?
         FROM (${audienceSql}) aud
         WHERE 1 = 1 ${dedupeClause}`,
      )
      .bind(...binds)
      .run();
  }

  async listForRecipient(
    recipientProfileId: string,
    limit: number,
    offset: number,
  ): Promise<NotificationRow[]> {
    const { results } = await this.db
      .prepare(
        `SELECT
           n.id,
           n.recipient_profile_id,
           n.actor_profile_id,
           n.type,
           n.entity_id,
           n.emoji,
           n.count,
           n.is_read,
           n.created_at,
           up.username AS actor_username,
           up.name AS actor_name,
           up.avatar_url AS actor_avatar_url
         FROM notifications n
         INNER JOIN user_profiles up ON up.id = n.actor_profile_id
         WHERE n.recipient_profile_id = ?
         ORDER BY n.created_at DESC
         LIMIT ? OFFSET ?`,
      )
      .bind(recipientProfileId, limit, offset)
      .all<NotificationRow>();
    return results ?? [];
  }

  async countUnread(recipientProfileId: string): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt FROM notifications WHERE recipient_profile_id = ? AND is_read = 0`,
      )
      .bind(recipientProfileId)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async markAllRead(recipientProfileId: string): Promise<void> {
    await this.db
      .prepare(`UPDATE notifications SET is_read = 1 WHERE recipient_profile_id = ? AND is_read = 0`)
      .bind(recipientProfileId)
      .run();
  }

  async findActorSummary(
    profileId: string,
  ): Promise<{ username: string; name: string | null } | null> {
    const row = await this.db
      .prepare(`SELECT username, name FROM user_profiles WHERE id = ? LIMIT 1`)
      .bind(profileId)
      .first<{ username: string; name: string | null }>();
    return row ?? null;
  }

  async findProfileUserId(profileId: string): Promise<string | null> {
    const row = await this.db
      .prepare(`SELECT user_id FROM user_profiles WHERE id = ? LIMIT 1`)
      .bind(profileId)
      .first<{ user_id: string }>();
    return row?.user_id ?? null;
  }

  async listAudienceUserIds(
    actorProfileId: string,
    scope: 'friends' | 'close_friends',
  ): Promise<string[]> {
    const sql =
      scope === 'close_friends'
        ? `SELECT DISTINCT up.user_id
           FROM close_friends cf
           INNER JOIN user_profiles up ON up.id = cf.friend_profile_id
           WHERE cf.profile_id = ?
             AND cf.friend_profile_id != ?
           LIMIT 200`
        : `SELECT DISTINCT up.user_id
           FROM followers f1
           INNER JOIN followers f2
             ON f2.follower_profile_id = f1.following_profile_id
            AND f2.following_profile_id = ?
           INNER JOIN user_profiles up ON up.id = f1.following_profile_id
           WHERE f1.follower_profile_id = ?
             AND f1.following_profile_id != ?
           LIMIT 200`;
    const binds =
      scope === 'close_friends'
        ? [actorProfileId, actorProfileId]
        : [actorProfileId, actorProfileId, actorProfileId];
    const { results } = await this.db.prepare(sql).bind(...binds).all<{ user_id: string }>();
    return (results ?? []).map((r) => r.user_id).filter(Boolean);
  }
}
