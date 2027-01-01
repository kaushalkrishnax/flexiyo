import type { SqlDatabase } from '../../core/db.js';
import type { PushRepository } from './push.repository.interface.js';
import type {
  GroupPushSummary,
  PushPlatform,
  PushPreferencesRecord,
  PushTokenRow,
  SenderProfileSummary,
} from './push.types.js';

export class PushTursoRepository implements PushRepository {
  constructor(private readonly db: SqlDatabase) {}

  async registerToken(params: {
    id: string;
    userId: string;
    token: string;
    platform: PushPlatform;
    sessionId: number | null;
    nowSec: number;
    maxTokens: number;
  }): Promise<boolean> {
    const registered = await this.db
      .prepare(
        `INSERT INTO push_tokens (id, user_id, token, platform, session_id, created_at, updated_at)
         SELECT ?, ?, ?, ?, ?, ?, ?
         WHERE (SELECT COUNT(*) FROM push_tokens WHERE user_id = ?) < ?
            OR EXISTS (SELECT 1 FROM push_tokens WHERE token = ? AND user_id = ?)
         ON CONFLICT(token) DO UPDATE SET
           user_id = excluded.user_id,
           platform = excluded.platform,
           session_id = COALESCE(excluded.session_id, push_tokens.session_id),
           updated_at = excluded.updated_at`,
      )
      .bind(
        params.id,
        params.userId,
        params.token,
        params.platform,
        params.sessionId,
        params.nowSec,
        params.nowSec,
        params.userId,
        params.maxTokens,
        params.token,
        params.userId,
      )
      .run();
    return registered.meta.changes > 0;
  }

  async unregisterToken(userId: string, token: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM push_tokens WHERE token = ? AND user_id = ?')
      .bind(token, userId)
      .run();
  }

  async deleteTokenByValue(token: string): Promise<void> {
    await this.db.prepare('DELETE FROM push_tokens WHERE token = ?').bind(token).run();
  }

  async listTokensForUser(userId: string, limit: number): Promise<PushTokenRow[]> {
    const { results } = await this.db
      .prepare(
        'SELECT token, platform FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT ?',
      )
      .bind(userId, limit)
      .all<PushTokenRow>();
    return results ?? [];
  }

  async listWebTokensForUser(userId: string, limit?: number): Promise<string[]> {
    if (limit != null) {
      const { results } = await this.db
        .prepare(
          'SELECT token FROM push_tokens WHERE user_id = ? AND platform = ? ORDER BY updated_at DESC LIMIT ?',
        )
        .bind(userId, 'web', limit)
        .all<{ token: string }>();
      return (results ?? []).map((row) => row.token);
    }
    const { results } = await this.db
      .prepare('SELECT token FROM push_tokens WHERE user_id = ? AND platform = ?')
      .bind(userId, 'web')
      .all<{ token: string }>();
    return (results ?? []).map((row) => row.token);
  }

  async listMobileTokensForUser(userId: string, limit: number): Promise<string[]> {
    const { results } = await this.db
      .prepare(
        'SELECT token, platform FROM push_tokens WHERE user_id = ? AND platform != ? ORDER BY updated_at DESC LIMIT ?',
      )
      .bind(userId, 'web', limit)
      .all<PushTokenRow>();
    return (results ?? []).map((row) => row.token);
  }

  async findProfileUserId(profileId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT user_id FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ user_id: string }>();
    return row?.user_id ?? null;
  }

  async findPreferences(userId: string): Promise<PushPreferencesRecord | null> {
    const row = await this.db
      .prepare(
        'SELECT push_recieve, push_show_content FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1',
      )
      .bind(userId)
      .first<{ push_recieve: string | null; push_show_content: string | null }>();
    if (!row) return null;
    return {
      pushRecieve: row.push_recieve,
      pushShowContent: row.push_show_content,
    };
  }

  async isFollower(followerProfileId: string, followingProfileId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        `SELECT 1 AS ok
         FROM followers f
         WHERE f.follower_profile_id = ? AND f.following_profile_id = ?
         LIMIT 1`,
      )
      .bind(followerProfileId, followingProfileId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async findSenderProfile(profileId: string): Promise<SenderProfileSummary | null> {
    return this.db
      .prepare('SELECT username, name, avatar_url FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<SenderProfileSummary>();
  }

  async findGroupSummary(groupId: string): Promise<GroupPushSummary | null> {
    return this.db
      .prepare('SELECT name, avatar_url FROM groups WHERE id = ? LIMIT 1')
      .bind(groupId)
      .first<GroupPushSummary>();
  }
}
