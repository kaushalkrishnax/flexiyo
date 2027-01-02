-- Backfill and drop legacy single-feature rate limit tables replaced by rate_limit_counters.
INSERT OR IGNORE INTO rate_limit_counters (
  bucket_key, scope, subject_id, period, used, limit_value, locked_until, window_started_at, updated_at
)
SELECT
  'export:' || rate_key,
  'export',
  rate_key,
  'window',
  count,
  NULL,
  locked_until,
  window_started_at,
  updated_at
FROM export_rate_limits;

INSERT OR IGNORE INTO rate_limit_counters (
  bucket_key, scope, subject_id, period, used, limit_value, locked_until, window_started_at, updated_at
)
SELECT
  'vault:' || rate_key,
  'vault',
  rate_key,
  'window',
  count,
  NULL,
  locked_until,
  window_started_at,
  updated_at
FROM vault_rate_limits;

DROP TABLE export_rate_limits;
DROP TABLE vault_rate_limits;
