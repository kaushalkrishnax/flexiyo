-- Track session-scoped secondary key vault unlocks (JSON array of vault_id strings).
ALTER TABLE user_sessions ADD COLUMN unlocked_vault_ids TEXT NOT NULL DEFAULT '[]';
