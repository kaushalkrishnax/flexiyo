CREATE TABLE IF NOT EXISTS user_key_vault (
  user_id TEXT PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
  version INTEGER NOT NULL DEFAULT 1,
  encrypted_mk TEXT NOT NULL,
  salt TEXT NOT NULL,
  kdf_algo TEXT NOT NULL,
  kdf_params_json TEXT NOT NULL,
  cipher_algo TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS user_wrapped_keys (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  scope_type TEXT NOT NULL CHECK (scope_type IN ('chat_epoch', 'flick', 'media', 'private_feed')),
  scope_id TEXT NOT NULL,
  epoch INTEGER NOT NULL DEFAULT 0,
  wrapped_key TEXT NOT NULL,
  cipher_algo TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE (user_id, scope_type, scope_id, epoch)
);

CREATE INDEX IF NOT EXISTS idx_user_wrapped_keys_user_scope_created
  ON user_wrapped_keys(user_id, scope_type, created_at);

ALTER TABLE user_profiles ADD COLUMN data_hidden_before_at INTEGER;

CREATE TABLE IF NOT EXISTS account_reset_jobs (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  include_export INTEGER NOT NULL DEFAULT 0 CHECK (include_export IN (0, 1)),
  export_job_id TEXT,
  status TEXT NOT NULL CHECK (status IN ('scheduled', 'waiting_export', 'pending_deletion', 'deleting', 'completed', 'canceled')),
  requested_at INTEGER NOT NULL,
  reset_at INTEGER NOT NULL,
  canceled_at INTEGER,
  completed_at INTEGER,
  cursor_json TEXT,
  locked_until INTEGER,
  last_error TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_account_reset_jobs_status_reset_lock
  ON account_reset_jobs(status, reset_at, locked_until);
CREATE INDEX IF NOT EXISTS idx_account_reset_jobs_user_status
  ON account_reset_jobs(user_id, status);

CREATE TABLE IF NOT EXISTS data_export_jobs (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  reset_job_id TEXT REFERENCES account_reset_jobs(id) ON DELETE SET NULL,
  status TEXT NOT NULL CHECK (status IN ('queued', 'processing', 'ready', 'emailed', 'expired', 'failed')),
  snapshot_at INTEGER NOT NULL,
  requested_at INTEGER NOT NULL,
  cursor_json TEXT,
  r2_object_key TEXT,
  multipart_upload_id TEXT,
  size_bytes INTEGER NOT NULL DEFAULT 0,
  email_sent_at INTEGER,
  gate_expires_at INTEGER,
  r2_purge_at INTEGER,
  gate_token_hash TEXT,
  failed_gate_attempts INTEGER NOT NULL DEFAULT 0,
  gate_locked_until INTEGER,
  locked_until INTEGER,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  last_error TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_data_export_jobs_status_lock_updated
  ON data_export_jobs(status, locked_until, updated_at);
CREATE INDEX IF NOT EXISTS idx_data_export_jobs_user_requested
  ON data_export_jobs(user_id, requested_at DESC);
CREATE INDEX IF NOT EXISTS idx_data_export_jobs_r2_purge_active
  ON data_export_jobs(r2_purge_at)
  WHERE status IN ('ready', 'emailed', 'failed') AND r2_purge_at IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS idx_data_export_jobs_gate_token_hash
  ON data_export_jobs(gate_token_hash)
  WHERE gate_token_hash IS NOT NULL;

CREATE TABLE IF NOT EXISTS export_rate_limits (
  rate_key TEXT PRIMARY KEY,
  count INTEGER NOT NULL DEFAULT 0,
  window_started_at INTEGER NOT NULL,
  locked_until INTEGER,
  updated_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS db_deletion_budget (
  month_key TEXT PRIMARY KEY,
  reads_used INTEGER NOT NULL DEFAULT 0,
  read_limit INTEGER NOT NULL,
  writes_used INTEGER NOT NULL DEFAULT 0,
  write_limit INTEGER,
  updated_at INTEGER NOT NULL
);
