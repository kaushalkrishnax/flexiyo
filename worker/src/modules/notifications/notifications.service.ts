import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import type { PushService } from '../push/push.service.js';
import type { NotificationsRepository } from './notifications.repository.interface.js';
import {
  defaultNotificationRoute,
  formatNotificationMessage,
  type NotificationDto,
  type NotificationType,
} from './notifications.types.js';

export interface SocialNotifier {
  notifyNoteLiked(params: {
    actorProfileId: string;
    ownerProfileId: string;
    noteId: string;
  }): Promise<void>;
  notifyNoteShared(params: {
    actorProfileId: string;
    scope: 'friends' | 'close_friends';
    noteId: string;
  }): Promise<void>;
  notifyFlickShared(params: {
    actorProfileId: string;
    scope: 'friends' | 'close_friends';
    flickId: string;
  }): Promise<void>;
  notifyFlickReacted(params: {
    actorProfileId: string;
    ownerProfileId: string;
    flickId: string;
    emoji: string;
  }): Promise<void>;
}

const FLICK_GROUP_WINDOW_SEC = 5 * 60;

export class NotificationsService implements SocialNotifier {
  constructor(
    private readonly repo: NotificationsRepository,
    private readonly clock: Clock,
    private readonly pushService?: PushService,
  ) {}

  private async dispatchSocialPush(params: {
    userIds: string[];
    actorProfileId: string;
    type: NotificationType;
    entityId: string | null;
    emoji: string | null;
    count?: number;
  }): Promise<void> {
    if (!this.pushService || params.userIds.length === 0) return;
    try {
      const actor = await this.repo.findActorSummary(params.actorProfileId);
      const actorUsername = actor?.username ?? '';
      const actorName = actor?.name?.trim() || actorUsername || 'Someone';
      const body = formatNotificationMessage({
        id: '',
        recipient_profile_id: '',
        actor_profile_id: params.actorProfileId,
        type: params.type,
        entity_id: params.entityId,
        emoji: params.emoji,
        count: params.count ?? 1,
        is_read: 0,
        created_at: this.clock.nowSeconds(),
        actor_username: actorUsername,
        actor_name: actor?.name ?? null,
        actor_avatar_url: null,
      });
      const route = defaultNotificationRoute(params.type);
      const data: Record<string, string> = {
        type: 'social_notification',
        notifType: params.type,
        actorId: params.actorProfileId,
        actorUsername,
        title: actorName,
        body,
        route,
      };
      if (params.entityId) data.entityId = params.entityId;
      if (params.emoji) data.emoji = params.emoji;

      await Promise.allSettled(
        params.userIds.map((userId) =>
          Promise.all([
            this.pushService!.sendDataOnlyPushToUser(userId, data),
            this.pushService!.sendWebPushToUser(
              userId,
              { title: actorName, body, tag: `social_${params.type}_${params.entityId ?? params.actorProfileId}`, data },
              4,
            ),
          ]),
        ),
      );
    } catch (error) {
      console.error('Failed to dispatch social push', error);
    }
  }

  private async emitSingle(params: {
    recipientProfileId: string;
    actorProfileId: string;
    type: NotificationType;
    entityId: string | null;
    emoji: string | null;
  }): Promise<void> {
    if (params.recipientProfileId === params.actorProfileId) return;
    try {
      await this.repo.insertNotification({
        id: generateId(),
        recipientProfileId: params.recipientProfileId,
        actorProfileId: params.actorProfileId,
        type: params.type,
        entityId: params.entityId,
        emoji: params.emoji,
        createdAt: this.clock.nowSeconds(),
      });
      const recipientUserId = await this.repo.findProfileUserId(params.recipientProfileId);
      if (recipientUserId) {
        await this.dispatchSocialPush({
          userIds: [recipientUserId],
          actorProfileId: params.actorProfileId,
          type: params.type,
          entityId: params.entityId,
          emoji: params.emoji,
        });
      }
    } catch (error) {
      console.error('Failed to emit notification', error);
    }
  }

  async notifyNoteLiked(params: {
    actorProfileId: string;
    ownerProfileId: string;
    noteId: string;
  }): Promise<void> {
    await this.emitSingle({
      recipientProfileId: params.ownerProfileId,
      actorProfileId: params.actorProfileId,
      type: 'note_liked',
      entityId: params.noteId,
      emoji: null,
    });
  }

  async notifyNoteShared(params: {
    actorProfileId: string;
    scope: 'friends' | 'close_friends';
    noteId: string;
  }): Promise<void> {
    try {
      await this.repo.notifyAudience({
        actorProfileId: params.actorProfileId,
        scope: params.scope,
        type: 'note_shared',
        entityId: params.noteId,
        createdAt: this.clock.nowSeconds(),
      });
      const userIds = await this.repo.listAudienceUserIds(params.actorProfileId, params.scope);
      await this.dispatchSocialPush({
        userIds,
        actorProfileId: params.actorProfileId,
        type: 'note_shared',
        entityId: params.noteId,
        emoji: null,
      });
    } catch (error) {
      console.error('Failed to emit note_shared notifications', error);
    }
  }

  async notifyFlickShared(params: {
    actorProfileId: string;
    scope: 'friends' | 'close_friends';
    flickId: string;
  }): Promise<void> {
    try {
      await this.repo.notifyAudience({
        actorProfileId: params.actorProfileId,
        scope: params.scope,
        type: 'flick_shared',
        entityId: params.flickId,
        createdAt: this.clock.nowSeconds(),
        groupWindowSec: FLICK_GROUP_WINDOW_SEC,
      });
      const userIds = await this.repo.listAudienceUserIds(params.actorProfileId, params.scope);
      await this.dispatchSocialPush({
        userIds,
        actorProfileId: params.actorProfileId,
        type: 'flick_shared',
        entityId: params.flickId,
        emoji: null,
      });
    } catch (error) {
      console.error('Failed to emit flick_shared notifications', error);
    }
  }

  async notifyFlickReacted(params: {
    actorProfileId: string;
    ownerProfileId: string;
    flickId: string;
    emoji: string;
  }): Promise<void> {
    await this.emitSingle({
      recipientProfileId: params.ownerProfileId,
      actorProfileId: params.actorProfileId,
      type: 'flick_reacted',
      entityId: params.flickId,
      emoji: params.emoji,
    });
  }

  async list(
    recipientProfileId: string,
    limit: number,
    offset: number,
  ): Promise<{ items: NotificationDto[]; hasMore: boolean; unreadCount: number }> {
    const [rows, unreadCount] = await Promise.all([
      this.repo.listForRecipient(recipientProfileId, limit + 1, offset),
      this.repo.countUnread(recipientProfileId),
    ]);
    const hasMore = rows.length > limit;
    const pageRows = hasMore ? rows.slice(0, limit) : rows;
    return {
      items: pageRows.map((row) => ({
        id: row.id,
        type: row.type,
        actorId: row.actor_profile_id,
        actorUsername: row.actor_username,
        actorName: row.actor_name,
        actorAvatarUrl: row.actor_avatar_url,
        entityId: row.entity_id,
        emoji: row.emoji,
        count: row.count,
        message: formatNotificationMessage(row),
        route: defaultNotificationRoute(row.type),
        isRead: row.is_read === 1,
        createdAt: row.created_at,
      })),
      hasMore,
      unreadCount,
    };
  }

  async markAllRead(recipientProfileId: string): Promise<{ ok: true }> {
    await this.repo.markAllRead(recipientProfileId);
    return { ok: true };
  }
}
