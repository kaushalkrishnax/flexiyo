ALTER TABLE user_sessions ADD COLUMN role TEXT NOT NULL DEFAULT 'companion'
  CHECK (role IN ('primary', 'companion'));
ALTER TABLE user_sessions ADD COLUMN device_name TEXT;
ALTER TABLE user_sessions ADD COLUMN platform TEXT;
ALTER TABLE user_sessions ADD COLUMN last_seen_at INTEGER;

UPDATE user_sessions
SET last_seen_at = created_at
WHERE last_seen_at IS NULL;

UPDATE user_sessions
SET role = 'primary'
WHERE id IN (
  SELECT MIN(id)
  FROM user_sessions
  WHERE status = 'active'
  GROUP BY user_id
);

CREATE TABLE IF NOT EXISTS companion_pairing_requests (
  id TEXT PRIMARY KEY,
  manual_code TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'approved', 'claimed', 'cancelled', 'expired')),
  installation_id TEXT NOT NULL,
  identity_public_key TEXT NOT NULL,
  ephemeral_public_key TEXT NOT NULL,
  device_name TEXT,
  platform TEXT,
  user_id TEXT REFERENCES users(id) ON DELETE CASCADE,
  approver_device_id INTEGER,
  approver_ephemeral_public TEXT,
  approved_device_id INTEGER,
  encrypted_session_nonce TEXT,
  encrypted_session_ciphertext TEXT,
  encrypted_session_mac TEXT,
  history_r2_key TEXT,
  history_uploaded_at INTEGER,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL,
  approved_at INTEGER,
  claimed_at INTEGER
);

CREATE INDEX IF NOT EXISTS idx_companion_pairing_code
  ON companion_pairing_requests(manual_code, status);
CREATE INDEX IF NOT EXISTS idx_companion_pairing_expires
  ON companion_pairing_requests(expires_at);
CREATE INDEX IF NOT EXISTS idx_user_sessions_last_seen
  ON user_sessions(user_id, role, status, last_seen_at);
