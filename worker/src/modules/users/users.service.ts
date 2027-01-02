import { AppError } from '../../core/app-error.js';
import type { UsersRepository } from './users.repository.interface.js';
import { VALID_NOTIFICATION_MODES } from './users.types.js';

export class UsersService {
  constructor(private readonly usersRepo: UsersRepository) {}

  getNotificationPrefs(userId: string) {
    return this.usersRepo.getNotificationPrefs(userId);
  }

  async updateNotificationPrefs(
    userId: string,
    receiveMode?: string,
    showContentMode?: string,
  ) {
    if (
      (receiveMode != null && !VALID_NOTIFICATION_MODES.has(receiveMode)) ||
      (showContentMode != null && !VALID_NOTIFICATION_MODES.has(showContentMode))
    ) {
      throw new AppError('INVALID_NOTIFICATION_MODE', 'Invalid notification mode', 400);
    }
    await this.usersRepo.updateNotificationPrefs(
      userId,
      receiveMode ?? null,
      showContentMode ?? null,
    );
    return { ok: true };
  }

  async searchUsers(callerUserId: string, query: string) {
    if (!query || query.length < 1) {
      throw new AppError('SEARCH_QUERY_REQUIRED', 'Search query "q" is required', 400);
    }
    if (query.length > 30) {
      throw new AppError('SEARCH_QUERY_TOO_LONG', 'Query too long', 400);
    }
    return this.usersRepo.searchByUsernamePrefix(`${query}%`, callerUserId, 20);
  }
}
