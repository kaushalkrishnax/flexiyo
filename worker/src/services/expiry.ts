import type { Env } from '../types.js';
import { deleteMessages } from './message_deletion.js';
import { getSqlDb } from '../database/turso.js';

const CLEANUP_INTERVAL_SECONDS = 60;

const MAX_EXPIRED_PER_RUN = 500;

export async function cleanExpiredMessages(env: Env): Promise<void> {
  const db = getSqlDb(env);
  const now = Math.floor(Date.now() / 1000);

  const claimed = await db
    .prepare(
      `INSERT INTO worker_meta (key, value)
       VALUES ('last_expiry_cleanup', ?)
       ON CONFLICT(key) DO UPDATE SET value = excluded.value
       WHERE CAST(worker_meta.value AS INTEGER) <= ?
       RETURNING value`,
    )
    .bind(String(now), now - CLEANUP_INTERVAL_SECONDS)
    .first<{ value: string }>();

  if (!claimed) return;

  const expired = await db
    .prepare(
      `SELECT id, chat_id FROM messages
       WHERE expires_at IS NOT NULL AND expires_at <= ?
       ORDER BY expires_at ASC
       LIMIT ?`,
    )
    .bind(now, MAX_EXPIRED_PER_RUN)
    .all<{ id: string; chat_id: string }>();

  const byChat = new Map<string, string[]>();
  for (const message of expired.results ?? []) {
    const ids = byChat.get(message.chat_id) ?? [];
    ids.push(message.id);
    byChat.set(message.chat_id, ids);
  }
  for (const [chatId, ids] of byChat) {
    await deleteMessages(env, chatId, ids);
  }
}

export async function cleanExpiredNotes(env: Env): Promise<void> {
  const db = getSqlDb(env);
  const nowMs = Date.now();
  await db.batch([
    db
      .prepare(
        'DELETE FROM note_likes WHERE note_id IN (SELECT id FROM notes WHERE expires_at <= ?)',
      )
      .bind(nowMs),
    db
      .prepare('DELETE FROM notes WHERE expires_at <= ?')
      .bind(nowMs),
  ]);
}
