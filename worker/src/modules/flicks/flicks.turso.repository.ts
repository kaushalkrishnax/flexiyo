import type { SqlDatabase } from '../../core/db.js';
import type { FlicksRepository } from './flicks.repository.interface.js';
import type {
  CameraView,
  FeedKeyEnvelopeItem,
  FeedScope,
  FlickQueryRow,
  MyFlickReactionRow,
} from './flicks.types.js';

export class FlicksTursoRepository implements FlicksRepository {
  constructor(private readonly db: SqlDatabase) {}

  async listCloseFriends(profileId: string) {
    const { results } = await this.db
      .prepare(
        `SELECT
           up.id AS profile_id,
           up.username,
           up.name,
           up.avatar_url,
           CASE WHEN cf.friend_profile_id IS NOT NULL THEN 1 ELSE 0 END AS is_close_friend
         FROM followers f1
         INNER JOIN followers f2
           ON f2.follower_profile_id = f1.following_profile_id
          AND f2.following_profile_id = ?
         INNER JOIN user_profiles up
           ON up.id = f1.following_profile_id
         LEFT JOIN close_friends cf
           ON cf.profile_id = ?
          AND cf.friend_profile_id = up.id
         WHERE f1.follower_profile_id = ?
         ORDER BY is_close_friend DESC, up.username ASC`,
      )
      .bind(profileId, profileId, profileId)
      .all<{
        profile_id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
        is_close_friend: number;
      }>();
    return results ?? [];
  }

  async replaceCloseFriends(profileId: string, friendIds: string[], nowMs: number): Promise<void> {
    await this.db.batch([
      this.db.prepare('DELETE FROM close_friends WHERE profile_id = ?').bind(profileId),
      ...friendIds.map((friendId) =>
        this.db
          .prepare(
            `INSERT INTO close_friends (profile_id, friend_profile_id, created_at)
             VALUES (?, ?, ?)
             ON CONFLICT(profile_id, friend_profile_id) DO NOTHING`,
          )
          .bind(profileId, friendId, nowMs),
      ),
    ]);
  }

  async getFeedKeyEpoch(profileId: string, scope: FeedScope): Promise<number> {
    const row = await this.db
      .prepare('SELECT current_epoch FROM private_feed_keys WHERE profile_id = ? AND scope = ?')
      .bind(profileId, scope)
      .first<{ current_epoch: number }>();
    return row?.current_epoch ?? 0;
  }

  async listFeedKeyTargets(
    profileId: string,
    userId: string,
    scope: FeedScope,
    epoch: number,
  ) {
    const audienceSubquery =
      scope === 'close_friends'
        ? `SELECT up.user_id
           FROM close_friends cf
           INNER JOIN user_profiles up
             ON up.id = cf.friend_profile_id
           WHERE cf.profile_id = ?`
        : `SELECT up.user_id
           FROM followers f1
           INNER JOIN followers f2
             ON f2.follower_profile_id = f1.following_profile_id
            AND f2.following_profile_id = ?
           INNER JOIN user_profiles up
             ON up.id = f1.following_profile_id
           WHERE f1.follower_profile_id = ?`;

    const bindParams =
      scope === 'close_friends'
        ? [profileId, scope, epoch, userId, profileId]
        : [profileId, scope, epoch, userId, profileId, profileId];

    const { results } = await this.db
      .prepare(
        `SELECT DISTINCT
             ik.user_id,
             ik.vault_id,
             ik.public_key AS identity_public_key,
           CASE WHEN fke.id IS NOT NULL THEN 1 ELSE 0 END AS has_envelope
           FROM user_identity_keys ik
           INNER JOIN user_key_vault kv
             ON kv.user_id = ik.user_id AND kv.vault_id = ik.vault_id AND kv.purged_at IS NULL
         LEFT JOIN key_envelopes fke
           ON fke.scope_type = 'private_feed'
          AND fke.scope_id = (? || ':' || ?)
          AND fke.epoch = ?
          AND fke.recipient_user_id = ik.user_id
          AND fke.vault_id = ik.vault_id
         WHERE (
               ik.user_id = ?
               OR ik.user_id IN (${audienceSubquery})
           )
           ORDER BY ik.user_id ASC`,
      )
      .bind(...bindParams)
      .all<{
        user_id: string;
        vault_id: string;
        identity_public_key: string;
        has_envelope: number;
      }>();
    return results ?? [];
  }

  async publishFeedKey(params: {
    ownerProfileId: string;
    senderDeviceId: number;
    scope: FeedScope;
    epoch: number;
    envelopes: FeedKeyEnvelopeItem[];
    nowMs: number;
  }): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO private_feed_keys (profile_id, scope, current_epoch, updated_at)
           VALUES (?, ?, ?, ?)
           ON CONFLICT(profile_id, scope) DO UPDATE SET
             current_epoch = MAX(private_feed_keys.current_epoch, excluded.current_epoch),
             updated_at = excluded.updated_at`,
        )
        .bind(params.ownerProfileId, params.scope, params.epoch, params.nowMs),
      ...params.envelopes.map((item) =>
        this.db
          .prepare(
            `INSERT INTO key_envelopes (
                 id, scope_type, scope_id, epoch, recipient_user_id, vault_id, sender_device_id,
                 ephemeral_public_key, nonce, ciphertext, mac, metadata_json, created_at
               ) VALUES (?, 'private_feed', ?, ?, ?, ?, ?, ?, ?, ?, ?, '{}', ?)
               ON CONFLICT(scope_type, scope_id, epoch, recipient_user_id, vault_id) DO UPDATE SET
                 sender_device_id = excluded.sender_device_id,
                 ephemeral_public_key = excluded.ephemeral_public_key,
                 nonce = excluded.nonce,
                 ciphertext = excluded.ciphertext,
                 mac = excluded.mac,
                 created_at = excluded.created_at`,
          )
          .bind(
            crypto.randomUUID(),
            `${params.ownerProfileId}:${params.scope}`,
            params.epoch,
            item.recipientUserId,
            item.vaultId,
            params.senderDeviceId,
            item.ephemeralPublicKey,
            item.nonce,
            item.ciphertext,
            item.mac,
            params.nowMs,
          ),
      ),
    ]);
  }

  async listUnviewedFlicks(
    viewerProfileId: string,
    viewerUserId: string,
    cutoffSec: number,
  ): Promise<FlickQueryRow[]> {
    const { results } = await this.db
      .prepare(
        `SELECT
           fl.id, fl.profile_id, fl.scope, fl.camera_view, fl.caption, fl.flick_url, fl.created_at,
           fl.encryption_version, fl.key_epoch, fl.media_nonce, fl.media_auth_tag,
           fl.caption_ciphertext, fl.caption_nonce, fl.caption_auth_tag, fl.vault_id,
           fke.recipient_user_id AS env_recipient_user_id,
           fke.vault_id AS env_vault_id,
           fke.ephemeral_public_key AS env_ephemeral_public_key,
           fke.nonce AS env_nonce, fke.ciphertext AS env_ciphertext, fke.mac AS env_mac,
           up.username, up.name, up.avatar_url
         FROM flicks fl
         INNER JOIN user_profiles up ON up.id = fl.profile_id
         INNER JOIN followers f1
           ON f1.follower_profile_id = ? AND f1.following_profile_id = fl.profile_id
         INNER JOIN followers f2
           ON f2.follower_profile_id = fl.profile_id AND f2.following_profile_id = ?
         LEFT JOIN close_friends cf
           ON cf.profile_id = fl.profile_id AND cf.friend_profile_id = ?
         LEFT JOIN flick_views fv
           ON fv.flick_id = fl.id AND fv.viewer_id = ?
         LEFT JOIN key_envelopes fke
           ON fke.scope_type = 'private_feed'
          AND fke.scope_id = (fl.profile_id || ':' || fl.scope)
          AND fke.epoch = fl.key_epoch
          AND fke.recipient_user_id = ?
          AND fke.vault_id = (
             SELECT ik.vault_id FROM user_identity_keys ik
             INNER JOIN user_key_vault kv
               ON kv.vault_id = ik.vault_id AND kv.user_id = ik.user_id
             WHERE ik.user_id = ? AND kv.purged_at IS NULL
             LIMIT 1
           )
         WHERE fv.id IS NULL
           AND fl.created_at >= ?
           AND (up.data_hidden_before_at IS NULL OR fl.created_at > up.data_hidden_before_at)
           AND (fl.scope = 'friends' OR cf.friend_profile_id IS NOT NULL)
         ORDER BY fl.created_at ASC`,
      )
      .bind(
        viewerProfileId,
        viewerProfileId,
        viewerProfileId,
        viewerProfileId,
        viewerUserId,
        viewerUserId,
        cutoffSec,
      )
      .all<FlickQueryRow>();
    return results ?? [];
  }

  async listMyFlicksAndReactions(profileId: string, userId: string) {
    const [myFlicksRes, reactionRes] = await this.db.batch([
      this.db
        .prepare(
          `SELECT
             fl.id, fl.profile_id, fl.scope, fl.camera_view, fl.caption, fl.flick_url, fl.created_at,
             fl.encryption_version, fl.key_epoch, fl.media_nonce, fl.media_auth_tag,
             fl.caption_ciphertext, fl.caption_nonce, fl.caption_auth_tag, fl.vault_id,
             fke.recipient_user_id AS env_recipient_user_id,
             fke.vault_id AS env_vault_id,
             fke.ephemeral_public_key AS env_ephemeral_public_key,
             fke.nonce AS env_nonce, fke.ciphertext AS env_ciphertext, fke.mac AS env_mac,
             up.username, up.name, up.avatar_url
           FROM flicks fl
           INNER JOIN user_profiles up ON up.id = fl.profile_id
           LEFT JOIN key_envelopes fke
             ON fke.scope_type = 'private_feed'
            AND fke.scope_id = (fl.profile_id || ':' || fl.scope)
            AND fke.epoch = fl.key_epoch
            AND fke.recipient_user_id = ?
            AND fke.vault_id = (
              SELECT ik.vault_id FROM user_identity_keys ik
              INNER JOIN user_key_vault kv
                ON kv.vault_id = ik.vault_id AND kv.user_id = ik.user_id
              WHERE ik.user_id = ? AND kv.purged_at IS NULL
              LIMIT 1
            )
           WHERE fl.profile_id = ?
             AND (up.data_hidden_before_at IS NULL OR fl.created_at > up.data_hidden_before_at)
           ORDER BY fl.created_at DESC`,
        )
        .bind(userId, userId, profileId),
      this.db
        .prepare(
          `SELECT
             fv.flick_id, fv.viewer_id, fv.viewer_reaction, fv.viewed_at,
             up.username, up.name, up.avatar_url
           FROM flick_views fv
           INNER JOIN flicks fl ON fl.id = fv.flick_id
           INNER JOIN user_profiles up ON up.id = fv.viewer_id
           WHERE fl.profile_id = ?
             AND fv.viewer_id != ?
             AND fv.viewer_reaction IS NOT NULL
           ORDER BY fv.viewed_at DESC`,
        )
        .bind(profileId, profileId),
    ]);
    return {
      flicks: (myFlicksRes.results ?? []) as unknown as FlickQueryRow[],
      reactions: (reactionRes.results ?? []) as unknown as MyFlickReactionRow[],
    };
  }

  async insertFlick(params: {
    id: string;
    profileId: string;
    scope: FeedScope;
    cameraView: CameraView;
    caption: string | null;
    flickUrl: string;
    createdAt: number;
    encryptionVersion: number;
    keyEpoch: number;
    mediaNonce: string | null;
    mediaAuthTag: string | null;
    captionCiphertext: string | null;
    captionNonce: string | null;
    captionAuthTag: string | null;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO flicks (
           id, profile_id, scope, camera_view, caption, flick_url, created_at,
           encryption_version, key_epoch, media_nonce, media_auth_tag,
           caption_ciphertext, caption_nonce, caption_auth_tag, vault_id
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?,
           (SELECT kv.vault_id
            FROM user_profiles up
            INNER JOIN user_key_vault kv ON kv.user_id = up.user_id
            WHERE up.id = ? AND kv.purged_at IS NULL
            LIMIT 1))`,
      )
      .bind(
        params.id,
        params.profileId,
        params.scope,
        params.cameraView,
        params.caption,
        params.flickUrl,
        params.createdAt,
        params.encryptionVersion,
        params.keyEpoch,
        params.mediaNonce,
        params.mediaAuthTag,
        params.captionCiphertext,
        params.captionNonce,
        params.captionAuthTag,
        params.profileId,
      )
      .run();
  }

  async findFlickById(flickId: string) {
    return this.db
      .prepare('SELECT id, profile_id, created_at FROM flicks WHERE id = ?')
      .bind(flickId)
      .first<{ id: string; profile_id: string; created_at: number }>();
  }

  async hasMutualFollow(viewerId: string, authorId: string): Promise<boolean> {
    if (viewerId === authorId) return false;
    const row = await this.db
      .prepare(
        `SELECT 1 AS ok
         FROM followers f1
         INNER JOIN followers f2
           ON f2.follower_profile_id = f1.following_profile_id
          AND f2.following_profile_id = f1.follower_profile_id
         WHERE f1.follower_profile_id = ?
           AND f1.following_profile_id = ?
         LIMIT 1`,
      )
      .bind(viewerId, authorId)
      .first<{ ok: number }>();
    return row != null;
  }

  async findViewId(flickId: string, viewerId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT id FROM flick_views WHERE flick_id = ? AND viewer_id = ?')
      .bind(flickId, viewerId)
      .first<{ id: string }>();
    return row?.id ?? null;
  }

  async insertView(
    id: string,
    flickId: string,
    viewerId: string,
    reaction: string | null,
    nowSec: number,
  ): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO flick_views (id, flick_id, viewer_id, viewer_reaction, viewed_at)
         VALUES (?, ?, ?, ?, ?)`,
      )
      .bind(id, flickId, viewerId, reaction, nowSec)
      .run();
  }

  async updateViewReaction(viewId: string, reaction: string, nowSec: number): Promise<void> {
    await this.db
      .prepare('UPDATE flick_views SET viewer_reaction = ?, viewed_at = ? WHERE id = ?')
      .bind(reaction, nowSec, viewId)
      .run();
  }

  async updateEncryptedCaption(params: {
    flickId: string;
    captionCiphertext: string | null;
    captionNonce: string | null;
    captionAuthTag: string | null;
    keyEpoch: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `UPDATE flicks
         SET caption = NULL,
             caption_ciphertext = ?,
             caption_nonce = ?,
             caption_auth_tag = ?,
             key_epoch = CASE WHEN ? > 0 THEN ? ELSE key_epoch END
         WHERE id = ?`,
      )
      .bind(
        params.captionCiphertext,
        params.captionNonce,
        params.captionAuthTag,
        params.keyEpoch,
        params.keyEpoch,
        params.flickId,
      )
      .run();
  }

  async updatePlainCaption(flickId: string, caption: string | null): Promise<void> {
    await this.db
      .prepare('UPDATE flicks SET caption = ? WHERE id = ?')
      .bind(caption, flickId)
      .run();
  }

  async deleteFlick(flickId: string): Promise<void> {
    await this.db.prepare('DELETE FROM flicks WHERE id = ?').bind(flickId).run();
  }
}
