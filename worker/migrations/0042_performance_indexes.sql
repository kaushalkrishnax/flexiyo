CREATE INDEX IF NOT EXISTS idx_messages_expires_active ON messages(expires_at) WHERE expires_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_pending_requests_receiver_open ON pending_requests(receiver_id, created_at DESC) WHERE is_declined = 0 AND is_approved = 0;
CREATE INDEX IF NOT EXISTS idx_user_wrapped_keys_user_created_id ON user_wrapped_keys(user_id, created_at ASC, id ASC);
CREATE INDEX IF NOT EXISTS idx_flicks_created_at ON flicks(created_at ASC);
CREATE INDEX IF NOT EXISTS idx_flick_views_reactions ON flick_views(flick_id, viewed_at DESC) WHERE viewer_reaction IS NOT NULL;
