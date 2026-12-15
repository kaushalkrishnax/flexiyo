ALTER TABLE users DROP COLUMN primary_email_verified;
ALTER TABLE user_sessions ADD COLUMN last_seen_at INTEGER;
