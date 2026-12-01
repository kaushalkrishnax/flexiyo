PRAGMA foreign_keys = ON;

CREATE TABLE message_effects (
  message_id TEXT PRIMARY KEY REFERENCES messages(id) ON DELETE CASCADE,
  effect_id TEXT NOT NULL CHECK (effect_id IN ('hearts', 'fire', 'water', 'pet_fur', 'sparkle')),
  sender_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);
CREATE INDEX idx_message_effects_sender ON message_effects(sender_id);

CREATE TABLE sessions (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  jti TEXT NOT NULL UNIQUE,
  device_id INTEGER REFERENCES devices(id) ON DELETE SET NULL,
  session_device_hash TEXT NOT NULL,
  is_paired INTEGER NOT NULL DEFAULT 0 CHECK (is_paired IN (0, 1)),
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  revoked_at INTEGER
);
CREATE INDEX idx_sessions_user_active ON sessions(user_id, revoked_at);
CREATE INDEX idx_sessions_device_hash ON sessions(session_device_hash, revoked_at);
CREATE INDEX idx_sessions_device_id ON sessions(device_id);

ALTER TABLE devices ADD COLUMN session_device_hash TEXT;
ALTER TABLE devices ADD COLUMN revalidation_required INTEGER NOT NULL DEFAULT 0 CHECK (revalidation_required IN (0, 1));
CREATE INDEX idx_devices_session_hash ON devices(user_id, session_device_hash);

CREATE TABLE pairing_tokens (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  initiator_device_id INTEGER NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  manual_code TEXT NOT NULL UNIQUE,
  encrypted_key_bundle TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  expires_at INTEGER NOT NULL,
  claimed_at INTEGER
);
CREATE INDEX idx_pairing_tokens_expires ON pairing_tokens(expires_at);
