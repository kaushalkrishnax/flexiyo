import type { ChatRow, MessageRow } from '../../types.js';
import type { ChatAccessRow } from '../chats/chats.types.js';

export interface MessagesRepository {
  findChatForMember(chatId: string, profileId: string): Promise<ChatRow | null>;
  findChatAccess(chatId: string, profileId: string): Promise<ChatAccessRow | null>;
  findCursor(chatId: string, messageId: string): Promise<{ created_at: number; id: string } | null>;
  listAfterCursor(
    profileId: string,
    chatId: string,
    nowSec: number,
    cursorCreatedAt: number,
    cursorId: string,
    limit: number,
  ): Promise<MessageRow[]>;
  listBeforeCursor(
    profileId: string,
    chatId: string,
    nowSec: number,
    after: number | null,
    cursorCreatedAt: number,
    cursorId: string,
    includeCursorSecond: number,
    limit: number,
  ): Promise<MessageRow[]>;
  listLatest(
    profileId: string,
    chatId: string,
    nowSec: number,
    after: number | null,
    limit: number,
  ): Promise<MessageRow[]>;
  isEmailVerified(userId: string): Promise<boolean>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
  preflightSend(params: {
    messageId: string;
    chatId: string;
    profileId: string;
    senderUserId: string;
    recipientUserId: string;
    keyEpoch: number;
    attachedMediaIds: string[];
  }): Promise<{
    existingMessage: { id: string; sender_profile_id: string; chat_id: string } | null;
    validMediaCount: number;
    coverage: {
      active_count: number;
      sender_count: number;
      recipient_count: number;
      envelope_count: number;
    } | null;
  }>;
  insertMessageBatch(params: {
    id: string;
    chatId: string;
    senderProfileId: string;
    senderDeviceId: number;
    recipientProfileId: string;
    recipientRestricted: boolean;
    replyToId: string | null;
    effectId: string | null;
    createdAt: number;
    expiresAt: number | null;
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
    isForwardedInt: number;
    attachedMediaIds: string[];
  }): Promise<void>;
  findDuplicateMessage(
    messageId: string,
  ): Promise<{ sender_profile_id: string; chat_id: string } | null>;
  countExistingInChat(chatId: string, messageIds: string[]): Promise<number>;
  markMessagesRead(
    chatId: string,
    peerProfileId: string,
    nowSec: number,
  ): Promise<string[]>;
  updateReadStates(chatId: string, profileId: string, peerProfileId: string, nowSec: number): Promise<void>;
  clearUnreadCount(chatId: string, profileId: string): Promise<void>;
  setMessagesExpiry(messageIds: string[], expiresAt: number): Promise<void>;
  findMessageInChat(chatId: string, messageId: string): Promise<MessageRow | null>;
  updateMessageEnvelope(params: {
    chatId: string;
    messageId: string;
    senderProfileId: string;
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
  }): Promise<boolean>;
  deleteMessagesAndUpdateState(chatId: string, ids: string[]): Promise<string[]>;
  findReaction(
    messageId: string,
    profileId: string,
  ): Promise<{ id: string; emoji: string } | null>;
  deleteReaction(id: string): Promise<void>;
  upsertReaction(
    id: string,
    messageId: string,
    profileId: string,
    emoji: string,
    nowSec: number,
  ): Promise<void>;
  buildReactionJson(messageId: string): Promise<string | null>;
  setMessageReaction(messageId: string, reactionJson: string | null): Promise<void>;
  findTargetMessageWithReaction(
    profileId: string,
    chatId: string,
    messageId: string,
    nowSec: number,
  ): Promise<MessageRow | null>;
  findMessagesAround(
    profileId: string,
    chatId: string,
    targetCreatedAt: number,
    targetId: string,
    nowSec: number,
  ): Promise<{ before: MessageRow[]; after: MessageRow[] }>;
  pinMessage(chatId: string, messageId: string): Promise<void>;
  unpinMessage(chatId: string, messageId: string): Promise<void>;
  insertForwardedMessage(params: {
    id: string;
    chatId: string;
    senderProfileId: string;
    senderDeviceId: number;
    recipientProfileId: string;
    recipientRestricted: boolean;
    createdAt: number;
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
  }): Promise<void>;
  claimExpiryCleanup(nowSec: number, intervalSec: number): Promise<boolean>;
  listExpiredMessages(
    nowSec: number,
    limit: number,
  ): Promise<Array<{ id: string; chat_id: string }>>;
}
