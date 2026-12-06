import type { Env } from '../types.js';
import { notifyInboxes } from './inbox.js';
import { runBatched } from '../utils/d1.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { profileUserMap } from './profileIdentity.js';
import { getSqlDb, type SqlStatement } from '../database/turso.js';

interface DeletionImpactRow {
  sender_profile_id: string;
  unread_deleted: number;
  read_deleted: number;
}

export async function deleteMessages(
  env: Env,
  chatId: string,
  messageIds: string[],
): Promise<void> {
  const ids = [...new Set(messageIds)];
  if (ids.length === 0) return;
  const db = getSqlDb(env);
  const idSet = JSON.stringify(ids);

  const [deletedMedia, deletionImpacts] = await db.batch([
    db.prepare(
      `SELECT media.id AS id, media.r2_key AS r2_key
       FROM json_each(?) ids
       CROSS JOIN messages m
       JOIN media ON media.id = m.media_id
       WHERE m.id = ids.value AND m.chat_id = ?`,
    ).bind(idSet, chatId),
    db.prepare(
      `SELECT
         m.sender_profile_id AS sender_profile_id,
         SUM(CASE WHEN m.read_at IS NULL THEN 1 ELSE 0 END) AS unread_deleted,
         SUM(CASE WHEN m.read_at IS NOT NULL THEN 1 ELSE 0 END) AS read_deleted
       FROM json_each(?) ids
       CROSS JOIN messages m
       WHERE m.id = ids.value
         AND m.chat_id = ?
       GROUP BY m.sender_profile_id`,
    ).bind(idSet, chatId),
    db.prepare(
      `DELETE FROM messages
       WHERE rowid IN (
         SELECT m.rowid
         FROM json_each(?) ids
         CROSS JOIN messages m
         WHERE m.id = ids.value AND m.chat_id = ?
       )`,
    ).bind(idSet, chatId),
  ]);

  const media = (deletedMedia.results ?? []) as Array<{ id: string; r2_key: string }>;
  if (media.length > 0) {
    const outcomes = await Promise.allSettled(media.map((item) => env.MEDIA.delete(item.r2_key)));
    const removed = media.filter((_, index) => outcomes[index]?.status === 'fulfilled');
    const retry = media.filter((_, index) => outcomes[index]?.status === 'rejected');
    if (removed.length > 0) {
      await runBatched(
        db,
        removed.map((item) => db.prepare('DELETE FROM media WHERE id = ?').bind(item.id)),
      );
    }
    if (retry.length > 0) {
      const retryAt = Math.floor(Date.now() / 1000) + 3_600;
      await runBatched(
        db,
        retry.map((item) =>
          db.prepare(
            `UPDATE media SET consumed = 1, expires_at = ? WHERE id = ?`,
          ).bind(retryAt, item.id),
        ),
      );
    }
  }

  const [chatResult, latestResult] = await db.batch([
    db.prepare('SELECT profile_a_id, profile_b_id FROM chats WHERE id = ?').bind(
      chatId,
    ),
    db.prepare(
      `SELECT created_at, sender_profile_id
       FROM messages
       WHERE chat_id = ?
       ORDER BY created_at DESC, id DESC
       LIMIT 1`,
    ).bind(chatId),
  ]);

  const chat = chatResult.results?.[0] as
    | { profile_a_id: string; profile_b_id: string }
    | undefined;
  const latest = latestResult.results?.[0] as
    | { created_at: number; sender_profile_id: string }
    | undefined;

  const stateStatements: SqlStatement[] = [
    db.prepare(
      `UPDATE chats
       SET last_message_at = ?, last_message_sender_profile_id = ?
       WHERE id = ?`,
    ).bind(latest?.created_at ?? null, latest?.sender_profile_id ?? null, chatId),
  ];

  if (chat) {
    const impacts = (deletionImpacts.results ?? []) as unknown as DeletionImpactRow[];
    for (const impact of impacts) {
      const recipientProfileId =
        impact.sender_profile_id === chat.profile_a_id
          ? chat.profile_b_id
          : chat.profile_a_id;

      if (impact.unread_deleted > 0) {
        stateStatements.push(
          db.prepare(
            `UPDATE chat_user_state
             SET unread_count = MAX(0, unread_count - ?)
             WHERE chat_id = ? AND profile_id = ?`,
          ).bind(impact.unread_deleted, chatId, recipientProfileId),
        );
      }

      if (impact.read_deleted > 0) {
        stateStatements.push(
          db.prepare(
            `UPDATE chat_user_state
             SET peer_seen_at = (
               SELECT MAX(read_at) FROM messages
               WHERE chat_id = ? AND sender_profile_id = ? AND read_at IS NOT NULL
             )
             WHERE chat_id = ? AND profile_id = ?`,
          ).bind(chatId, impact.sender_profile_id, chatId, impact.sender_profile_id),
        );
      }
    }
  }

  await runBatched(db, stateStatements);

  await postChatRoomJson(env, chatId, '/broadcast', {
    events: ids.map((messageId) => ({
      type: 'message_deleted',
      messageId,
      chatId,
    })),
  });

  if (chat) {
    const owners = await profileUserMap(db, [chat.profile_a_id, chat.profile_b_id]);
    await notifyInboxes(env, [...new Set(owners.values())], () => [
      { type: 'chat_refresh', chatId },
    ]);
  }
}
