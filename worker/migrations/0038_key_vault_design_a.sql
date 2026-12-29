ALTER TABLE user_key_vault ADD COLUMN server_recovery_enabled INTEGER NOT NULL DEFAULT 0;
ALTER TABLE user_key_vault ADD COLUMN recovery_blob TEXT;
ALTER TABLE user_key_vault ADD COLUMN recovery_salt TEXT;
ALTER TABLE user_key_vault ADD COLUMN recovery_kdf_algo TEXT;
ALTER TABLE user_key_vault ADD COLUMN recovery_kdf_params_json TEXT;
ALTER TABLE user_key_vault ADD COLUMN recovery_cipher_algo TEXT;
ALTER TABLE user_key_vault ADD COLUMN per_user_pepper_enc TEXT;
ALTER TABLE user_key_vault ADD COLUMN server_kek_version INTEGER;
ALTER TABLE user_key_vault ADD COLUMN recovery_updated_at INTEGER;
ALTER TABLE user_key_vault ADD COLUMN recovery_failed_attempts INTEGER NOT NULL DEFAULT 0;
ALTER TABLE user_key_vault ADD COLUMN recovery_locked_until INTEGER;
ALTER TABLE user_key_vault ADD COLUMN recovery_needs_rewrap INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS vault_otp_challenges (
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose TEXT NOT NULL CHECK (purpose IN ('change', 'recover', 'reset', 'toggle_recovery')),
  code_hash TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  last_sent_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  PRIMARY KEY (user_id, purpose)
);

CREATE TABLE IF NOT EXISTS vault_otp_tokens (
  token_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  purpose TEXT NOT NULL CHECK (purpose IN ('change', 'recover', 'reset', 'toggle_recovery')),
  expires_at INTEGER NOT NULL,
  consumed_at INTEGER,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_vault_otp_tokens_user_purpose
  ON vault_otp_tokens(user_id, purpose, expires_at);

CREATE TABLE IF NOT EXISTS vault_pepper_tickets (
  ticket_hash TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  per_user_pepper_enc TEXT NOT NULL,
  server_kek_version INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  consumed_at INTEGER,
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_vault_pepper_tickets_user_exp
  ON vault_pepper_tickets(user_id, expires_at);

CREATE TABLE IF NOT EXISTS vault_rate_limits (
  rate_key TEXT PRIMARY KEY,
  count INTEGER NOT NULL DEFAULT 0,
  window_started_at INTEGER NOT NULL,
  locked_until INTEGER,
  updated_at INTEGER NOT NULL
);
