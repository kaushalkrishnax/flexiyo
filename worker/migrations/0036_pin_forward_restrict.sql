ALTER TABLE messages ADD COLUMN is_forwarded INTEGER NOT NULL DEFAULT 0 CHECK (is_forwarded IN (0, 1));
ALTER TABLE messages ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0 CHECK (is_pinned IN (0, 1));
CREATE INDEX IF NOT EXISTS idx_messages_chat_pinned ON messages(chat_id, is_pinned);
ALTER TABLE chats ADD COLUMN profile_a_restricted INTEGER NOT NULL DEFAULT 0 CHECK (profile_a_restricted IN (0, 1));
ALTER TABLE chats ADD COLUMN profile_b_restricted INTEGER NOT NULL DEFAULT 0 CHECK (profile_b_restricted IN (0, 1));
