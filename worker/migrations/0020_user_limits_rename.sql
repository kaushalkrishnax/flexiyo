PRAGMA foreign_keys = ON;

ALTER TABLE limits RENAME TO user_limits;
ALTER TABLE user_limits RENAME COLUMN subject TO user_id;

DROP INDEX IF EXISTS idx_limits_scope_period;
DROP INDEX IF EXISTS idx_limits_updated_at;

CREATE INDEX IF NOT EXISTS idx_user_limits_scope_period ON user_limits(scope, period);
CREATE INDEX IF NOT EXISTS idx_user_limits_updated_at ON user_limits(updated_at);
