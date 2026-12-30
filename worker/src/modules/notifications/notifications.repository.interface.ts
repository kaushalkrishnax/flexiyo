import type { NotificationRow, NotificationType } from './notifications.types.js';

export interface NotificationsRepository {
  insertNotification(params: {
    id: string;
    recipientProfileId: string;
    actorProfileId: string;
    type: NotificationType;
    entityId: string | null;
    emoji: string | null;
    createdAt: number;
  }): Promise<void>;
  notifyAudience(params: {
    actorProfileId: string;
    scope: 'friends' | 'close_friends';
    type: 'note_shared' | 'flick_shared';
    entityId: string;
    createdAt: number;
    groupWindowSec?: number;
  }): Promise<void>;
  listForRecipient(
    recipientProfileId: string,
    limit: number,
    offset: number,
  ): Promise<NotificationRow[]>;
  countUnread(recipientProfileId: string): Promise<number>;
  markAllRead(recipientProfileId: string): Promise<void>;
  findActorSummary(profileId: string): Promise<{ username: string; name: string | null } | null>;
  findProfileUserId(profileId: string): Promise<string | null>;
  listAudienceUserIds(
    actorProfileId: string,
    scope: 'friends' | 'close_friends',
  ): Promise<string[]>;
}
