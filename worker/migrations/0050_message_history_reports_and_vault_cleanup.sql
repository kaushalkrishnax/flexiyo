ALTER TABLE messages ADD COLUMN v0_content TEXT NOT NULL DEFAULT '{}';
ALTER TABLE messages ADD COLUMN v1_content TEXT;
ALTER TABLE messages ADD COLUMN v2_content TEXT;
ALTER TABLE messages ADD COLUMN is_reported INTEGER NOT NULL DEFAULT 0 CHECK (is_reported IN (0, 1));
ALTER TABLE messages ADD COLUMN updated_at INTEGER;

UPDATE messages
SET v0_content = json_object(
  'c', ciphertext,
  'n', nonce,
  't', auth_tag,
  'k', key_epoch
);

ALTER TABLE messages DROP COLUMN ciphertext;
ALTER TABLE messages DROP COLUMN nonce;
ALTER TABLE messages DROP COLUMN auth_tag;

ALTER TABLE group_messages ADD COLUMN v0_content TEXT NOT NULL DEFAULT '{}';
ALTER TABLE group_messages ADD COLUMN v1_content TEXT;
ALTER TABLE group_messages ADD COLUMN v2_content TEXT;
ALTER TABLE group_messages ADD COLUMN is_reported INTEGER NOT NULL DEFAULT 0 CHECK (is_reported IN (0, 1));
ALTER TABLE group_messages ADD COLUMN updated_at INTEGER;

UPDATE group_messages
SET v0_content = json_object(
  'c', ciphertext,
  'n', nonce,
  't', auth_tag,
  'k', key_epoch
);

ALTER TABLE group_messages DROP COLUMN ciphertext;
ALTER TABLE group_messages DROP COLUMN nonce;
ALTER TABLE group_messages DROP COLUMN auth_tag;

DROP TABLE IF EXISTS legacy_chat_key_envelopes;
DROP TABLE IF EXISTS legacy_group_key_envelopes;

CREATE TABLE ugc_reports_new (
  id TEXT PRIMARY KEY,
  reporter_profile_id TEXT NOT NULL REFERENCES user_profiles(id),
  reported_profile_id TEXT REFERENCES user_profiles(id),
  reporter_session_id INTEGER REFERENCES user_sessions(id) ON DELETE SET NULL,
  type TEXT NOT NULL CHECK (type IN ('message', 'chat', 'profile', 'flick')),
  status TEXT NOT NULL DEFAULT 'pending',
  content TEXT NOT NULL,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch())
);

INSERT OR IGNORE INTO ugc_reports_new (
  id,
  reporter_profile_id,
  reported_profile_id,
  reporter_session_id,
  type,
  status,
  content,
  created_at,
  updated_at
)
SELECT
  id,
  (SELECT id FROM user_profiles WHERE user_id = ugc_reports.reporter_user_id LIMIT 1),
  (SELECT id FROM user_profiles WHERE user_id = ugc_reports.target_owner_user_id LIMIT 1),
  NULL,
  CASE
    WHEN target_type IN ('group', 'group_message') THEN 'message'
    ELSE target_type
  END,
  CASE
    WHEN status = 'open' THEN 'pending'
    ELSE status
  END,
  CASE
    WHEN context_json IS NOT NULL THEN context_json
    ELSE json_object(
      'id', id,
      'type', target_type,
      'metadata', json_object('targetId', target_id)
    )
  END,
  created_at,
  created_at
FROM ugc_reports;

DROP TABLE ugc_reports;
ALTER TABLE ugc_reports_new RENAME TO ugc_reports;

CREATE INDEX IF NOT EXISTS idx_ugc_reports_status_created_at
  ON ugc_reports(status, created_at);
CREATE INDEX IF NOT EXISTS idx_ugc_reports_reporter_created_at
  ON ugc_reports(reporter_profile_id, created_at);
