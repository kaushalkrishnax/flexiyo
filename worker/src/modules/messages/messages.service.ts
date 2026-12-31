import { AppError } from '../../core/app-error.js';
import { uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import { workerMessageRateLimiter } from '../../core/message-rate-limit.js';
import { validateChatEnvelope } from '../keys/keys.validation.js';
import type { ChatKeyEditInput, ChatKeyMessageInput } from './messages.dto.js';
import type { MessagesRepository } from './messages.repository.interface.js';
import {
  getMessageEditDenial,
  getMessageSendDenial,
  rowToMessageResponse,
} from './messages.types.js';

const EXPIRY_CLEANUP_INTERVAL_SECONDS = 60;
const MAX_EXPIRED_PER_RUN = 500;

export interface MessagesPushDispatcher {
  sendMessagePush(params: {
    senderProfileId: string;
    recipientProfileId: string;
    chatId: string;
    recipientHasActiveSocket: boolean;
    messageId?: string;
    ciphertext?: string;
    nonce?: string;
    authTag?: string;
    keyEpoch?: number;
    senderDeviceId?: number;
    createdAt?: number;
  }): Promise<void>;
}

export class MessagesService {
  constructor(
    private readonly messagesRepo: MessagesRepository,
    private readonly realtime: RealtimePort,
    private readonly pushDispatcher: MessagesPushDispatcher,
    private readonly clock: Clock,
  ) {}

  async listMessages(params: {
    chatId: string;
    profileId: string;
    hasDeviceKey: boolean;
    before: string | null;
    beforeCreatedAt: number | null;
    after: number | null;
    afterId: string | null;
    limit: number;
  }) {
    const conv = await this.messagesRepo.findChatForMember(params.chatId, params.profileId);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (!params.hasDeviceKey) {
      throw new AppError('DEVICE_REQUIRED', 'Device registration required', 403);
    }

    const now = this.clock.nowSeconds();
    let rows;

    if (params.afterId) {
      const cursor = await this.messagesRepo.findCursor(params.chatId, params.afterId);
      if (!cursor) throw new AppError('CURSOR_NOT_FOUND', 'Cursor message not found', 404);
      rows = await this.messagesRepo.listAfterCursor(
        params.profileId,
        params.chatId,
        now,
        cursor.created_at,
        cursor.id,
        params.limit,
      );
    } else if (params.before) {
      const cursor = await this.messagesRepo.findCursor(params.chatId, params.before);
      if (!cursor && params.beforeCreatedAt == null) {
        throw new AppError('CURSOR_NOT_FOUND', 'Cursor message not found', 404);
      }
      rows = await this.messagesRepo.listBeforeCursor(
        params.profileId,
        params.chatId,
        now,
        params.after,
        cursor?.created_at ?? params.beforeCreatedAt!,
        cursor?.id ?? params.before,
        cursor == null ? 1 : 0,
        params.limit,
      );
    } else {
      rows = await this.messagesRepo.listLatest(
        params.profileId,
        params.chatId,
        now,
        params.after,
        params.limit,
      );
    }

    return rows.map(rowToMessageResponse);
  }

  async sendMessage(params: {
    chatId: string;
    userId: string;
    profileId: string;
    deviceId: number | null;
    deviceRateLimitHash: string | null;
    data: ChatKeyMessageInput;
  }): Promise<{ status: 200 | 201; body: Record<string, unknown> }> {
    const conv = await this.messagesRepo.findChatAccess(params.chatId, params.profileId);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);

    const expectedRecipient =
      conv.profile_a_id === params.profileId ? conv.profile_b_id : conv.profile_a_id;

    const sendDenial = getMessageSendDenial({
      requestStatus: 'accepted',
      initiatedById: conv.initiated_by_profile_id,
      userId: params.profileId,
      hasExistingMessage: false,
      isBlocked: conv.is_blocked === 1,
    });
    if (sendDenial === 'rejected_request' || sendDenial === 'recipient_has_not_accepted') {
      throw new AppError('REQUEST_NOT_ACCEPTED', 'Accept the message request before replying', 403);
    }
    if (sendDenial === 'initial_request_already_sent') {
      throw new AppError(
        'AWAITING_ACCEPTANCE',
        'Wait for the recipient to accept your request',
        409,
      );
    }
    if (sendDenial === 'blocked_chat' || conv.peer_deactivated === 1) {
      throw new AppError('CANNOT_MESSAGE', "You can't message this account", 403);
    }

    const v2 = params.data;
    const envelope = validateChatEnvelope(v2 as unknown as Record<string, unknown>);
    if (!envelope.ok) {
      throw new AppError('INVALID_ENVELOPE', envelope.error, 400);
    }

    if (v2.recipientId !== expectedRecipient) {
      throw new AppError('INVALID_RECIPIENT', 'Invalid recipientId', 400);
    }

    if (
      v2.effectId != null ||
      v2.mediaId != null ||
      v2.messageType === 'gif' ||
      v2.messageType === 'sticker' ||
      v2.messageType === 'music'
    ) {
      if (!(await this.messagesRepo.isEmailVerified(params.userId))) {
        const feature =
          v2.effectId != null
            ? 'message_effects'
            : v2.messageType === 'gif'
              ? 'gifs'
              : v2.messageType === 'sticker'
                ? 'stickers'
                : v2.messageType === 'music'
                  ? 'music'
                  : 'media';
        throw new AppError('EMAIL_VERIFICATION_REQUIRED', 'Email verification required', 403, {
          legacyBody: {
            error: 'Email verification required',
            code: 'EMAIL_VERIFICATION_REQUIRED',
            feature,
          },
        });
      }
    }

    const rateLimit = await workerMessageRateLimiter.checkAndConsume({
      userId: params.userId,
      chatId: params.chatId,
      ciphertext: v2.ciphertext,
      deviceRateLimitHash: params.deviceRateLimitHash,
    });
    if (!rateLimit.allowed) {
      throw new AppError('RATE_LIMITED', 'Rate limit exceeded', 429, {
        legacyBody: {
          error: 'Rate limit exceeded',
          code: 'RATE_LIMITED',
          retryAfterMs: rateLimit.retryAfterMs ?? 5000,
          reason: rateLimit.reason,
        },
      });
    }

    if (params.deviceId == null) {
      throw new AppError('DEVICE_REQUIRED', 'Active chat-key device required', 403);
    }

    const owners = await this.messagesRepo.findProfileUserIds([
      params.profileId,
      expectedRecipient,
    ]);
    const senderUserId = owners.get(params.profileId) ?? params.userId;
    const recipientUserId = owners.get(expectedRecipient);
    if (!recipientUserId) {
      throw new AppError('RECIPIENT_NOT_FOUND', 'Recipient profile not found', 400);
    }

    const attachedMediaIds = [
      ...new Set([...(v2.mediaId ? [v2.mediaId] : []), ...(v2.mediaIds ?? [])]),
    ].slice(0, 10);

    const preflight = await this.messagesRepo.preflightSend({
      messageId: v2.id,
      chatId: params.chatId,
      profileId: params.profileId,
      senderUserId,
      recipientUserId,
      keyEpoch: v2.keyEpoch,
      attachedMediaIds,
    });

    if (preflight.existingMessage) {
      if (
        preflight.existingMessage.sender_profile_id !== params.profileId ||
        preflight.existingMessage.chat_id !== params.chatId
      ) {
        throw new AppError('MESSAGE_ID_CONFLICT', 'Message id conflict', 409);
      }
      return { status: 200, body: { id: v2.id, status: 'already_committed' } };
    }

    if (attachedMediaIds.length > 0 && preflight.validMediaCount !== attachedMediaIds.length) {
      throw new AppError('INVALID_MEDIA_ID', 'Invalid mediaId', 400);
    }
    if (conv.key_rotation_required === 1) {
      throw new AppError('key_rotation_required', 'key_rotation_required', 409);
    }
    if (v2.keyEpoch !== conv.key_epoch || conv.key_epoch < 1) {
      throw new AppError('key_epoch_conflict', 'key_epoch_conflict', 409, {
        legacyBody: { error: 'key_epoch_conflict', currentEpoch: conv.key_epoch },
      });
    }
    if (
      !preflight.coverage ||
      preflight.coverage.sender_count < 1 ||
      preflight.coverage.active_count !== preflight.coverage.envelope_count
    ) {
      throw new AppError('chat_keys_not_provisioned', 'chat_keys_not_provisioned', 409);
    }

    const now = this.clock.nowSeconds();
    const expiresAt = null;
    const isForwardedInt = v2.isForwarded === true ? 1 : 0;
    const rec = conv as unknown as {
      profile_a_restricted?: number;
      profile_b_restricted?: number;
    };
    const recipientRestricted =
      conv.profile_a_id === expectedRecipient
        ? rec.profile_a_restricted === 1
        : rec.profile_b_restricted === 1;

    try {
      await this.messagesRepo.insertMessageBatch({
        id: v2.id,
        chatId: params.chatId,
        senderProfileId: params.profileId,
        senderDeviceId: params.deviceId,
        recipientProfileId: expectedRecipient,
        recipientRestricted,
        replyToId: v2.replyToId ?? null,
        effectId: v2.effectId ?? null,
        createdAt: now,
        expiresAt,
        ciphertext: v2.ciphertext,
        nonce: v2.nonce,
        authTag: v2.authTag,
        keyEpoch: v2.keyEpoch,
        isForwardedInt,
        attachedMediaIds,
      });
    } catch {
      const duplicate = await this.messagesRepo.findDuplicateMessage(v2.id);
      if (duplicate?.sender_profile_id === params.profileId && duplicate.chat_id === params.chatId) {
        return { status: 200, body: { id: v2.id, status: 'already_committed' } };
      }
      throw new AppError('PERSIST_FAILED', 'Message persistence failed', 500);
    }

    const event = {
      type: 'new_message' as const,
      messageId: v2.id,
      chatId: uuidToBase62(params.chatId),
      senderId: params.profileId,
      senderDeviceId: params.deviceId,
      recipients: [params.profileId, expectedRecipient],
      encryptionVersion: 2,
      ciphertext: v2.ciphertext,
      nonce: v2.nonce,
      authTag: v2.authTag,
      keyEpoch: v2.keyEpoch,
      messageType: v2.messageType ?? 'signal',
      replyToId: v2.replyToId ?? null,
      effectId: v2.effectId ?? null,
      createdAt: now,
      expiresAt,
      isForwarded: isForwardedInt === 1,
      isPinned: false,
    };
    await this.realtime.broadcastToRoom(params.chatId, [event]);

    const inboxUsers = [...new Set([senderUserId, recipientUserId])];
    const activeUsers = await this.realtime.notifyInboxes(inboxUsers, (targetUserId) => [
      {
        type: 'inbox_message',
        chatId: uuidToBase62(params.chatId),
        senderId: params.profileId,
        preview: 'New message',
        lastMessageAt: now,
        isIncoming: targetUserId !== senderUserId && !recipientRestricted,
      },
    ]);

    if (!recipientRestricted) {
      await this.pushDispatcher.sendMessagePush({
        senderProfileId: params.profileId,
        recipientProfileId: expectedRecipient,
        chatId: params.chatId,
        recipientHasActiveSocket: activeUsers.has(recipientUserId),
        messageId: v2.id,
        ciphertext: v2.ciphertext,
        nonce: v2.nonce,
        authTag: v2.authTag,
        keyEpoch: v2.keyEpoch,
        senderDeviceId: params.deviceId,
        createdAt: now,
      });
    }

    return {
      status: 201,
      body: {
        id: v2.id,
        chatId: uuidToBase62(params.chatId),
        senderId: params.profileId,
        senderDeviceId: params.deviceId,
        encryptedPayload: v2.ciphertext,
        ciphertext: v2.ciphertext,
        nonce: v2.nonce,
        authTag: v2.authTag,
        encryptionVersion: 2,
        keyEpoch: v2.keyEpoch,
        messageType: v2.messageType ?? 'signal',
        replyToId: v2.replyToId ?? null,
        effectId: v2.effectId ?? null,
        version: 1,
        isUnsent: false,
        createdAt: now,
        expiresAt,
        editedAt: null,
        systemData: null,
        deliveredAt: null,
        readAt: null,
        isSentByMe: true,
        isForwarded: isForwardedInt === 1,
        isPinned: false,
      },
    };
  }

  async deleteForMe(chatId: string, profileId: string, messageIdsInput: string[]) {
    const chat = await this.messagesRepo.findChatForMember(chatId, profileId);
    if (!chat) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    const messageIds = [...new Set(messageIdsInput)];
    const count = await this.messagesRepo.countExistingInChat(chatId, messageIds);
    if (count !== messageIds.length) {
      throw new AppError('MESSAGES_NOT_FOUND', 'One or more messages were not found', 404);
    }
    return { deleted: messageIds.length, scope: 'local' };
  }

  async deleteMessagesGlobal(chatId: string, messageIds: string[]): Promise<void> {
    const ids = [...new Set(messageIds)];
    if (ids.length === 0) return;
    const publicChatId = uuidToBase62(chatId);
    const ownerUserIds = await this.messagesRepo.deleteMessagesAndUpdateState(chatId, ids);
    await this.realtime.broadcastToRoom(
      chatId,
      ids.map((messageId) => ({
        type: 'message_deleted',
        messageId,
        chatId: publicChatId,
      })),
    );
    if (ownerUserIds.length > 0) {
      await this.realtime.notifyInboxes(ownerUserIds, () => [
        { type: 'chat_refresh', chatId: publicChatId },
      ]);
    }
  }

  async markRead(chatId: string, userId: string, profileId: string) {
    const chat = await this.messagesRepo.findChatAccess(chatId, profileId);
    if (!chat) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (chat.is_blocked === 1) {
      return { read: false, reason: 'blocked' };
    }

    const now = this.clock.nowSeconds();
    const publicChatId = uuidToBase62(chatId);
    const peerProfileId =
      chat.profile_a_id === profileId ? chat.profile_b_id : chat.profile_a_id;
    const newlyReadIds = await this.messagesRepo.markMessagesRead(chatId, peerProfileId, now);

    if (newlyReadIds.length > 0) {
      await this.messagesRepo.updateReadStates(chatId, profileId, peerProfileId, now);
      await this.realtime.broadcastToRoom(chatId, [
        { type: 'messages_read', chatId: publicChatId, readBy: profileId, readAt: now },
      ]);
      if (chat.disappearing_timer === -1) {
        await this.deleteMessagesGlobal(chatId, newlyReadIds);
      } else if (chat.disappearing_timer > 0) {
        await this.messagesRepo.setMessagesExpiry(newlyReadIds, now + chat.disappearing_timer);
      }
      await this.realtime.notifyInboxes([userId], () => [
        { type: 'unread_reset', chatId: publicChatId },
      ]);
    } else {
      await this.messagesRepo.clearUnreadCount(chatId, profileId);
    }

    return { read: true, readAt: now };
  }

  async editMessage(params: {
    chatId: string;
    messageId: string;
    profileId: string;
    data: ChatKeyEditInput;
  }) {
    const [conv, message] = await Promise.all([
      this.messagesRepo.findChatForMember(params.chatId, params.profileId),
      this.messagesRepo.findMessageInChat(params.chatId, params.messageId),
    ]);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (!message) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);

    const now = this.clock.nowSeconds();
    const editDenial = getMessageEditDenial({
      senderId: message.sender_profile_id,
      userId: params.profileId,
      isUnsent: false,
      createdAt: message.created_at,
      now,
    });
    if (editDenial === 'not_sender') {
      throw new AppError('FORBIDDEN', 'Forbidden: not the message sender', 403);
    }
    if (editDenial === 'unsent') {
      throw new AppError('UNSENT', 'Cannot edit an unsent message', 409);
    }
    if (editDenial === 'expired') {
      throw new AppError('EDIT_EXPIRED', 'Message edit window has expired', 409);
    }

    const envelope = validateChatEnvelope(params.data as unknown as Record<string, unknown>);
    if (!envelope.ok) {
      throw new AppError('INVALID_ENVELOPE', envelope.error, 400);
    }

    const nextVersion = params.data.version + 1;
    const ok = await this.messagesRepo.updateMessageEnvelope({
      chatId: params.chatId,
      messageId: params.messageId,
      senderProfileId: params.profileId,
      ciphertext: params.data.ciphertext,
      nonce: params.data.nonce,
      authTag: params.data.authTag,
      keyEpoch: params.data.keyEpoch,
    });
    if (!ok) {
      throw new AppError('message_version_conflict', 'message_version_conflict', 409);
    }

    const recipientId =
      conv.profile_a_id === params.profileId ? conv.profile_b_id : conv.profile_a_id;
    await this.realtime.broadcastToRoom(params.chatId, [
      {
        type: 'message_edited',
        messageId: params.messageId,
        chatId: uuidToBase62(params.chatId),
        recipients: [params.profileId, recipientId],
        encryptionVersion: 2,
        ciphertext: params.data.ciphertext,
        nonce: params.data.nonce,
        authTag: params.data.authTag,
        keyEpoch: params.data.keyEpoch,
        messageType: 'signal',
        version: nextVersion,
        editedAt: now,
      },
    ]);

    return {
      id: params.messageId,
      chatId: uuidToBase62(params.chatId),
      senderId: params.profileId,
      senderDeviceId: message.sender_device_id,
      encryptedPayload: params.data.ciphertext,
      ciphertext: params.data.ciphertext,
      nonce: params.data.nonce,
      authTag: params.data.authTag,
      encryptionVersion: 2,
      keyEpoch: params.data.keyEpoch,
      messageType: 'signal',
      version: nextVersion,
      editedAt: now,
      isSentByMe: true,
    };
  }

  async deleteMessage(chatId: string, messageId: string, profileId: string, localOnly: boolean) {
    const [conv, message] = await Promise.all([
      this.messagesRepo.findChatForMember(chatId, profileId),
      this.messagesRepo.findMessageInChat(chatId, messageId),
    ]);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (!message) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);
    if (localOnly) {
      return { deleted: true, scope: 'local' };
    }
    if (message.sender_profile_id !== profileId) {
      throw new AppError('FORBIDDEN', 'Forbidden: only the sender can unsend', 403);
    }
    await this.deleteMessagesGlobal(chatId, [messageId]);
    return { deleted: true, scope: 'global' };
  }

  async toggleReaction(chatId: string, messageId: string, profileId: string, emoji: string) {
    const [conv, message] = await Promise.all([
      this.messagesRepo.findChatForMember(chatId, profileId),
      this.messagesRepo.findMessageInChat(chatId, messageId),
    ]);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (!message) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);
    const publicChatId = uuidToBase62(chatId);

    const existing = await this.messagesRepo.findReaction(messageId, profileId);
    if (existing && existing.emoji === emoji) {
      await this.messagesRepo.deleteReaction(existing.id);
      const reaction = await this.messagesRepo.buildReactionJson(messageId);
      await this.messagesRepo.setMessageReaction(messageId, reaction);
      await this.realtime.broadcastToRoom(chatId, [
        {
          type: 'message_reaction',
          chatId: publicChatId,
          messageId,
          userId: profileId,
          emoji: null,
          reaction,
        },
      ]);
      return { success: true, reacted: false, reaction };
    }

    const reactionId = existing ? existing.id : generateId();
    await this.messagesRepo.upsertReaction(
      reactionId,
      messageId,
      profileId,
      emoji,
      this.clock.nowSeconds(),
    );
    const reaction = await this.messagesRepo.buildReactionJson(messageId);
    await this.messagesRepo.setMessageReaction(messageId, reaction);
    await this.realtime.broadcastToRoom(chatId, [
      {
        type: 'message_reaction',
        chatId: publicChatId,
        messageId,
        userId: profileId,
        emoji,
        reaction,
      },
    ]);
    return { success: true, reacted: true, reaction };
  }

  async getMessagesAround(
    chatId: string,
    messageId: string,
    profileId: string,
    hasDeviceKey: boolean,
  ) {
    const conv = await this.messagesRepo.findChatForMember(chatId, profileId);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (!hasDeviceKey) {
      throw new AppError('DEVICE_REQUIRED', 'Device registration required', 403);
    }

    const now = this.clock.nowSeconds();
    const target = await this.messagesRepo.findTargetMessageWithReaction(
      profileId,
      chatId,
      messageId,
      now,
    );
    if (!target) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);

    const { before: rawBefore, after: rawAfter } = await this.messagesRepo.findMessagesAround(
      profileId,
      chatId,
      target.created_at,
      target.id,
      now,
    );
    const hasMoreBefore = rawBefore.length > 5;
    const hasMoreAfter = rawAfter.length > 5;
    const beforeRows = (hasMoreBefore ? rawBefore.slice(0, 5) : rawBefore).reverse();
    const afterRows = hasMoreAfter ? rawAfter.slice(0, 5) : rawAfter;

    const windowRows = [...beforeRows, target, ...afterRows];
    const oldest = windowRows[0];
    const newest = windowRows[windowRows.length - 1];

    return {
      messages: windowRows.map(rowToMessageResponse),
      targetMessageId: target.id,
      hasMoreBefore,
      hasMoreAfter,
      oldestCursor: oldest ? { id: oldest.id, createdAt: oldest.created_at } : null,
      newestCursor: newest ? { id: newest.id, createdAt: newest.created_at } : null,
    };
  }

  async pinMessage(chatId: string, messageId: string, profileId: string) {
    const [conv, message] = await Promise.all([
      this.messagesRepo.findChatForMember(chatId, profileId),
      this.messagesRepo.findMessageInChat(chatId, messageId),
    ]);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (!message) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);

    await this.messagesRepo.pinMessage(chatId, messageId);
    const publicChatId = uuidToBase62(chatId);
    await this.realtime
      .broadcastToRoom(chatId, [
        { type: 'message_pinned', chatId: publicChatId, messageId, pinnedBy: profileId },
      ])
      .catch(() => {});

    return { chatId: publicChatId, messageId, isPinned: true };
  }

  async unpinMessage(chatId: string, messageId: string, profileId: string) {
    const conv = await this.messagesRepo.findChatForMember(chatId, profileId);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);

    await this.messagesRepo.unpinMessage(chatId, messageId);
    const publicChatId = uuidToBase62(chatId);
    await this.realtime
      .broadcastToRoom(chatId, [
        { type: 'message_unpinned', chatId: publicChatId, messageId, unpinnedBy: profileId },
      ])
      .catch(() => {});

    return { chatId: publicChatId, messageId, isPinned: false };
  }

  async forwardMessage(params: {
    chatId: string;
    profileId: string;
    deviceId: number | null;
    data: ChatKeyMessageInput;
  }) {
    const conv = await this.messagesRepo.findChatAccess(params.chatId, params.profileId);
    if (!conv) throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    if (conv.is_blocked === 1 || conv.peer_deactivated === 1) {
      throw new AppError('CANNOT_MESSAGE', "You can't message this account", 403);
    }

    const v2 = params.data;
    const expectedRecipient =
      conv.profile_a_id === params.profileId ? conv.profile_b_id : conv.profile_a_id;
    if (v2.recipientId !== expectedRecipient) {
      throw new AppError('INVALID_RECIPIENT', 'Invalid recipientId', 400);
    }
    if (params.deviceId == null) {
      throw new AppError('DEVICE_REQUIRED', 'Active chat-key device required', 403);
    }

    const now = this.clock.nowSeconds();
    const rec = conv as unknown as {
      profile_a_restricted?: number;
      profile_b_restricted?: number;
    };
    const recipientRestricted =
      conv.profile_a_id === expectedRecipient
        ? rec.profile_a_restricted === 1
        : rec.profile_b_restricted === 1;

    await this.messagesRepo.insertForwardedMessage({
      id: v2.id,
      chatId: params.chatId,
      senderProfileId: params.profileId,
      senderDeviceId: params.deviceId,
      recipientProfileId: expectedRecipient,
      recipientRestricted,
      createdAt: now,
      ciphertext: v2.ciphertext,
      nonce: v2.nonce,
      authTag: v2.authTag,
      keyEpoch: v2.keyEpoch,
    });

    await this.realtime
      .broadcastToRoom(params.chatId, [
        {
          type: 'new_message',
          messageId: v2.id,
          chatId: uuidToBase62(params.chatId),
          senderId: params.profileId,
          senderDeviceId: params.deviceId,
          recipients: [params.profileId, expectedRecipient],
          encryptionVersion: 2,
          ciphertext: v2.ciphertext,
          nonce: v2.nonce,
          authTag: v2.authTag,
          keyEpoch: v2.keyEpoch,
          messageType: v2.messageType ?? 'signal',
          createdAt: now,
          isForwarded: true,
          isPinned: false,
        },
      ])
      .catch(() => {});

    return {
      id: v2.id,
      chatId: uuidToBase62(params.chatId),
      senderId: params.profileId,
      senderDeviceId: params.deviceId,
      encryptionVersion: 2,
      ciphertext: v2.ciphertext,
      nonce: v2.nonce,
      authTag: v2.authTag,
      keyEpoch: v2.keyEpoch,
      messageType: v2.messageType ?? 'signal',
      createdAt: now,
      isSentByMe: true,
      isForwarded: true,
      isPinned: false,
    };
  }

  async cleanExpiredMessages(): Promise<void> {
    const now = this.clock.nowSeconds();
    const claimed = await this.messagesRepo.claimExpiryCleanup(
      now,
      EXPIRY_CLEANUP_INTERVAL_SECONDS,
    );
    if (!claimed) return;

    const expired = await this.messagesRepo.listExpiredMessages(now, MAX_EXPIRED_PER_RUN);
    const byChat = new Map<string, string[]>();
    for (const msg of expired) {
      const ids = byChat.get(msg.chat_id) ?? [];
      ids.push(msg.id);
      byChat.set(msg.chat_id, ids);
    }
    for (const [chatId, ids] of byChat) {
      await this.deleteMessagesGlobal(chatId, ids);
    }
  }
}
