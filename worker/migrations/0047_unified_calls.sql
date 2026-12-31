ALTER TABLE chats ADD COLUMN active_call_id TEXT;
ALTER TABLE chats ADD COLUMN active_call_mode TEXT CHECK (active_call_mode IN ('audio', 'video'));
ALTER TABLE chats ADD COLUMN active_call_is_group INTEGER NOT NULL DEFAULT 0 CHECK (active_call_is_group IN (0, 1));
ALTER TABLE chats ADD COLUMN active_call_participant_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE chats ADD COLUMN active_call_started_at INTEGER;

ALTER TABLE chat_user_state ADD COLUMN active_call_id TEXT;
ALTER TABLE chat_user_state ADD COLUMN active_call_mode TEXT CHECK (active_call_mode IN ('audio', 'video'));
ALTER TABLE chat_user_state ADD COLUMN active_call_is_group INTEGER NOT NULL DEFAULT 0 CHECK (active_call_is_group IN (0, 1));
ALTER TABLE chat_user_state ADD COLUMN active_call_participant_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE chat_user_state ADD COLUMN active_call_started_at INTEGER;

ALTER TABLE groups ADD COLUMN active_call_id TEXT;
ALTER TABLE groups ADD COLUMN active_call_mode TEXT CHECK (active_call_mode IN ('audio', 'video'));
ALTER TABLE groups ADD COLUMN active_call_is_group INTEGER NOT NULL DEFAULT 0 CHECK (active_call_is_group IN (0, 1));
ALTER TABLE groups ADD COLUMN active_call_participant_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE groups ADD COLUMN active_call_started_at INTEGER;

ALTER TABLE group_user_state ADD COLUMN active_call_id TEXT;
ALTER TABLE group_user_state ADD COLUMN active_call_mode TEXT CHECK (active_call_mode IN ('audio', 'video'));
ALTER TABLE group_user_state ADD COLUMN active_call_is_group INTEGER NOT NULL DEFAULT 0 CHECK (active_call_is_group IN (0, 1));
ALTER TABLE group_user_state ADD COLUMN active_call_participant_count INTEGER NOT NULL DEFAULT 0;
ALTER TABLE group_user_state ADD COLUMN active_call_started_at INTEGER;

CREATE TABLE IF NOT EXISTS calls (
  id TEXT PRIMARY KEY,
  origin_chat_id TEXT NOT NULL,
  origin_type TEXT NOT NULL CHECK (origin_type IN ('chat', 'group')),
  created_by_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  mode TEXT NOT NULL CHECK (mode IN ('audio', 'video')),
  is_group_call INTEGER NOT NULL DEFAULT 0 CHECK (is_group_call IN (0, 1)),
  transport TEXT NOT NULL DEFAULT 'p2p' CHECK (transport IN ('p2p', 'sfu', 'agora')),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'ended')),
  screen_share_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  participant_count INTEGER NOT NULL DEFAULT 0,
  started_at INTEGER NOT NULL DEFAULT (unixepoch()),
  ended_at INTEGER
);

CREATE TABLE IF NOT EXISTS call_participants (
  call_id TEXT NOT NULL REFERENCES calls(id) ON DELETE CASCADE,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  invited_by_profile_id TEXT REFERENCES user_profiles(id) ON DELETE SET NULL,
  invite_chat_id TEXT,
  state TEXT NOT NULL CHECK (state IN ('ringing', 'joined', 'declined', 'left', 'cancelled')),
  joined_at INTEGER,
  left_at INTEGER,
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (call_id, profile_id)
);

CREATE INDEX IF NOT EXISTS idx_calls_origin_status ON calls(origin_chat_id, status);
CREATE INDEX IF NOT EXISTS idx_calls_status ON calls(status, started_at);
CREATE INDEX IF NOT EXISTS idx_call_participants_profile ON call_participants(profile_id, state);
CREATE INDEX IF NOT EXISTS idx_chats_active_call ON chats(active_call_id);
CREATE INDEX IF NOT EXISTS idx_groups_active_call ON groups(active_call_id);
