PRAGMA foreign_keys = OFF;

CREATE TABLE user_profiles (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  username TEXT NOT NULL,
  name TEXT,
  pronouns TEXT CHECK (pronouns IS NULL OR (json_valid(pronouns) AND json_type(pronouns) = 'array')),
  designation TEXT,
  bio_text TEXT,
  bio_links TEXT CHECK (bio_links IS NULL OR (json_valid(bio_links) AND json_type(bio_links) = 'array')),
  avatar_url TEXT,
  banner_url TEXT,
  posts_count INTEGER NOT NULL DEFAULT 0 CHECK (posts_count >= 0),
  followers_count INTEGER NOT NULL DEFAULT 0 CHECK (followers_count >= 0),
  following_count INTEGER NOT NULL DEFAULT 0 CHECK (following_count >= 0),
  origin_country TEXT,
  profile_number INTEGER NOT NULL CHECK (profile_number >= 1),
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (user_id, profile_number)
);

CREATE UNIQUE INDEX idx_user_profiles_username_nocase
  ON user_profiles(username COLLATE NOCASE);
CREATE INDEX idx_user_profiles_user_id
  ON user_profiles(user_id, profile_number);

INSERT INTO user_profiles (
  id,
  user_id,
  username,
  profile_number,
  created_at,
  updated_at
)
SELECT
  lower(hex(randomblob(16))),
  id,
  username,
  1,
  created_at,
  created_at
FROM users;

DROP INDEX IF EXISTS idx_users_username_nocase;

CREATE TABLE users_new (
  id TEXT PRIMARY KEY,
  password_hash TEXT NOT NULL,
  email TEXT,
  google_id TEXT,
  email_verified INTEGER NOT NULL DEFAULT 0 CHECK (email_verified IN (0, 1)),
  created_at INTEGER NOT NULL DEFAULT (unixepoch())
);

INSERT INTO users_new (id, password_hash, email, google_id, email_verified, created_at)
SELECT id, password_hash, email, google_id, email_verified, created_at FROM users;

DROP TABLE users;
ALTER TABLE users_new RENAME TO users;

CREATE INDEX IF NOT EXISTS idx_users_email ON users(email);
CREATE INDEX IF NOT EXISTS idx_users_google_id ON users(google_id);

CREATE TABLE followers (
  follower_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  following_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (follower_profile_id, following_profile_id),
  CHECK (follower_profile_id != following_profile_id)
);

CREATE INDEX idx_followers_following_profile_id
  ON followers(following_profile_id, created_at DESC);

CREATE TRIGGER trg_followers_after_insert
AFTER INSERT ON followers
BEGIN
  UPDATE user_profiles
  SET followers_count = followers_count + 1
  WHERE id = NEW.following_profile_id;

  UPDATE user_profiles
  SET following_count = following_count + 1
  WHERE id = NEW.follower_profile_id;
END;

CREATE TRIGGER trg_followers_after_delete
AFTER DELETE ON followers
BEGIN
  UPDATE user_profiles
  SET followers_count = MAX(0, followers_count - 1)
  WHERE id = OLD.following_profile_id;

  UPDATE user_profiles
  SET following_count = MAX(0, following_count - 1)
  WHERE id = OLD.follower_profile_id;
END;

PRAGMA foreign_keys = ON;
