import { runBatched, type SqlDatabase, type SqlStatement } from '../../core/db.js';
import type { ChatRow, MessageRow } from '../../types.js';
import type { ChatAccessRow } from '../chats/chats.types.js';
import type { MessagesRepository } from './messages.repository.interface.js';

const REACTION_SELECT = `
  m.reaction AS reaction,
  (m.sender_profile_id = ?) AS is_sent_by_me`;

export class MessagesTursoRepository implements MessagesRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findChatForMember(chatId: string, profileId: string): Promise<ChatRow | null> {
    return this.db
      .prepare('SELECT * FROM chats WHERE id = ? AND (profile_a_id = ? OR profile_b_id = ?)')
      .bind(chatId, profileId, profileId)
      .first<ChatRow>();
  }

  async findChatAccess(chatId: string, profileId: string): Promise<ChatAccessRow | null> {
    return this.db
      .prepare(
        `SELECT c.*,
           EXISTS (
             SELECT 1 FROM user_blocks ub
             JOIN user_profiles pa ON pa.id = c.profile_a_id
             JOIN user_profiles pb ON pb.id = c.profile_b_id
             JOIN user_profiles pm ON pm.id = ?
             WHERE (ub.blocker_id = pm.user_id AND ub.blocked_id =
                     CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END)
                OR (ub.blocker_id =
                     CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END
                    AND ub.blocked_id = pm.user_id)
           ) AS is_blocked,
           CASE
             WHEN (CASE WHEN c.profile_a_id = ? THEN pb2.deactivated_at ELSE pa2.deactivated_at END) IS NOT NULL
               THEN 1
             ELSE 0
           END AS peer_deactivated
         FROM chats c
         JOIN user_profiles pa2 ON pa2.id = c.profile_a_id
         JOIN user_profiles pb2 ON pb2.id = c.profile_b_id
         WHERE c.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)`,
      )
      .bind(profileId, profileId, profileId, profileId, chatId, profileId, profileId)
      .first<ChatAccessRow>();
  }

  async findCursor(chatId: string, messageId: string) {
    return this.db
      .prepare('SELECT created_at, id FROM messages WHERE id = ? AND chat_id = ?')
      .bind(messageId, chatId)
      .first<{ created_at: number; id: string }>();
  }

  async listAfterCursor(
    profileId: string,
    chatId: string,
    nowSec: number,
    cursorCreatedAt: number,
    cursorId: string,
    limit: number,
  ): Promise<MessageRow[]> {
    const rows = await this.db
      .prepare(
        `SELECT m.*, ${REACTION_SELECT}
         FROM messages m
         INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
           AND (m.created_at > ? OR (m.created_at = ? AND m.id > ?))
         ORDER BY m.created_at ASC, m.id ASC
         LIMIT ?`,
      )
      .bind(profileId, chatId, nowSec, cursorCreatedAt, cursorCreatedAt, cursorId, limit)
      .all<MessageRow>();
    return rows.results ?? [];
  }

  async listBeforeCursor(
    profileId: string,
    chatId: string,
    nowSec: number,
    after: number | null,
    cursorCreatedAt: number,
    cursorId: string,
    includeCursorSecond: number,
    limit: number,
  ): Promise<MessageRow[]> {
    const rows = await this.db
      .prepare(
        `SELECT m.*, ${REACTION_SELECT}
         FROM messages m
         INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
           AND (? IS NULL OR m.created_at >= ?)
           AND (m.created_at < ? OR (m.created_at = ? AND m.id < ?) OR (m.created_at = ? AND ? = 1))
         ORDER BY m.created_at DESC, m.id DESC
         LIMIT ?`,
      )
      .bind(
        profileId,
        chatId,
        nowSec,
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
    return rows.results ?? [];
  }

  async listLatest(
    profileId: string,
    chatId: string,
    nowSec: number,
    after: number | null,
    limit: number,
  ): Promise<MessageRow[]> {
    const rows = await this.db
      .prepare(
        `SELECT m.*, ${REACTION_SELECT}
         FROM messages m
         INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
           AND (? IS NULL OR m.created_at >= ?)
         ORDER BY m.created_at DESC, m.id DESC
         LIMIT ?`,
      )
      .bind(profileId, chatId, nowSec, after, after, limit)
      .all<MessageRow>();
    return rows.results ?? [];
  }

  async isEmailVerified(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT email FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ email: string | null }>();
    return Boolean(row?.email && row.email.trim().length > 0);
  }

  async findProfileUserIds(profileIds: string[]): Promise<Map<string, string>> {
    const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return new Map();
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(`SELECT id, user_id FROM user_profiles WHERE id IN (${placeholders})`)
      .bind(...unique)
      .all<{ id: string; user_id: string }>();
    return new Map((rows.results ?? []).map((row) => [row.id, row.user_id]));
  }

  async preflightSend(params: {
    messageId: string;
    chatId: string;
    profileId: string;
    senderUserId: string;
    recipientUserId: string;
    keyEpoch: number;
    attachedMediaIds: string[];
  }) {
    const [existingResult, mediaResult, coverageResult] = await this.db.batch([
      this.db
        .prepare('SELECT id, sender_profile_id, chat_id FROM messages WHERE id = ?')
        .bind(params.messageId),
      params.attachedMediaIds.length > 0
        ? this.db
            .prepare(
              `SELECT id FROM media
               WHERE id IN (${params.attachedMediaIds.map(() => '?').join(', ')})
                 AND chat_id = ? AND sender_profile_id = ? AND attached = 0`,
            )
            .bind(...params.attachedMediaIds, params.chatId, params.profileId)
        : this.db.prepare('SELECT NULL AS id WHERE 0'),
      this.db
        .prepare(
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
        )
        .bind(
          params.senderUserId,
          params.recipientUserId,
          params.senderUserId,
          params.recipientUserId,
          params.chatId,
          params.keyEpoch,
          params.senderUserId,
          params.recipientUserId,
        ),
    ]);

    return {
      existingMessage: (existingResult.results?.[0] as
        | { id: string; sender_profile_id: string; chat_id: string }
        | undefined) ?? null,
      validMediaCount: mediaResult.results?.length ?? 0,
      coverage: (coverageResult.results?.[0] as
        | {
            active_count: number;
            sender_count: number;
            recipient_count: number;
            envelope_count: number;
          }
        | undefined) ?? null,
    };
  }

  async insertMessageBatch(params: {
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
  }): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO messages
             (id, chat_id, sender_profile_id, sender_device_id, type,
              reply_to_id, effect_id, created_at, expires_at,
              ciphertext, nonce, auth_tag, key_epoch, is_forwarded, is_pinned)
           VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, ?, ?, ?, ?, 0)`,
        )
        .bind(
          params.id,
          params.chatId,
          params.senderProfileId,
          params.senderDeviceId,
          params.replyToId,
          params.effectId,
          params.createdAt,
          params.expiresAt,
          params.ciphertext,
          params.nonce,
          params.authTag,
          params.keyEpoch,
          params.isForwardedInt,
        ),
      this.db
        .prepare(
          'UPDATE chats SET last_message_at = ?, last_message_sender_profile_id = ? WHERE id = ?',
        )
        .bind(params.createdAt, params.senderProfileId, params.chatId),
      this.db
        .prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = chat_user_state.unread_count + ?`,
        )
        .bind(
          params.chatId,
          params.recipientProfileId,
          params.recipientRestricted ? 0 : 1,
          params.recipientRestricted ? 0 : 1,
        ),
      this.db
        .prepare(
          'INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)',
        )
        .bind(params.chatId, params.senderProfileId),
      ...params.attachedMediaIds.map((mid) =>
        this.db
          .prepare('UPDATE media SET attached = 1 WHERE id = ? AND chat_id = ? AND sender_profile_id = ?')
          .bind(mid, params.chatId, params.senderProfileId),
      ),
    ]);
  }

  async findDuplicateMessage(messageId: string) {
    return this.db
      .prepare('SELECT sender_profile_id, chat_id FROM messages WHERE id = ?')
      .bind(messageId)
      .first<{ sender_profile_id: string; chat_id: string }>();
  }

  async countExistingInChat(chatId: string, messageIds: string[]): Promise<number> {
    const matching = await this.db
      .prepare(
        `SELECT m.id AS id
         FROM json_each(?) ids
         CROSS JOIN messages m
         WHERE m.id = ids.value AND m.chat_id = ?`,
      )
      .bind(JSON.stringify(messageIds), chatId)
      .all<{ id: string }>();
    return (matching.results ?? []).length;
  }

  async markMessagesRead(chatId: string, peerProfileId: string, nowSec: number): Promise<string[]> {
    const newlyRead = await this.db
      .prepare(
        `UPDATE messages
         SET delivered_at = COALESCE(delivered_at, ?), read_at = ?
         WHERE chat_id = ? AND sender_profile_id = ? AND read_at IS NULL
         RETURNING id`,
      )
      .bind(nowSec, nowSec, chatId, peerProfileId)
      .all<{ id: string }>();
    return (newlyRead.results ?? []).map((row) => row.id);
  }

  async updateReadStates(
    chatId: string,
    profileId: string,
    peerProfileId: string,
    nowSec: number,
  ): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count, last_read_at)
           VALUES (?, ?, 0, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = 0,
             last_read_at = MAX(COALESCE(chat_user_state.last_read_at, 0), excluded.last_read_at)`,
        )
        .bind(chatId, profileId, nowSec),
      this.db
        .prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count, peer_seen_at)
           VALUES (?, ?, 0, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             peer_seen_at = MAX(COALESCE(chat_user_state.peer_seen_at, 0), excluded.peer_seen_at)`,
        )
        .bind(chatId, peerProfileId, nowSec),
    ]);
  }

  async clearUnreadCount(chatId: string, profileId: string): Promise<void> {
    await this.db
      .prepare(
        `UPDATE chat_user_state SET unread_count = 0
         WHERE chat_id = ? AND profile_id = ? AND unread_count != 0`,
      )
      .bind(chatId, profileId)
      .run();
  }

  async setMessagesExpiry(messageIds: string[], expiresAt: number): Promise<void> {
    await this.db
      .prepare(
        `UPDATE messages SET expires_at = ?
         WHERE id IN (SELECT value FROM json_each(?))`,
      )
      .bind(expiresAt, JSON.stringify(messageIds))
      .run();
  }

  async findMessageInChat(chatId: string, messageId: string): Promise<MessageRow | null> {
    return this.db
      .prepare('SELECT * FROM messages WHERE id = ? AND chat_id = ?')
      .bind(messageId, chatId)
      .first<MessageRow>();
  }

  async updateMessageEnvelope(params: {
    chatId: string;
    messageId: string;
    senderProfileId: string;
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
  }): Promise<boolean> {
    const updated = await this.db
      .prepare(
        `UPDATE messages
         SET ciphertext = ?, nonce = ?, auth_tag = ?, key_epoch = ?
         WHERE id = ? AND chat_id = ? AND sender_profile_id = ?`,
      )
      .bind(
        params.ciphertext,
        params.nonce,
        params.authTag,
        params.keyEpoch,
        params.messageId,
        params.chatId,
        params.senderProfileId,
      )
      .run();
    return (updated.meta.changes ?? 0) === 1;
  }

  async deleteMessagesAndUpdateState(chatId: string, ids: string[]): Promise<string[]> {
    const idSet = JSON.stringify(ids);
    const [deletionImpacts] = await this.db.batch([
      this.db
        .prepare(
          `SELECT
             m.sender_profile_id AS sender_profile_id,
             SUM(CASE WHEN m.read_at IS NULL THEN 1 ELSE 0 END) AS unread_deleted,
             SUM(CASE WHEN m.read_at IS NOT NULL THEN 1 ELSE 0 END) AS read_deleted
           FROM json_each(?) ids
           CROSS JOIN messages m
           WHERE m.id = ids.value AND m.chat_id = ?
           GROUP BY m.sender_profile_id`,
        )
        .bind(idSet, chatId),
      this.db
        .prepare(
          `DELETE FROM messages
           WHERE rowid IN (
             SELECT m.rowid
             FROM json_each(?) ids
             CROSS JOIN messages m
             WHERE m.id = ids.value AND m.chat_id = ?
           )`,
        )
        .bind(idSet, chatId),
    ]);

    const [chatResult, latestResult] = await this.db.batch([
      this.db.prepare('SELECT profile_a_id, profile_b_id FROM chats WHERE id = ?').bind(chatId),
      this.db
        .prepare(
          `SELECT created_at, sender_profile_id
           FROM messages
           WHERE chat_id = ?
           ORDER BY created_at DESC, id DESC
           LIMIT 1`,
        )
        .bind(chatId),
    ]);

    const chat = chatResult.results?.[0] as
      | { profile_a_id: string; profile_b_id: string }
      | undefined;
    const latest = latestResult.results?.[0] as
      | { created_at: number; sender_profile_id: string }
      | undefined;

    const stateStatements: SqlStatement[] = [
      this.db
        .prepare(
          `UPDATE chats
           SET last_message_at = ?, last_message_sender_profile_id = ?
           WHERE id = ?`,
        )
        .bind(latest?.created_at ?? null, latest?.sender_profile_id ?? null, chatId),
    ];

    if (chat) {
      const impacts = (deletionImpacts.results ?? []) as Array<{
        sender_profile_id: string;
        unread_deleted: number;
        read_deleted: number;
      }>;
      for (const impact of impacts) {
        const recipientProfileId =
          impact.sender_profile_id === chat.profile_a_id
            ? chat.profile_b_id
            : chat.profile_a_id;
        if (impact.unread_deleted > 0) {
          stateStatements.push(
            this.db
              .prepare(
                `UPDATE chat_user_state
                 SET unread_count = MAX(0, unread_count - ?)
                 WHERE chat_id = ? AND profile_id = ?`,
              )
              .bind(impact.unread_deleted, chatId, recipientProfileId),
          );
        }
        if (impact.read_deleted > 0) {
          stateStatements.push(
            this.db
              .prepare(
                `UPDATE chat_user_state
                 SET peer_seen_at = (
                   SELECT MAX(read_at) FROM messages
                   WHERE chat_id = ? AND sender_profile_id = ? AND read_at IS NOT NULL
                 )
                 WHERE chat_id = ? AND profile_id = ?`,
              )
              .bind(chatId, impact.sender_profile_id, chatId, impact.sender_profile_id),
          );
        }
      }
    }

    await runBatched(this.db, stateStatements);
    if (!chat) return [];
    const owners = await this.findProfileUserIds([chat.profile_a_id, chat.profile_b_id]);
    return [...new Set(owners.values())];
  }

  async findReaction(messageId: string, profileId: string) {
    return this.db
      .prepare('SELECT id, emoji FROM message_reactions WHERE message_id = ? AND profile_id = ?')
      .bind(messageId, profileId)
      .first<{ id: string; emoji: string }>();
  }

  async deleteReaction(id: string): Promise<void> {
    await this.db.prepare('DELETE FROM message_reactions WHERE id = ?').bind(id).run();
  }

  async upsertReaction(
    id: string,
    messageId: string,
    profileId: string,
    emoji: string,
    nowSec: number,
  ): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO message_reactions (id, message_id, profile_id, emoji, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT(message_id, profile_id) DO UPDATE SET emoji = excluded.emoji, updated_at = excluded.updated_at`,
      )
      .bind(id, messageId, profileId, emoji, nowSec, nowSec)
      .run();
  }

  async buildReactionJson(messageId: string): Promise<string | null> {
    const rs = await this.db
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
  }

  async setMessageReaction(messageId: string, reactionJson: string | null): Promise<void> {
    await this.db
      .prepare('UPDATE messages SET reaction = ? WHERE id = ?')
      .bind(reactionJson, messageId)
      .run();
  }

  async findTargetMessageWithReaction(
    profileId: string,
    chatId: string,
    messageId: string,
    nowSec: number,
  ): Promise<MessageRow | null> {
    return this.db
      .prepare(
        `SELECT m.*, ${REACTION_SELECT}
         FROM messages m
         INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
         WHERE m.id = ? AND m.chat_id = ?
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
         LIMIT 1`,
      )
      .bind(profileId, messageId, chatId, nowSec)
      .first<MessageRow>();
  }

  async findMessagesAround(
    profileId: string,
    chatId: string,
    targetCreatedAt: number,
    targetId: string,
    nowSec: number,
  ): Promise<{ before: MessageRow[]; after: MessageRow[] }> {
    const [beforeResult, afterResult] = await this.db.batch([
      this.db
        .prepare(
          `SELECT m.*, ${REACTION_SELECT}
           FROM messages m
           INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
           WHERE m.chat_id = ?
             AND m.type != 'system'
             AND (m.expires_at IS NULL OR m.expires_at > ?)
             AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
             AND (m.created_at < ? OR (m.created_at = ? AND m.id < ?))
           ORDER BY m.created_at DESC, m.id DESC
           LIMIT 6`,
        )
        .bind(profileId, chatId, nowSec, targetCreatedAt, targetCreatedAt, targetId),
      this.db
        .prepare(
          `SELECT m.*, ${REACTION_SELECT}
           FROM messages m
           INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
           WHERE m.chat_id = ?
             AND m.type != 'system'
             AND (m.expires_at IS NULL OR m.expires_at > ?)
             AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
             AND (m.created_at > ? OR (m.created_at = ? AND m.id > ?))
           ORDER BY m.created_at ASC, m.id ASC
           LIMIT 6`,
        )
        .bind(profileId, chatId, nowSec, targetCreatedAt, targetCreatedAt, targetId),
    ]);
    return {
      before: (beforeResult.results ?? []) as unknown as MessageRow[],
      after: (afterResult.results ?? []) as unknown as MessageRow[],
    };
  }

  async pinMessage(chatId: string, messageId: string): Promise<void> {
    await this.db.batch([
      this.db
        .prepare('UPDATE messages SET is_pinned = 0 WHERE chat_id = ? AND is_pinned = 1')
        .bind(chatId),
      this.db
        .prepare('UPDATE messages SET is_pinned = 1 WHERE id = ? AND chat_id = ?')
        .bind(messageId, chatId),
    ]);
  }

  async unpinMessage(chatId: string, messageId: string): Promise<void> {
    await this.db
      .prepare('UPDATE messages SET is_pinned = 0 WHERE id = ? AND chat_id = ?')
      .bind(messageId, chatId)
      .run();
  }

  async insertForwardedMessage(params: {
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
  }): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO messages
             (id, chat_id, sender_profile_id, sender_device_id, type,
              created_at, ciphertext, nonce, auth_tag, key_epoch, is_forwarded, is_pinned)
           VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, 1, 0)`,
        )
        .bind(
          params.id,
          params.chatId,
          params.senderProfileId,
          params.senderDeviceId,
          params.createdAt,
          params.ciphertext,
          params.nonce,
          params.authTag,
          params.keyEpoch,
        ),
      this.db
        .prepare('UPDATE chats SET last_message_at = ?, last_message_sender_profile_id = ? WHERE id = ?')
        .bind(params.createdAt, params.senderProfileId, params.chatId),
      this.db
        .prepare(
          `INSERT INTO chat_user_state (chat_id, profile_id, unread_count)
           VALUES (?, ?, ?)
           ON CONFLICT(chat_id, profile_id) DO UPDATE SET
             unread_count = chat_user_state.unread_count + ?`,
        )
        .bind(
          params.chatId,
          params.recipientProfileId,
          params.recipientRestricted ? 0 : 1,
          params.recipientRestricted ? 0 : 1,
        ),
    ]);
  }

  async claimExpiryCleanup(nowSec: number, intervalSec: number): Promise<boolean> {
    const claimed = await this.db
      .prepare(
        `INSERT INTO worker_meta (key, value)
         VALUES ('last_expiry_cleanup', ?)
         ON CONFLICT(key) DO UPDATE SET value = excluded.value
         WHERE CAST(worker_meta.value AS INTEGER) <= ?
         RETURNING value`,
      )
      .bind(String(nowSec), nowSec - intervalSec)
      .first<{ value: string }>();
    return Boolean(claimed);
  }

  async listExpiredMessages(nowSec: number, limit: number) {
    const expired = await this.db
      .prepare(
        `SELECT id, chat_id FROM messages
         WHERE expires_at IS NOT NULL AND expires_at <= ?
         ORDER BY expires_at ASC
         LIMIT ?`,
      )
      .bind(nowSec, limit)
      .all<{ id: string; chat_id: string }>();
    return expired.results ?? [];
  }
}
