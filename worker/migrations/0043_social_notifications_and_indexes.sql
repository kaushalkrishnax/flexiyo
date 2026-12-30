ALTER TABLE messages ADD COLUMN reaction TEXT;

UPDATE messages
SET reaction = (
  SELECT json_group_object(mr.profile_id, mr.emoji)
  FROM message_reactions mr
  WHERE mr.message_id = messages.id
)
WHERE EXISTS (
  SELECT 1 FROM message_reactions mr WHERE mr.message_id = messages.id
);

CREATE TABLE IF NOT EXISTS notifications (
  id TEXT PRIMARY KEY,
  recipient_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  actor_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK (type IN ('note_liked', 'note_shared', 'flick_shared', 'flick_reacted')),
  entity_id TEXT,
  emoji TEXT,
  count INTEGER NOT NULL DEFAULT 1,
  is_read INTEGER NOT NULL DEFAULT 0 CHECK (is_read IN (0, 1)),
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);

CREATE INDEX IF NOT EXISTS idx_notifications_recipient_created ON notifications(recipient_profile_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_recipient_unread ON notifications(recipient_profile_id) WHERE is_read = 0;
CREATE INDEX IF NOT EXISTS idx_flicks_profile_created ON flicks(profile_id, created_at DESC);
