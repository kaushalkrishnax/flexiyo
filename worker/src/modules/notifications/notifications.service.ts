import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import type { NotificationsRepository } from './notifications.repository.interface.js';
import {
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
  ) {}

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
