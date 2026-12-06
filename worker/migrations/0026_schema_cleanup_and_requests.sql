PRAGMA foreign_keys = OFF;

ALTER TABLE user_profiles
  ADD COLUMN profile_type TEXT NOT NULL DEFAULT 'user'
  CHECK (profile_type IN ('user', 'creator', 'business'));

ALTER TABLE user_profiles
  ADD COLUMN is_private INTEGER NOT NULL DEFAULT 0
  CHECK (is_private IN (0, 1));

CREATE TABLE pending_requests (
  id TEXT PRIMARY KEY,
  sender_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  receiver_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK (type IN ('message', 'follow')),
  content TEXT,
  is_approved INTEGER NOT NULL DEFAULT 0 CHECK (is_approved IN (0, 1)),
  is_declined INTEGER NOT NULL DEFAULT 0 CHECK (is_declined IN (0, 1)),
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (sender_id, receiver_id, type),
  CHECK (sender_id <> receiver_id)
);

CREATE INDEX idx_pending_requests_receiver
  ON pending_requests(receiver_id, type, is_declined, created_at DESC);
CREATE INDEX idx_pending_requests_sender
  ON pending_requests(sender_id, type);

INSERT OR IGNORE INTO pending_requests (
  id, sender_id, receiver_id, type, content, is_approved, is_declined, created_at
)
SELECT
  c.id,
  c.initiated_by_profile_id,
  CASE
    WHEN c.profile_a_id = c.initiated_by_profile_id THEN c.profile_b_id
    ELSE c.profile_a_id
  END,
  'message',
  NULL,
  0,
  CASE WHEN c.request_status = 'rejected' THEN 1 ELSE 0 END,
  c.created_at
FROM chats c
WHERE c.request_status IN ('pending', 'rejected')
  AND c.initiated_by_profile_id IS NOT NULL;

CREATE TABLE chats_new (
  id TEXT PRIMARY KEY,
  profile_a_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  profile_b_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  initiated_by_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  disappearing_timer INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  last_message_at INTEGER,
  last_message_sender_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  key_epoch INTEGER NOT NULL DEFAULT 0,
  key_rotation_required INTEGER NOT NULL DEFAULT 0,
  UNIQUE (profile_a_id, profile_b_id),
  CHECK (profile_a_id <> profile_b_id)
);

INSERT INTO chats_new (
  id,
  profile_a_id,
  profile_b_id,
  initiated_by_profile_id,
  disappearing_timer,
  created_at,
  last_message_at,
  last_message_sender_profile_id,
  key_epoch,
  key_rotation_required
)
SELECT
  id,
  profile_a_id,
  profile_b_id,
  initiated_by_profile_id,
  disappearing_timer,
  created_at,
  last_message_at,
  last_message_sender_profile_id,
  key_epoch,
  key_rotation_required
FROM chats
WHERE request_status = 'accepted';

DROP TABLE chats;
ALTER TABLE chats_new RENAME TO chats;

CREATE INDEX idx_chats_profile_a ON chats(profile_a_id);
CREATE INDEX idx_chats_profile_b ON chats(profile_b_id);
CREATE INDEX idx_chats_last_message ON chats(last_message_at);

CREATE TABLE messages_new (
  id TEXT PRIMARY KEY,
  chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
  sender_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  type TEXT NOT NULL DEFAULT 'signal'
    CHECK (type IN ('signal', 'prekey', 'system')),
  reply_to_id TEXT REFERENCES messages(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  expires_at INTEGER,
  effect_id TEXT,
  media_id TEXT REFERENCES media(id) ON DELETE SET NULL,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  ciphertext TEXT,
  nonce TEXT,
  auth_tag TEXT,
  key_epoch INTEGER,
  delivered_at INTEGER,
  read_at INTEGER
);

INSERT INTO messages_new (
  id, chat_id, sender_profile_id, type, reply_to_id, created_at, expires_at,
  effect_id, media_id, sender_device_id, ciphertext, nonce, auth_tag,
  key_epoch, delivered_at, read_at
)
SELECT
  m.id,
  m.chat_id,
  m.sender_profile_id,
  m.message_type,
  m.reply_to_id,
  m.created_at,
  m.expires_at,
  me.effect_id,
  m.media_id,
  m.sender_device_id,
  m.ciphertext,
  m.nonce,
  m.auth_tag,
  m.key_epoch,
  m.delivered_at,
  m.read_at
FROM messages m
LEFT JOIN message_effects me ON me.message_id = m.id
WHERE m.is_unsent = 0;

DROP TABLE messages;
ALTER TABLE messages_new RENAME TO messages;

CREATE INDEX idx_messages_chat_created ON messages(chat_id, created_at);
CREATE INDEX idx_messages_expires ON messages(expires_at);
CREATE INDEX idx_messages_media ON messages(media_id);
CREATE INDEX idx_messages_sender_device ON messages(sender_device_id);
CREATE INDEX idx_messages_chat_active_latest
  ON messages(chat_id, created_at DESC, id DESC);
CREATE INDEX idx_messages_chat_sender_read
  ON messages(chat_id, sender_profile_id, read_at);

DROP TABLE IF EXISTS message_effects;
DROP TABLE IF EXISTS local_deletions;

CREATE TABLE message_reactions_new (
  id TEXT PRIMARY KEY,
  message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  emoji TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE(message_id, profile_id)
);

INSERT INTO message_reactions_new (
  id, message_id, profile_id, emoji, created_at, updated_at
)
SELECT id, message_id, profile_id, emoji, created_at, updated_at
FROM message_reactions;

DROP TABLE message_reactions;
ALTER TABLE message_reactions_new RENAME TO message_reactions;

CREATE INDEX idx_reactions_message ON message_reactions(message_id);
CREATE INDEX idx_reactions_profile ON message_reactions(profile_id);

CREATE TABLE user_blocks_new (
  id TEXT PRIMARY KEY,
  blocker_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  blocked_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE(blocker_id, blocked_id),
  CHECK (blocker_id <> blocked_id)
);

INSERT OR IGNORE INTO user_blocks_new (id, blocker_id, blocked_id, created_at)
SELECT
  b.id,
  pa.user_id,
  pb.user_id,
  b.created_at
FROM user_blocks b
JOIN user_profiles pa ON pa.id = b.blocker_profile_id
JOIN user_profiles pb ON pb.id = b.blocked_profile_id
WHERE pa.user_id <> pb.user_id;

DROP TABLE user_blocks;
ALTER TABLE user_blocks_new RENAME TO user_blocks;

CREATE INDEX idx_user_blocks_blocker ON user_blocks(blocker_id);
CREATE INDEX idx_user_blocks_blocked ON user_blocks(blocked_id);

ALTER TABLE push_tokens
  ADD COLUMN push_recieve TEXT NOT NULL DEFAULT 'everyone'
  CHECK (push_recieve IN ('everyone', 'followers', 'disabled'));

ALTER TABLE push_tokens
  ADD COLUMN push_show_content TEXT NOT NULL DEFAULT 'everyone'
  CHECK (push_show_content IN ('everyone', 'followers', 'disabled'));

UPDATE push_tokens
SET
  push_recieve = COALESCE(
    (SELECT u.notif_receive FROM users u WHERE u.id = push_tokens.user_id),
    'everyone'
  ),
  push_show_content = COALESCE(
    (SELECT u.notif_show_content FROM users u WHERE u.id = push_tokens.user_id),
    'everyone'
  );

ALTER TABLE users DROP COLUMN notif_receive;
ALTER TABLE users DROP COLUMN notif_show_content;

PRAGMA foreign_keys = ON;
