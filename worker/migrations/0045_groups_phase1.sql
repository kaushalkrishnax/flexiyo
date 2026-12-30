-- Phase 1 Groups schema, group E2EE keys, group UGC reporting, and index rename.

CREATE TABLE IF NOT EXISTS groups (
  id TEXT PRIMARY KEY,
  owner_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  description TEXT,
  avatar_url TEXT,
  invite_code TEXT NOT NULL UNIQUE,
  require_approval INTEGER NOT NULL DEFAULT 0 CHECK (require_approval IN (0, 1)),
  disappearing_timer INTEGER NOT NULL DEFAULT 0,
  key_epoch INTEGER NOT NULL DEFAULT 0,
  key_rotation_required INTEGER NOT NULL DEFAULT 0 CHECK (key_rotation_required IN (0, 1)),
  last_message_sender_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  last_message_at INTEGER,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch())
);

CREATE INDEX IF NOT EXISTS idx_groups_owner ON groups(owner_profile_id);
CREATE INDEX IF NOT EXISTS idx_groups_last_message ON groups(last_message_at);

CREATE TABLE IF NOT EXISTS group_members (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  role TEXT NOT NULL DEFAULT 'rookie' CHECK (role IN ('admin', 'staff', 'regular', 'rookie')),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('pending', 'active', 'rejected', 'banned')),
  nickname TEXT CHECK (nickname IS NULL OR length(nickname) <= 32),
  nickname_edit_open INTEGER NOT NULL DEFAULT 1 CHECK (nickname_edit_open IN (0, 1)),
  joined_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (group_id, profile_id)
);

CREATE INDEX IF NOT EXISTS idx_group_members_group_status ON group_members(group_id, status);
CREATE INDEX IF NOT EXISTS idx_group_members_profile_status ON group_members(profile_id, status);

CREATE TABLE IF NOT EXISTS group_user_state (
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  unread_count INTEGER NOT NULL DEFAULT 0,
  read_receipts_enabled INTEGER NOT NULL DEFAULT 1 CHECK (read_receipts_enabled IN (0, 1)),
  typing_indicator_enabled INTEGER NOT NULL DEFAULT 1 CHECK (typing_indicator_enabled IN (0, 1)),
  is_muted INTEGER NOT NULL DEFAULT 0 CHECK (is_muted IN (0, 1)),
  is_restricted INTEGER NOT NULL DEFAULT 0 CHECK (is_restricted IN (0, 1)),
  is_blocked INTEGER NOT NULL DEFAULT 0 CHECK (is_blocked IN (0, 1)),
  last_read_at INTEGER,
  peer_seen_at INTEGER,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (group_id, profile_id)
);

CREATE INDEX IF NOT EXISTS idx_group_user_state_profile ON group_user_state(profile_id, group_id);

CREATE TABLE IF NOT EXISTS group_messages (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  sender_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  type TEXT NOT NULL DEFAULT 'signal' CHECK (type IN ('signal', 'prekey', 'system')),
  reply_to_id TEXT REFERENCES group_messages(id) ON DELETE SET NULL,
  effect_id TEXT,
  ciphertext TEXT,
  nonce TEXT,
  auth_tag TEXT,
  key_epoch INTEGER,
  is_forwarded INTEGER NOT NULL DEFAULT 0 CHECK (is_forwarded IN (0, 1)),
  is_pinned INTEGER NOT NULL DEFAULT 0 CHECK (is_pinned IN (0, 1)),
  reaction TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  expires_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_group_messages_group_latest ON group_messages(group_id, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_group_messages_group_pinned ON group_messages(group_id, is_pinned);
CREATE INDEX IF NOT EXISTS idx_group_messages_expires_active ON group_messages(expires_at) WHERE expires_at IS NOT NULL;

CREATE TABLE IF NOT EXISTS group_message_reactions (
  id TEXT PRIMARY KEY,
  message_id TEXT NOT NULL REFERENCES group_messages(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  emoji TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (message_id, profile_id)
);

CREATE INDEX IF NOT EXISTS idx_group_reactions_message ON group_message_reactions(message_id);
CREATE INDEX IF NOT EXISTS idx_group_reactions_profile ON group_message_reactions(profile_id);

CREATE TABLE IF NOT EXISTS group_settings (
  group_id TEXT PRIMARY KEY REFERENCES groups(id) ON DELETE CASCADE,
  settings TEXT NOT NULL DEFAULT '{}',
  updated_at INTEGER NOT NULL DEFAULT (unixepoch())
);

CREATE TABLE IF NOT EXISTS group_key_epochs (
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  epoch INTEGER NOT NULL CHECK (epoch > 0),
  created_by_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  vault_id TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (group_id, epoch)
);

CREATE INDEX IF NOT EXISTS idx_group_key_epochs_group ON group_key_epochs(group_id, epoch);

CREATE TABLE IF NOT EXISTS group_device_key_envelopes (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL,
  epoch INTEGER NOT NULL,
  recipient_device_id INTEGER NOT NULL REFERENCES user_sessions(id) ON DELETE CASCADE,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  ephemeral_public_key TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  vault_id TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (group_id, epoch, recipient_device_id),
  FOREIGN KEY (group_id, epoch) REFERENCES group_key_epochs(group_id, epoch) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_group_key_envelopes_recipient ON group_device_key_envelopes(recipient_device_id, group_id, epoch);
CREATE INDEX IF NOT EXISTS idx_group_key_envelopes_group_epoch ON group_device_key_envelopes(group_id, epoch, recipient_device_id);

-- Extend user_wrapped_keys.scope_type to include 'group_epoch'.
CREATE TABLE IF NOT EXISTS user_wrapped_keys_new (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  scope_type TEXT NOT NULL CHECK (scope_type IN ('chat_epoch', 'group_epoch', 'flick', 'media', 'private_feed')),
  scope_id TEXT NOT NULL,
  epoch INTEGER NOT NULL DEFAULT 0,
  wrapped_key TEXT NOT NULL,
  cipher_algo TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE (user_id, scope_type, scope_id, epoch)
);

INSERT OR IGNORE INTO user_wrapped_keys_new (
  id, user_id, scope_type, scope_id, epoch, wrapped_key, cipher_algo, created_at
)
SELECT id, user_id, scope_type, scope_id, epoch, wrapped_key, cipher_algo, created_at
FROM user_wrapped_keys;

DROP TABLE user_wrapped_keys;
ALTER TABLE user_wrapped_keys_new RENAME TO user_wrapped_keys;

CREATE INDEX IF NOT EXISTS idx_user_wrapped_keys_user_scope_created
  ON user_wrapped_keys(user_id, scope_type, created_at);
CREATE INDEX IF NOT EXISTS idx_user_wrapped_keys_user_created_id
  ON user_wrapped_keys(user_id, created_at ASC, id ASC);

-- Extend ugc_reports.target_type to support group and group_message reports.
CREATE TABLE IF NOT EXISTS ugc_reports_new (
  id TEXT PRIMARY KEY,
  reporter_user_id TEXT NOT NULL,
  target_type TEXT NOT NULL CHECK (target_type IN ('flick', 'profile', 'chat', 'message', 'group', 'group_message')),
  target_id TEXT NOT NULL,
  target_owner_user_id TEXT,
  reason TEXT NOT NULL CHECK (reason IN ('csae_csam', 'harassment', 'spam', 'hate_speech', 'nudity', 'impersonation', 'other')),
  details TEXT,
  context_json TEXT,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewing', 'resolved', 'dismissed')),
  created_at INTEGER NOT NULL
);

INSERT OR IGNORE INTO ugc_reports_new (
  id, reporter_user_id, target_type, target_id, target_owner_user_id,
  reason, details, context_json, status, created_at
)
SELECT
  id, reporter_user_id, target_type, target_id, target_owner_user_id,
  reason, details, context_json, status, created_at
FROM ugc_reports;

DROP TABLE ugc_reports;
ALTER TABLE ugc_reports_new RENAME TO ugc_reports;

CREATE INDEX IF NOT EXISTS idx_ugc_reports_status_created_at
  ON ugc_reports(status, created_at);
CREATE INDEX IF NOT EXISTS idx_ugc_reports_reporter_created_at
  ON ugc_reports(reporter_user_id, created_at);

-- Rename legacy *conversation* index to *chat*.
DROP INDEX IF EXISTS idx_key_epochs_conversation;
CREATE INDEX IF NOT EXISTS idx_key_epochs_chat ON chat_key_epochs(chat_id, epoch);
