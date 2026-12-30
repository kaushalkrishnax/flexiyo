import type { SqlDatabase } from '../../core/db.js';
import type { InboxRepository } from './inbox.repository.interface.js';
import type { InboxFlickRow, ProfileSummary } from './inbox.types.js';

export class InboxTursoRepository implements InboxRepository {
  constructor(private readonly db: SqlDatabase) {}

  async fetchProfilesMap(profileIds: Iterable<string>): Promise<Record<string, ProfileSummary>> {
    const unique = Array.from(new Set(Array.from(profileIds).filter((id) => id.length > 0)));
    const out: Record<string, ProfileSummary> = {};
    if (unique.length === 0) return out;
    const placeholders = unique.map(() => '?').join(', ');
    const { results } = await this.db
      .prepare(
        `SELECT id, username, name, avatar_url FROM user_profiles WHERE id IN (${placeholders})`,
      )
      .bind(...unique)
      .all<{ id: string; username: string; name: string | null; avatar_url: string | null }>();
    for (const row of results ?? []) {
      out[row.id] = {
        id: row.id,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
      };
    }
    return out;
  }

  async listUnviewedFlicks(
    profileId: string,
    cutoffSec: number,
    limit: number,
  ): Promise<InboxFlickRow[]> {
    const { results } = await this.db
      .prepare(
        `SELECT
           fl.id,
           fl.profile_id,
           fl.scope,
           fl.camera_view,
           fl.caption,
           fl.flick_url,
           fl.created_at,
           fl.encryption_version,
           fl.key_epoch,
           fl.media_nonce,
           fl.media_auth_tag,
           fl.caption_ciphertext,
           fl.caption_nonce,
           fl.caption_auth_tag,
           up.username,
           up.name,
           up.avatar_url
         FROM flicks fl
         INNER JOIN user_profiles up
           ON up.id = fl.profile_id
         INNER JOIN followers f1
           ON f1.follower_profile_id = ?
          AND f1.following_profile_id = fl.profile_id
         INNER JOIN followers f2
           ON f2.follower_profile_id = fl.profile_id
          AND f2.following_profile_id = ?
         LEFT JOIN close_friends cf
           ON cf.profile_id = fl.profile_id
          AND cf.friend_profile_id = ?
         LEFT JOIN flick_views fv
           ON fv.flick_id = fl.id
          AND fv.viewer_id = ?
         WHERE fv.id IS NULL
           AND fl.created_at >= ?
           AND (up.data_hidden_before_at IS NULL OR fl.created_at > up.data_hidden_before_at)
           AND (fl.scope = 'friends' OR cf.friend_profile_id IS NOT NULL)
         ORDER BY fl.created_at DESC
         LIMIT ?`,
      )
      .bind(profileId, profileId, profileId, profileId, cutoffSec, limit)
      .all<InboxFlickRow>();
    return results ?? [];
  }

  async findLatestFlickReactionAt(profileId: string): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COALESCE(MAX(fv.viewed_at), 0) AS latest_reaction_at
         FROM flick_views fv
         INNER JOIN flicks fl
           ON fl.id = fv.flick_id
         WHERE fl.profile_id = ?
           AND fv.viewer_reaction IS NOT NULL
           AND fv.viewer_reaction != ''`,
      )
      .bind(profileId)
      .first<{ latest_reaction_at: number }>();
    return Number(row?.latest_reaction_at ?? 0);
  }

  async hasPendingNotifications(profileId: string): Promise<boolean> {
    try {
      const row = await this.db
        .prepare(
          `SELECT (
             EXISTS (
               SELECT 1 FROM pending_requests
               WHERE receiver_id = ?
                 AND type = 'follow'
                 AND is_declined = 0
                 AND is_approved = 0
               LIMIT 1
             )
             OR EXISTS (
               SELECT 1 FROM notifications
               WHERE recipient_profile_id = ?
                 AND is_read = 0
               LIMIT 1
             )
           ) AS has_activity`,
        )
        .bind(profileId, profileId)
        .first<{ has_activity: number }>();
      return row?.has_activity === 1;
    } catch {
      const fallback = await this.db
        .prepare(
          `SELECT 1 AS has_activity
           FROM pending_requests
           WHERE receiver_id = ?
             AND type = 'follow'
             AND is_declined = 0
             AND is_approved = 0
           LIMIT 1`,
        )
        .bind(profileId)
        .first<{ has_activity: number }>();
      return Boolean(fallback);
    }
  }

  async findPrimaryVaultId(userId: string): Promise<string | null> {
    try {
      const row = await this.db
        .prepare(
          `SELECT vault_id FROM user_key_vault
           WHERE user_id = ?
           ORDER BY is_primary DESC, created_at DESC
           LIMIT 1`,
        )
        .bind(userId)
        .first<{ vault_id?: string | null }>();
      return row?.vault_id ?? null;
    } catch {
      return null;
    }
  }
}
