export interface Env {
  DB: D1Database;
  TURSO_DB_URL?: string;
  TURSO_DB_TOKEN?: string;
  CHAT_ROOM: DurableObjectNamespace;
  GROUP_ROOM: DurableObjectNamespace;
  CALL_ROOM: DurableObjectNamespace;
  JWT_SECRET: string;
  CORS_ORIGIN: string;
  BREVO_API_KEY?: string;
  BREVO_SENDER_EMAIL?: string;
  BREVO_SENDER_NAME?: string;
  UPDATE_GITHUB_REPO?: string;
  GITHUB_TOKEN?: string;
  FCM_SERVICE_ACCOUNT?: string;
  VAPID_PUBLIC_KEY?: string;
  VAPID_PRIVATE_KEY?: string;
  VAPID_SUBJECT?: string;
  MEDIA: R2Bucket;
  EXPORT_BUCKET?: R2Bucket;
  EXPORT_BUCKET_NAME?: string;
  R2_ACCOUNT_ID?: string;
  R2_ACCESS_KEY_ID?: string;
  R2_SECRET_ACCESS_KEY?: string;
  EXPORT_GATE_BASE_URL?: string;
  RESET_DELETE_MONTHLY_READ_LIMIT?: string;
  RESET_DELETE_MONTHLY_WRITE_LIMIT?: string;
  RESET_DELETE_BATCH_SIZE?: string;
  SERVER_KEK_CURRENT?: string;
  SERVER_KEK_VERSION?: string;
  SERVER_KEK_PREVIOUS?: string;
  SERVER_KEK_PREVIOUS_VERSION?: string;
  AI?: Ai;
  USER_WORKERS_AI_PER_DAY_LIMIT?: string;
  MEDIA_TTL_DAYS?: string;
  MEDIA_DAILY_UPLOAD_BYTES?: string;
  MEDIA_DAILY_DOWNLOAD_BYTES?: string;
  MEDIA_MAX_UPLOAD_BYTES?: string;
  GOOGLE_OAUTH_CLIENT_ID?: string;
  CLOUDFLARE_TURN_KEY_ID?: string;
  CLOUDFLARE_TURN_API_TOKEN?: string;
  CLOUDFLARE_CALLS_APP_ID?: string;
  CLOUDFLARE_CALLS_APP_SECRET?: string;
  AGORA_APP_ID?: string;
  AGORA_APP_CERTIFICATE?: string;
  MAX_GROUP_MEMBERS?: string;
  APP_BASE_URL?: string;
}

export type ViewPolicy = 'once' | 'twice' | 'unlimited';

export interface MediaRow {
  id: string;
  chat_id: string;
  sender_profile_id: string;
  kind: 'image' | 'voice';
  view_policy: ViewPolicy;
  size: number;
  mime_type: string | null;
  r2_key: string;
  duration_ms: number | null;
  created_at: number;
  expires_at: number;
  consumed: number;
  message_id?: string | null;
}

export interface MediaDto {
  id: string;
  kind: 'image' | 'voice';
  viewPolicy: ViewPolicy;
  size: number;
  durationMs: number | null;
  createdAt: number;
}

export interface JWTPayload {
  sub: string;
  username: string;
  jti: string;
  iat: number;
  exp: number;
}

export interface AuthenticatedRequest extends Request {
  user: JWTPayload;
  // * Active social identity; defaults to the account's primary profile.
  profileId: string;
}

export interface UserRow {
  id: string;
  password_hash: string;
  email?: string | null;
  google_id?: string | null;
  recovery_email?: string | null;
  account_name?: string | null;
  dob?: string | null;
  recovery_email_verified?: number;
  data_reset_scheduled_at?: number | null;
  deletion_scheduled_at?: number | null;
  created_at: number;
}

export interface BioLink {
  label: string;
  url: string;
}

export interface PublicProfileDto {
  id: string;
  username: string;
  name: string | null;
  pronouns: string[] | null;
  bio_work: string | null;
  bio_text: string | null;
  bio_links: BioLink[] | null;
  avatar_url: string | null;
  banner_url: string | null;
  posts_count: number;
  followers_count: number;
  following_count: number;
  based_in: string | null;
  profile_number: number;
  profile_type: 'user' | 'creator' | 'business';
  is_private: boolean;
  created_at: number;
  updated_at: number;
  is_following?: boolean;
  is_followed_by?: boolean;
  mates_count?: number;
  is_available?: boolean;
}

export interface SelfProfileDto extends PublicProfileDto {
  user_id: string;
}

export interface TokenRevocationRow {
  jti: string;
  user_id: string;
  expires_at: number;
}

export interface DeviceRow {
  id: number;
  user_id: string;
  installation_id: string;
  jti?: string | null;
  status: DeviceStatus;
  role?: 'primary' | 'companion';
  device_name?: string | null;
  platform?: string | null;
  created_at: number;
  last_seen_at?: number | null;
  revoked_at: number | null;
  identity_public_key: string | null;
  session_device_hash?: string | null;
}

export interface CompanionPairingRequestRow {
  id: string;
  manual_code: string;
  status: 'pending' | 'approved' | 'claimed' | 'cancelled' | 'expired';
  installation_id: string;
  identity_public_key: string;
  ephemeral_public_key: string;
  device_name: string | null;
  platform: string | null;
  user_id: string | null;
  approver_device_id: number | null;
  approver_ephemeral_public: string | null;
  approved_device_id: number | null;
  encrypted_session_nonce: string | null;
  encrypted_session_ciphertext: string | null;
  encrypted_session_mac: string | null;
  history_r2_key: string | null;
  history_uploaded_at: number | null;
  created_at: number;
  expires_at: number;
  approved_at: number | null;
  claimed_at: number | null;
}

export type DeviceStatus = 'active' | 'pending' | 'disabled' | 'logged_out';

export type MessageEffectId = 'hearts' | 'fire' | 'water' | 'pet_fur' | 'sparkle';

export interface PairingTokenRow {
  id: string;
  user_id: string;
  initiator_device_id: number;
  manual_code: string;
  encrypted_key_bundle: string;
  created_at: number;
  expires_at: number;
  claimed_at: number | null;
}

export interface ChatRow {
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
  profile_a_restricted?: number;
  profile_b_restricted?: number;
}

export interface PendingRequestRow {
  id: string;
  sender_id: string;
  receiver_id: string;
  type: 'message' | 'follow';
  content: string | null;
  is_approved: number;
  is_declined: number;
  created_at: number;
}

export interface ChatUserStateRow {
  chat_id: string;
  profile_id: string;
  unread_count: number;
  last_read_at: number | null;
  peer_seen_at: number | null;
}

export interface MessageRow {
  id: string;
  chat_id: string;
  sender_profile_id: string;
  sender_device_id?: number | null;
  type: string;
  reply_to_id: string | null;
  created_at: number;
  expires_at: number | null;
  ciphertext: string | null;
  nonce: string | null;
  auth_tag: string | null;
  key_epoch: number | null;
  vault_id?: string | null;
  delivered_at: number | null;
  read_at: number | null;
  effect_id?: MessageEffectId | null;
  reaction?: string | null;
  is_sent_by_me?: number;
  is_forwarded?: number;
  is_pinned?: number;
}

export interface MessageReactionRow {
  id: string;
  message_id: string;
  profile_id: string;
  emoji: string;
  created_at: number;
  updated_at: number;
}

export interface RegisterBody {
  username: string;
  password: string;
}

export interface LoginBody {
  username: string;
  password: string;
}

export interface CreateChatBody {
  participantId: string;
}

export interface DisappearingTimerBody {
  timer: 0 | 30 | 60 | 300 | 3600 | 86400 | 604800;
}

export interface ChatKeyMessageBody {
  id: string;
  encryptionVersion: 2;
  ciphertext: string;
  nonce: string;
  authTag: string;
  keyEpoch: number;
  recipientId: string;
  mediaId?: string | null;
  mediaIds?: string[] | null;
  replyToId?: string | null;
}

export interface ChatKeyEditBody {
  encryptionVersion: 2;
  ciphertext: string;
  nonce: string;
  authTag: string;
  keyEpoch: number;
  version: number;
}

export interface KeyEnvelopeBody {
  recipientDeviceId: number;
  ephemeralPublicKey: string;
  nonce: string;
  ciphertext: string;
  mac: string;
}

export interface PairingSessionRow {
  id: string;
  user_id: string;
  initiator_device_id: number;
  initiator_ephemeral_public: string;
  status: 'pending' | 'joined' | 'approved' | 'cancelled' | 'expired';
  joined_installation_id: string | null;
  joined_identity_public: string | null;
  joined_ephemeral_public: string | null;
  joined_nonce: string | null;
  joined_ciphertext: string | null;
  joined_mac: string | null;
  approved_device_id: number | null;
  created_at: number;
  expires_at: number;
  approved_at: number | null;
}

export interface AuthResponse {
  token: string;
  user: {
    id: string;
    username: string;
    createdAt: number;
  };
}

export interface ChatResponse {
  id: string;
  conversant: {
    id: string;
    username: string;
  };
  disappearingTimer: number;
  requestStatus: 'pending' | 'accepted' | 'rejected';
  initiatedById: string | null;
  lastMessageAt: number | null;
  unreadCount: number;
  createdAt: number;
  isPinned?: boolean;
  isMuted?: boolean;
  isRestricted?: boolean;
}

export interface MessageResponse {
  id: string;
  chatId: string;
  senderId: string;
  senderDeviceId: number | null;
  encryptedPayload: string | null;
  messageType: string;
  replyToId: string | null;
  version: number;
  isUnsent: boolean;
  createdAt: number;
  expiresAt: number | null;
  editedAt: number | null;
  systemData: string | null;
  reaction?: string | null;
  ciphertext?: string | null;
  nonce?: string | null;
  authTag?: string | null;
  keyEpoch?: number | null;
  encryptionVersion: 2;
  deliveredAt?: number | null;
  readAt?: number | null;
}

export type DOEvent =
  | {
      type: 'new_message';
      messageId: string;
      chatId: string;
      senderId: string;
      senderDeviceId: number | null;
      recipients: string[];
      encryptionVersion: 2;
      ciphertext: string;
      nonce: string;
      authTag: string;
      keyEpoch: number;
      messageType: string;
      replyToId: string | null;
      effectId?: MessageEffectId | null;
      createdAt: number;
      expiresAt: number | null;
    }
  | {
      type: 'message_edited';
      messageId: string;
      chatId: string;
      recipients: string[];
      encryptionVersion: 2;
      ciphertext: string;
      nonce: string;
      authTag: string;
      keyEpoch: number;
      messageType: string;
      version: number;
      editedAt: number;
    }
  | {
      type: 'message_deleted';
      messageId: string;
      chatId: string;
    }
  | {
      type: 'message_reaction';
      chatId: string;
      messageId: string;
      userId: string;
      emoji: string | null;
      reaction: string | null;
    }
  | {
      type: 'inbox_message';
      chatId: string;
      senderId: string;
      preview: string;
      lastMessageAt: number;
      isIncoming: boolean;
    }
  | {
      type: 'message_delivered';
      messageId: string;
      recipientId: string;
      recipientDeviceId?: number;
      deliveredAt: number;
    }
  | {
      type: 'messages_read';
      chatId: string;
      readBy: string;
      readAt: number;
    }
  | {
      type: 'disappearing_timer_changed';
      chatId: string;
      timer: number;
      changedBy: string;
    }
  | {
      type: 'typing_start';
      userId: string;
    }
  | {
      type: 'typing_stop';
      userId: string;
    }
  | {
      type: 'request_accepted' | 'request_rejected';
      chatId: string;
      changedBy: string;
    }
  | {
      type: 'call_state_changed';
      chatId: string;
      isGroup: boolean;
      activeCallId: string | null;
      activeCallMode: 'audio' | 'video' | null;
      activeCallIsGroup: boolean;
      activeCallParticipantCount: number;
      activeCallStartedAt: number | null;
      screenShareProfileId?: string | null;
    };
