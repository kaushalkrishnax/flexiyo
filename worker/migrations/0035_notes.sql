CREATE TABLE IF NOT EXISTS notes (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL UNIQUE REFERENCES user_profiles(id) ON DELETE CASCADE,
  audience TEXT NOT NULL DEFAULT 'friends' CHECK (audience IN ('friends', 'close_friends')),
  text TEXT CHECK (text IS NULL OR length(text) <= 100),
  color TEXT,
  music_json TEXT,
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_notes_expires_at
  ON notes(expires_at, created_at DESC);

CREATE TABLE IF NOT EXISTS note_likes (
  note_id TEXT NOT NULL,
  user_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (note_id, user_id),
  FOREIGN KEY (note_id) REFERENCES notes(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_note_likes_note_created
  ON note_likes(note_id, created_at DESC);
