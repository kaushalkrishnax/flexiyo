import type { Env } from '../types.js';
import { getSqlDb } from '../database/turso.js';

export type ChatScope = 'inbox' | 'requests' | 'blocked' | 'all';

export interface ChatListRow {
  id: string;
  disappearing_timer: number;
  created_at: number;
  last_message_at: number | null;
  initiated_by_profile_id: string | null;
  unread_count: number;
  conversant_username: string;
  conversant_id: string;
  conversant_name: string | null;
  conversant_avatar_url: string | null;
  peer_seen_at: number | null;
  last_message_is_mine: number | null;
}

export function parseScope(url: URL): ChatScope {
  const value = (url.searchParams.get('scope') || 'inbox').toLowerCase();
  if (value === 'requests' || value === 'blocked' || value === 'all') return value;
  return 'inbox';
}

export function chatListQuery(
  profileId: string,
  userId: string,
  scope: ChatScope,
): { sql: string; binds: string[] } {
  const binds = [
    profileId,
    profileId,
    profileId,
    profileId,
    profileId,
    userId,
    profileId,
    profileId,
  ];

  let scopeWhere: string;
  if (scope === 'blocked') {
    scopeWhere = `
      blk.id IS NOT NULL
      AND c.last_message_at IS NOT NULL`;
  } else {
    scopeWhere = `blk.id IS NULL`;
  }

  const sql = `
    SELECT
      c.id,
      c.disappearing_timer,
      c.created_at,
      c.last_message_at,
      c.initiated_by_profile_id,
      cus.unread_count,
      cus.peer_seen_at,
      CASE
        WHEN c.last_message_sender_profile_id IS NULL THEN NULL
        WHEN c.last_message_sender_profile_id = ? THEN 1
        ELSE 0
      END AS last_message_is_mine,
      CASE WHEN c.profile_a_id = ? THEN COALESCE(ubp.username, 'unknown') ELSE COALESCE(uap.username, 'unknown') END AS conversant_username,
      CASE WHEN c.profile_a_id = ? THEN c.profile_b_id ELSE c.profile_a_id END AS conversant_id,
      CASE WHEN c.profile_a_id = ? THEN ubp.name ELSE uap.name END AS conversant_name,
      CASE WHEN c.profile_a_id = ? THEN ubp.avatar_url ELSE uap.avatar_url END AS conversant_avatar_url
    FROM chat_user_state cus
    JOIN chats c ON c.id = cus.chat_id
    LEFT JOIN user_profiles uap ON uap.id = c.profile_a_id
    LEFT JOIN user_profiles ubp ON ubp.id = c.profile_b_id
    LEFT JOIN user_blocks blk
      ON blk.blocker_id = ?
     AND blk.blocked_id = CASE WHEN c.profile_a_id = ? THEN ubp.user_id ELSE uap.user_id END
    WHERE cus.profile_id = ?
      AND ${scopeWhere}
    ORDER BY c.last_message_at DESC NULLS LAST, c.created_at DESC`;

  return { sql, binds };
}

export function mapChatRow(
  row: ChatListRow,
): Record<string, unknown> {
  return {
    id: row.id,
    conversant: {
      id: row.conversant_id,
      profile_id: row.conversant_id,
      username: row.conversant_username,
      name: row.conversant_name ?? null,
      avatar_url: row.conversant_avatar_url ?? null,
    },
    disappearingTimer: row.disappearing_timer,
    initiatedById: row.initiated_by_profile_id,
    lastMessageAt: row.last_message_at,
    lastMessagePreview: null,
    unreadCount: row.unread_count,
    peerSeenAt: row.peer_seen_at ?? null,
    lastMessageIsMine: row.last_message_is_mine === 1,
    createdAt: row.created_at,
  };
}

export async function listChats(
  env: Env,
  profileId: string,
  userId: string,
  scope: Exclude<ChatScope, 'all'>,
): Promise<ChatListRow[]> {
  if (scope === 'requests') return [];
  const db = getSqlDb(env);
  const { sql, binds } = chatListQuery(profileId, userId, scope);
  const rows = await db.prepare(sql).bind(...binds).all<ChatListRow>();
  return rows.results ?? [];
}

export async function listAllChats(
  env: Env,
  profileId: string,
  userId: string,
): Promise<{ chats: ChatListRow[]; requests: ChatListRow[] }> {
  const db = getSqlDb(env);
  const { sql, binds } = chatListQuery(profileId, userId, 'all');
  const result = await db.prepare(sql).bind(...binds).all<ChatListRow>();
  return { chats: result.results ?? [], requests: [] };
}
