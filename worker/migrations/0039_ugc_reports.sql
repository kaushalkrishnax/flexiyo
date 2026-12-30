CREATE TABLE IF NOT EXISTS ugc_reports (
  id TEXT PRIMARY KEY,
  reporter_user_id TEXT NOT NULL,
  target_type TEXT NOT NULL CHECK (target_type IN ('flick', 'profile', 'chat', 'message')),
  target_id TEXT NOT NULL,
  target_owner_user_id TEXT,
  reason TEXT NOT NULL CHECK (reason IN ('csae_csam', 'harassment', 'spam', 'hate_speech', 'nudity', 'impersonation', 'other')),
  details TEXT,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'reviewing', 'resolved', 'dismissed')),
  created_at INTEGER NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_ugc_reports_status_created_at
  ON ugc_reports (status, created_at);

CREATE INDEX IF NOT EXISTS idx_ugc_reports_reporter_created_at
  ON ugc_reports (reporter_user_id, created_at);
