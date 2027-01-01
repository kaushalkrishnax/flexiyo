export interface ProfileSummary {
  id: string;
  username: string;
  name: string | null;
  avatarUrl: string | null;
}

export interface InboxQuery {
  includeChats: boolean;
  includeRequests: boolean;
  includeBlocked: boolean;
  includeMessages: boolean;
  includeNotes: boolean;
  includeFlicks: boolean;
  chatsLimit: number;
  chatsOffset: number;
  notesLimit: number;
  notesOffset: number;
  flicksLimit: number;
}

export interface InboxSnapshot {
  profiles: Record<string, ProfileSummary>;
  notifications: boolean;
  primary_vault_id?: string | null;
  chats?: { items: Array<Record<string, unknown>>; hasMore: boolean; nextOffset: number };
  requests?: { items: Array<Record<string, unknown>>; count: number };
  blocked?: { items: Array<Record<string, unknown>> };
  messages?: Record<string, unknown[]>;
  hiddenReasonByThread?: Record<string, 'locked_key_vault' | null>;
  notes?: { items: Array<Record<string, unknown>>; hasMore: boolean; nextOffset: number };
  flicks?: {
    items: Array<Record<string, unknown>>;
    unviewedCount: number;
    hasMore: boolean;
    latestReactionAt: number;
  };
}

export interface InboxFlickRow {
  id: string;
  profile_id: string;
  scope: 'friends' | 'close_friends';
  camera_view: 'front' | 'rear';
  caption: string | null;
  flick_url: string;
  created_at: number;
  encryption_version: number;
  key_epoch: number;
  media_nonce: string | null;
  media_auth_tag: string | null;
  caption_ciphertext: string | null;
  caption_nonce: string | null;
  caption_auth_tag: string | null;
  vault_id: string | null;
  username: string;
  name: string | null;
  avatar_url: string | null;
}
