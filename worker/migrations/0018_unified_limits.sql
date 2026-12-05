PRAGMA foreign_keys = ON;

CREATE TABLE IF NOT EXISTS limits (
  scope TEXT NOT NULL,
  subject TEXT NOT NULL,
  period TEXT NOT NULL,
  used INTEGER NOT NULL DEFAULT 0,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (scope, subject, period)
);

CREATE INDEX IF NOT EXISTS idx_limits_scope_period ON limits(scope, period);
CREATE INDEX IF NOT EXISTS idx_limits_updated_at ON limits(updated_at);

INSERT OR IGNORE INTO limits (scope, subject, period, used, updated_at)
SELECT 'media_up', user_id, day, bytes_up, unixepoch()
FROM daily_usage
WHERE bytes_up > 0;

INSERT OR IGNORE INTO limits (scope, subject, period, used, updated_at)
SELECT 'media_down', user_id, day, bytes_down, unixepoch()
FROM daily_usage
WHERE bytes_down > 0;

INSERT OR IGNORE INTO limits (scope, subject, period, used, updated_at)
SELECT 'rate_limit', key, CAST(window_start AS TEXT), count, CAST(window_start / 1000 AS INTEGER)
FROM rate_limit_buckets
WHERE count > 0;

DROP INDEX IF EXISTS idx_daily_usage_day;
DROP TABLE IF EXISTS daily_usage;

DROP INDEX IF EXISTS idx_rate_limit_buckets_window;
DROP TABLE IF EXISTS rate_limit_buckets;
