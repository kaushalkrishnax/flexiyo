import { sql } from 'drizzle-orm';
import {
  type AnySQLiteColumn,
  check,
  foreignKey,
  index,
  integer,
  primaryKey,
  sqliteTable,
  text,
  unique,
  uniqueIndex,
} from 'drizzle-orm/sqlite-core';

export const users = sqliteTable(
  'users',
  {
    id: text('id').primaryKey(),
    passwordHash: text('password_hash').notNull(),
    email: text('email'),
    googleId: text('google_id'),
    recoveryEmail: text('recovery_email'),
    accountName: text('account_name'),
    dob: text('dob'),
    recoveryEmailVerified: integer('recovery_email_verified').notNull().default(0),
    passwordResetTokenHash: text('password_reset_token_hash'),
    passwordResetExpiresAt: integer('password_reset_expires_at'),
    dataResetScheduledAt: integer('data_reset_scheduled_at'),
    deletionScheduledAt: integer('deletion_scheduled_at'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    index('idx_users_data_reset').on(table.dataResetScheduledAt),
    index('idx_users_deletion').on(table.deletionScheduledAt),
    index('idx_users_email').on(table.email),
    index('idx_users_google_id').on(table.googleId),
    check('chk_users_recovery_email_verified', sql`${table.recoveryEmailVerified} IN (0, 1)`),
  ],
);

export const userProfiles = sqliteTable(
  'user_profiles',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    username: text('username').notNull(),
    name: text('name'),
    pronouns: text('pronouns'),
    bioWork: text('bio_work'),
    bioText: text('bio_text'),
    bioLinks: text('bio_links'),
    avatarUrl: text('avatar_url'),
    bannerUrl: text('banner_url'),
    postsCount: integer('posts_count').notNull().default(0),
    followersCount: integer('followers_count').notNull().default(0),
    followingCount: integer('following_count').notNull().default(0),
    basedIn: text('based_in'),
    profileNumber: integer('profile_number').notNull(),
    profileType: text('profile_type').notNull().default('user'),
    isPrivate: integer('is_private').notNull().default(0),
    deactivatedAt: integer('deactivated_at'),
    deletionScheduledAt: integer('deletion_scheduled_at'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_user_profiles_user_number').on(table.userId, table.profileNumber),
    index('idx_user_profiles_deletion').on(table.deletionScheduledAt),
    index('idx_user_profiles_user_id').on(table.userId, table.profileNumber),
    uniqueIndex('idx_user_profiles_username_nocase').on(sql`${table.username} COLLATE NOCASE`),
    check('chk_user_profiles_type', sql`${table.profileType} IN ('user', 'creator', 'business')`),
    check('chk_user_profiles_private', sql`${table.isPrivate} IN (0, 1)`),
    check('chk_user_profiles_number', sql`${table.profileNumber} >= 1`),
  ],
);

export const userSessions = sqliteTable(
  'user_sessions',
  {
    id: integer('id').primaryKey({ autoIncrement: true }),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    installationId: text('installation_id').notNull(),
    status: text('status').notNull().default('active'),
    role: text('role').notNull().default('companion'),
    deviceName: text('device_name'),
    platform: text('platform'),
    identityPublicKey: text('identity_public_key'),
    sessionDeviceHash: text('session_device_hash'),
    jti: text('jti'),
    unlockedVaultIds: text('unlocked_vault_ids').notNull().default('[]'),
    lastSeenAt: integer('last_seen_at'),
    revokedAt: integer('revoked_at'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_user_sessions_user_installation').on(table.userId, table.installationId),
    index('idx_user_sessions_hash').on(table.userId, table.sessionDeviceHash),
    index('idx_user_sessions_jti').on(table.jti),
    index('idx_user_sessions_last_seen').on(table.userId, table.role, table.status, table.lastSeenAt),
    index('idx_user_sessions_user_created').on(table.userId, table.createdAt),
    index('idx_user_sessions_user_status').on(table.userId, table.status),
    check('chk_user_sessions_status', sql`${table.status} IN ('active', 'pending', 'disabled', 'logged_out')`),
    check('chk_user_sessions_role', sql`${table.role} IN ('primary', 'companion')`),
  ],
);

export const userKeyVault = sqliteTable(
  'user_key_vault',
  {
    vaultId: text('vault_id').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    version: integer('version').notNull().default(1),
    encryptedMk: text('encrypted_mk').notNull(),
    salt: text('salt').notNull(),
    kdfAlgo: text('kdf_algo').notNull(),
    kdfParamsJson: text('kdf_params_json').notNull(),
    cipherAlgo: text('cipher_algo').notNull(),
    serverRecoveryEnabled: integer('server_recovery_enabled').notNull().default(0),
    recoveryBlob: text('recovery_blob'),
    recoverySalt: text('recovery_salt'),
    recoveryKdfAlgo: text('recovery_kdf_algo'),
    recoveryKdfParamsJson: text('recovery_kdf_params_json'),
    recoveryCipherAlgo: text('recovery_cipher_algo'),
    perUserPepperEnc: text('per_user_pepper_enc'),
    serverKekVersion: integer('server_kek_version'),
    recoveryUpdatedAt: integer('recovery_updated_at'),
    recoveryFailedAttempts: integer('recovery_failed_attempts').notNull().default(0),
    recoveryLockedUntil: integer('recovery_locked_until'),
    recoveryNeedsRewrap: integer('recovery_needs_rewrap').notNull().default(0),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
    purgedAt: integer('purged_at'),
  },
  (table) => [
    uniqueIndex('idx_user_key_vault_single_active')
      .on(table.userId)
      .where(sql`${table.purgedAt} IS NULL`),
    index('idx_user_key_vault_user_purged').on(table.userId, table.purgedAt, table.createdAt),
  ],
);

export const userIdentityKeys = sqliteTable(
  'user_identity_keys',
  {
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    vaultId: text('vault_id').notNull().unique().references(() => userKeyVault.vaultId, { onDelete: 'cascade' }),
    publicKey: text('public_key').notNull(),
    privateKeyEnvelope: text('private_key_envelope').notNull(),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [primaryKey({ columns: [table.userId, table.vaultId] })],
);

export const tokenRevocations = sqliteTable(
  'token_revocations',
  {
    jti: text('jti').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    expiresAt: integer('expires_at').notNull(),
  },
  (table) => [
    index('idx_token_revocations_expires').on(table.expiresAt),
    index('idx_token_revocations_user').on(table.userId),
  ],
);

export const emailVerificationCodes = sqliteTable(
  'email_verification_codes',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull().unique().references(() => users.id, { onDelete: 'cascade' }),
    email: text('email').notNull(),
    codeHash: text('code_hash').notNull(),
    expiresAt: integer('expires_at').notNull(),
    attempts: integer('attempts').notNull().default(0),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    dailyCount: integer('daily_count').notNull().default(0),
    windowStartedAt: integer('window_started_at').notNull().default(0),
  },
  (table) => [index('idx_email_codes_expiry').on(table.expiresAt)],
);

export const deviceProfileMounts = sqliteTable(
  'device_profile_mounts',
  {
    sessionId: integer('session_id').notNull().references(() => userSessions.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    mountedAt: integer('mounted_at').notNull(),
  },
  (table) => [
    primaryKey({ columns: [table.sessionId, table.profileId] }),
    index('idx_device_profile_mounts_profile').on(table.profileId),
  ],
);

export const chats = sqliteTable(
  'chats',
  {
    id: text('id').primaryKey(),
    profileAId: text('profile_a_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    profileBId: text('profile_b_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    initiatedByProfileId: text('initiated_by_profile_id').references(() => userProfiles.id, { onDelete: 'set null' }),
    disappearingTimer: integer('disappearing_timer').notNull().default(0),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    lastMessageAt: integer('last_message_at'),
    lastMessageSenderProfileId: text('last_message_sender_profile_id').references(() => userProfiles.id, {
      onDelete: 'set null',
    }),
    keyEpoch: integer('key_epoch').notNull().default(0),
    keyRotationRequired: integer('key_rotation_required').notNull().default(0),
    profileARestricted: integer('profile_a_restricted').notNull().default(0),
    profileBRestricted: integer('profile_b_restricted').notNull().default(0),
    activeCallId: text('active_call_id'),
    activeCallMode: text('active_call_mode'),
    activeCallIsGroup: integer('active_call_is_group').notNull().default(0),
    activeCallParticipantCount: integer('active_call_participant_count').notNull().default(0),
    activeCallStartedAt: integer('active_call_started_at'),
  },
  (table) => [
    unique('uq_chats_profiles').on(table.profileAId, table.profileBId),
    index('idx_chats_last_message').on(table.lastMessageAt),
    index('idx_chats_profile_a').on(table.profileAId),
    index('idx_chats_profile_b').on(table.profileBId),
    index('idx_chats_active_call').on(table.activeCallId),
    check('chk_chats_distinct_profiles', sql`${table.profileAId} <> ${table.profileBId}`),
    check('chk_chats_profile_a_restricted', sql`${table.profileARestricted} IN (0, 1)`),
    check('chk_chats_profile_b_restricted', sql`${table.profileBRestricted} IN (0, 1)`),
    check('chk_chats_active_call_mode', sql`${table.activeCallMode} IN ('audio', 'video')`),
    check('chk_chats_active_call_is_group', sql`${table.activeCallIsGroup} IN (0, 1)`),
  ],
);

export const chatUserState = sqliteTable(
  'chat_user_state',
  {
    chatId: text('chat_id').notNull().references(() => chats.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    unreadCount: integer('unread_count').notNull().default(0),
    lastReadAt: integer('last_read_at'),
    peerSeenAt: integer('peer_seen_at'),
    activeCallId: text('active_call_id'),
    activeCallMode: text('active_call_mode'),
    activeCallIsGroup: integer('active_call_is_group').notNull().default(0),
    activeCallParticipantCount: integer('active_call_participant_count').notNull().default(0),
    activeCallStartedAt: integer('active_call_started_at'),
  },
  (table) => [
    primaryKey({ columns: [table.chatId, table.profileId] }),
    index('idx_chat_user_state_profile').on(table.profileId, table.chatId),
    check('chk_chat_user_state_active_call_mode', sql`${table.activeCallMode} IN ('audio', 'video')`),
    check('chk_chat_user_state_active_call_is_group', sql`${table.activeCallIsGroup} IN (0, 1)`),
  ],
);

export const chatKeyEpochs = sqliteTable(
  'chat_key_epochs',
  {
    chatId: text('chat_id').notNull().references(() => chats.id, { onDelete: 'cascade' }),
    epoch: integer('epoch').notNull(),
    createdByDeviceId: integer('created_by_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    primaryKey({ columns: [table.chatId, table.epoch] }),
    index('idx_key_epochs_chat').on(table.chatId, table.epoch),
    check('chk_chat_key_epochs_positive', sql`${table.epoch} > 0`),
  ],
);

export const legacyChatKeyEnvelopes = sqliteTable(
  'legacy_chat_key_envelopes',
  {
    id: text('id').primaryKey(),
    chatId: text('chat_id').notNull(),
    epoch: integer('epoch').notNull(),
    recipientDeviceId: integer('recipient_device_id')
      .notNull()
      .references(() => userSessions.id, { onDelete: 'cascade' }),
    senderDeviceId: integer('sender_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    ephemeralPublicKey: text('ephemeral_public_key').notNull(),
    nonce: text('nonce').notNull(),
    ciphertext: text('ciphertext').notNull(),
    mac: text('mac').notNull(),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_legacy_chat_key_envelopes_recipient').on(table.chatId, table.epoch, table.recipientDeviceId),
    foreignKey({
      columns: [table.chatId, table.epoch],
      foreignColumns: [chatKeyEpochs.chatId, chatKeyEpochs.epoch],
    }).onDelete('cascade'),
    index('idx_key_envelopes_recipient').on(table.recipientDeviceId, table.chatId, table.epoch),
  ],
);

export const messages = sqliteTable(
  'messages',
  {
    id: text('id').primaryKey(),
    chatId: text('chat_id').notNull().references(() => chats.id, { onDelete: 'cascade' }),
    senderProfileId: text('sender_profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    type: text('type').notNull().default('signal'),
    replyToId: text('reply_to_id').references((): AnySQLiteColumn => messages.id, { onDelete: 'set null' }),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    expiresAt: integer('expires_at'),
    effectId: text('effect_id'),
    senderDeviceId: integer('sender_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    ciphertext: text('ciphertext'),
    nonce: text('nonce'),
    authTag: text('auth_tag'),
    keyEpoch: integer('key_epoch'),
    vaultId: text('vault_id'),
    deliveredAt: integer('delivered_at'),
    readAt: integer('read_at'),
    isForwarded: integer('is_forwarded').notNull().default(0),
    isPinned: integer('is_pinned').notNull().default(0),
    reaction: text('reaction'),
  },
  (table) => [
    index('idx_messages_chat_active_latest').on(table.chatId, table.createdAt, table.id),
    index('idx_messages_chat_sender_read').on(table.chatId, table.senderProfileId, table.readAt),
    index('idx_messages_chat_pinned').on(table.chatId, table.isPinned),
    check('chk_messages_type', sql`${table.type} IN ('signal', 'prekey', 'system')`),
    check('chk_messages_is_forwarded', sql`${table.isForwarded} IN (0, 1)`),
    check('chk_messages_is_pinned', sql`${table.isPinned} IN (0, 1)`),
  ],
);

export const chatKeyEnvelopes = sqliteTable(
  'chat_key_envelopes',
  {
    id: text('id').primaryKey(),
    chatId: text('chat_id').notNull(),
    epoch: integer('epoch').notNull(),
    recipientUserId: text('recipient_user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    senderDeviceId: integer('sender_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    ephemeralPublicKey: text('ephemeral_public_key').notNull(),
    nonce: text('nonce').notNull(),
    ciphertext: text('ciphertext').notNull(),
    mac: text('mac').notNull(),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_chat_key_envelopes_recipient').on(table.chatId, table.epoch, table.recipientUserId),
    foreignKey({
      columns: [table.chatId, table.epoch],
      foreignColumns: [chatKeyEpochs.chatId, chatKeyEpochs.epoch],
    }).onDelete('cascade'),
    index('idx_chat_key_envelopes_recipient').on(table.recipientUserId, table.chatId, table.epoch),
    index('idx_chat_key_envelopes_chat_epoch').on(table.chatId, table.epoch, table.recipientUserId),
  ],
);

export const messageReactions = sqliteTable(
  'message_reactions',
  {
    id: text('id').primaryKey(),
    messageId: text('message_id').notNull().references(() => messages.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    emoji: text('emoji').notNull(),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_message_reactions_message_profile').on(table.messageId, table.profileId),
    index('idx_reactions_message').on(table.messageId),
    index('idx_reactions_profile').on(table.profileId),
  ],
);

export const media = sqliteTable(
  'media',
  {
    id: text('id').primaryKey(),
    chatId: text('chat_id').notNull().references(() => chats.id, { onDelete: 'cascade' }),
    senderProfileId: text('sender_profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    kind: text('kind').notNull(),
    viewPolicy: text('view_policy').notNull().default('unlimited'),
    size: integer('size').notNull(),
    mimeType: text('mime_type'),
    r2Key: text('r2_key').notNull().unique(),
    durationMs: integer('duration_ms'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    expiresAt: integer('expires_at').notNull(),
    consumed: integer('consumed').notNull().default(0),
    attached: integer('attached').notNull().default(0),
  },
  (table) => [
    index('idx_media_attached').on(table.attached),
    index('idx_media_chat').on(table.chatId),
    index('idx_media_expires').on(table.expiresAt),
    check('chk_media_kind', sql`${table.kind} IN ('image', 'voice')`),
    check('chk_media_view_policy', sql`${table.viewPolicy} IN ('once', 'twice', 'unlimited')`),
    check('chk_media_size', sql`${table.size} > 0`),
    check('chk_media_consumed', sql`${table.consumed} IN (0, 1)`),
    check('chk_media_attached', sql`${table.attached} IN (0, 1)`),
  ],
);

export const mediaViews = sqliteTable(
  'media_views',
  {
    mediaId: text('media_id').notNull().references(() => media.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    count: integer('count').notNull().default(1),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    primaryKey({ columns: [table.mediaId, table.profileId] }),
    index('idx_media_views_media').on(table.mediaId),
  ],
);

export const followers = sqliteTable(
  'followers',
  {
    followerProfileId: text('follower_profile_id')
      .notNull()
      .references(() => userProfiles.id, { onDelete: 'cascade' }),
    followingProfileId: text('following_profile_id')
      .notNull()
      .references(() => userProfiles.id, { onDelete: 'cascade' }),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    primaryKey({ columns: [table.followerProfileId, table.followingProfileId] }),
    index('idx_followers_following_profile_id').on(table.followingProfileId, table.createdAt),
    check('chk_followers_distinct', sql`${table.followerProfileId} != ${table.followingProfileId}`),
  ],
);

export const closeFriends = sqliteTable(
  'close_friends',
  {
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    friendProfileId: text('friend_profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    createdAt: integer('created_at').notNull(),
  },
  (table) => [
    primaryKey({ columns: [table.profileId, table.friendProfileId] }),
    index('idx_close_friends_friend').on(table.friendProfileId, table.profileId),
  ],
);

export const pendingRequests = sqliteTable(
  'pending_requests',
  {
    id: text('id').primaryKey(),
    senderId: text('sender_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    receiverId: text('receiver_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    type: text('type').notNull(),
    content: text('content'),
    isApproved: integer('is_approved').notNull().default(0),
    isDeclined: integer('is_declined').notNull().default(0),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_pending_requests_pair_type').on(table.senderId, table.receiverId, table.type),
    index('idx_pending_requests_receiver').on(table.receiverId, table.type, table.isDeclined, table.createdAt),
    index('idx_pending_requests_sender').on(table.senderId, table.type),
    check('chk_pending_requests_type', sql`${table.type} IN ('message', 'follow')`),
    check('chk_pending_requests_approved', sql`${table.isApproved} IN (0, 1)`),
    check('chk_pending_requests_declined', sql`${table.isDeclined} IN (0, 1)`),
    check('chk_pending_requests_distinct', sql`${table.senderId} <> ${table.receiverId}`),
  ],
);

export const userBlocks = sqliteTable(
  'user_blocks',
  {
    id: text('id').primaryKey(),
    blockerId: text('blocker_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    blockedId: text('blocked_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_user_blocks_pair').on(table.blockerId, table.blockedId),
    index('idx_user_blocks_blocked').on(table.blockedId),
    index('idx_user_blocks_blocker').on(table.blockerId),
    check('chk_user_blocks_distinct', sql`${table.blockerId} <> ${table.blockedId}`),
  ],
);

export const userLimits = sqliteTable(
  'user_limits',
  {
    scope: text('scope').notNull(),
    userId: text('user_id').notNull(),
    period: text('period').notNull(),
    used: integer('used').notNull().default(0),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    primaryKey({ columns: [table.scope, table.userId, table.period] }),
    index('idx_user_limits_scope_period').on(table.scope, table.period),
    index('idx_user_limits_updated_at').on(table.updatedAt),
  ],
);

export const pushTokens = sqliteTable(
  'push_tokens',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    token: text('token').notNull().unique(),
    platform: text('platform').notNull().default('android'),
    sessionId: integer('session_id').references(() => userSessions.id, { onDelete: 'cascade' }),
    pushRecieve: text('push_recieve').notNull().default('everyone'),
    pushShowContent: text('push_show_content').notNull().default('everyone'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    index('idx_push_tokens_session_id').on(table.sessionId),
    index('idx_push_tokens_user_id').on(table.userId),
    check('chk_push_tokens_platform', sql`${table.platform} IN ('android', 'ios', 'web')`),
    check('chk_push_tokens_recieve', sql`${table.pushRecieve} IN ('everyone', 'followers', 'disabled')`),
    check('chk_push_tokens_show_content', sql`${table.pushShowContent} IN ('everyone', 'followers', 'disabled')`),
  ],
);

export const pairingSessions = sqliteTable(
  'pairing_sessions',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    initiatorDeviceId: integer('initiator_device_id')
      .notNull()
      .references(() => userSessions.id, { onDelete: 'cascade' }),
    initiatorEphemeralPublic: text('initiator_ephemeral_public').notNull(),
    status: text('status').notNull().default('pending'),
    joinedInstallationId: text('joined_installation_id'),
    joinedIdentityPublic: text('joined_identity_public'),
    joinedEphemeralPublic: text('joined_ephemeral_public'),
    joinedNonce: text('joined_nonce'),
    joinedCiphertext: text('joined_ciphertext'),
    joinedMac: text('joined_mac'),
    approvedDeviceId: integer('approved_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    expiresAt: integer('expires_at').notNull(),
    approvedAt: integer('approved_at'),
  },
  (table) => [
    index('idx_pairing_expires').on(table.expiresAt),
    index('idx_pairing_user_status').on(table.userId, table.status),
    check('chk_pairing_sessions_status', sql`${table.status} IN ('pending', 'joined', 'approved', 'cancelled', 'expired')`),
  ],
);

export const pairingTokens = sqliteTable(
  'pairing_tokens',
  {
    id: text('id').primaryKey(),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    initiatorDeviceId: integer('initiator_device_id')
      .notNull()
      .references(() => userSessions.id, { onDelete: 'cascade' }),
    manualCode: text('manual_code').notNull().unique(),
    encryptedKeyBundle: text('encrypted_key_bundle').notNull(),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    expiresAt: integer('expires_at').notNull(),
    claimedAt: integer('claimed_at'),
  },
  (table) => [index('idx_pairing_tokens_expires').on(table.expiresAt)],
);

export const companionPairingRequests = sqliteTable(
  'companion_pairing_requests',
  {
    id: text('id').primaryKey(),
    manualCode: text('manual_code').notNull().unique(),
    status: text('status').notNull().default('pending'),
    installationId: text('installation_id').notNull(),
    identityPublicKey: text('identity_public_key').notNull(),
    ephemeralPublicKey: text('ephemeral_public_key').notNull(),
    deviceName: text('device_name'),
    platform: text('platform'),
    userId: text('user_id').references(() => users.id, { onDelete: 'cascade' }),
    approverDeviceId: integer('approver_device_id'),
    approverEphemeralPublic: text('approver_ephemeral_public'),
    approvedDeviceId: integer('approved_device_id'),
    encryptedSessionNonce: text('encrypted_session_nonce'),
    encryptedSessionCiphertext: text('encrypted_session_ciphertext'),
    encryptedSessionMac: text('encrypted_session_mac'),
    historyR2Key: text('history_r2_key'),
    historyUploadedAt: integer('history_uploaded_at'),
    createdAt: integer('created_at').notNull(),
    expiresAt: integer('expires_at').notNull(),
    approvedAt: integer('approved_at'),
    claimedAt: integer('claimed_at'),
  },
  (table) => [
    index('idx_companion_pairing_code').on(table.manualCode, table.status),
    index('idx_companion_pairing_expires').on(table.expiresAt),
    check(
      'chk_companion_pairing_status',
      sql`${table.status} IN ('pending', 'approved', 'claimed', 'cancelled', 'expired')`,
    ),
  ],
);

export const flicks = sqliteTable(
  'flicks',
  {
    id: text('id').primaryKey(),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    cameraView: text('camera_view').notNull(),
    caption: text('caption'),
    flickUrl: text('flick_url').notNull(),
    scope: text('scope').notNull().default('friends'),
    encryptionVersion: integer('encryption_version').notNull().default(1),
    keyEpoch: integer('key_epoch').notNull().default(0),
    mediaNonce: text('media_nonce'),
    mediaAuthTag: text('media_auth_tag'),
    captionCiphertext: text('caption_ciphertext'),
    captionNonce: text('caption_nonce'),
    captionAuthTag: text('caption_auth_tag'),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull(),
  },
  (table) => [
    index('idx_flicks_profile_created').on(table.profileId, table.createdAt),
    check('chk_flicks_camera_view', sql`${table.cameraView} IN ('rear', 'front')`),
    check('chk_flicks_scope', sql`${table.scope} IN ('friends', 'close_friends')`),
    check('chk_flicks_caption_len', sql`${table.caption} IS NULL OR length(${table.caption}) <= 100`),
  ],
);

export const flickViews = sqliteTable(
  'flick_views',
  {
    id: text('id').primaryKey(),
    flickId: text('flick_id').notNull().references(() => flicks.id, { onDelete: 'cascade' }),
    viewerId: text('viewer_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    viewerReaction: text('viewer_reaction'),
    viewedAt: integer('viewed_at').notNull(),
  },
  (table) => [uniqueIndex('idx_flick_views_flick_viewer').on(table.flickId, table.viewerId)],
);

export const privateFeedKeys = sqliteTable(
  'private_feed_keys',
  {
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    scope: text('scope').notNull().default('friends'),
    currentEpoch: integer('current_epoch').notNull().default(1),
    updatedAt: integer('updated_at').notNull(),
  },
  (table) => [
    primaryKey({ columns: [table.profileId, table.scope] }),
    check('chk_private_feed_keys_scope', sql`${table.scope} IN ('friends', 'close_friends')`),
  ],
);

export const privateFeedKeyEnvelopes = sqliteTable(
  'private_feed_key_envelopes',
  {
    id: integer('id').primaryKey({ autoIncrement: true }),
    ownerProfileId: text('owner_profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    scope: text('scope').notNull().default('friends'),
    epoch: integer('epoch').notNull(),
    recipientDeviceId: integer('recipient_device_id').notNull(),
    senderDeviceId: integer('sender_device_id').notNull(),
    ephemeralPublicKey: text('ephemeral_public_key').notNull(),
    nonce: text('nonce').notNull(),
    ciphertext: text('ciphertext').notNull(),
    mac: text('mac').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (table) => [
    unique('uq_private_feed_key_envelopes').on(
      table.ownerProfileId,
      table.scope,
      table.epoch,
      table.recipientDeviceId,
    ),
    index('idx_private_feed_key_envelopes_device_owner_epoch').on(
      table.recipientDeviceId,
      table.ownerProfileId,
      table.scope,
      table.epoch,
    ),
    check('chk_private_feed_key_envelopes_scope', sql`${table.scope} IN ('friends', 'close_friends')`),
  ],
);

export const stickerCutouts = sqliteTable(
  'sticker_cutouts',
  {
    id: text('id').primaryKey(),
    creatorId: text('creator_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    title: text('title').notNull(),
    cutoutUrl: text('cutout_url').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (table) => [index('idx_sticker_cutouts_creator').on(table.creatorId, table.createdAt)],
);

export const p2pTransferStates = sqliteTable(
  'p2p_transfer_states',
  {
    messageId: text('message_id').notNull().references(() => messages.id, { onDelete: 'cascade' }),
    userId: text('user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    transferId: text('transfer_id').notNull(),
    status: text('status').notNull(),
    updatedAt: integer('updated_at').notNull(),
    metaJson: text('meta_json'),
  },
  (table) => [
    primaryKey({ columns: [table.messageId, table.userId] }),
    index('idx_p2p_transfer_states_transfer').on(table.transferId),
  ],
);

export const groups = sqliteTable(
  'groups',
  {
    id: text('id').primaryKey(),
    ownerProfileId: text('owner_profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    name: text('name').notNull(),
    description: text('description'),
    avatarUrl: text('avatar_url'),
    inviteCode: text('invite_code').notNull().unique(),
    requireApproval: integer('require_approval').notNull().default(0),
    disappearingTimer: integer('disappearing_timer').notNull().default(0),
    keyEpoch: integer('key_epoch').notNull().default(0),
    keyRotationRequired: integer('key_rotation_required').notNull().default(0),
    lastMessageSenderProfileId: text('last_message_sender_profile_id').references(() => userProfiles.id, {
      onDelete: 'set null',
    }),
    lastMessageAt: integer('last_message_at'),
    activeCallId: text('active_call_id'),
    activeCallMode: text('active_call_mode'),
    activeCallIsGroup: integer('active_call_is_group').notNull().default(0),
    activeCallParticipantCount: integer('active_call_participant_count').notNull().default(0),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
    activeCallStartedAt: integer('active_call_started_at'),
  },
  (table) => [
    index('idx_groups_owner').on(table.ownerProfileId),
    index('idx_groups_last_message').on(table.lastMessageAt),
    index('idx_groups_active_call').on(table.activeCallId),
    check('chk_groups_require_approval', sql`${table.requireApproval} IN (0, 1)`),
    check('chk_groups_key_rotation_required', sql`${table.keyRotationRequired} IN (0, 1)`),
    check('chk_groups_active_call_mode', sql`${table.activeCallMode} IN ('audio', 'video')`),
    check('chk_groups_active_call_is_group', sql`${table.activeCallIsGroup} IN (0, 1)`),
  ],
);

export const groupMembers = sqliteTable(
  'group_members',
  {
    id: text('id').primaryKey(),
    groupId: text('group_id').notNull().references(() => groups.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    role: text('role').notNull().default('rookie'),
    status: text('status').notNull().default('active'),
    nickname: text('nickname'),
    nicknameEditOpen: integer('nickname_edit_open').notNull().default(1),
    joinedAt: integer('joined_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_group_members_group_profile').on(table.groupId, table.profileId),
    index('idx_group_members_group_status').on(table.groupId, table.status),
    index('idx_group_members_profile_status').on(table.profileId, table.status),
    check('chk_group_members_role', sql`${table.role} IN ('admin', 'staff', 'regular', 'rookie')`),
    check('chk_group_members_status', sql`${table.status} IN ('pending', 'active', 'rejected', 'banned')`),
    check('chk_group_members_nickname_edit_open', sql`${table.nicknameEditOpen} IN (0, 1)`),
  ],
);

export const groupUserState = sqliteTable(
  'group_user_state',
  {
    groupId: text('group_id').notNull().references(() => groups.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    unreadCount: integer('unread_count').notNull().default(0),
    readReceiptsEnabled: integer('read_receipts_enabled').notNull().default(1),
    typingIndicatorEnabled: integer('typing_indicator_enabled').notNull().default(1),
    isMuted: integer('is_muted').notNull().default(0),
    isRestricted: integer('is_restricted').notNull().default(0),
    isBlocked: integer('is_blocked').notNull().default(0),
    lastReadAt: integer('last_read_at'),
    peerSeenAt: integer('peer_seen_at'),
    activeCallId: text('active_call_id'),
    activeCallMode: text('active_call_mode'),
    activeCallIsGroup: integer('active_call_is_group').notNull().default(0),
    activeCallParticipantCount: integer('active_call_participant_count').notNull().default(0),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
    activeCallStartedAt: integer('active_call_started_at'),
  },
  (table) => [
    primaryKey({ columns: [table.groupId, table.profileId] }),
    index('idx_group_user_state_profile').on(table.profileId, table.groupId),
    check('chk_group_user_state_read_receipts', sql`${table.readReceiptsEnabled} IN (0, 1)`),
    check('chk_group_user_state_typing_indicator', sql`${table.typingIndicatorEnabled} IN (0, 1)`),
    check('chk_group_user_state_muted', sql`${table.isMuted} IN (0, 1)`),
    check('chk_group_user_state_restricted', sql`${table.isRestricted} IN (0, 1)`),
    check('chk_group_user_state_blocked', sql`${table.isBlocked} IN (0, 1)`),
    check('chk_group_user_state_active_call_mode', sql`${table.activeCallMode} IN ('audio', 'video')`),
    check('chk_group_user_state_active_call_is_group', sql`${table.activeCallIsGroup} IN (0, 1)`),
  ],
);

export const calls = sqliteTable(
  'calls',
  {
    id: text('id').primaryKey(),
    originChatId: text('origin_chat_id').notNull(),
    originType: text('origin_type').notNull(),
    createdByProfileId: text('created_by_profile_id')
      .notNull()
      .references(() => userProfiles.id, { onDelete: 'cascade' }),
    mode: text('mode').notNull(),
    isGroupCall: integer('is_group_call').notNull().default(0),
    transport: text('transport').notNull().default('p2p'),
    status: text('status').notNull().default('active'),
    screenShareProfileId: text('screen_share_profile_id').references(() => userProfiles.id, {
      onDelete: 'set null',
    }),
    participantCount: integer('participant_count').notNull().default(0),
    startedAt: integer('started_at').notNull().default(sql`(unixepoch())`),
    endedAt: integer('ended_at'),
  },
  (table) => [
    index('idx_calls_origin_status').on(table.originChatId, table.status),
    index('idx_calls_status').on(table.status, table.startedAt),
    check('chk_calls_origin_type', sql`${table.originType} IN ('chat', 'group')`),
    check('chk_calls_mode', sql`${table.mode} IN ('audio', 'video')`),
    check('chk_calls_is_group_call', sql`${table.isGroupCall} IN (0, 1)`),
    check('chk_calls_transport', sql`${table.transport} IN ('p2p', 'sfu', 'agora')`),
    check('chk_calls_status', sql`${table.status} IN ('active', 'ended')`),
  ],
);

export const callParticipants = sqliteTable(
  'call_participants',
  {
    callId: text('call_id')
      .notNull()
      .references(() => calls.id, { onDelete: 'cascade' }),
    profileId: text('profile_id')
      .notNull()
      .references(() => userProfiles.id, { onDelete: 'cascade' }),
    invitedByProfileId: text('invited_by_profile_id').references(() => userProfiles.id, {
      onDelete: 'set null',
    }),
    inviteChatId: text('invite_chat_id'),
    state: text('state').notNull(),
    joinedAt: integer('joined_at'),
    leftAt: integer('left_at'),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    primaryKey({ columns: [table.callId, table.profileId] }),
    index('idx_call_participants_profile').on(table.profileId, table.state),
    check(
      'chk_call_participants_state',
      sql`${table.state} IN ('ringing', 'joined', 'declined', 'left', 'cancelled')`,
    ),
  ],
);

export const groupMessages = sqliteTable(
  'group_messages',
  {
    id: text('id').primaryKey(),
    groupId: text('group_id').notNull().references(() => groups.id, { onDelete: 'cascade' }),
    senderProfileId: text('sender_profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    senderDeviceId: integer('sender_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    type: text('type').notNull().default('signal'),
    replyToId: text('reply_to_id').references((): AnySQLiteColumn => groupMessages.id, { onDelete: 'set null' }),
    effectId: text('effect_id'),
    ciphertext: text('ciphertext'),
    nonce: text('nonce'),
    authTag: text('auth_tag'),
    keyEpoch: integer('key_epoch'),
    vaultId: text('vault_id'),
    isForwarded: integer('is_forwarded').notNull().default(0),
    isPinned: integer('is_pinned').notNull().default(0),
    reaction: text('reaction'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    expiresAt: integer('expires_at'),
  },
  (table) => [
    index('idx_group_messages_group_latest').on(table.groupId, table.createdAt, table.id),
    index('idx_group_messages_group_pinned').on(table.groupId, table.isPinned),
    check('chk_group_messages_type', sql`${table.type} IN ('signal', 'prekey', 'system')`),
    check('chk_group_messages_is_forwarded', sql`${table.isForwarded} IN (0, 1)`),
    check('chk_group_messages_is_pinned', sql`${table.isPinned} IN (0, 1)`),
  ],
);

export const groupMessageReactions = sqliteTable(
  'group_message_reactions',
  {
    id: text('id').primaryKey(),
    messageId: text('message_id').notNull().references(() => groupMessages.id, { onDelete: 'cascade' }),
    profileId: text('profile_id').notNull().references(() => userProfiles.id, { onDelete: 'cascade' }),
    emoji: text('emoji').notNull(),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
    updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_group_reactions_message_profile').on(table.messageId, table.profileId),
    index('idx_group_reactions_message').on(table.messageId),
    index('idx_group_reactions_profile').on(table.profileId),
  ],
);

export const groupSettings = sqliteTable('group_settings', {
  groupId: text('group_id').primaryKey().references(() => groups.id, { onDelete: 'cascade' }),
  settings: text('settings').notNull().default('{}'),
  updatedAt: integer('updated_at').notNull().default(sql`(unixepoch())`),
});

export const groupKeyEpochs = sqliteTable(
  'group_key_epochs',
  {
    groupId: text('group_id').notNull().references(() => groups.id, { onDelete: 'cascade' }),
    epoch: integer('epoch').notNull(),
    createdByDeviceId: integer('created_by_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    primaryKey({ columns: [table.groupId, table.epoch] }),
    index('idx_group_key_epochs_group').on(table.groupId, table.epoch),
    check('chk_group_key_epochs_positive', sql`${table.epoch} > 0`),
  ],
);

export const legacyGroupKeyEnvelopes = sqliteTable(
  'legacy_group_key_envelopes',
  {
    id: text('id').primaryKey(),
    groupId: text('group_id').notNull(),
    epoch: integer('epoch').notNull(),
    recipientDeviceId: integer('recipient_device_id')
      .notNull()
      .references(() => userSessions.id, { onDelete: 'cascade' }),
    senderDeviceId: integer('sender_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    ephemeralPublicKey: text('ephemeral_public_key').notNull(),
    nonce: text('nonce').notNull(),
    ciphertext: text('ciphertext').notNull(),
    mac: text('mac').notNull(),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_legacy_group_key_envelopes_recipient').on(table.groupId, table.epoch, table.recipientDeviceId),
    foreignKey({
      columns: [table.groupId, table.epoch],
      foreignColumns: [groupKeyEpochs.groupId, groupKeyEpochs.epoch],
    }).onDelete('cascade'),
    index('idx_group_key_envelopes_recipient').on(table.recipientDeviceId, table.groupId, table.epoch),
    index('idx_group_key_envelopes_group_epoch').on(table.groupId, table.epoch, table.recipientDeviceId),
  ],
);

export const groupKeyEnvelopes = sqliteTable(
  'group_key_envelopes',
  {
    id: text('id').primaryKey(),
    groupId: text('group_id').notNull(),
    epoch: integer('epoch').notNull(),
    recipientUserId: text('recipient_user_id').notNull().references(() => users.id, { onDelete: 'cascade' }),
    senderDeviceId: integer('sender_device_id').references(() => userSessions.id, { onDelete: 'set null' }),
    ephemeralPublicKey: text('ephemeral_public_key').notNull(),
    nonce: text('nonce').notNull(),
    ciphertext: text('ciphertext').notNull(),
    mac: text('mac').notNull(),
    vaultId: text('vault_id'),
    createdAt: integer('created_at').notNull().default(sql`(unixepoch())`),
  },
  (table) => [
    unique('uq_group_key_envelopes_recipient').on(table.groupId, table.epoch, table.recipientUserId),
    foreignKey({
      columns: [table.groupId, table.epoch],
      foreignColumns: [groupKeyEpochs.groupId, groupKeyEpochs.epoch],
    }).onDelete('cascade'),
    index('idx_group_key_envelopes_recipient').on(table.recipientUserId, table.groupId, table.epoch),
    index('idx_group_key_envelopes_group_epoch').on(table.groupId, table.epoch, table.recipientUserId),
  ],
);
export const workerMeta = sqliteTable('worker_meta', {
  key: text('key').primaryKey(),
  value: text('value').notNull(),
});
