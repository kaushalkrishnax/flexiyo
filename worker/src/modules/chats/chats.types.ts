import { uuidToBase62 } from '../../core/base62.js';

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
  is_restricted?: number;
  conversant_deactivated_at?: number | null;
  is_blocked_by_me?: number;
  is_blocked_by_other?: number;
}

export interface ChatDetailRow {
  id: string;
  disappearing_timer: number;
  initiated_by_profile_id: string | null;
  last_message_at: number | null;
  last_message_sender_profile_id: string | null;
  created_at: number;
  is_restricted: number;
  unread_count: number;
  peer_seen_at: number | null;
  conversant_id: string;
  conversant_username: string;
  conversant_name: string | null;
  conversant_avatar_url: string | null;
  conversant_deactivated_at: number | null;
  is_blocked_by_me: number;
  is_blocked_by_other: number;
}

export interface ParticipantProfileRow {
  id: string;
  user_id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

export interface ChatAccessRow {
  id: string;
  profile_a_id: string;
  profile_b_id: string;
  initiated_by_profile_id: string | null;
  disappearing_timer: number;
  created_at: number;
  last_message_at: number | null;
  last_message_sender_profile_id: string | null;
  key_epoch: number;
  key_rotation_required: number;
  is_blocked: number;
  peer_deactivated?: number;
}

export function parseChatScope(url: URL): ChatScope {
  const value = (url.searchParams.get('scope') || 'inbox').toLowerCase();
  if (value === 'requests' || value === 'blocked' || value === 'all') return value;
  return 'inbox';
}

export function mapChatRow(row: ChatListRow): Record<string, unknown> {
  const isAvailable =
    row.conversant_deactivated_at == null && row.is_blocked_by_other !== 1;
  return {
    id: row.id,
    shortId: uuidToBase62(row.id),
    conversant: isAvailable
      ? {
          id: row.conversant_id,
          profile_id: row.conversant_id,
          username: row.conversant_username,
          name: row.conversant_name ?? null,
          avatar_url: row.conversant_avatar_url ?? null,
          is_available: true,
        }
      : {
          id: row.conversant_id,
          profile_id: row.conversant_id,
          is_available: false,
        },
    isBlockedByMe: row.is_blocked_by_me === 1,
    disappearingTimer: row.disappearing_timer,
    initiatedById: row.initiated_by_profile_id,
    lastMessageAt: row.last_message_at,
    lastMessagePreview: null,
    unreadCount: row.is_restricted === 1 ? 0 : row.unread_count,
    peerSeenAt: row.peer_seen_at ?? null,
    lastMessageIsMine: row.last_message_is_mine === 1,
    isRestricted: row.is_restricted === 1,
    isAvailable,
    createdAt: row.created_at,
  };
}
