PRAGMA foreign_keys = ON;

CREATE TABLE sticker_cutouts (
  id TEXT PRIMARY KEY,
  creator_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  title TEXT NOT NULL,
  cutout_url TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_sticker_cutouts_creator ON sticker_cutouts(creator_id, created_at DESC);
