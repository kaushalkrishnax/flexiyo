PRAGMA foreign_keys = ON;

-- `consumed` tracks exhausted view quotas. It used to be flipped at send
-- time, which made every uploaded photo/voice note look expired to the
-- recipient. Track message attachment separately.
ALTER TABLE media ADD COLUMN attached INTEGER NOT NULL DEFAULT 0
  CHECK (attached IN (0, 1));

UPDATE media
SET attached = 1
WHERE id IN (SELECT media_id FROM messages WHERE media_id IS NOT NULL);

-- Repair media broken by the send-time `consumed = 1` write.
UPDATE media
SET consumed = 0
WHERE id IN (SELECT media_id FROM messages WHERE media_id IS NOT NULL);

CREATE INDEX IF NOT EXISTS idx_media_attached ON media(attached);
