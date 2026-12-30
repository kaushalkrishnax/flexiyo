import type { SqlDatabase } from '../../core/db.js';
import type { UpdateProfileInput } from './profiles.dto.js';
import type { ProfilesRepository } from './profiles.repository.interface.js';
import type {
  MiniProfileItem,
  RawProfileRow,
  SuggestedProfileItem,
} from './profiles.types.js';

const PUBLIC_PROFILE_COLUMNS = `
  id, user_id, username, name, pronouns, bio_work, bio_text, bio_links,
  avatar_url, banner_url, posts_count, followers_count, following_count,
  based_in, profile_number, profile_type, is_private, deactivated_at,
  created_at, updated_at
`;

const SELF_PROFILE_COLUMNS = `
  id, user_id, username, name, pronouns, bio_work, bio_text, bio_links,
  avatar_url, banner_url, posts_count, followers_count, following_count,
  based_in, profile_number, profile_type, is_private, created_at, updated_at
`;

export class ProfilesTursoRepository implements ProfilesRepository {
  constructor(private readonly db: SqlDatabase) {}

  async usernameExists(username: string, excludeProfileId?: string): Promise<boolean> {
    const existing = excludeProfileId
      ? await this.db
          .prepare(
            'SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE AND id != ? LIMIT 1',
          )
          .bind(username, excludeProfileId)
          .first<{ id: string }>()
      : await this.db
          .prepare('SELECT id FROM user_profiles WHERE username = ? COLLATE NOCASE LIMIT 1')
          .bind(username)
          .first<{ id: string }>();
    return Boolean(existing);
  }

  async listByUser(userId: string): Promise<RawProfileRow[]> {
    const rs = await this.db
      .prepare(
        `SELECT ${SELF_PROFILE_COLUMNS}
         FROM user_profiles
         WHERE user_id = ?
         ORDER BY profile_number ASC`,
      )
      .bind(userId)
      .all<RawProfileRow>();
    return rs.results ?? [];
  }

  async getMatesCount(profileId: string): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt
         FROM followers f1
         INNER JOIN followers f2
           ON f1.follower_profile_id = f2.following_profile_id
          AND f1.following_profile_id = f2.follower_profile_id
         WHERE f1.follower_profile_id = ?`,
      )
      .bind(profileId)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async getAccountQuota(userId: string) {
    const row = await this.db
      .prepare(
        `SELECT
           u.email AS email,
           (SELECT COUNT(*) FROM user_profiles up WHERE up.user_id = u.id) AS profile_count
         FROM users u
         WHERE u.id = ?
         LIMIT 1`,
      )
      .bind(userId)
      .first<{ email: string | null; profile_count: number }>();
    if (!row) return null;
    return { email: row.email, profileCount: row.profile_count };
  }

  async createProfile(params: {
    profileId: string;
    userId: string;
    username: string;
    name: string | null;
    pronounsJson: string | null;
    bioWork: string | null;
    bioText: string | null;
    bioLinksJson: string | null;
    basedIn: string | null;
    nowSec: number;
  }): Promise<RawProfileRow | null> {
    return this.db
      .prepare(
        `INSERT INTO user_profiles (
           id, user_id, username, name, pronouns, bio_work,
           bio_text, bio_links, based_in, profile_number,
           created_at, updated_at
         )
         VALUES (
           ?, ?, ?, ?, ?, ?,
           ?, ?, ?,
           COALESCE((SELECT MAX(profile_number) FROM user_profiles WHERE user_id = ?), 0) + 1,
           ?, ?
         )
         RETURNING ${SELF_PROFILE_COLUMNS}`,
      )
      .bind(
        params.profileId,
        params.userId,
        params.username,
        params.name,
        params.pronounsJson,
        params.bioWork,
        params.bioText,
        params.bioLinksJson,
        params.basedIn,
        params.userId,
        params.nowSec,
        params.nowSec,
      )
      .first<RawProfileRow>();
  }

  async findPublicByIdentifier(identifier: string): Promise<RawProfileRow | null> {
    return this.db
      .prepare(
        `SELECT ${PUBLIC_PROFILE_COLUMNS}
         FROM user_profiles
         WHERE id = ? OR username = ? COLLATE NOCASE OR (user_id = ? AND profile_number = 1)
         ORDER BY CASE
           WHEN id = ? THEN 0
           WHEN username = ? COLLATE NOCASE THEN 1
           ELSE 2
         END
         LIMIT 1`,
      )
      .bind(identifier, identifier, identifier, identifier, identifier)
      .first<RawProfileRow>();
  }

  async resolveCallerProfileId(
    callerUserId: string,
    headerProfileId: string | null,
  ): Promise<string | null> {
    if (headerProfileId) {
      const owned = await this.db
        .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
        .bind(headerProfileId, callerUserId)
        .first<{ id: string }>();
      return owned?.id ?? null;
    }
    const primary = await this.db
      .prepare(
        'SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1',
      )
      .bind(callerUserId)
      .first<{ id: string }>();
    return primary?.id ?? null;
  }

  async getRelationshipFlags(callerProfileId: string, targetProfileId: string) {
    const relResults = await this.db.batch([
      this.db
        .prepare(
          'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
        )
        .bind(callerProfileId, targetProfileId),
      this.db
        .prepare(
          'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
        )
        .bind(targetProfileId, callerProfileId),
      this.db
        .prepare(
          `SELECT 1 AS ok FROM pending_requests
           WHERE sender_id = ? AND receiver_id = ? AND type = 'follow' AND is_declined = 0
           LIMIT 1`,
        )
        .bind(callerProfileId, targetProfileId),
    ]);
    const isFollowing = Boolean(relResults[0]?.results?.length);
    const isFollowedBy = Boolean(relResults[1]?.results?.length);
    const isRequested = !isFollowing && Boolean(relResults[2]?.results?.length);
    return { isFollowing, isFollowedBy, isRequested };
  }

  async getBlockDirections(callerUserId: string, targetUserId: string) {
    const blockedRows = await this.db
      .prepare(
        `SELECT blocker_id, blocked_id FROM user_blocks
         WHERE (blocker_id = ? AND blocked_id = ?)
            OR (blocker_id = ? AND blocked_id = ?)
         LIMIT 2`,
      )
      .bind(callerUserId, targetUserId, targetUserId, callerUserId)
      .all<{ blocker_id: string; blocked_id: string }>();
    let isBlockedByMe = false;
    let isBlockedByOther = false;
    for (const b of blockedRows.results ?? []) {
      if (b.blocker_id === callerUserId && b.blocked_id === targetUserId) {
        isBlockedByMe = true;
      } else if (b.blocker_id === targetUserId && b.blocked_id === callerUserId) {
        isBlockedByOther = true;
      }
    }
    return { isBlockedByMe, isBlockedByOther };
  }

  async fetchFollowPreviewsAndSuggestions(callerProfileId: string, resolvedProfileId: string) {
    type MiniRowRaw = {
      id: string;
      username: string;
      name: string | null;
      avatar_url: string | null;
      is_following: number;
    };
    type SuggestedRowRaw = {
      id: string;
      username: string;
      name: string | null;
      avatar_url: string | null;
      mutual_count: number;
    };

    const batchRs = await this.db.batch([
      this.db
        .prepare(
          `SELECT p.id, p.username, p.name, p.avatar_url,
                  EXISTS (SELECT 1 FROM followers cf WHERE cf.follower_profile_id = ? AND cf.following_profile_id = p.id) AS is_following
           FROM user_profiles p
           INNER JOIN followers f ON f.follower_profile_id = p.id
           WHERE f.following_profile_id = ? AND p.deactivated_at IS NULL
           ORDER BY f.created_at DESC, p.id DESC
           LIMIT 5`,
        )
        .bind(callerProfileId, resolvedProfileId),
      this.db
        .prepare(
          `SELECT p.id, p.username, p.name, p.avatar_url,
                  EXISTS (SELECT 1 FROM followers cf WHERE cf.follower_profile_id = ? AND cf.following_profile_id = p.id) AS is_following
           FROM user_profiles p
           INNER JOIN followers f ON f.following_profile_id = p.id
           WHERE f.follower_profile_id = ? AND p.deactivated_at IS NULL
           ORDER BY f.created_at DESC, p.id DESC
           LIMIT 5`,
        )
        .bind(callerProfileId, resolvedProfileId),
      this.db
        .prepare(
          `SELECT p.id, p.username, p.name, p.avatar_url,
                  (SELECT COUNT(*) FROM followers mf
                   INNER JOIN followers cf ON cf.following_profile_id = mf.follower_profile_id AND cf.follower_profile_id = ?
                   WHERE mf.following_profile_id = p.id) AS mutual_count
           FROM user_profiles p
           WHERE p.id <> ?
             AND p.id <> ?
             AND p.deactivated_at IS NULL
             AND NOT EXISTS (SELECT 1 FROM followers ef WHERE ef.follower_profile_id = ? AND ef.following_profile_id = p.id)
             AND NOT EXISTS (SELECT 1 FROM pending_requests pr WHERE pr.sender_id = ? AND pr.receiver_id = p.id AND pr.type = 'follow' AND pr.is_declined = 0)
             AND (
               EXISTS (SELECT 1 FROM followers f1 WHERE f1.following_profile_id = ? AND f1.follower_profile_id = p.id)
               OR EXISTS (SELECT 1 FROM followers f2 WHERE f2.follower_profile_id = ? AND f2.following_profile_id = p.id)
             )
           ORDER BY mutual_count DESC, RANDOM()
           LIMIT 10`,
        )
        .bind(
          callerProfileId,
          callerProfileId,
          resolvedProfileId,
          callerProfileId,
          callerProfileId,
          resolvedProfileId,
          resolvedProfileId,
        ),
    ]);

    const initialFollowers: MiniProfileItem[] = ((batchRs[0]?.results ?? []) as MiniRowRaw[]).map(
      (r) => ({
        id: r.id,
        username: r.username,
        name: r.name ?? null,
        avatar_url: r.avatar_url ?? null,
        is_following: r.is_following === 1,
      }),
    );
    const initialFollowing: MiniProfileItem[] = ((batchRs[1]?.results ?? []) as MiniRowRaw[]).map(
      (r) => ({
        id: r.id,
        username: r.username,
        name: r.name ?? null,
        avatar_url: r.avatar_url ?? null,
        is_following: r.is_following === 1,
      }),
    );
    const suggestedRows = (batchRs[2]?.results ?? []) as SuggestedRowRaw[];
    const seenSuggested = new Set<string>(suggestedRows.map((s) => s.id));
    const suggestedProfiles: SuggestedProfileItem[] = suggestedRows.map((s) => ({
      id: s.id,
      username: s.username,
      name: s.name ?? null,
      avatar_url: s.avatar_url ?? null,
      mutual_count: Number(s.mutual_count ?? 0),
    }));

    if (suggestedProfiles.length < 10) {
      const remaining = 10 - suggestedProfiles.length;
      const fallbackRs = await this.db
        .prepare(
          `SELECT p.id, p.username, p.name, p.avatar_url,
                  (SELECT COUNT(*) FROM followers mf
                   INNER JOIN followers cf ON cf.following_profile_id = mf.follower_profile_id AND cf.follower_profile_id = ?
                   WHERE mf.following_profile_id = p.id) AS mutual_count
           FROM user_profiles p
           WHERE p.id <> ?
             AND p.id <> ?
             AND p.deactivated_at IS NULL
             AND NOT EXISTS (SELECT 1 FROM followers ef WHERE ef.follower_profile_id = ? AND ef.following_profile_id = p.id)
             AND NOT EXISTS (SELECT 1 FROM pending_requests pr WHERE pr.sender_id = ? AND pr.receiver_id = p.id AND pr.type = 'follow' AND pr.is_declined = 0)
           ORDER BY mutual_count DESC, RANDOM()
           LIMIT ?`,
        )
        .bind(
          callerProfileId,
          callerProfileId,
          resolvedProfileId,
          callerProfileId,
          callerProfileId,
          remaining + 10,
        )
        .all<SuggestedRowRaw>();

      for (const s of fallbackRs.results ?? []) {
        if (suggestedProfiles.length >= 10) break;
        if (seenSuggested.has(s.id)) continue;
        seenSuggested.add(s.id);
        suggestedProfiles.push({
          id: s.id,
          username: s.username,
          name: s.name ?? null,
          avatar_url: s.avatar_url ?? null,
          mutual_count: Number(s.mutual_count ?? 0),
        });
      }
    }

    return { initialFollowers, initialFollowing, suggestedProfiles };
  }

  async findOwner(profileId: string) {
    return this.db
      .prepare('SELECT id, user_id, username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; user_id: string; username: string }>();
  }

  async updateProfile(
    profileId: string,
    data: UpdateProfileInput,
    nowSec: number,
  ): Promise<RawProfileRow | null> {
    const setClauses: string[] = [];
    const args: unknown[] = [];

    if (data.username !== undefined) {
      setClauses.push('username = ?');
      args.push(data.username);
    }
    if (data.name !== undefined) {
      setClauses.push('name = ?');
      args.push(data.name);
    }
    if (data.pronouns !== undefined) {
      setClauses.push('pronouns = ?');
      args.push(data.pronouns ? JSON.stringify(data.pronouns) : null);
    }
    if (data.bio_work !== undefined) {
      setClauses.push('bio_work = ?');
      args.push(data.bio_work);
    }
    if (data.bio_text !== undefined) {
      setClauses.push('bio_text = ?');
      args.push(data.bio_text);
    }
    if (data.bio_links !== undefined) {
      setClauses.push('bio_links = ?');
      args.push(data.bio_links ? JSON.stringify(data.bio_links) : null);
    }
    if (data.based_in !== undefined) {
      setClauses.push('based_in = ?');
      args.push(data.based_in);
    }
    if (data.profile_type !== undefined) {
      setClauses.push('profile_type = ?');
      args.push(data.profile_type);
    }
    if (data.is_private !== undefined) {
      setClauses.push('is_private = ?');
      args.push(data.is_private ? 1 : 0);
    }

    setClauses.push('updated_at = ?');
    args.push(nowSec, profileId);

    return this.db
      .prepare(
        `UPDATE user_profiles
         SET ${setClauses.join(', ')}
         WHERE id = ?
         RETURNING ${PUBLIC_PROFILE_COLUMNS}`,
      )
      .bind(...args)
      .first<RawProfileRow>();
  }

  async findProfileImages(profileId: string) {
    return this.db
      .prepare(
        'SELECT id, user_id, username, avatar_url, banner_url FROM user_profiles WHERE id = ? LIMIT 1',
      )
      .bind(profileId)
      .first<{
        id: string;
        user_id: string;
        username: string;
        avatar_url: string | null;
        banner_url: string | null;
      }>();
  }

  async setProfileImage(
    profileId: string,
    kind: 'avatars' | 'banners',
    url: string | null,
    nowSec: number,
  ): Promise<RawProfileRow | null> {
    const column = kind === 'avatars' ? 'avatar_url' : 'banner_url';
    return this.db
      .prepare(
        `UPDATE user_profiles
         SET ${column} = ?, updated_at = ?
         WHERE id = ?
         RETURNING ${PUBLIC_PROFILE_COLUMNS}`,
      )
      .bind(url, nowSec, profileId)
      .first<RawProfileRow>();
  }

  async findOwnedProfileId(profileId: string, userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
      .bind(profileId, userId)
      .first<{ id: string }>();
    return Boolean(row);
  }

  async findFollowTarget(profileId: string) {
    const row = await this.db
      .prepare('SELECT id, is_private FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; is_private: number }>();
    return row ? { id: row.id, isPrivate: row.is_private === 1 } : null;
  }

  async isFollowing(followerProfileId: string, followingProfileId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
      )
      .bind(followerProfileId, followingProfileId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async upsertFollowRequest(
    requestId: string,
    senderProfileId: string,
    receiverProfileId: string,
    nowSec: number,
  ): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO pending_requests
           (id, sender_id, receiver_id, type, content, is_approved, is_declined, created_at)
         VALUES (?, ?, ?, 'follow', NULL, 0, 0, ?)
         ON CONFLICT(sender_id, receiver_id, type) DO UPDATE SET
           is_approved = 0,
           is_declined = 0,
           created_at = excluded.created_at`,
      )
      .bind(requestId, senderProfileId, receiverProfileId, nowSec)
      .run();
  }

  async addFollow(followerProfileId: string, followingProfileId: string): Promise<void> {
    await this.db
      .prepare(
        'INSERT OR IGNORE INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)',
      )
      .bind(followerProfileId, followingProfileId)
      .run();
  }

  async removeFollowAndRequests(
    followerProfileId: string,
    followingProfileId: string,
  ): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          'DELETE FROM followers WHERE follower_profile_id = ? AND following_profile_id = ?',
        )
        .bind(followerProfileId, followingProfileId),
      this.db
        .prepare(
          `DELETE FROM pending_requests
           WHERE sender_id = ? AND receiver_id = ? AND type = 'follow'`,
        )
        .bind(followerProfileId, followingProfileId),
    ]);
  }

  async getFollowCounts(profileId: string) {
    const row = await this.db
      .prepare('SELECT followers_count, following_count FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ followers_count: number; following_count: number }>();
    return {
      followersCount: Number(row?.followers_count ?? 0),
      followingCount: Number(row?.following_count ?? 0),
    };
  }

  async removeFollower(followerProfileId: string, targetProfileId: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM followers WHERE follower_profile_id = ? AND following_profile_id = ?')
      .bind(followerProfileId, targetProfileId)
      .run();
  }

  async listFollowRelation(params: {
    mode: 'followers' | 'following' | 'mates';
    profileId: string;
    callerProfileId: string;
    cursorCreatedAt: number | null;
    cursorId: string | null;
    limit: number;
  }) {
    const binds: unknown[] = [params.callerProfileId];
    const orderTs = 'f.created_at';
    let joinClause = '';
    let whereClause = '';

    if (params.mode === 'followers') {
      joinClause = 'INNER JOIN followers f ON f.follower_profile_id = p.id';
      whereClause = 'f.following_profile_id = ?';
      binds.push(params.profileId);
    } else if (params.mode === 'following') {
      joinClause = 'INNER JOIN followers f ON f.following_profile_id = p.id';
      whereClause = 'f.follower_profile_id = ?';
      binds.push(params.profileId);
    } else {
      joinClause = `
        INNER JOIN followers f ON f.follower_profile_id = p.id AND f.following_profile_id = ?
        INNER JOIN followers f2 ON f2.follower_profile_id = ? AND f2.following_profile_id = p.id`;
      whereClause = '1 = 1';
      binds.push(params.profileId, params.profileId);
    }

    if (params.cursorCreatedAt !== null && params.cursorId !== null) {
      whereClause += ` AND (${orderTs} < ? OR (${orderTs} = ? AND p.id < ?))`;
      binds.push(params.cursorCreatedAt, params.cursorCreatedAt, params.cursorId);
    }
    binds.push(params.limit);

    const rs = await this.db
      .prepare(
        `SELECT
           p.id, p.username, p.name, p.bio_work, p.avatar_url,
           ${orderTs} AS rel_created_at,
           EXISTS (SELECT 1 FROM followers cf WHERE cf.follower_profile_id = ? AND cf.following_profile_id = p.id) AS is_following
         FROM user_profiles p
         ${joinClause}
         WHERE ${whereClause}
         ORDER BY ${orderTs} DESC, p.id DESC
         LIMIT ?`,
      )
      .bind(...binds)
      .all<{
        id: string;
        username: string;
        name: string | null;
        bio_work: string | null;
        avatar_url: string | null;
        rel_created_at: number;
        is_following: number;
      }>();
    return rs.results ?? [];
  }

  async resolveSessionIdForMount(
    userId: string,
    installationId: string | null,
    explicitSessionId?: number,
  ): Promise<number | null> {
    if (explicitSessionId && Number.isInteger(explicitSessionId) && explicitSessionId > 0) {
      const row = await this.db
        .prepare(
          `SELECT id FROM user_sessions
           WHERE id = ? AND user_id = ? AND status = 'active' AND revoked_at IS NULL
           LIMIT 1`,
        )
        .bind(explicitSessionId, userId)
        .first<{ id: number }>();
      return row?.id ?? null;
    }

    if (installationId) {
      const row = await this.db
        .prepare(
          `SELECT id FROM user_sessions
           WHERE user_id = ? AND installation_id = ? AND status = 'active' AND revoked_at IS NULL
           LIMIT 1`,
        )
        .bind(userId, installationId)
        .first<{ id: number }>();
      if (row) return row.id;
    }

    const latest = await this.db
      .prepare(
        `SELECT id FROM user_sessions
         WHERE user_id = ? AND status = 'active' AND revoked_at IS NULL
         ORDER BY created_at DESC LIMIT 1`,
      )
      .bind(userId)
      .first<{ id: number }>();
    return latest?.id ?? null;
  }

  async mountProfile(sessionId: number, profileId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO device_profile_mounts (session_id, profile_id, mounted_at)
         VALUES (?, ?, ?)
         ON CONFLICT(session_id, profile_id) DO UPDATE SET mounted_at = excluded.mounted_at`,
      )
      .bind(sessionId, profileId, nowSec)
      .run();
  }

  async unmountProfile(sessionId: number, profileId: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM device_profile_mounts WHERE session_id = ? AND profile_id = ?')
      .bind(sessionId, profileId)
      .run();
  }

  async deactivateProfile(profileId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare('UPDATE user_profiles SET deactivated_at = ?, updated_at = ? WHERE id = ?')
      .bind(nowSec, nowSec, profileId)
      .run();
  }

  async reactivateProfile(profileId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare('UPDATE user_profiles SET deactivated_at = NULL, updated_at = ? WHERE id = ?')
      .bind(nowSec, profileId)
      .run();
  }

  async setProfileDeletionScheduledAt(
    profileId: string,
    scheduledAt: number | null,
    nowSec: number,
  ): Promise<void> {
    await this.db
      .prepare('UPDATE user_profiles SET deletion_scheduled_at = ?, updated_at = ? WHERE id = ?')
      .bind(scheduledAt, nowSec, profileId)
      .run();
  }

  async findSourceAccountPassword(userId: string) {
    return this.db
      .prepare('SELECT id, password_hash FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ id: string; password_hash: string }>();
  }

  async findTransferTargetAccount(targetEmailLower: string) {
    return this.db
      .prepare(
        `SELECT
           u.id AS id,
           u.email AS email,
           (SELECT COUNT(*) FROM user_profiles up WHERE up.user_id = u.id) AS profile_count,
           COALESCE((SELECT MAX(profile_number) FROM user_profiles up WHERE up.user_id = u.id), 0) AS max_number
         FROM users u
         WHERE lower(u.email) = ?
         LIMIT 1`,
      )
      .bind(targetEmailLower)
      .first<{
        id: string;
        email: string | null;
        profile_count: number;
        max_number: number;
      }>();
  }

  async transferProfileToUser(
    profileId: string,
    targetUserId: string,
    nextProfileNumber: number,
    nowSec: number,
  ): Promise<void> {
    await this.db.batch([
      this.db.prepare('DELETE FROM device_profile_mounts WHERE profile_id = ?').bind(profileId),
      this.db
        .prepare(
          `UPDATE user_profiles
           SET user_id = ?, profile_number = ?, updated_at = ?
           WHERE id = ?`,
        )
        .bind(targetUserId, nextProfileNumber, nowSec, profileId),
    ]);
  }
}
