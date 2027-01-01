DROP INDEX IF EXISTS idx_user_key_vault_user_created;
DROP INDEX IF EXISTS idx_user_key_vault_single_primary;
DROP INDEX IF EXISTS idx_device_key_envelopes_chat_epoch_recipient;
DROP INDEX IF EXISTS idx_device_key_envelopes_recipient;
DROP INDEX IF EXISTS idx_key_envelopes_recipient;
DROP INDEX IF EXISTS idx_group_key_envelopes_recipient;
DROP INDEX IF EXISTS idx_group_key_envelopes_group_epoch;

ALTER TABLE user_key_vault ADD COLUMN purged_at INTEGER;
UPDATE user_key_vault
SET purged_at = updated_at
WHERE is_primary = 0;
ALTER TABLE user_key_vault DROP COLUMN is_primary;

CREATE UNIQUE INDEX IF NOT EXISTS idx_user_key_vault_single_active
  ON user_key_vault(user_id)
  WHERE purged_at IS NULL;

CREATE INDEX IF NOT EXISTS idx_user_key_vault_user_purged
  ON user_key_vault(user_id, purged_at, created_at DESC);

ALTER TABLE messages ADD COLUMN vault_id TEXT;
ALTER TABLE group_messages ADD COLUMN vault_id TEXT;
ALTER TABLE flicks ADD COLUMN vault_id TEXT;

UPDATE messages
SET vault_id = (
  SELECT vault_id
  FROM chat_key_epochs
  WHERE chat_key_epochs.chat_id = messages.chat_id
    AND chat_key_epochs.epoch = messages.key_epoch
)
WHERE vault_id IS NULL AND key_epoch IS NOT NULL;

UPDATE group_messages
SET vault_id = (
  SELECT vault_id
  FROM group_key_epochs
  WHERE group_key_epochs.group_id = group_messages.group_id
    AND group_key_epochs.epoch = group_messages.key_epoch
)
WHERE vault_id IS NULL AND key_epoch IS NOT NULL;

ALTER TABLE device_key_envelopes RENAME TO legacy_chat_key_envelopes;
ALTER TABLE group_device_key_envelopes RENAME TO legacy_group_key_envelopes;

CREATE TABLE user_identity_keys (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  vault_id TEXT NOT NULL UNIQUE REFERENCES user_key_vault(vault_id) ON DELETE CASCADE,
  public_key TEXT NOT NULL,
  private_key_envelope TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (user_id, vault_id)
);

CREATE TABLE chat_key_envelopes (
  id TEXT PRIMARY KEY,
  chat_id TEXT NOT NULL,
  epoch INTEGER NOT NULL,
  recipient_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  ephemeral_public_key TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  vault_id TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (chat_id, epoch, recipient_user_id),
  FOREIGN KEY (chat_id, epoch) REFERENCES chat_key_epochs(chat_id, epoch) ON DELETE CASCADE
);

CREATE INDEX idx_chat_key_envelopes_recipient
  ON chat_key_envelopes(recipient_user_id, chat_id, epoch);

CREATE INDEX idx_chat_key_envelopes_chat_epoch
  ON chat_key_envelopes(chat_id, epoch, recipient_user_id);

CREATE TABLE group_key_envelopes (
  id TEXT PRIMARY KEY,
  group_id TEXT NOT NULL,
  epoch INTEGER NOT NULL,
  recipient_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  ephemeral_public_key TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  vault_id TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (group_id, epoch, recipient_user_id),
  FOREIGN KEY (group_id, epoch) REFERENCES group_key_epochs(group_id, epoch) ON DELETE CASCADE
);

CREATE INDEX idx_group_key_envelopes_recipient
  ON group_key_envelopes(recipient_user_id, group_id, epoch);

CREATE INDEX idx_group_key_envelopes_group_epoch
  ON group_key_envelopes(group_id, epoch, recipient_user_id);
