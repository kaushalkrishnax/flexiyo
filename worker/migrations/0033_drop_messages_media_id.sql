PRAGMA foreign_keys = OFF;

BEGIN TRANSACTION;

DELETE FROM media
WHERE id IN (
  SELECT media_id FROM messages WHERE media_id IS NOT NULL
);

DELETE FROM messages
WHERE media_id IS NOT NULL;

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
  effect_id, sender_device_id, ciphertext, nonce, auth_tag,
  key_epoch, delivered_at, read_at
)
SELECT
  id, chat_id, sender_profile_id, type, reply_to_id, created_at, expires_at,
  effect_id, sender_device_id, ciphertext, nonce, auth_tag,
  key_epoch, delivered_at, read_at
FROM messages;

DROP TABLE messages;
ALTER TABLE messages_new RENAME TO messages;

CREATE INDEX IF NOT EXISTS idx_messages_chat_active_latest
  ON messages(chat_id, created_at DESC, id DESC);
CREATE INDEX IF NOT EXISTS idx_messages_chat_sender_read
  ON messages(chat_id, sender_profile_id, read_at);

PRAGMA foreign_key_check;

COMMIT;

PRAGMA foreign_keys = ON;
