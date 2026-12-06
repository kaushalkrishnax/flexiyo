PRAGMA foreign_keys = OFF;

-- Chat/social identity moves from users to user_profiles. Every legacy user
-- row is remapped to that account's primary profile (lowest profile_number).

CREATE TABLE chats_new (
  id TEXT PRIMARY KEY,
  profile_a_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  profile_b_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  initiated_by_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  request_status TEXT NOT NULL DEFAULT 'accepted'
    CHECK (request_status IN ('pending', 'accepted', 'rejected')),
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
  request_status,
  disappearing_timer,
  created_at,
  last_message_at,
  last_message_sender_profile_id,
  key_epoch,
  key_rotation_required
)
SELECT
  c.id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = c.user_a_id ORDER BY p.profile_number ASC LIMIT 1),
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = c.user_b_id ORDER BY p.profile_number ASC LIMIT 1),
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = c.initiated_by_id ORDER BY p.profile_number ASC LIMIT 1),
  c.request_status,
  c.disappearing_timer,
  c.created_at,
  c.last_message_at,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = c.last_message_sender_id ORDER BY p.profile_number ASC LIMIT 1),
  c.key_epoch,
  c.key_rotation_required
FROM chats c
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = c.user_a_id
) AND EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = c.user_b_id
);

DROP TABLE chats;
ALTER TABLE chats_new RENAME TO chats;

CREATE INDEX idx_chats_profile_a ON chats(profile_a_id);
CREATE INDEX idx_chats_profile_b ON chats(profile_b_id);
CREATE INDEX idx_chats_last_message ON chats(last_message_at);

CREATE TABLE media_new (
  id TEXT PRIMARY KEY,
  chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
  sender_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK (kind IN ('image', 'voice')),
  view_policy TEXT NOT NULL DEFAULT 'unlimited'
    CHECK (view_policy IN ('once', 'twice', 'unlimited')),
  size INTEGER NOT NULL CHECK (size > 0),
  mime_type TEXT,
  r2_key TEXT NOT NULL UNIQUE,
  duration_ms INTEGER,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  expires_at INTEGER NOT NULL,
  consumed INTEGER NOT NULL DEFAULT 0 CHECK (consumed IN (0, 1)),
  attached INTEGER NOT NULL DEFAULT 0 CHECK (attached IN (0, 1))
);

INSERT INTO media_new (
  id, chat_id, sender_profile_id, kind, view_policy, size, mime_type,
  r2_key, duration_ms, created_at, expires_at, consumed, attached
)
SELECT
  m.id,
  m.chat_id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = m.sender_id ORDER BY p.profile_number ASC LIMIT 1),
  m.kind,
  m.view_policy,
  m.size,
  m.mime_type,
  m.r2_key,
  m.duration_ms,
  m.created_at,
  m.expires_at,
  m.consumed,
  m.attached
FROM media m
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = m.sender_id
);

DROP TABLE media;
ALTER TABLE media_new RENAME TO media;

CREATE INDEX idx_media_chat ON media(chat_id);
CREATE INDEX idx_media_expires ON media(expires_at);
CREATE INDEX idx_media_attached ON media(attached);

CREATE TABLE messages_new (
  id TEXT PRIMARY KEY,
  chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
  sender_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  message_type TEXT NOT NULL DEFAULT 'signal'
    CHECK (message_type IN ('signal', 'prekey', 'system')),
  reply_to_id TEXT REFERENCES messages(id) ON DELETE SET NULL,
  version INTEGER NOT NULL DEFAULT 1,
  is_unsent INTEGER NOT NULL DEFAULT 0 CHECK (is_unsent IN (0, 1)),
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  expires_at INTEGER,
  edited_at INTEGER,
  system_data TEXT,
  reaction TEXT,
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
  id, chat_id, sender_profile_id, message_type, reply_to_id, version,
  is_unsent, created_at, expires_at, edited_at, system_data, reaction,
  media_id, sender_device_id, ciphertext, nonce, auth_tag, key_epoch,
  delivered_at, read_at
)
SELECT
  m.id,
  m.chat_id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = m.sender_id ORDER BY p.profile_number ASC LIMIT 1),
  m.message_type,
  m.reply_to_id,
  m.version,
  m.is_unsent,
  m.created_at,
  m.expires_at,
  m.edited_at,
  m.system_data,
  m.reaction,
  m.media_id,
  m.sender_device_id,
  m.ciphertext,
  m.nonce,
  m.auth_tag,
  m.key_epoch,
  m.delivered_at,
  m.read_at
FROM messages m
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = m.sender_id
);

DROP TABLE messages;
ALTER TABLE messages_new RENAME TO messages;

CREATE INDEX idx_messages_chat_created ON messages(chat_id, created_at);
CREATE INDEX idx_messages_expires ON messages(expires_at);
CREATE INDEX idx_messages_media ON messages(media_id);
CREATE INDEX idx_messages_sender_device ON messages(sender_device_id);
CREATE INDEX idx_messages_chat_active_latest
  ON messages(chat_id, created_at DESC, id DESC)
  WHERE is_unsent = 0;
CREATE INDEX idx_messages_chat_unsent ON messages(chat_id)
  WHERE is_unsent = 1;
CREATE INDEX idx_messages_chat_sender_read
  ON messages(chat_id, sender_profile_id, read_at)
  WHERE is_unsent = 0;

CREATE TABLE message_reactions_new (
  id TEXT PRIMARY KEY,
  message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  emoji TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE(message_id, profile_id)
);

INSERT INTO message_reactions_new (
  id, message_id, chat_id, profile_id, emoji, created_at, updated_at
)
SELECT
  r.id,
  r.message_id,
  r.chat_id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = r.user_id ORDER BY p.profile_number ASC LIMIT 1),
  r.emoji,
  r.created_at,
  r.updated_at
FROM message_reactions r
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = r.user_id
);

DROP TABLE message_reactions;
ALTER TABLE message_reactions_new RENAME TO message_reactions;

CREATE INDEX idx_reactions_message ON message_reactions(message_id);
CREATE INDEX idx_reactions_chat ON message_reactions(chat_id);
CREATE INDEX idx_reactions_profile ON message_reactions(profile_id);

CREATE TABLE message_effects_new (
  message_id TEXT PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
  effect_id TEXT NOT NULL CHECK (effect_id IN ('hearts', 'fire', 'water', 'pet_fur', 'sparkle')),
  sender_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);

INSERT INTO message_effects_new (
  message_id, effect_id, sender_profile_id, created_at
)
SELECT
  e.message_id,
  e.effect_id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = e.sender_id ORDER BY p.profile_number ASC LIMIT 1),
  e.created_at
FROM message_effects e
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = e.sender_id
);

DROP TABLE message_effects;
ALTER TABLE message_effects_new RENAME TO message_effects;

CREATE INDEX idx_message_effects_sender ON message_effects(sender_profile_id);

CREATE TABLE local_deletions_new (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
  deleted_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE(profile_id, message_id)
);

INSERT INTO local_deletions_new (id, profile_id, message_id, deleted_at)
SELECT
  d.id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = d.user_id ORDER BY p.profile_number ASC LIMIT 1),
  d.message_id,
  d.deleted_at
FROM local_deletions d
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = d.user_id
);

DROP TABLE local_deletions;
ALTER TABLE local_deletions_new RENAME TO local_deletions;

CREATE INDEX idx_local_deletions_profile ON local_deletions(profile_id);

CREATE TABLE media_views_new (
  media_id TEXT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  count INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY(media_id, profile_id)
);

INSERT INTO media_views_new (media_id, profile_id, count, updated_at)
SELECT
  v.media_id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = v.user_id ORDER BY p.profile_number ASC LIMIT 1),
  v.count,
  v.updated_at
FROM media_views v
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = v.user_id
);

DROP TABLE media_views;
ALTER TABLE media_views_new RENAME TO media_views;

CREATE INDEX idx_media_views_media ON media_views(media_id);

CREATE TABLE chat_user_state_new (
  chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  unread_count INTEGER NOT NULL DEFAULT 0,
  last_read_at INTEGER,
  peer_seen_at INTEGER,
  PRIMARY KEY (chat_id, profile_id)
);

INSERT INTO chat_user_state_new (
  chat_id, profile_id, unread_count, last_read_at, peer_seen_at
)
SELECT
  s.chat_id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = s.user_id ORDER BY p.profile_number ASC LIMIT 1),
  s.unread_count,
  s.last_read_at,
  s.peer_seen_at
FROM chat_user_state s
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = s.user_id
);

DROP TABLE chat_user_state;
ALTER TABLE chat_user_state_new RENAME TO chat_user_state;

CREATE INDEX idx_chat_user_state_profile
  ON chat_user_state(profile_id, chat_id);

CREATE TABLE user_blocks_new (
  id TEXT PRIMARY KEY,
  blocker_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  blocked_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE(blocker_profile_id, blocked_profile_id),
  CHECK (blocker_profile_id <> blocked_profile_id)
);

INSERT INTO user_blocks_new (
  id, blocker_profile_id, blocked_profile_id, created_at
)
SELECT
  b.id,
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = b.blocker_id ORDER BY p.profile_number ASC LIMIT 1),
  (SELECT p.id FROM user_profiles p
   WHERE p.user_id = b.blocked_id ORDER BY p.profile_number ASC LIMIT 1),
  b.created_at
FROM user_blocks b
WHERE EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = b.blocker_id
) AND EXISTS (
  SELECT 1 FROM user_profiles p WHERE p.user_id = b.blocked_id
);

DROP TABLE user_blocks;
ALTER TABLE user_blocks_new RENAME TO user_blocks;

CREATE INDEX idx_user_blocks_blocker ON user_blocks(blocker_profile_id);
CREATE INDEX idx_user_blocks_blocked ON user_blocks(blocked_profile_id);

PRAGMA foreign_keys = ON;
