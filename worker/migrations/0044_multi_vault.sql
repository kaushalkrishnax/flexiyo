-- Multi-vault support: 1 Primary + up to 2 Older vaults per user (max 3 total).
-- Preserves all existing user_key_vault rows as primary vaults.

CREATE TABLE IF NOT EXISTS user_key_vault_new (
  vault_id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  is_primary INTEGER NOT NULL DEFAULT 1 CHECK (is_primary IN (0, 1)),
  version INTEGER NOT NULL DEFAULT 1,
  encrypted_mk TEXT NOT NULL,
  salt TEXT NOT NULL,
  kdf_algo TEXT NOT NULL,
  kdf_params_json TEXT NOT NULL,
  cipher_algo TEXT NOT NULL,
  server_recovery_enabled INTEGER NOT NULL DEFAULT 0,
  recovery_blob TEXT,
  recovery_salt TEXT,
  recovery_kdf_algo TEXT,
  recovery_kdf_params_json TEXT,
  recovery_cipher_algo TEXT,
  per_user_pepper_enc TEXT,
  server_kek_version INTEGER,
  recovery_updated_at INTEGER,
  recovery_failed_attempts INTEGER NOT NULL DEFAULT 0,
  recovery_locked_until INTEGER,
  recovery_needs_rewrap INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

INSERT INTO user_key_vault_new (
  vault_id, user_id, is_primary, version, encrypted_mk, salt, kdf_algo,
  kdf_params_json, cipher_algo, server_recovery_enabled, recovery_blob,
  recovery_salt, recovery_kdf_algo, recovery_kdf_params_json,
  recovery_cipher_algo, per_user_pepper_enc, server_kek_version,
  recovery_updated_at, recovery_failed_attempts, recovery_locked_until,
  recovery_needs_rewrap, created_at, updated_at
)
SELECT
  'v_' || lower(hex(randomblob(12))),
  user_id, 1, version, encrypted_mk, salt, kdf_algo,
  kdf_params_json, cipher_algo, server_recovery_enabled, recovery_blob,
  recovery_salt, recovery_kdf_algo, recovery_kdf_params_json,
  recovery_cipher_algo, per_user_pepper_enc, server_kek_version,
  recovery_updated_at, recovery_failed_attempts, recovery_locked_until,
  recovery_needs_rewrap, created_at, updated_at
FROM user_key_vault;

DROP TABLE user_key_vault;
ALTER TABLE user_key_vault_new RENAME TO user_key_vault;

CREATE INDEX IF NOT EXISTS idx_user_key_vault_user_created
  ON user_key_vault(user_id, is_primary DESC, created_at DESC);

CREATE UNIQUE INDEX IF NOT EXISTS idx_user_key_vault_single_primary
  ON user_key_vault(user_id)
  WHERE is_primary = 1;

-- Track which vault encrypted each chat key epoch and envelope.
ALTER TABLE chat_key_epochs ADD COLUMN vault_id TEXT;
ALTER TABLE device_key_envelopes ADD COLUMN vault_id TEXT;

-- Recreate OTP tables to support the unified 'key_vault' and 'delete' purposes.
CREATE TABLE IF NOT EXISTS vault_otp_challenges_new (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose TEXT NOT NULL CHECK (purpose IN ('change', 'recover', 'reset', 'toggle_recovery', 'delete', 'key_vault')),
  code_hash TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  last_sent_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, purpose)
);

INSERT OR IGNORE INTO vault_otp_challenges_new
SELECT user_id, purpose, code_hash, attempts, last_sent_at, expires_at
FROM vault_otp_challenges;

DROP TABLE vault_otp_challenges;
ALTER TABLE vault_otp_challenges_new RENAME TO vault_otp_challenges;

CREATE TABLE IF NOT EXISTS vault_otp_tokens_new (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose TEXT NOT NULL CHECK (purpose IN ('change', 'recover', 'reset', 'toggle_recovery', 'delete', 'key_vault')),
  expires_at INTEGER NOT NULL,
  consumed_at INTEGER,
  created_at INTEGER NOT NULL
);

INSERT OR IGNORE INTO vault_otp_tokens_new
SELECT token_hash, user_id, purpose, expires_at, consumed_at, created_at
FROM vault_otp_tokens;

DROP TABLE vault_otp_tokens;
ALTER TABLE vault_otp_tokens_new RENAME TO vault_otp_tokens;

CREATE INDEX IF NOT EXISTS idx_vault_otp_tokens_user_purpose
  ON vault_otp_tokens(user_id, purpose, expires_at);
