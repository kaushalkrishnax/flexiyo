PRAGMA foreign_keys = OFF;

-- Backfill account_reset_jobs into background_jobs and drop account_reset_jobs.
INSERT OR IGNORE INTO background_jobs (
  id, job_type, subject_user_id, status, payload_json, scheduled_at,
  locked_until, completed_at, last_error, created_at, updated_at
)
SELECT
  id,
  'account_reset',
  user_id,
  status,
  json_object(
    'profileId', profile_id,
    'includeExport', CASE WHEN include_export = 1 THEN json('true') ELSE json('false') END,
    'exportJobId', export_job_id,
    'requestedAt', requested_at,
    'canceledAt', canceled_at,
    'cursorJson', cursor_json
  ),
  reset_at,
  locked_until,
  completed_at,
  last_error,
  created_at,
  updated_at
FROM account_reset_jobs;

-- Rebuild data_export_jobs without FK to dropped account_reset_jobs.
DROP INDEX IF EXISTS idx_data_export_jobs_status_lock_updated;
DROP INDEX IF EXISTS idx_data_export_jobs_user_requested;
DROP INDEX IF EXISTS idx_data_export_jobs_r2_purge_active;
DROP INDEX IF EXISTS idx_data_export_jobs_gate_token_hash;

CREATE TABLE data_export_jobs_new (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  reset_job_id TEXT,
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

INSERT INTO data_export_jobs_new
SELECT
  id, user_id, profile_id, reset_job_id, status, snapshot_at, requested_at,
  cursor_json, r2_object_key, multipart_upload_id, size_bytes,
  email_sent_at, gate_expires_at, r2_purge_at, gate_token_hash,
  failed_gate_attempts, gate_locked_until, locked_until,
  attempt_count, last_error, created_at, updated_at
FROM data_export_jobs;

DROP TABLE data_export_jobs;
ALTER TABLE data_export_jobs_new RENAME TO data_export_jobs;

CREATE INDEX idx_data_export_jobs_status_lock_updated
  ON data_export_jobs(status, locked_until, updated_at);
CREATE INDEX idx_data_export_jobs_user_requested
  ON data_export_jobs(user_id, requested_at DESC);
CREATE INDEX idx_data_export_jobs_r2_purge_active
  ON data_export_jobs(r2_purge_at)
  WHERE status IN ('ready', 'emailed', 'failed') AND r2_purge_at IS NOT NULL;
CREATE UNIQUE INDEX idx_data_export_jobs_gate_token_hash
  ON data_export_jobs(gate_token_hash)
  WHERE gate_token_hash IS NOT NULL;

DROP TABLE account_reset_jobs;

PRAGMA foreign_keys = ON;
