-- Backfill and drop legacy per-domain key envelope tables replaced by key_envelopes.
INSERT OR IGNORE INTO key_envelopes (
  id, scope_type, scope_id, epoch, recipient_user_id, vault_id,
  sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, metadata_json, created_at
)
SELECT
  id, 'chat', chat_id, epoch, recipient_user_id, vault_id,
  sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, '{}', created_at
FROM chat_key_envelopes;

INSERT OR IGNORE INTO key_envelopes (
  id, scope_type, scope_id, epoch, recipient_user_id, vault_id,
  sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, metadata_json, created_at
)
SELECT
  id, 'group', group_id, epoch, recipient_user_id, vault_id,
  sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, '{}', created_at
FROM group_key_envelopes;

INSERT OR IGNORE INTO key_envelopes (
  id, scope_type, scope_id, epoch, recipient_user_id, vault_id,
  sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, metadata_json, created_at
)
SELECT
  lower(hex(randomblob(16))), 'private_feed', owner_profile_id || ':' || scope, epoch, recipient_user_id, vault_id,
  sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, '{}', created_at
FROM private_feed_key_envelopes;

DROP TABLE chat_key_envelopes;
DROP TABLE group_key_envelopes;
DROP TABLE private_feed_key_envelopes;
