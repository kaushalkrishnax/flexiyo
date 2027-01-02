import type { MessageRow } from '../../types.js';
import { uuidToBase62 } from '../../core/base62.js';
import { resolveLatestMessageContent } from '../../core/message-content.js';

export type MessageEditDenial = 'not_sender' | 'unsent' | 'expired';
export type MessageSendDenial =
  | 'rejected_request'
  | 'recipient_has_not_accepted'
  | 'initial_request_already_sent'
  | 'blocked_chat';

export function getMessageSendDenial(input: {
  requestStatus: 'pending' | 'accepted' | 'rejected';
  initiatedById: string | null;
  userId: string;
  hasExistingMessage: boolean;
  isBlocked: boolean;
}): MessageSendDenial | null {
  if (input.isBlocked) return 'blocked_chat';
  if (input.requestStatus === 'rejected') return 'rejected_request';
  if (input.requestStatus === 'pending') {
    if (input.initiatedById !== input.userId) {
      return 'recipient_has_not_accepted';
    }
    if (input.hasExistingMessage) return 'initial_request_already_sent';
  }
  return null;
}

export function getMessageEditDenial(input: {
  senderId: string;
  userId: string;
  isUnsent: boolean;
  createdAt: number;
  now: number;
}): MessageEditDenial | null {
  if (input.senderId !== input.userId) return 'not_sender';
  if (input.isUnsent) return 'unsent';
  if (input.createdAt > input.now || input.now - input.createdAt >= 15 * 60) {
    return 'expired';
  }
  return null;
}

export function rowToMessageResponse(row: MessageRow) {
  const latest = resolveLatestMessageContent(row.v0_content, row.v1_content, row.v2_content);
  return {
    id: row.id,
    chatId: uuidToBase62(row.chat_id),
    senderId: row.sender_profile_id,
    senderDeviceId: row.sender_device_id ?? null,
    encryptionVersion: 2 as const,
    ciphertext: latest?.c ?? null,
    nonce: latest?.n ?? null,
    authTag: latest?.t ?? null,
    v0Content: row.v0_content ?? null,
    v1Content: row.v1_content ?? null,
    v2Content: row.v2_content ?? null,
    keyEpoch: latest?.k ?? row.key_epoch ?? null,
    vaultId: row.vault_id ?? null,
    messageType: row.type,
    replyToId: row.reply_to_id,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    deliveredAt: row.delivered_at ?? null,
    readAt: row.read_at ?? null,
    effectId: row.effect_id ?? null,
    reaction: row.reaction ?? null,
    isSentByMe: row.is_sent_by_me === 1,
    isForwarded: row.is_forwarded === 1,
    isPinned: row.is_pinned === 1,
  };
}
