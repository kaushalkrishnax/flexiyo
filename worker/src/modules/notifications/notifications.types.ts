export type NotificationType =
  | 'note_liked'
  | 'note_shared'
  | 'flick_shared'
  | 'flick_reacted';

export interface NotificationRow {
  id: string;
  recipient_profile_id: string;
  actor_profile_id: string;
  type: NotificationType;
  entity_id: string | null;
  emoji: string | null;
  count: number;
  is_read: number;
  created_at: number;
  actor_username: string;
  actor_name: string | null;
  actor_avatar_url: string | null;
}

export interface NotificationDto {
  id: string;
  type: NotificationType;
  actorId: string;
  actorUsername: string;
  actorName: string | null;
  actorAvatarUrl: string | null;
  entityId: string | null;
  emoji: string | null;
  count: number;
  message: string;
  route: string;
  isRead: boolean;
  createdAt: number;
}

export function defaultNotificationRoute(_type: NotificationType): string {
  return '/notifications';
}

export function formatNotificationMessage(row: NotificationRow): string {
  const actor = (row.actor_name && row.actor_name.trim()) || row.actor_username || 'Someone';
  switch (row.type) {
    case 'note_liked':
      return `${actor} liked your note`;
    case 'note_shared':
      return `${actor} shared a note`;
    case 'flick_shared':
      return row.count > 1 ? `${actor} shared flicks` : `${actor} shared a flick`;
    case 'flick_reacted':
      return row.emoji
        ? `${actor} reacted to your flick with ${row.emoji}`
        : `${actor} reacted to your flick`;
  }
}
