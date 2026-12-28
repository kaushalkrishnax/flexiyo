import type { UserMeRecord, UserNotificationPrefs, UserSearchResult } from './users.types.js';

export interface UsersRepository {
  findMe(userId: string): Promise<UserMeRecord | null>;
  getNotificationPrefs(userId: string): Promise<UserNotificationPrefs>;
  updateNotificationPrefs(
    userId: string,
    receiveMode: string | null,
    showContentMode: string | null,
  ): Promise<void>;
  searchByUsernamePrefix(
    pattern: string,
    excludeUserId: string,
    limit: number,
  ): Promise<UserSearchResult[]>;
}
