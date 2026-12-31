import { uuidToBase62 } from '../../core/base62.js';

export type ChatScope = 'inbox' | 'requests' | 'blocked' | 'all';

export interface ChatListRow {
  id: string;
  disappearing_timer: number;
  created_at: number;
  last_message_at: number | null;
  last_message_sender_profile_id?: string | null;
  initiated_by_profile_id: string | null;
  unread_count: number;
  last_read_at?: number | null;
  key_epoch?: number;
  key_rotation_required?: number;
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
  active_call_id?: string | null;
  active_call_mode?: 'audio' | 'video' | null;
  active_call_is_group?: number;
  active_call_participant_count?: number;
  active_call_started_at?: number | null;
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
  const shortId = uuidToBase62(row.id);
  const isAvailable =
    row.conversant_deactivated_at == null && row.is_blocked_by_other !== 1;
  return {
    id: shortId,
    shortId,
    isGroup: false,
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
    lastMessageSenderProfileId: row.last_message_sender_profile_id ?? null,
    lastMessagePreview: null,
    unreadCount: row.is_restricted === 1 ? 0 : row.unread_count,
    lastReadAt: row.last_read_at ?? null,
    peerSeenAt: row.peer_seen_at ?? null,
    lastMessageIsMine: row.last_message_is_mine === 1,
    keyEpoch: row.key_epoch ?? 0,
    keyRotationRequired: row.key_rotation_required === 1,
    isMuted: false,
    isRestricted: row.is_restricted === 1,
    isAvailable,
    activeCallId: row.active_call_id ? uuidToBase62(row.active_call_id) : null,
    activeCallUuid: row.active_call_id ?? null,
    activeCallMode: row.active_call_mode ?? null,
    activeCallIsGroup: row.active_call_is_group === 1,
    activeCallParticipantCount: row.active_call_participant_count ?? 0,
    activeCallStartedAt: row.active_call_started_at ?? null,
    createdAt: row.created_at,
  };
}
