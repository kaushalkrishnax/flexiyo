CREATE TABLE close_friends (
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  friend_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (profile_id, friend_profile_id)
);

CREATE INDEX idx_close_friends_friend
  ON close_friends(friend_profile_id, profile_id);

CREATE TABLE private_feed_keys (
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  scope TEXT NOT NULL DEFAULT 'friends' CHECK (scope IN ('friends', 'close_friends')),
  current_epoch INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (profile_id, scope)
);

CREATE TABLE private_feed_key_envelopes (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  owner_profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  scope TEXT NOT NULL DEFAULT 'friends' CHECK (scope IN ('friends', 'close_friends')),
  epoch INTEGER NOT NULL,
  recipient_device_id INTEGER NOT NULL,
  sender_device_id INTEGER NOT NULL,
  ephemeral_public_key TEXT NOT NULL,
  nonce TEXT NOT NULL,
  ciphertext TEXT NOT NULL,
  mac TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  UNIQUE (owner_profile_id, scope, epoch, recipient_device_id)
);

CREATE INDEX idx_private_feed_key_envelopes_device_owner_epoch
  ON private_feed_key_envelopes(recipient_device_id, owner_profile_id, scope, epoch);

ALTER TABLE flicks ADD COLUMN scope TEXT NOT NULL DEFAULT 'friends' CHECK (scope IN ('friends', 'close_friends'));
ALTER TABLE flicks ADD COLUMN encryption_version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE flicks ADD COLUMN key_epoch INTEGER NOT NULL DEFAULT 0;
ALTER TABLE flicks ADD COLUMN media_nonce TEXT;
ALTER TABLE flicks ADD COLUMN media_auth_tag TEXT;
ALTER TABLE flicks ADD COLUMN caption_ciphertext TEXT;
ALTER TABLE flicks ADD COLUMN caption_nonce TEXT;
ALTER TABLE flicks ADD COLUMN caption_auth_tag TEXT;
