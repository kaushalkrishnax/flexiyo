-- Additive extensible tables for dual-write parity (no legacy drops).

CREATE TABLE IF NOT EXISTS entity_contents (
  entity_type TEXT NOT NULL CHECK (entity_type IN ('message', 'group_message', 'note', 'flick')),
  entity_id TEXT NOT NULL,
  version INTEGER NOT NULL DEFAULT 0 CHECK (version >= 0),
  content_json TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  is_current INTEGER NOT NULL DEFAULT 1 CHECK (is_current IN (0, 1)),
  PRIMARY KEY (entity_type, entity_id, version)
);

CREATE INDEX IF NOT EXISTS idx_entity_contents_current
  ON entity_contents(entity_type, entity_id, is_current, version DESC);

CREATE TABLE IF NOT EXISTS key_envelopes (
  id TEXT PRIMARY KEY,
  scope_type TEXT NOT NULL CHECK (scope_type IN ('chat', 'group', 'private_feed', 'flick', 'media')),
  scope_id TEXT NOT NULL,
  epoch INTEGER NOT NULL DEFAULT 0 CHECK (epoch >= 0),
  recipient_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  vault_id TEXT,
  sender_device_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  ephemeral_public_key TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  metadata_json TEXT NOT NULL DEFAULT '{}',
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (scope_type, scope_id, epoch, recipient_user_id, vault_id)
);

CREATE INDEX IF NOT EXISTS idx_key_envelopes_scope
  ON key_envelopes(scope_type, scope_id, epoch);

CREATE INDEX IF NOT EXISTS idx_key_envelopes_recipient
  ON key_envelopes(recipient_user_id, scope_type, scope_id, epoch);

CREATE TABLE IF NOT EXISTS rate_limit_counters (
  bucket_key TEXT PRIMARY KEY,
  scope TEXT NOT NULL,
  subject_id TEXT NOT NULL,
  period TEXT NOT NULL,
  used INTEGER NOT NULL DEFAULT 0,
  limit_value INTEGER,
  locked_until INTEGER,
  window_started_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_rate_limit_counters_scope_subject
  ON rate_limit_counters(scope, subject_id, period);

CREATE TABLE IF NOT EXISTS background_jobs (
  id TEXT PRIMARY KEY,
  job_type TEXT NOT NULL,
  subject_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  status TEXT NOT NULL,
  payload_json TEXT NOT NULL DEFAULT '{}',
  scheduled_at INTEGER NOT NULL,
  locked_until INTEGER,
  completed_at INTEGER,
  last_error TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_background_jobs_claim
  ON background_jobs(job_type, status, scheduled_at, locked_until);

CREATE INDEX IF NOT EXISTS idx_background_jobs_user
  ON background_jobs(subject_user_id, job_type, created_at DESC);

CREATE TABLE IF NOT EXISTS entity_settings (
  entity_type TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  key TEXT NOT NULL,
  value_json TEXT NOT NULL,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (entity_type, entity_id, key)
);

CREATE TABLE IF NOT EXISTS media_attachments (
  owner_type TEXT NOT NULL,
  owner_id TEXT NOT NULL,
  media_id TEXT NOT NULL,
  position INTEGER NOT NULL DEFAULT 0,
  metadata_json TEXT NOT NULL DEFAULT '{}',
  PRIMARY KEY (owner_type, owner_id, media_id)
);

CREATE INDEX IF NOT EXISTS idx_media_attachments_media
  ON media_attachments(media_id);
