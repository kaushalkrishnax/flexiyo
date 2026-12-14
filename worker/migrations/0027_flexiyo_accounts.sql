PRAGMA foreign_keys = OFF;

CREATE TABLE users_new (
  id TEXT PRIMARY KEY,
  password_hash TEXT NOT NULL,
  email TEXT,
  google_id TEXT,
  recovery_email TEXT,
  account_name TEXT,
  dob TEXT,
  primary_email_verified INTEGER NOT NULL DEFAULT 0 CHECK (primary_email_verified IN (0, 1)),
  recovery_email_verified INTEGER NOT NULL DEFAULT 0 CHECK (recovery_email_verified IN (0, 1)),
  password_reset_token_hash TEXT,
  password_reset_expires_at INTEGER,
  data_reset_scheduled_at INTEGER,
  deletion_scheduled_at INTEGER,
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);

INSERT INTO users_new (
  id,
  password_hash,
  email,
  google_id,
  recovery_email,
  primary_email_verified,
  created_at
)
SELECT
  id,
  password_hash,
  email,
  google_id,
  NULL,
  email_verified,
  created_at
FROM users;

DROP TABLE users;
ALTER TABLE users_new RENAME TO users;

CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);
CREATE INDEX IF NOT EXISTS idx_users_google_id ON users(google_id);
CREATE INDEX IF NOT EXISTS idx_users_data_reset ON users(data_reset_scheduled_at);
CREATE INDEX IF NOT EXISTS idx_users_deletion ON users(deletion_scheduled_at);

ALTER TABLE user_profiles ADD COLUMN deactivated_at INTEGER;
ALTER TABLE user_profiles ADD COLUMN deletion_scheduled_at INTEGER;
CREATE INDEX IF NOT EXISTS idx_user_profiles_deletion ON user_profiles(deletion_scheduled_at);

CREATE TABLE IF NOT EXISTS device_profile_mounts (
  session_id INTEGER NOT NULL REFERENCES user_sessions(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  mounted_at INTEGER NOT NULL,
  PRIMARY KEY (session_id, profile_id)
);
CREATE INDEX IF NOT EXISTS idx_device_profile_mounts_profile ON device_profile_mounts(profile_id);

PRAGMA foreign_keys = ON;
