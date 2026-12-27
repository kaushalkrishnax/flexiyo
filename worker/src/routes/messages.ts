import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import type { Env, AuthenticatedRequest, MessageRow } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { isActiveV2Device, resolveRequestDevice } from '../middleware/device.js';
import { generateId } from '../utils/crypto.js';
import {
  getMessageEditDenial,
  getMessageSendDenial,
} from '../services/messagePermissions.js';
import { notifyInboxes } from '../services/inbox.js';
import { deleteMessages } from '../services/message_deletion.js';
import { sendMessagePush } from '../services/push.js';
import { getChatAccess, getChatForMember } from './chats.js';
import { readJsonBody } from '../utils/http.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { validateChatEnvelope } from '../services/conversationKeys.js';
import { profileUserMap } from '../services/profileIdentity.js';
import { getSqlDb } from '../database/turso.js';
import { workerMessageRateLimiter } from '../utils/messageRateLimit.js';
import {
  emailVerificationRequiredResponse,
  isEmailVerified,
} from '../services/userVerification.js';

export const messagesRouter = Router({ base: '/api/chats' });

const MAX_CIPHERTEXT_CHARS = 64 * 1024;

const EFFECT_IDS = ['hearts', 'fire', 'water', 'pet_fur', 'sparkle'] as const;

const chatKeyMessageSchema = z.object({
  encryptionVersion: z.literal(2),
  id: z.string().uuid('Message ID must be a UUID'),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
  recipientId: z.string().uuid('recipientId must be a valid UUID'),
  mediaId: z.string().uuid('mediaId must be a valid UUID').nullable().optional(),
  mediaIds: z.array(z.string().uuid('mediaId must be a valid UUID')).max(10).nullable().optional(),
  replyToId: z.string().uuid().nullable().optional(),
  effectId: z.enum(EFFECT_IDS).nullable().optional(),
  messageType: z.enum(['signal', 'gif', 'sticker', 'music']).optional(),
  isForwarded: z.boolean().optional(),
});

const chatKeyEditSchema = z.object({
  encryptionVersion: z.literal(2),
  ciphertext: z.string().min(1).max(MAX_CIPHERTEXT_CHARS),
  nonce: z.string().min(1).max(128),
  authTag: z.string().min(1).max(128),
  keyEpoch: z.number().int().positive(),
  version: z.number().int().positive(),
});

const deleteForMeSchema = z.object({
  messageIds: z.array(z.string().uuid()).min(1).max(100),
});

const reactionSchema = z.object({
  emoji: z.string().min(1).max(10),
});

function rowToResponse(row: MessageRow) {
  return {
    id: row.id,
    chatId: row.chat_id,
    senderId: row.sender_profile_id,
    senderDeviceId: row.sender_device_id ?? null,
    encryptedPayload: row.ciphertext ?? null,
    encryptionVersion: 2,
    ciphertext: row.ciphertext ?? null,
    nonce: row.nonce ?? null,
    authTag: row.auth_tag ?? null,
    keyEpoch: row.key_epoch ?? null,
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

messagesRouter.get(
  '/:id/messages',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;
    const { id: chatId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const conv = await getChatForMember(chatId, profileId, db);
    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const requestDevice = await resolveRequestDevice(request, env, userId);
    if (!requestDevice || !requestDevice.identity_public_key) {
      return new Response(JSON.stringify({ error: 'Device registration required' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const url = new URL(request.url);
    const before = url.searchParams.get('before');
    const beforeCreatedAtRaw = url.searchParams.get('beforeCreatedAt');
    const beforeCreatedAtValue =
      beforeCreatedAtRaw == null ? null : Number.parseInt(beforeCreatedAtRaw, 10);
    const beforeCreatedAt = Number.isFinite(beforeCreatedAtValue) ? beforeCreatedAtValue : null;
    const afterRaw = url.searchParams.get('after');
    const afterValue = afterRaw == null ? null : Number.parseInt(afterRaw, 10);
    const after = Number.isFinite(afterValue) ? afterValue : null;
    const afterId = url.searchParams.get('afterId');
    const limitRaw = parseInt(url.searchParams.get('limit') ?? '50', 10);
    const limit = Math.min(Math.max(1, isNaN(limitRaw) ? 50 : limitRaw), 100);
    const now = Math.floor(Date.now() / 1000);

    let rows: { results: MessageRow[] };

    if (afterId) {
      const cursorMsg = await db.prepare(
        'SELECT created_at, id FROM messages WHERE id = ? AND chat_id = ?',
      )
        .bind(afterId, chatId)
        .first<{ created_at: number; id: string }>();
      if (!cursorMsg) {
        return new Response(JSON.stringify({ error: 'Cursor message not found' }), {
          status: 404,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      rows = await db.prepare(
        `SELECT m.*,
           CASE
             WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
             THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
             ELSE NULL
           END AS reaction,
           (m.sender_profile_id = ?) AS is_sent_by_me
         FROM messages m
         WHERE m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (m.created_at > ? OR (m.created_at = ? AND m.id > ?))
         ORDER BY m.created_at ASC, m.id ASC
         LIMIT ?`,
      )
        .bind(
          profileId,
          chatId,
          now,
          cursorMsg.created_at,
          cursorMsg.created_at,
          cursorMsg.id,
          limit,
        )
        .all<MessageRow>();
    } else if (before) {
      const cursorMsg = await db.prepare(
        'SELECT created_at, id FROM messages WHERE id = ? AND chat_id = ?',
      )
        .bind(before, chatId)
        .first<{ created_at: number; id: string }>();

      if (!cursorMsg && beforeCreatedAt == null) {
        return new Response(JSON.stringify({ error: 'Cursor message not found' }), {
          status: 404,
          headers: { 'Content-Type': 'application/json' },
        });
      }

      const cursorCreatedAt = cursorMsg?.created_at ?? beforeCreatedAt!;
      const cursorId = cursorMsg?.id ?? before;
      const includeCursorSecond = cursorMsg == null ? 1 : 0;

      rows = await db.prepare(
        `SELECT m.*,
           CASE
             WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
             THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
             ELSE NULL
           END AS reaction,
           (m.sender_profile_id = ?) AS is_sent_by_me
         FROM messages m
         WHERE m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (? IS NULL OR m.created_at >= ?)
           AND (m.created_at < ? OR (m.created_at = ? AND m.id < ?) OR (m.created_at = ? AND ? = 1))
         ORDER BY m.created_at DESC, m.id DESC
         LIMIT ?`,
      )
        .bind(
          profileId,
          chatId,
          now,
          after,
          after,
          cursorCreatedAt,
          cursorCreatedAt,
          cursorId,
          cursorCreatedAt,
          includeCursorSecond,
          limit,
        )
        .all<MessageRow>();
    } else {
      rows = await db.prepare(
        `SELECT m.*,
           CASE
             WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
             THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
             ELSE NULL
           END AS reaction,
           (m.sender_profile_id = ?) AS is_sent_by_me
         FROM messages m
         WHERE m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (? IS NULL OR m.created_at >= ?)
         ORDER BY m.created_at DESC, m.id DESC
         LIMIT ?`,
      )
        .bind(profileId, chatId, now, after, after, limit)
        .all<MessageRow>();
    }

    const messages = (rows.results ?? []).map(rowToResponse);
    return new Response(JSON.stringify(messages), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

messagesRouter.post(
  '/:id/messages',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;
    const { id: chatId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const conv = await getChatAccess(chatId, profileId, db);
    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const expectedRecipient =
      conv.profile_a_id === profileId ? conv.profile_b_id : conv.profile_a_id;

    const sendDenial = getMessageSendDenial({
      requestStatus: 'accepted',
      initiatedById: conv.initiated_by_profile_id,
      userId: profileId,
      hasExistingMessage: false,
      isBlocked: conv.is_blocked === 1,
    });
    if (
      sendDenial === 'rejected_request' ||
      sendDenial === 'recipient_has_not_accepted'
    ) {
      return new Response(JSON.stringify({ error: 'Accept the message request before replying' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (sendDenial === 'initial_request_already_sent') {
      return new Response(
        JSON.stringify({ error: 'Wait for the recipient to accept your request' }),
        { status: 409, headers: { 'Content-Type': 'application/json' } },
      );
    }
    if (sendDenial === 'blocked_chat' || conv.peer_deactivated === 1) {
      return new Response(JSON.stringify({ error: "You can't message this account" }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;

    const v2Parsed = chatKeyMessageSchema.safeParse(bodyResult.body);
    if (!v2Parsed.success) {
      return new Response(
        JSON.stringify({ error: 'Validation failed', details: v2Parsed.error.flatten() }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const envelope = validateChatEnvelope(
      v2Parsed.data as unknown as Record<string, unknown>,
    );
    if (!envelope.ok) {
      return new Response(JSON.stringify({ error: envelope.error }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const v2 = v2Parsed.data;
    if (v2.recipientId !== expectedRecipient) {
      return new Response(JSON.stringify({ error: 'Invalid recipientId' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (
      v2.effectId != null ||
      v2.mediaId != null ||
      v2.messageType === 'gif' ||
      v2.messageType === 'sticker' ||
      v2.messageType === 'music'
    ) {
      if (!(await isEmailVerified(db, userId))) {
        return emailVerificationRequiredResponse(
          v2.effectId != null
            ? 'message_effects'
            : v2.messageType === 'gif'
              ? 'gifs'
              : v2.messageType === 'sticker'
                ? 'stickers'
                : v2.messageType === 'music'
                  ? 'music'
                  : 'media',
        );
      }
    }

    const rateLimit = await workerMessageRateLimiter.checkAndConsume({
      userId,
      chatId: chatId,
      ciphertext: v2.ciphertext,
      deviceRateLimitHash: request.headers.get('X-Device-Rate-Limit-Hash'),
    });
    if (!rateLimit.allowed) {
      return new Response(
        JSON.stringify({
          error: 'Rate limit exceeded',
          code: 'RATE_LIMITED',
          retryAfterMs: rateLimit.retryAfterMs ?? 5000,
          reason: rateLimit.reason,
        }),
        { status: 429, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const [device, owners] = await Promise.all([
      resolveRequestDevice(request, env, userId),
      profileUserMap(db, [profileId, expectedRecipient]),
    ]);
    if (!isActiveV2Device(device)) {
      return new Response(JSON.stringify({ error: 'Active chat-key device required' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const senderUserId = owners.get(profileId) ?? userId;
    const recipientUserId = owners.get(expectedRecipient);
    if (!recipientUserId) {
      return new Response(JSON.stringify({ error: 'Recipient profile not found' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const attachedMediaIds = [
      ...new Set([
        ...(v2.mediaId ? [v2.mediaId] : []),
        ...(v2.mediaIds ?? []),
      ]),
    ].slice(0, 10);
    const [existingResult, mediaResult, coverageResult] = await db.batch([
      db.prepare(
        'SELECT id, sender_profile_id, chat_id FROM messages WHERE id = ?',
      ).bind(v2.id),
      attachedMediaIds.length > 0
        ? db.prepare(
            `SELECT id FROM media
             WHERE id IN (${attachedMediaIds.map(() => '?').join(', ')})
               AND chat_id = ? AND sender_profile_id = ? AND attached = 0`,
          ).bind(...attachedMediaIds, chatId, profileId)
        : db.prepare('SELECT NULL AS id WHERE 0'),
      db.prepare(
        `SELECT
           (SELECT COUNT(*) FROM user_sessions
            WHERE user_id IN (?, ?) AND status = 'active' AND identity_public_key IS NOT NULL) AS active_count,
           (SELECT COUNT(*) FROM user_sessions
            WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL) AS sender_count,
           (SELECT COUNT(*) FROM user_sessions
            WHERE user_id = ? AND status = 'active' AND identity_public_key IS NOT NULL) AS recipient_count,
           (SELECT COUNT(*) FROM device_key_envelopes e
            JOIN user_sessions d ON d.id = e.recipient_device_id
            WHERE e.chat_id = ? AND e.epoch = ?
              AND d.user_id IN (?, ?) AND d.status = 'active'
              AND d.identity_public_key IS NOT NULL) AS envelope_count`,
      ).bind(
        senderUserId,
        recipientUserId,
        senderUserId,
        recipientUserId,
        chatId,
        v2.keyEpoch,
        senderUserId,
        recipientUserId,
      ),
    ]);

    const existingMessage = existingResult.results?.[0] as
      | { id: string; sender_profile_id: string; chat_id: string }
      | undefined;
    if (existingMessage) {
      if (
        existingMessage.sender_profile_id !== profileId ||
        existingMessage.chat_id !== chatId
      ) {
        return new Response(JSON.stringify({ error: 'Message id conflict' }), {
          status: 409,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      return new Response(JSON.stringify({ id: v2.id, status: 'already_committed' }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (attachedMediaIds.length > 0 && (mediaResult.results?.length ?? 0) !== attachedMediaIds.length) {
      return new Response(JSON.stringify({ error: 'Invalid mediaId' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (conv.key_rotation_required === 1) {
      return new Response(JSON.stringify({ error: 'key_rotation_required' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (v2.keyEpoch !== conv.key_epoch || conv.key_epoch < 1) {
      return new Response(
        JSON.stringify({
          error: 'key_epoch_conflict',
          currentEpoch: conv.key_epoch,
        }),
        { status: 409, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const coverage = coverageResult.results?.[0] as
      | {
          active_count: number;
          sender_count: number;
          recipient_count: number;
          envelope_count: number;
        }
      | undefined;
    if (
      !coverage ||
      coverage.sender_count < 1 ||
      coverage.active_count !== coverage.envelope_count
    ) {
      return new Response(JSON.stringify({ error: 'chat_keys_not_provisioned' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const now = Math.floor(Date.now() / 1000);
    const expiresAt = null;
    const isForwardedInt = v2.isForwarded === true ? 1 : 0;
    const recipientRestricted =
      conv.profile_a_id === expectedRecipient
        ? conv.profile_a_restricted === 1
        : conv.profile_b_restricted === 1;
    try {
      await db.batch([
        db.prepare(
          `INSERT INTO messages
             (id, chat_id, sender_profile_id, sender_device_id, type,
              reply_to_id, effect_id, created_at, expires_at,
              ciphertext, nonce, auth_tag, key_epoch, is_forwarded, is_pinned)
           VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
        ).bind(
          v2.id,
          chatId,
          profileId,
          device.id,
          v2.replyToId ?? null,
          v2.effectId ?? null,
          now,
          expiresAt,
          v2.ciphertext,
          v2.nonce,
          v2.authTag,
          v2.keyEpoch,
          isForwardedInt,
        ),
        db.prepare(
          'UPDATE chats SET last_message_at = ?, last_message_sender_profile_id = ? WHERE id = ?',
        ).bind(now, profileId, chatId),
        db.prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = chat_user_state.unread_count + ?`,
        ).bind(chatId, expectedRecipient, recipientRestricted ? 0 : 1, recipientRestricted ? 0 : 1),
        db.prepare(
          `INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, 0)`,
        ).bind(chatId, profileId),
        ...attachedMediaIds.map((mid) =>
          db.prepare(
            'UPDATE media SET attached = 1 WHERE id = ? AND chat_id = ? AND sender_profile_id = ?',
          ).bind(mid, chatId, profileId),
        ),
      ]);
    } catch {
      const duplicate = await db.prepare(
        'SELECT sender_profile_id, chat_id FROM messages WHERE id = ?',
      )
        .bind(v2.id)
        .first<{ sender_profile_id: string; chat_id: string }>();
      if (duplicate?.sender_profile_id === profileId && duplicate.chat_id === chatId) {
        return new Response(JSON.stringify({ id: v2.id, status: 'already_committed' }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      return new Response(JSON.stringify({ error: 'Message persistence failed' }), {
        status: 500,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const event = {
      type: 'new_message' as const,
      messageId: v2.id,
      chatId,
      senderId: profileId,
      senderDeviceId: device.id,
      recipients: [profileId, expectedRecipient],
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
    await postChatRoomJson(env, chatId, '/broadcast', { events: [event] });

    const inboxUsers = [...new Set([senderUserId, recipientUserId])];
    const activeUsers = await notifyInboxes(env, inboxUsers, (targetUserId) => [
      {
        type: 'inbox_message',
        chatId,
        senderId: profileId,
        preview: 'New message',
        lastMessageAt: now,
        isIncoming: targetUserId !== senderUserId && !recipientRestricted,
      },
    ]);
    if (!recipientRestricted) {
      await sendMessagePush(env, {
        senderProfileId: profileId,
        recipientProfileId: expectedRecipient,
        chatId,
        recipientHasActiveSocket: activeUsers.has(recipientUserId),
        messageId: v2.id,
        ciphertext: v2.ciphertext,
        nonce: v2.nonce,
        authTag: v2.authTag,
        keyEpoch: v2.keyEpoch,
        senderDeviceId: device.id,
        createdAt: now,
      });
    }

    return new Response(
      JSON.stringify({
        id: v2.id,
        chatId,
        senderId: profileId,
        senderDeviceId: device.id,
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
      }),
      { status: 201, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

messagesRouter.post(
  '/:id/messages/delete-for-me',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: chatId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const chat = await getChatForMember(chatId, profileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = deleteForMeSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return new Response(JSON.stringify({ error: 'Invalid message IDs' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const messageIds = [...new Set(parsed.data.messageIds)];
    const matching = await db.prepare(
      `SELECT m.id AS id
       FROM json_each(?) ids
       CROSS JOIN messages m
       WHERE m.id = ids.value AND m.chat_id = ?`,
    )
      .bind(JSON.stringify(messageIds), chatId)
      .all<{ id: string }>();
    if ((matching.results ?? []).length !== messageIds.length) {
      return new Response(JSON.stringify({ error: 'One or more messages were not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    return new Response(JSON.stringify({ deleted: messageIds.length, scope: 'local' }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

messagesRouter.post(
  '/:id/read',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;
    const { id: chatId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const chat = await getChatAccess(chatId, profileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (chat.is_blocked === 1) {
      return new Response(JSON.stringify({ read: false, reason: 'blocked' }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const now = Math.floor(Date.now() / 1000);
    const peerProfileId =
      chat.profile_a_id === profileId ? chat.profile_b_id : chat.profile_a_id;

    const newlyRead = await db.prepare(
      `UPDATE messages
       SET delivered_at = COALESCE(delivered_at, ?), read_at = ?
       WHERE chat_id = ? AND sender_profile_id = ? AND read_at IS NULL
       RETURNING id`,
    )
      .bind(now, now, chatId, peerProfileId)
      .all<{ id: string }>();

    const newlyReadMessageIds = (newlyRead.results ?? []).map((row) => row.id);

    if (newlyReadMessageIds.length > 0) {
      await db.batch([
        db.prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count, last_read_at)
           VALUES (?, ?, 0, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = 0,
             last_read_at = MAX(COALESCE(chat_user_state.last_read_at, 0), excluded.last_read_at)`,
        ).bind(chatId, profileId, now),
        db.prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count, peer_seen_at)
           VALUES (?, ?, 0, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             peer_seen_at = MAX(COALESCE(chat_user_state.peer_seen_at, 0), excluded.peer_seen_at)`,
        ).bind(chatId, peerProfileId, now),
      ]);

      await postChatRoomJson(env, chatId, '/broadcast', {
        events: [
          {
            type: 'messages_read',
            chatId,
            readBy: profileId,
            readAt: now,
          },
        ],
      });

      if (chat.disappearing_timer === -1) {
        await deleteMessages(env, chatId, newlyReadMessageIds);
      } else if (chat.disappearing_timer > 0) {
        await db.prepare(
          `UPDATE messages SET expires_at = ?
           WHERE id IN (SELECT value FROM json_each(?))`,
        )
          .bind(now + chat.disappearing_timer, JSON.stringify(newlyReadMessageIds))
          .run();
      }

      await notifyInboxes(env, [userId], () => [
        {
          type: 'unread_reset',
          chatId,
        },
      ]);
    } else {
      await db.prepare(
        `UPDATE chat_user_state SET unread_count = 0
         WHERE chat_id = ? AND profile_id = ? AND unread_count != 0`,
      )
        .bind(chatId, profileId)
        .run();
    }

    return new Response(JSON.stringify({ read: true, readAt: now }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

messagesRouter.patch(
  '/:id/messages/:messageId',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: chatId, messageId } = request.params as {
      id: string;
      messageId: string;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const [conv, message] = await Promise.all([
      getChatForMember(chatId, profileId, db),
      db
        .prepare(`SELECT * FROM messages WHERE id = ? AND chat_id = ?`)
        .bind(messageId, chatId)
        .first<MessageRow>(),
    ]);

    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (!message) {
      return new Response(JSON.stringify({ error: 'Message not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const now = Math.floor(Date.now() / 1000);
    const editDenial = getMessageEditDenial({
      senderId: message.sender_profile_id,
      userId: profileId,
      isUnsent: false,
      createdAt: message.created_at,
      now,
    });

    if (editDenial === 'not_sender') {
      return new Response(JSON.stringify({ error: 'Forbidden: not the message sender' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (editDenial === 'unsent') {
      return new Response(JSON.stringify({ error: 'Cannot edit an unsent message' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (editDenial === 'expired') {
      return new Response(JSON.stringify({ error: 'Message edit window has expired' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;

    const parsedV2 = chatKeyEditSchema.safeParse(bodyResult.body);
    if (!parsedV2.success) {
      return new Response(
        JSON.stringify({ error: 'Validation failed', details: parsedV2.error.flatten() }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const envelope = validateChatEnvelope(
      parsedV2.data as unknown as Record<string, unknown>,
    );
    if (!envelope.ok) {
      return new Response(JSON.stringify({ error: envelope.error }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    const nextVersion = parsedV2.data.version + 1;
    const updated = await db.prepare(
      `UPDATE messages
       SET ciphertext = ?, nonce = ?, auth_tag = ?, key_epoch = ?
       WHERE id = ? AND chat_id = ? AND sender_profile_id = ?`,
    )
      .bind(
        parsedV2.data.ciphertext,
        parsedV2.data.nonce,
        parsedV2.data.authTag,
        parsedV2.data.keyEpoch,
        messageId,
        chatId,
        profileId,
      )
      .run();

    if ((updated.meta.changes ?? 0) !== 1) {
      return new Response(JSON.stringify({ error: 'message_version_conflict' }), {
        status: 409,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const recipientId =
      conv.profile_a_id === profileId ? conv.profile_b_id : conv.profile_a_id;
    await postChatRoomJson(env, chatId, '/broadcast', {
      events: [
        {
          type: 'message_edited',
          messageId,
          chatId,
          recipients: [profileId, recipientId],
          encryptionVersion: 2,
          ciphertext: parsedV2.data.ciphertext,
          nonce: parsedV2.data.nonce,
          authTag: parsedV2.data.authTag,
          keyEpoch: parsedV2.data.keyEpoch,
          messageType: 'signal',
          version: nextVersion,
          editedAt: now,
        },
      ],
    });

    return new Response(
      JSON.stringify({
        id: messageId,
        chatId,
        senderId: profileId,
        senderDeviceId: message.sender_device_id,
        encryptedPayload: parsedV2.data.ciphertext,
        ciphertext: parsedV2.data.ciphertext,
        nonce: parsedV2.data.nonce,
        authTag: parsedV2.data.authTag,
        encryptionVersion: 2,
        keyEpoch: parsedV2.data.keyEpoch,
        messageType: 'signal',
        version: nextVersion,
        editedAt: now,
        isSentByMe: true,
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

messagesRouter.delete(
  '/:id/messages/:messageId',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: chatId, messageId } = request.params as {
      id: string;
      messageId: string;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const url = new URL(request.url);
    const localOnly = url.searchParams.get('local') === 'true';

    const [conv, message] = await Promise.all([
      getChatForMember(chatId, profileId, db),
      db
        .prepare(`SELECT * FROM messages WHERE id = ? AND chat_id = ?`)
        .bind(messageId, chatId)
        .first<MessageRow>(),
    ]);

    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (!message) {
      return new Response(JSON.stringify({ error: 'Message not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (localOnly) {
      return new Response(JSON.stringify({ deleted: true, scope: 'local' }), {
        status: 200,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (message.sender_profile_id !== profileId) {
      return new Response(JSON.stringify({ error: 'Forbidden: only the sender can unsend' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    await deleteMessages(env, chatId, [messageId]);

    return new Response(JSON.stringify({ deleted: true, scope: 'global' }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

messagesRouter.post(
  '/:id/messages/:messageId/reaction',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: chatId, messageId } = request.params as {
      id: string;
      messageId: string;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const [conv, message] = await Promise.all([
      getChatForMember(chatId, profileId, db),
      db
        .prepare(`SELECT * FROM messages WHERE id = ? AND chat_id = ?`)
        .bind(messageId, chatId)
        .first<MessageRow>(),
    ]);

    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (!message) {
      return new Response(JSON.stringify({ error: 'Message not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;

    const parsed = reactionSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return new Response(
        JSON.stringify({ error: 'Invalid body', details: parsed.error.issues }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const { emoji } = parsed.data;
    const now = Math.floor(Date.now() / 1000);

    const existing = await db.prepare(
      `SELECT id, emoji FROM message_reactions WHERE message_id = ? AND profile_id = ?`,
    )
      .bind(messageId, profileId)
      .first<{ id: string; emoji: string }>();

    const buildReactionJson = async (): Promise<string | null> => {
      const rs = await db
        .prepare(
          `SELECT profile_id, emoji FROM message_reactions
           WHERE message_id = ?
           ORDER BY updated_at DESC`,
        )
        .bind(messageId)
        .all<{ profile_id: string; emoji: string }>();
      const rows = rs.results ?? [];
      if (rows.length === 0) return null;
      const map: Record<string, string> = {};
      for (const r of rows) {
        map[r.profile_id] = r.emoji;
      }
      return JSON.stringify(map);
    };

    if (existing && existing.emoji === emoji) {
      await db.prepare(`DELETE FROM message_reactions WHERE id = ?`).bind(existing.id).run();
      const resultingReaction = await buildReactionJson();

      await postChatRoomJson(env, chatId, '/broadcast', {
        events: [
          {
            type: 'message_reaction',
            chatId,
            messageId,
            userId: profileId,
            emoji: null,
            reaction: resultingReaction,
          },
        ],
      });

      return new Response(
        JSON.stringify({ success: true, reacted: false, reaction: resultingReaction }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const reactionId = existing ? existing.id : generateId();
    await db
      .prepare(
        `INSERT INTO message_reactions (id, message_id, profile_id, emoji, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT(message_id, profile_id) DO UPDATE SET emoji = excluded.emoji, updated_at = excluded.updated_at`,
      )
      .bind(reactionId, messageId, profileId, emoji, now, now)
      .run();

    const resultingReaction = await buildReactionJson();

    await postChatRoomJson(env, chatId, '/broadcast', {
      events: [
        {
          type: 'message_reaction',
          chatId,
          messageId,
          userId: profileId,
          emoji,
          reaction: resultingReaction,
        },
      ],
    });

    return new Response(
      JSON.stringify({ success: true, reacted: true, reaction: resultingReaction }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

messagesRouter.get(
  '/:id/messages/around/:messageId',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;
    const { id: chatId, messageId } = request.params as {
      id: string;
      messageId: string;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const conv = await getChatForMember(chatId, profileId, db);
    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const requestDevice = await resolveRequestDevice(request, env, userId);
    if (!requestDevice || !requestDevice.identity_public_key) {
      return new Response(JSON.stringify({ error: 'Device registration required' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const now = Math.floor(Date.now() / 1000);
    const target = await db
      .prepare(
        `SELECT m.*,
           CASE
             WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
             THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
             ELSE NULL
           END AS reaction,
           (m.sender_profile_id = ?) AS is_sent_by_me
         FROM messages m
         WHERE m.id = ? AND m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
         LIMIT 1`,
      )
      .bind(profileId, messageId, chatId, now)
      .first<MessageRow>();

    if (!target) {
      return new Response(JSON.stringify({ error: 'Message not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const [beforeResult, afterResult] = await db.batch([
      db
        .prepare(
          `SELECT m.*,
             CASE
               WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
               THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
               ELSE NULL
             END AS reaction,
             (m.sender_profile_id = ?) AS is_sent_by_me
           FROM messages m
           WHERE m.chat_id = ?
             AND m.type != 'system'
             AND (m.expires_at IS NULL OR m.expires_at > ?)
             AND (m.created_at < ? OR (m.created_at = ? AND m.id < ?))
           ORDER BY m.created_at DESC, m.id DESC
           LIMIT 6`,
        )
        .bind(profileId, chatId, now, target.created_at, target.created_at, target.id),
      db
        .prepare(
          `SELECT m.*,
             CASE
               WHEN EXISTS (SELECT 1 FROM message_reactions mr WHERE mr.message_id = m.id)
               THEN (SELECT json_group_object(mr.profile_id, mr.emoji) FROM message_reactions mr WHERE mr.message_id = m.id)
               ELSE NULL
             END AS reaction,
             (m.sender_profile_id = ?) AS is_sent_by_me
           FROM messages m
           WHERE m.chat_id = ?
             AND m.type != 'system'
             AND (m.expires_at IS NULL OR m.expires_at > ?)
             AND (m.created_at > ? OR (m.created_at = ? AND m.id > ?))
           ORDER BY m.created_at ASC, m.id ASC
           LIMIT 6`,
        )
        .bind(profileId, chatId, now, target.created_at, target.created_at, target.id),
    ]);

    const rawBefore = (beforeResult.results ?? []) as unknown as MessageRow[];
    const rawAfter = (afterResult.results ?? []) as unknown as MessageRow[];
    const hasMoreBefore = rawBefore.length > 5;
    const hasMoreAfter = rawAfter.length > 5;
    const beforeRows = (hasMoreBefore ? rawBefore.slice(0, 5) : rawBefore).reverse();
    const afterRows = hasMoreAfter ? rawAfter.slice(0, 5) : rawAfter;

    const windowRows = [...beforeRows, target, ...afterRows];
    const oldest = windowRows[0];
    const newest = windowRows[windowRows.length - 1];

    return new Response(
      JSON.stringify({
        messages: windowRows.map(rowToResponse),
        targetMessageId: target.id,
        hasMoreBefore,
        hasMoreAfter,
        oldestCursor: oldest
          ? { id: oldest.id, createdAt: oldest.created_at }
          : null,
        newestCursor: newest
          ? { id: newest.id, createdAt: newest.created_at }
          : null,
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

messagesRouter.post(
  '/:id/messages/:messageId/pin',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: chatId, messageId } = request.params as {
      id: string;
      messageId: string;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const [conv, message] = await Promise.all([
      getChatForMember(chatId, profileId, db),
      db
        .prepare('SELECT id, chat_id FROM messages WHERE id = ? AND chat_id = ? LIMIT 1')
        .bind(messageId, chatId)
        .first<{ id: string; chat_id: string }>(),
    ]);

    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (!message) {
      return new Response(JSON.stringify({ error: 'Message not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    await db.batch([
      db
        .prepare('UPDATE messages SET is_pinned = 0 WHERE chat_id = ? AND is_pinned = 1')
        .bind(chatId),
      db
        .prepare('UPDATE messages SET is_pinned = 1 WHERE id = ? AND chat_id = ?')
        .bind(messageId, chatId),
    ]);

    await postChatRoomJson(env, chatId, '/broadcast', {
      events: [
        {
          type: 'message_pinned',
          chatId,
          messageId,
          pinnedBy: profileId,
        },
      ],
    }).catch(() => {});

    return new Response(
      JSON.stringify({ chatId, messageId, isPinned: true }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

messagesRouter.delete(
  '/:id/messages/:messageId/pin',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const { id: chatId, messageId } = request.params as {
      id: string;
      messageId: string;
    };
    const db = getSqlDb(env, request as unknown as Request);

    const conv = await getChatForMember(chatId, profileId, db);
    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    await db
      .prepare('UPDATE messages SET is_pinned = 0 WHERE id = ? AND chat_id = ?')
      .bind(messageId, chatId)
      .run();

    await postChatRoomJson(env, chatId, '/broadcast', {
      events: [
        {
          type: 'message_unpinned',
          chatId,
          messageId,
          unpinnedBy: profileId,
        },
      ],
    }).catch(() => {});

    return new Response(
      JSON.stringify({ chatId, messageId, isPinned: false }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

messagesRouter.post(
  '/:id/messages/forward',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;
    const { id: chatId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const conv = await getChatAccess(chatId, profileId, db);
    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (conv.is_blocked === 1 || conv.peer_deactivated === 1) {
      return new Response(JSON.stringify({ error: "You can't message this account" }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = chatKeyMessageSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return new Response(
        JSON.stringify({ error: 'Validation failed', details: parsed.error.flatten() }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const v2 = parsed.data;
    const expectedRecipient =
      conv.profile_a_id === profileId ? conv.profile_b_id : conv.profile_a_id;
    if (v2.recipientId !== expectedRecipient) {
      return new Response(JSON.stringify({ error: 'Invalid recipientId' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const device = await resolveRequestDevice(request, env, userId);
    if (!isActiveV2Device(device)) {
      return new Response(JSON.stringify({ error: 'Active chat-key device required' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const now = Math.floor(Date.now() / 1000);
    const recipientRestricted =
      conv.profile_a_id === expectedRecipient
        ? conv.profile_a_restricted === 1
        : conv.profile_b_restricted === 1;

    await db.batch([
      db
        .prepare(
          `INSERT INTO messages
             (id, chat_id, sender_profile_id, sender_device_id, type,
              created_at, ciphertext, nonce, auth_tag, key_epoch, is_forwarded, is_pinned)
           VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, 1, 0)`,
        )
        .bind(
          v2.id,
          chatId,
          profileId,
          device.id,
          now,
          v2.ciphertext,
          v2.nonce,
          v2.authTag,
          v2.keyEpoch,
        ),
      db
        .prepare('UPDATE chats SET last_message_at = ?, last_message_sender_profile_id = ? WHERE id = ?')
        .bind(now, profileId, chatId),
      db
        .prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = chat_user_state.unread_count + ?`,
        )
        .bind(chatId, expectedRecipient, recipientRestricted ? 0 : 1, recipientRestricted ? 0 : 1),
    ]);

    await postChatRoomJson(env, chatId, '/broadcast', {
      events: [
        {
          type: 'new_message',
          messageId: v2.id,
          chatId,
          senderId: profileId,
          senderDeviceId: device.id,
          recipients: [profileId, expectedRecipient],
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
      ],
    }).catch(() => {});

    return new Response(
      JSON.stringify({
        id: v2.id,
        chatId,
        senderId: profileId,
        senderDeviceId: device.id,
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
      }),
      { status: 201, headers: { 'Content-Type': 'application/json' } },
    );
  },
);
