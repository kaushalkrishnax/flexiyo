import { resolveLatestMessageContent } from '../../core/message-content.js';
export type GroupRole = 'admin' | 'staff' | 'regular' | 'rookie';
export type GroupMemberStatus = 'pending' | 'active' | 'rejected' | 'banned';

export interface GroupSettingsJson {
  inviteEnabled: boolean;
  whoCanAddMembers: 'all' | 'staff' | 'admin';
  whoCanEditInfo: 'all' | 'staff' | 'admin';
}

export const DEFAULT_GROUP_SETTINGS: GroupSettingsJson = {
  inviteEnabled: true,
  whoCanAddMembers: 'all',
  whoCanEditInfo: 'admin',
};

export function parseGroupSettings(raw: string | null | undefined): GroupSettingsJson {
  if (!raw) return { ...DEFAULT_GROUP_SETTINGS };
  try {
    const parsed = JSON.parse(raw) as Partial<GroupSettingsJson>;
    return {
      inviteEnabled: parsed.inviteEnabled !== false,
      whoCanAddMembers:
        parsed.whoCanAddMembers === 'staff' || parsed.whoCanAddMembers === 'admin'
          ? parsed.whoCanAddMembers
          : 'all',
      whoCanEditInfo:
        parsed.whoCanEditInfo === 'all' || parsed.whoCanEditInfo === 'staff'
          ? parsed.whoCanEditInfo
          : 'admin',
    };
  } catch {
    return { ...DEFAULT_GROUP_SETTINGS };
  }
}

export interface GroupRow {
  id: string;
  owner_profile_id: string;
  name: string;
  description: string | null;
  avatar_url: string | null;
  invite_code: string;
  require_approval: number;
  disappearing_timer: number;
  key_epoch: number;
  key_rotation_required: number;
  last_message_sender_profile_id: string | null;
  last_message_at: number | null;
  active_call_id?: string | null;
  active_call_mode?: 'audio' | 'video' | null;
  active_call_is_group?: number;
  active_call_participant_count?: number;
  active_call_started_at?: number | null;
  created_at: number;
  updated_at: number;
}

export interface GroupMemberRow {
  id: string;
  group_id: string;
  profile_id: string;
  role: GroupRole;
  status: GroupMemberStatus;
  nickname: string | null;
  nickname_edit_open: number;
  joined_at: number;
  username?: string;
  display_name?: string | null;
  avatar_url?: string | null;
  user_id?: string;
  is_following?: number;
}

export interface GroupUserStateRow {
  group_id: string;
  profile_id: string;
  unread_count: number;
  read_receipts_enabled: number;
  typing_indicator_enabled: number;
  is_muted: number;
  is_restricted: number;
  is_blocked: number;
  last_read_at: number | null;
  peer_seen_at: number | null;
  updated_at: number;
}

export interface GroupMessageRow {
  id: string;
  group_id: string;
  sender_profile_id: string;
  sender_device_id: number | null;
  type: string;
  reply_to_id: string | null;
  effect_id: string | null;
  key_epoch: number | null;
  vault_id?: string | null;
  is_forwarded: number;
  is_pinned: number;
  reaction: string | null;
  created_at: number;
  expires_at: number | null;
  is_sent_by_me?: number;
  sender_label?: string | null;
  v0_content?: string | null;
  v1_content?: string | null;
  v2_content?: string | null;
}

export function rowToGroupMessageResponse(row: GroupMessageRow) {
  const latest = resolveLatestMessageContent(row.v0_content, row.v1_content, row.v2_content);
  return {
    id: row.id,
    groupId: row.group_id,
    senderId: row.sender_profile_id,
    senderLabel: row.sender_label ?? null,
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
    effectId: row.effect_id ?? null,
    isForwarded: row.is_forwarded === 1,
    isPinned: row.is_pinned === 1,
    reaction: row.reaction ?? null,
    createdAt: row.created_at,
    expiresAt: row.expires_at,
    isSentByMe: row.is_sent_by_me === 1,
  };
}

export const ROLE_RANK: Record<GroupRole, number> = {
  rookie: 0,
  regular: 1,
  staff: 2,
  admin: 3,
};

export function hasRoleAtLeast(role: GroupRole, required: 'all' | 'staff' | 'admin'): boolean {
  if (required === 'all') return true;
  return ROLE_RANK[role] >= ROLE_RANK[required];
}
