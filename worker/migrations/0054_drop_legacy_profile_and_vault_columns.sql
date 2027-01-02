-- Remove remaining legacy columns after removing all backend and client references.
ALTER TABLE user_profiles DROP COLUMN posts_count;
ALTER TABLE user_key_vault DROP COLUMN recovery_updated_at;
