PRAGMA foreign_keys = OFF;

-- Expand -> backfill -> contract: replace pending_requests.is_approved/is_declined with status + resolved_at.
ALTER TABLE pending_requests ADD COLUMN status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'declined'));
ALTER TABLE pending_requests ADD COLUMN resolved_at INTEGER;

UPDATE pending_requests
SET
  status = CASE
    WHEN is_approved = 1 THEN 'approved'
    WHEN is_declined = 1 THEN 'declined'
    ELSE 'pending'
  END,
  resolved_at = CASE
    WHEN is_approved = 1 OR is_declined = 1 THEN created_at
    ELSE NULL
  END;

DROP INDEX IF EXISTS idx_pending_requests_receiver;
DROP INDEX IF EXISTS idx_pending_requests_receiver_open;
DROP INDEX IF EXISTS idx_pending_requests_sender;

CREATE TABLE pending_requests_new (
  id TEXT PRIMARY KEY,
  sender_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  receiver_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK (type IN ('message', 'follow')),
  content TEXT,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'declined')),
  resolved_at INTEGER,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (sender_id, receiver_id, type),
  CHECK (sender_id <> receiver_id)
);

INSERT INTO pending_requests_new (id, sender_id, receiver_id, type, content, status, resolved_at, created_at)
SELECT id, sender_id, receiver_id, type, content, status, resolved_at, created_at
FROM pending_requests;

DROP TABLE pending_requests;
ALTER TABLE pending_requests_new RENAME TO pending_requests;

CREATE INDEX idx_pending_requests_receiver
  ON pending_requests(receiver_id, type, status, created_at DESC);
CREATE INDEX idx_pending_requests_receiver_open
  ON pending_requests(receiver_id, created_at DESC) WHERE status = 'pending';
CREATE INDEX idx_pending_requests_sender
  ON pending_requests(sender_id, type);

-- Rebuild calls without dead status and ended_at columns.
DROP INDEX IF EXISTS idx_calls_origin_status;
DROP INDEX IF EXISTS idx_calls_status;

CREATE TABLE calls_new (
  id TEXT PRIMARY KEY,
  origin_chat_id TEXT NOT NULL,
  origin_type TEXT NOT NULL CHECK (origin_type IN ('chat', 'group')),
  created_by_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  mode TEXT NOT NULL CHECK (mode IN ('audio', 'video')),
  is_group_call INTEGER NOT NULL DEFAULT 0 CHECK (is_group_call IN (0, 1)),
  transport TEXT NOT NULL DEFAULT 'p2p' CHECK (transport IN ('p2p', 'sfu', 'agora')),
  screen_share_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  participant_count INTEGER NOT NULL DEFAULT 0,
  started_at INTEGER NOT NULL DEFAULT (unixepoch())
);

INSERT INTO calls_new (
  id, origin_chat_id, origin_type, created_by_profile_id, mode,
  is_group_call, transport, screen_share_profile_id, participant_count, started_at
)
SELECT
  id, origin_chat_id, origin_type, created_by_profile_id, mode,
  is_group_call, transport, screen_share_profile_id, participant_count, started_at
FROM calls;

DROP TABLE calls;
ALTER TABLE calls_new RENAME TO calls;

CREATE INDEX idx_calls_origin ON calls(origin_chat_id);

-- Rebuild call_participants without dead invited_by_profile_id and invite_chat_id columns.
DROP INDEX IF EXISTS idx_call_participants_profile;

CREATE TABLE call_participants_new (
  call_id TEXT NOT NULL REFERENCES calls(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  state TEXT NOT NULL CHECK (state IN ('ringing', 'joined', 'declined', 'left', 'cancelled')),
  joined_at INTEGER,
  left_at INTEGER,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (call_id, profile_id)
);

INSERT INTO call_participants_new (call_id, profile_id, state, joined_at, left_at, updated_at)
SELECT call_id, profile_id, state, joined_at, left_at, updated_at
FROM call_participants;

DROP TABLE call_participants;
ALTER TABLE call_participants_new RENAME TO call_participants;

CREATE INDEX idx_call_participants_profile ON call_participants(profile_id, state);

-- Drop write-only p2p_transfer_states.meta_json.
ALTER TABLE p2p_transfer_states DROP COLUMN meta_json;

-- Rebuild chat_user_state without write-only active_call_* columns.
DROP INDEX IF EXISTS idx_chat_user_state_profile;

CREATE TABLE chat_user_state_new (
  chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  unread_count INTEGER NOT NULL DEFAULT 0,
  last_read_at INTEGER,
  peer_seen_at INTEGER,
  PRIMARY KEY (chat_id, profile_id)
);

INSERT INTO chat_user_state_new (chat_id, profile_id, unread_count, last_read_at, peer_seen_at)
SELECT chat_id, profile_id, unread_count, last_read_at, peer_seen_at
FROM chat_user_state;

DROP TABLE chat_user_state;
ALTER TABLE chat_user_state_new RENAME TO chat_user_state;

CREATE INDEX idx_chat_user_state_profile ON chat_user_state(profile_id, chat_id);

-- Rebuild group_user_state without write-only active_call_* columns.
DROP INDEX IF EXISTS idx_group_user_state_profile;

CREATE TABLE group_user_state_new (
  group_id TEXT NOT NULL REFERENCES groups(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  unread_count INTEGER NOT NULL DEFAULT 0,
  read_receipts_enabled INTEGER NOT NULL DEFAULT 1 CHECK (read_receipts_enabled IN (0, 1)),
  typing_indicator_enabled INTEGER NOT NULL DEFAULT 1 CHECK (typing_indicator_enabled IN (0, 1)),
  is_muted INTEGER NOT NULL DEFAULT 0 CHECK (is_muted IN (0, 1)),
  is_restricted INTEGER NOT NULL DEFAULT 0 CHECK (is_restricted IN (0, 1)),
  is_blocked INTEGER NOT NULL DEFAULT 0 CHECK (is_blocked IN (0, 1)),
  last_read_at INTEGER,
  peer_seen_at INTEGER,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (group_id, profile_id)
);

INSERT INTO group_user_state_new (
  group_id, profile_id, unread_count, read_receipts_enabled, typing_indicator_enabled,
  is_muted, is_restricted, is_blocked, last_read_at, peer_seen_at, updated_at
)
SELECT
  group_id, profile_id, unread_count, read_receipts_enabled, typing_indicator_enabled,
  is_muted, is_restricted, is_blocked, last_read_at, peer_seen_at, updated_at
FROM group_user_state;

DROP TABLE group_user_state;
ALTER TABLE group_user_state_new RENAME TO group_user_state;

CREATE INDEX idx_group_user_state_profile ON group_user_state(profile_id, group_id);

PRAGMA foreign_keys = ON;
