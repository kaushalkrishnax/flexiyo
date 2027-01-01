DROP INDEX IF EXISTS idx_user_sessions_hash;
DROP INDEX IF EXISTS idx_user_sessions_last_seen;
DROP INDEX IF EXISTS idx_legacy_chat_envelopes_chat_epoch_recipient;
DROP INDEX IF EXISTS idx_legacy_chat_envelopes_recipient;
DROP INDEX IF EXISTS idx_legacy_group_envelopes_recipient;
DROP INDEX IF EXISTS idx_legacy_group_envelopes_group_epoch;
DROP INDEX IF EXISTS idx_private_feed_key_envelopes_device_owner_epoch;

DROP TABLE IF EXISTS pairing_sessions;
DROP TABLE IF EXISTS pairing_tokens;
DROP TABLE IF EXISTS companion_pairing_requests;
DROP TABLE IF EXISTS legacy_chat_key_envelopes;
DROP TABLE IF EXISTS legacy_group_key_envelopes;
DROP TABLE IF EXISTS private_feed_key_envelopes;

ALTER TABLE user_sessions DROP COLUMN identity_public_key;
ALTER TABLE user_sessions DROP COLUMN session_device_hash;
ALTER TABLE user_sessions DROP COLUMN role;

CREATE INDEX idx_user_sessions_last_seen
  ON user_sessions(user_id, status, last_seen_at);

UPDATE user_sessions
SET status = 'logged_out',
    revoked_at = COALESCE(revoked_at, unixepoch())
WHERE status = 'pending' OR installation_id LIKE 'pending:%';

CREATE TABLE private_feed_key_envelopes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  owner_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  scope TEXT NOT NULL DEFAULT 'friends' CHECK (scope IN ('friends', 'close_friends')),
  epoch INTEGER NOT NULL,
  recipient_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  vault_id TEXT NOT NULL REFERENCES user_key_vault(vault_id) ON DELETE CASCADE,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  ephemeral_public_key TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE (owner_profile_id, scope, epoch, recipient_user_id)
);

CREATE INDEX idx_private_feed_key_envelopes_user_owner_epoch
  ON private_feed_key_envelopes(recipient_user_id, owner_profile_id, scope, epoch);
