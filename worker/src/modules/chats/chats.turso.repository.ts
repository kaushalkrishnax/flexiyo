import type { SqlDatabase } from '../../core/db.js';
import type { ChatRow } from '../../types.js';
import { uuidToBase62 } from '../../core/base62.js';
import type { ChatsRepository } from './chats.repository.interface.js';
import { parseMessageContent } from '../../core/message-content.js';
import type {
  ChatAccessRow,
  ChatDetailRow,
  ChatListRow,
  ChatScope,
  ParticipantProfileRow,
} from './chats.types.js';

function buildChatListQuery(
  profileId: string,
  userId: string,
  scope: ChatScope,
  options?: { limit?: number; offset?: number },
): { sql: string; binds: (string | number)[] } {
  const binds: (string | number)[] = [
    profileId,
    profileId,
    profileId,
    profileId,
    profileId,
    profileId,
    profileId,
    profileId,
    userId,
    userId,
    profileId,
    profileId,
  ];

  let scopeWhere: string;
  if (scope === 'blocked') {
    scopeWhere = `
      blk.id IS NOT NULL
      AND c.last_message_at IS NOT NULL`;
  } else if (scope === 'requests') {
    scopeWhere = `
      blk.id IS NULL
      AND (CASE WHEN c.profile_a_id = ? THEN c.profile_a_restricted ELSE c.profile_b_restricted END) = 1`;
    binds.push(profileId);
  } else {
    scopeWhere = 'blk.id IS NULL';
  }

  let limitClause = '';
  if (options?.limit && options.limit > 0) {
    limitClause = ' LIMIT ? OFFSET ?';
    binds.push(options.limit, Math.max(0, options.offset ?? 0));
  }

  const sql = `
    SELECT
      c.id,
      c.disappearing_timer,
      c.created_at,
      CASE
        WHEN c.last_message_sender_profile_id IS NOT NULL
          AND (
            (c.last_message_sender_profile_id = c.profile_a_id AND uap.data_hidden_before_at IS NOT NULL AND c.last_message_at <= uap.data_hidden_before_at)
            OR (c.last_message_sender_profile_id = c.profile_b_id AND ubp.data_hidden_before_at IS NOT NULL AND c.last_message_at <= ubp.data_hidden_before_at)
          )
        THEN NULL
        ELSE c.last_message_at
      END AS last_message_at,
      c.initiated_by_profile_id,
      c.last_message_sender_profile_id,
      c.key_epoch,
      c.key_rotation_required,
      c.active_call_id,
      c.active_call_mode,
      c.active_call_is_group,
      c.active_call_participant_count,
      c.active_call_started_at,
      cus.unread_count,
      cus.last_read_at,
      cus.peer_seen_at,
      CASE
        WHEN c.last_message_sender_profile_id IS NULL THEN NULL
        WHEN (c.last_message_sender_profile_id = c.profile_a_id AND uap.data_hidden_before_at IS NOT NULL AND c.last_message_at <= uap.data_hidden_before_at)
          OR (c.last_message_sender_profile_id = c.profile_b_id AND ubp.data_hidden_before_at IS NOT NULL AND c.last_message_at <= ubp.data_hidden_before_at)
        THEN NULL
        WHEN c.last_message_sender_profile_id = ? THEN 1
        ELSE 0
      END AS last_message_is_mine,
      CASE WHEN c.profile_a_id = ? THEN c.profile_a_restricted ELSE c.profile_b_restricted END AS is_restricted,
      CASE WHEN c.profile_a_id = ? THEN COALESCE(ubp.username, 'unknown') ELSE COALESCE(uap.username, 'unknown') END AS conversant_username,
      CASE WHEN c.profile_a_id = ? THEN c.profile_b_id ELSE c.profile_a_id END AS conversant_id,
      CASE WHEN c.profile_a_id = ? THEN ubp.name ELSE uap.name END AS conversant_name,
      CASE WHEN c.profile_a_id = ? THEN ubp.avatar_url ELSE uap.avatar_url END AS conversant_avatar_url,
      CASE WHEN c.profile_a_id = ? THEN ubp.deactivated_at ELSE uap.deactivated_at END AS conversant_deactivated_at,
      CASE WHEN blk.id IS NOT NULL THEN 1 ELSE 0 END AS is_blocked_by_me,
      EXISTS (
        SELECT 1 FROM user_blocks ub
        WHERE ub.blocker_id = CASE WHEN c.profile_a_id = ? THEN ubp.user_id ELSE uap.user_id END
          AND ub.blocked_id = ?
      ) AS is_blocked_by_other
    FROM chat_user_state cus
    JOIN chats c ON c.id = cus.chat_id
    LEFT JOIN user_profiles uap ON uap.id = c.profile_a_id
    LEFT JOIN user_profiles ubp ON ubp.id = c.profile_b_id
    LEFT JOIN user_blocks blk
      ON blk.blocker_id = ?
     AND blk.blocked_id = CASE WHEN c.profile_a_id = ? THEN ubp.user_id ELSE uap.user_id END
    WHERE cus.profile_id = ?
      AND ${scopeWhere}
    ORDER BY c.last_message_at DESC NULLS LAST, c.created_at DESC${limitClause}`;

  return { sql, binds };
}

export class ChatsTursoRepository implements ChatsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findChatForMember(chatId: string, profileId: string): Promise<ChatRow | null> {
    const conv = await this.db
      .prepare('SELECT * FROM chats WHERE id = ? AND (profile_a_id = ? OR profile_b_id = ?)')
      .bind(chatId, profileId, profileId)
      .first<ChatRow>();
    return conv ?? null;
  }

  async findChatAccess(chatId: string, profileId: string): Promise<ChatAccessRow | null> {
    const conv = await this.db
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
    return conv ?? null;
  }

  async resolveParticipantProfile(
    profileId: string | undefined,
    userId: string | undefined,
  ): Promise<ParticipantProfileRow | null> {
    if (profileId) {
      const byProfile = await this.db
        .prepare(
          'SELECT id, user_id, username, name, avatar_url FROM user_profiles WHERE id = ? LIMIT 1',
        )
        .bind(profileId)
        .first<ParticipantProfileRow>();
      if (byProfile) return byProfile;
    }
    const legacyUserId = userId ?? profileId;
    if (!legacyUserId) return null;
    const byUser = await this.db
      .prepare(
        `SELECT id, user_id, username, name, avatar_url FROM user_profiles
         WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1`,
      )
      .bind(legacyUserId)
      .first<ParticipantProfileRow>();
    return byUser ?? null;
  }

  async findUsername(profileId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ username: string }>();
    return row?.username ?? null;
  }

  async findExistingChatBetween(
    myProfileId: string,
    profileA: string,
    profileB: string,
  ): Promise<(ChatRow & { unread_count: number }) | null> {
    return this.db
      .prepare(
        `SELECT c.*, COALESCE(cus.unread_count, 0) AS unread_count
         FROM chats c
         LEFT JOIN chat_user_state cus
           ON cus.chat_id = c.id AND cus.profile_id = ?
         WHERE c.profile_a_id = ? AND c.profile_b_id = ?`,
      )
      .bind(myProfileId, profileA, profileB)
      .first<ChatRow & { unread_count: number }>();
  }

  async isPrivateProfile(profileId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT is_private FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ is_private: number }>();
    return row?.is_private === 1;
  }

  async isFollowing(followerProfileId: string, followingProfileId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
      )
      .bind(followerProfileId, followingProfileId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async createChat(
    convId: string,
    profileA: string,
    profileB: string,
    initiatedBy: string,
    nowSec: number,
    restrictedProfileId?: string | null,
  ): Promise<void> {
    const profileARestricted = restrictedProfileId === profileA ? 1 : 0;
    const profileBRestricted = restrictedProfileId === profileB ? 1 : 0;
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO chats
             (id, profile_a_id, profile_b_id, initiated_by_profile_id, disappearing_timer,
              profile_a_restricted, profile_b_restricted, created_at)
           VALUES (?, ?, ?, ?, 0, ?, ?, ?)`,
        )
        .bind(
          convId,
          profileA,
          profileB,
          initiatedBy,
          profileARestricted,
          profileBRestricted,
          nowSec,
        ),
      this.db
        .prepare('INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)')
        .bind(convId, profileA),
      this.db
        .prepare('INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)')
        .bind(convId, profileB),
    ]);
  }

  async findRequestBroadcastMeta(chatId: string, myProfileId: string, otherProfileId: string) {
    const [namesResult, stateResult] = await this.db.batch([
      this.db
        .prepare('SELECT id, username, user_id FROM user_profiles WHERE id IN (?, ?)')
        .bind(myProfileId, otherProfileId),
      this.db
        .prepare('SELECT profile_id, unread_count FROM chat_user_state WHERE chat_id = ? AND profile_id IN (?, ?)')
        .bind(chatId, myProfileId, otherProfileId),
    ]);
    return {
      profiles: (namesResult.results ?? []) as Array<{
        id: string;
        username: string;
        user_id: string;
      }>,
      unread: (stateResult.results ?? []) as Array<{
        profile_id: string;
        unread_count: number;
      }>,
    };
  }

  async listChatsByScope(
    profileId: string,
    userId: string,
    scope: ChatScope,
    options?: { limit?: number; offset?: number },
  ): Promise<ChatListRow[]> {
    const { sql, binds } = buildChatListQuery(profileId, userId, scope, options);
    const rows = await this.db.prepare(sql).bind(...binds).all<ChatListRow>();
    return rows.results ?? [];
  }

  async listInitialMessages(
    chatIds: string[],
    nowSec: number,
  ): Promise<Record<string, Record<string, unknown>[]>> {
    const initialMessages: Record<string, Record<string, unknown>[]> = {};
    if (chatIds.length === 0) return initialMessages;
    const placeholders = chatIds.map(() => '?').join(', ');
    const msgRs = await this.db
      .prepare(
        `WITH ranked AS (
           SELECT
             m.id,
             m.chat_id,
             m.sender_profile_id,
             m.type,
             m.reply_to_id,
             m.created_at,
             m.expires_at,
             m.effect_id,
             m.sender_device_id,
             m.v0_content,
             m.key_epoch,
             m.delivered_at,
             m.read_at,
             m.is_forwarded,
             m.is_pinned,
             m.reaction,
             ROW_NUMBER() OVER (
               PARTITION BY m.chat_id
               ORDER BY m.created_at DESC, m.id DESC
             ) AS rn
           FROM messages m
           INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
           WHERE m.chat_id IN (${placeholders})
             AND (m.expires_at IS NULL OR m.expires_at > ?)
             AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
         )
         SELECT
           id, chat_id, sender_profile_id, type, reply_to_id, created_at,
           expires_at, effect_id, sender_device_id, v0_content,
           key_epoch, delivered_at, read_at,
           is_forwarded, is_pinned, reaction
         FROM ranked
         WHERE rn <= 5
         ORDER BY chat_id ASC, created_at ASC, id ASC`,
      )
      .bind(...chatIds, nowSec)
      .all<Record<string, unknown>>();

    for (const row of msgRs.results ?? []) {
      const cid = row['chat_id'] as string;
      const v0 = parseMessageContent(row['v0_content'] as string | null);
      (initialMessages[cid] ??= []).push({
        id: row['id'],
        chatId: uuidToBase62(cid),
        senderId: row['sender_profile_id'],
        messageType: row['type'] ?? 'signal',
        replyToId: row['reply_to_id'] ?? null,
        createdAt: row['created_at'],
        expiresAt: row['expires_at'] ?? null,
        effectId: row['effect_id'] ?? null,
        senderDeviceId: row['sender_device_id'] ?? null,
        ciphertext: v0?.c ?? null,
        nonce: v0?.n ?? null,
        authTag: v0?.t ?? null,
        keyEpoch: row['key_epoch'] ?? null,
        deliveredAt: row['delivered_at'] ?? null,
        readAt: row['read_at'] ?? null,
        isForwarded: row['is_forwarded'] === 1,
        isPinned: row['is_pinned'] === 1,
        reaction: (row['reaction'] as string | null) ?? null,
      });
    }
    return initialMessages;
  }

  async findChatDetail(
    chatId: string,
    myProfileId: string,
    myUserId: string,
  ): Promise<ChatDetailRow | null> {
    return this.db
      .prepare(
        `SELECT
           c.id,
           c.disappearing_timer,
           c.initiated_by_profile_id,
           c.last_message_at,
           c.last_message_sender_profile_id,
           c.created_at,
           CASE WHEN c.profile_a_id = ? THEN c.profile_a_restricted ELSE c.profile_b_restricted END AS is_restricted,
           COALESCE(cus.unread_count, 0) AS unread_count,
           cus.peer_seen_at,
           p.id AS conversant_id,
           COALESCE(p.username, 'unknown') AS conversant_username,
           p.name AS conversant_name,
           p.avatar_url AS conversant_avatar_url,
           p.deactivated_at AS conversant_deactivated_at,
           EXISTS (
             SELECT 1 FROM user_blocks ub
             WHERE ub.blocker_id = ? AND ub.blocked_id = p.user_id
           ) AS is_blocked_by_me,
           EXISTS (
             SELECT 1 FROM user_blocks ub
             WHERE ub.blocker_id = p.user_id AND ub.blocked_id = ?
           ) AS is_blocked_by_other
         FROM chats c
         JOIN user_profiles p
           ON p.id = CASE WHEN c.profile_a_id = ? THEN c.profile_b_id ELSE c.profile_a_id END
         LEFT JOIN chat_user_state cus
           ON cus.chat_id = c.id AND cus.profile_id = ?
         WHERE c.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)`,
      )
      .bind(myProfileId, myUserId, myUserId, myProfileId, myProfileId, chatId, myProfileId, myProfileId)
      .first<ChatDetailRow>();
  }

  async findPinnedMessage(chatId: string, nowSec: number): Promise<Record<string, unknown> | null> {
    const row = await this.db
      .prepare(
        `SELECT
           m.id, m.chat_id, m.sender_profile_id, m.type, m.reply_to_id,
           m.created_at, m.expires_at, m.effect_id, m.sender_device_id,
           m.v0_content, m.key_epoch, m.delivered_at,
           m.read_at, m.is_forwarded, m.is_pinned, m.reaction
         FROM messages m
         INNER JOIN user_profiles msender ON msender.id = m.sender_profile_id
         WHERE m.chat_id = ?
           AND m.is_pinned = 1
           AND m.type != 'system'
           AND (m.expires_at IS NULL OR m.expires_at > ?)
           AND (msender.data_hidden_before_at IS NULL OR m.created_at > msender.data_hidden_before_at)
         ORDER BY m.created_at DESC, m.id DESC
         LIMIT 1`,
      )
      .bind(chatId, nowSec)
      .first<Record<string, unknown>>();
    if (!row) return null;
    const v0 = parseMessageContent(row['v0_content'] as string | null);
    return {
      id: row['id'],
      chatId: uuidToBase62(row['chat_id'] as string),
      senderId: row['sender_profile_id'],
      messageType: row['type'] ?? 'signal',
      replyToId: row['reply_to_id'] ?? null,
      createdAt: row['created_at'],
      expiresAt: row['expires_at'] ?? null,
      effectId: row['effect_id'] ?? null,
      senderDeviceId: row['sender_device_id'] ?? null,
      ciphertext: v0?.c ?? null,
      nonce: v0?.n ?? null,
      authTag: v0?.t ?? null,
      keyEpoch: row['key_epoch'] ?? null,
      deliveredAt: row['delivered_at'] ?? null,
      readAt: row['read_at'] ?? null,
      isForwarded: row['is_forwarded'] === 1,
      isPinned: row['is_pinned'] === 1,
      reaction: (row['reaction'] as string | null) ?? null,
    };
  }

  async updateDisappearingTimer(chatId: string, timer: number): Promise<void> {
    const updateStmts = [
      this.db.prepare('UPDATE chats SET disappearing_timer = ? WHERE id = ?').bind(timer, chatId),
      ...(timer === 0
        ? [this.db.prepare('UPDATE messages SET expires_at = NULL WHERE chat_id = ?').bind(chatId)]
        : []),
    ];
    await this.db.batch(updateStmts);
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

  async addBlock(
    blockId: string,
    blockerId: string,
    blockedId: string,
    nowSec: number,
  ): Promise<void> {
    await this.db
      .prepare(
        `INSERT OR IGNORE INTO user_blocks (id, blocker_id, blocked_id, created_at)
         VALUES (?, ?, ?, ?)`,
      )
      .bind(blockId, blockerId, blockedId, nowSec)
      .run();
  }

  async removeBlock(blockerId: string, blockedId: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?')
      .bind(blockerId, blockedId)
      .run();
  }

  async setRestricted(chatId: string, isProfileA: boolean, restricted: boolean): Promise<void> {
    const col = isProfileA ? 'profile_a_restricted' : 'profile_b_restricted';
    await this.db
      .prepare(`UPDATE chats SET ${col} = ? WHERE id = ?`)
      .bind(restricted ? 1 : 0, chatId)
      .run();
  }
}
