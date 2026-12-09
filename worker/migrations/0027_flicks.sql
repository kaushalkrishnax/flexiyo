CREATE TABLE flicks (
  id TEXT PRIMARY KEY,
  profile_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  camera_view TEXT NOT NULL CHECK (camera_view IN ('rear', 'front')),
  view_policy TEXT NOT NULL CHECK (view_policy IN ('once', 'twice')),
  flick_url TEXT NOT NULL,
  created_at INTEGER NOT NULL
);

CREATE INDEX idx_flicks_profile_created
  ON flicks(profile_id, created_at ASC);

CREATE TABLE flick_views (
  id TEXT PRIMARY KEY,
  flick_id TEXT NOT NULL REFERENCES flicks(id) ON DELETE CASCADE,
  viewer_id TEXT NOT NULL REFERENCES user_profiles(id) ON DELETE CASCADE,
  view_times TEXT NOT NULL CHECK (view_times IN ('once', 'twice')),
  viewed_at INTEGER NOT NULL
);

CREATE UNIQUE INDEX idx_flick_views_flick_viewer
  ON flick_views(flick_id, viewer_id);
