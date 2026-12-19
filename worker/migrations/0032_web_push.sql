CREATE TABLE push_tokens_new (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token TEXT NOT NULL UNIQUE,
  platform TEXT NOT NULL DEFAULT 'android'
    CHECK (platform IN ('android', 'ios', 'web')),
  session_id INTEGER REFERENCES user_sessions(id) ON DELETE CASCADE,
  push_recieve TEXT NOT NULL DEFAULT 'everyone'
    CHECK (push_recieve IN ('everyone', 'followers', 'disabled')),
  push_show_content TEXT NOT NULL DEFAULT 'everyone'
    CHECK (push_show_content IN ('everyone', 'followers', 'disabled')),
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch())
);

INSERT INTO push_tokens_new (
  id, user_id, token, platform, session_id, push_recieve, push_show_content, created_at, updated_at
)
SELECT
  id, user_id, token, platform, NULL, push_recieve, push_show_content, created_at, updated_at
FROM push_tokens;

DROP TABLE push_tokens;
ALTER TABLE push_tokens_new RENAME TO push_tokens;

CREATE INDEX IF NOT EXISTS idx_push_tokens_user_id ON push_tokens(user_id);
CREATE INDEX IF NOT EXISTS idx_push_tokens_session_id ON push_tokens(session_id);
