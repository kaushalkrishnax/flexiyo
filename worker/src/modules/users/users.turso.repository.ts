import type { SqlDatabase } from '../../core/db.js';
import type { UsersRepository } from './users.repository.interface.js';
import type { UserNotificationPrefs, UserSearchResult } from './users.types.js';

export class UsersTursoRepository implements UsersRepository {
  constructor(private readonly db: SqlDatabase) {}

  async getNotificationPrefs(userId: string): Promise<UserNotificationPrefs> {
    const row = await this.db
      .prepare(
        'SELECT push_recieve, push_show_content FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1',
      )
      .bind(userId)
      .first<{ push_recieve: string | null; push_show_content: string | null }>();
    return {
      receiveMode: row?.push_recieve ?? 'everyone',
      showContentMode: row?.push_show_content ?? 'everyone',
    };
  }

  async updateNotificationPrefs(
    userId: string,
    receiveMode: string | null,
    showContentMode: string | null,
  ): Promise<void> {
    await this.db
      .prepare(
        `UPDATE push_tokens
         SET push_recieve = COALESCE(?, push_recieve),
             push_show_content = COALESCE(?, push_show_content)
         WHERE user_id = ?`,
      )
      .bind(receiveMode, showContentMode, userId)
      .run();
  }

  // Preserves prefix LIKE pattern so SQLite seeks idx_user_profiles_username_nocase.
  async searchByUsernamePrefix(
    pattern: string,
    _excludeUserId: string,
    limit: number,
  ): Promise<UserSearchResult[]> {
    const { results } = await this.db
      .prepare(
        'SELECT user_id AS id, id AS profile_id, username, name, avatar_url FROM user_profiles WHERE username LIKE ? LIMIT ?',
      )
      .bind(pattern, limit)
      .all<UserSearchResult>();
    return results ?? [];
  }
}
