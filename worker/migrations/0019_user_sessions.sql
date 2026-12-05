PRAGMA foreign_keys = ON;

ALTER TABLE devices RENAME TO user_sessions;

ALTER TABLE user_sessions DROP COLUMN last_seen_at;
ALTER TABLE user_sessions DROP COLUMN revalidation_required;
ALTER TABLE user_sessions ADD COLUMN jti TEXT;

UPDATE user_sessions
SET jti = (
  SELECT s.jti
  FROM sessions s
  WHERE s.device_id = user_sessions.id
    AND s.revoked_at IS NULL
  ORDER BY s.created_at DESC
  LIMIT 1
)
WHERE jti IS NULL;

DROP INDEX IF EXISTS idx_devices_user_status;
DROP INDEX IF EXISTS idx_devices_user_created;
DROP INDEX IF EXISTS idx_devices_session_hash;

CREATE INDEX IF NOT EXISTS idx_user_sessions_user_status ON user_sessions(user_id, status);
CREATE INDEX IF NOT EXISTS idx_user_sessions_user_created ON user_sessions(user_id, created_at);
CREATE INDEX IF NOT EXISTS idx_user_sessions_jti ON user_sessions(jti);
CREATE INDEX IF NOT EXISTS idx_user_sessions_hash ON user_sessions(user_id, session_device_hash);

DROP INDEX IF EXISTS idx_sessions_user_active;
DROP INDEX IF EXISTS idx_sessions_device_hash;
DROP INDEX IF EXISTS idx_sessions_device_id;
DROP TABLE IF EXISTS sessions;
