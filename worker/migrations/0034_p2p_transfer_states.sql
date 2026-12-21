CREATE TABLE IF NOT EXISTS p2p_transfer_states (
  message_id TEXT NOT NULL,
  user_id TEXT NOT NULL,
  transfer_id TEXT NOT NULL,
  status TEXT NOT NULL,
  updated_at INTEGER NOT NULL,
  meta_json TEXT,
  PRIMARY KEY (message_id, user_id),
  FOREIGN KEY (message_id) REFERENCES messages(id) ON DELETE CASCADE,
  FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

CREATE INDEX IF NOT EXISTS idx_p2p_transfer_states_transfer
  ON p2p_transfer_states(transfer_id);
