import type { SqlDatabase } from '../core/db.js';

export const TURSO_INDEX_STATEMENTS: readonly string[] = [
  'CREATE INDEX IF NOT EXISTS idx_users_email ON users(email)',
  'CREATE INDEX IF NOT EXISTS idx_users_google_id ON users(google_id)',
  'CREATE INDEX IF NOT EXISTS idx_user_profiles_user_id ON user_profiles(user_id, profile_number)',
  'CREATE INDEX IF NOT EXISTS idx_user_sessions_user_status ON user_sessions(user_id, status)',
  'CREATE INDEX IF NOT EXISTS idx_user_sessions_jti ON user_sessions(jti)',
  'CREATE INDEX IF NOT EXISTS idx_token_revocations_user ON token_revocations(user_id)',
  'CREATE INDEX IF NOT EXISTS idx_chats_profile_a_last_msg ON chats(profile_a_id, last_message_at DESC, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_chats_profile_b_last_msg ON chats(profile_b_id, last_message_at DESC, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_messages_chat_active_latest ON messages(chat_id, created_at DESC, id DESC)',
  'CREATE INDEX IF NOT EXISTS idx_messages_chat_sender_read ON messages(chat_id, sender_profile_id, read_at)',
  'CREATE INDEX IF NOT EXISTS idx_messages_expires_active ON messages(expires_at) WHERE expires_at IS NOT NULL',
  'CREATE INDEX IF NOT EXISTS idx_message_reactions_message ON message_reactions(message_id)',
  'CREATE INDEX IF NOT EXISTS idx_media_chat_id ON media(chat_id)',
  'CREATE INDEX IF NOT EXISTS idx_media_views_media ON media_views(media_id)',
  'CREATE INDEX IF NOT EXISTS idx_chat_user_state_profile ON chat_user_state(profile_id, chat_id)',
  'CREATE INDEX IF NOT EXISTS idx_legacy_chat_envelopes_chat_epoch_recipient ON legacy_chat_key_envelopes(chat_id, epoch, recipient_device_id)',
  'CREATE INDEX IF NOT EXISTS idx_legacy_chat_envelopes_recipient ON legacy_chat_key_envelopes(recipient_device_id)',
  'CREATE INDEX IF NOT EXISTS idx_chat_key_envelopes_recipient ON chat_key_envelopes(recipient_user_id, chat_id, epoch)',
  'CREATE INDEX IF NOT EXISTS idx_chat_key_envelopes_chat_epoch ON chat_key_envelopes(chat_id, epoch, recipient_user_id)',
  'CREATE INDEX IF NOT EXISTS idx_key_epochs_chat ON chat_key_epochs(chat_id, epoch)',
  'CREATE INDEX IF NOT EXISTS idx_groups_owner ON groups(owner_profile_id)',
  'CREATE INDEX IF NOT EXISTS idx_groups_last_message ON groups(last_message_at)',
  'CREATE INDEX IF NOT EXISTS idx_group_members_group_status ON group_members(group_id, status)',
  'CREATE INDEX IF NOT EXISTS idx_group_members_profile_status ON group_members(profile_id, status)',
  'CREATE INDEX IF NOT EXISTS idx_group_user_state_profile ON group_user_state(profile_id, group_id)',
  'CREATE INDEX IF NOT EXISTS idx_group_messages_group_latest ON group_messages(group_id, created_at DESC, id DESC)',
  'CREATE INDEX IF NOT EXISTS idx_group_messages_group_pinned ON group_messages(group_id, is_pinned)',
  'CREATE INDEX IF NOT EXISTS idx_group_messages_expires_active ON group_messages(expires_at) WHERE expires_at IS NOT NULL',
  'CREATE INDEX IF NOT EXISTS idx_group_reactions_message ON group_message_reactions(message_id)',
  'CREATE INDEX IF NOT EXISTS idx_group_reactions_profile ON group_message_reactions(profile_id)',
  'CREATE INDEX IF NOT EXISTS idx_group_key_epochs_group ON group_key_epochs(group_id, epoch)',
  'CREATE INDEX IF NOT EXISTS idx_legacy_group_envelopes_recipient ON legacy_group_key_envelopes(recipient_device_id, group_id, epoch)',
  'CREATE INDEX IF NOT EXISTS idx_legacy_group_envelopes_group_epoch ON legacy_group_key_envelopes(group_id, epoch, recipient_device_id)',
  'CREATE INDEX IF NOT EXISTS idx_group_key_envelopes_recipient ON group_key_envelopes(recipient_user_id, group_id, epoch)',
  'CREATE INDEX IF NOT EXISTS idx_group_key_envelopes_group_epoch ON group_key_envelopes(group_id, epoch, recipient_user_id)',
  'CREATE INDEX IF NOT EXISTS idx_followers_follower_profile ON followers(follower_profile_id, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_followers_following_profile ON followers(following_profile_id, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_pending_requests_receiver ON pending_requests(receiver_id, type, is_declined, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_pending_requests_receiver_open ON pending_requests(receiver_id, created_at DESC) WHERE is_declined = 0 AND is_approved = 0',
  'CREATE INDEX IF NOT EXISTS idx_pending_requests_sender ON pending_requests(sender_id, type)',
  'CREATE INDEX IF NOT EXISTS idx_push_tokens_user_id ON push_tokens(user_id)',
  'CREATE INDEX IF NOT EXISTS idx_sticker_cutouts_creator_created ON sticker_cutouts(creator_id, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_user_blocks_blocker ON user_blocks(blocker_id, blocked_id)',
  'CREATE INDEX IF NOT EXISTS idx_user_blocks_blocked ON user_blocks(blocked_id, blocker_id)',
  'CREATE INDEX IF NOT EXISTS idx_user_wrapped_keys_user_scope_created ON user_wrapped_keys(user_id, scope_type, created_at)',
  'CREATE INDEX IF NOT EXISTS idx_user_wrapped_keys_user_created_id ON user_wrapped_keys(user_id, created_at ASC, id ASC)',
  'CREATE INDEX IF NOT EXISTS idx_flicks_created_at ON flicks(created_at ASC)',
  'CREATE INDEX IF NOT EXISTS idx_flicks_profile_created ON flicks(profile_id, created_at DESC)',
  'CREATE INDEX IF NOT EXISTS idx_flick_views_reactions ON flick_views(flick_id, viewed_at DESC) WHERE viewer_reaction IS NOT NULL',
  'CREATE INDEX IF NOT EXISTS idx_account_reset_jobs_status_reset_lock ON account_reset_jobs(status, reset_at, locked_until)',
  'CREATE INDEX IF NOT EXISTS idx_account_reset_jobs_user_status ON account_reset_jobs(user_id, status)',
  'CREATE INDEX IF NOT EXISTS idx_data_export_jobs_status_lock_updated ON data_export_jobs(status, locked_until, updated_at)',
  'CREATE INDEX IF NOT EXISTS idx_data_export_jobs_user_requested ON data_export_jobs(user_id, requested_at DESC)',
  "CREATE INDEX IF NOT EXISTS idx_data_export_jobs_r2_purge_active ON data_export_jobs(r2_purge_at) WHERE status IN ('ready', 'emailed', 'failed') AND r2_purge_at IS NOT NULL",
  'CREATE UNIQUE INDEX IF NOT EXISTS idx_data_export_jobs_gate_token_hash ON data_export_jobs(gate_token_hash) WHERE gate_token_hash IS NOT NULL',
];

export const TURSO_DROP_INDEX_STATEMENTS: readonly string[] = [
  'DROP INDEX IF EXISTS idx_token_revocations_expires',
  'DROP INDEX IF EXISTS idx_chats_profile_a',
  'DROP INDEX IF EXISTS idx_chats_profile_b',
  'DROP INDEX IF EXISTS idx_chats_last_message',
  'DROP INDEX IF EXISTS idx_messages_chat_created',
  'DROP INDEX IF EXISTS idx_messages_sender_created',
  'DROP INDEX IF EXISTS idx_messages_reply_to',
  'DROP INDEX IF EXISTS idx_messages_expires',
  'DROP INDEX IF EXISTS idx_messages_media',
  'DROP INDEX IF EXISTS idx_messages_sender_device',
  'DROP INDEX IF EXISTS idx_message_reactions_profile',
  'DROP INDEX IF EXISTS idx_media_sender_profile_id',
  'DROP INDEX IF EXISTS idx_media_expires_consumed',
  'DROP INDEX IF EXISTS idx_media_attached',
  'DROP INDEX IF EXISTS idx_media_views_profile',
  'DROP INDEX IF EXISTS idx_limits_scope_period',
  'DROP INDEX IF EXISTS idx_key_epochs_conversation',
];

let ensuredPromise: Promise<void> | null = null;

export function ensureTursoIndexes(db: SqlDatabase): Promise<void> {
  if (ensuredPromise) return ensuredPromise;
  ensuredPromise = (async () => {
    try {
      await db.batch([
        ...TURSO_DROP_INDEX_STATEMENTS.map((sql) => db.prepare(sql)),
        ...TURSO_INDEX_STATEMENTS.map((sql) => db.prepare(sql)),
      ]);
    } catch (error) {
      ensuredPromise = null;
      console.error('Failed to ensure Turso indexes', error);
    }
  })();
  return ensuredPromise;
}
