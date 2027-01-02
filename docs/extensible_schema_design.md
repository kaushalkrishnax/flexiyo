# Extensible Schema Design (Proposal)

Status: **Partially implemented** (migrations `0053`–`0057`).
- **Cut over & legacy dropped:** `rate_limit_counters` (replaced `export_rate_limits`, `vault_rate_limits`), `key_envelopes` (replaced `chat_key_envelopes`, `group_key_envelopes`, `private_feed_key_envelopes`), `background_jobs` (replaced `account_reset_jobs`).
- **Retained inline for read-row efficiency:** `messages.{v0,v1,v2}_content` and `group_messages.{v0,v1,v2}_content` stay inline on message tables (redundant `entity_contents` dual-writes removed). `data_export_jobs` retains its typed table.
Goal: allow future product features to add new `*_type` enum values and `*_json` payload shapes instead of proliferating single-purpose tables and nullable columns.

## Schema Source of Truth

`worker/migrations/*.sql` is the authoritative runtime DDL applied to both Turso/libSQL (production) and D1 (local/tests). `worker/src/database/schema.ts` stays in lockstep (enforced by `worker/tests/schema_sync.test.ts`) to provide Drizzle types and schema tooling.

## Proposed Generic Tables

### 1. `entity_contents`
Consolidates versioned encrypted/plaintext content across `messages`, `group_messages`, `notes`, and future ephemeral/channel posts.

```sql
CREATE TABLE entity_contents (
  id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL, -- 'chat_message' | 'group_message' | 'note' | ...
  entity_id TEXT NOT NULL,
  version INTEGER NOT NULL DEFAULT 0, -- 0 = initial, 1..N = edits
  vault_id TEXT,
  key_epoch INTEGER,
  payload_json TEXT NOT NULL, -- { c, n, t, k } for E2EE or feature-specific JSON
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (entity_type, entity_id, version)
);
CREATE INDEX idx_entity_contents_lookup ON entity_contents(entity_type, entity_id, version DESC);
```

### 2. `key_envelopes`
Unifies `chat_key_envelopes`, `group_key_envelopes`, `private_feed_key_envelopes`, and `user_wrapped_keys`.

```sql
CREATE TABLE key_envelopes (
  id TEXT PRIMARY KEY,
  scope_type TEXT NOT NULL, -- 'chat_epoch' | 'group_epoch' | 'private_feed' | 'flick' | 'media'
  scope_id TEXT NOT NULL,
  epoch INTEGER NOT NULL DEFAULT 0,
  recipient_user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  vault_id TEXT,
  cipher_algo TEXT NOT NULL,
  envelope_json TEXT NOT NULL, -- { ephemeralPublicKey, nonce, ciphertext, mac } or { wrappedKey }
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (scope_type, scope_id, epoch, recipient_user_id)
);
CREATE INDEX idx_key_envelopes_recipient ON key_envelopes(recipient_user_id, scope_type, scope_id, epoch);
```

### 3. `rate_limit_counters`
Unifies `export_rate_limits`, `vault_rate_limits`, and future per-endpoint/per-feature quotas.

```sql
CREATE TABLE rate_limit_counters (
  namespace TEXT NOT NULL, -- 'export' | 'vault' | 'reports' | 'auth'
  rate_key TEXT NOT NULL,
  count INTEGER NOT NULL DEFAULT 0,
  window_started_at INTEGER NOT NULL,
  locked_until INTEGER,
  updated_at INTEGER NOT NULL,
  PRIMARY KEY (namespace, rate_key)
);
```

### 4. `background_jobs`
Unifies `account_reset_jobs`, `data_export_jobs`, and future async jobs (media transcoding, moderation exports, key rewrap).

```sql
CREATE TABLE background_jobs (
  id TEXT PRIMARY KEY,
  job_type TEXT NOT NULL, -- 'account_reset' | 'data_export' | ...
  user_id TEXT NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  profile_id TEXT REFERENCES user_profiles(id) ON DELETE CASCADE,
  status TEXT NOT NULL,
  run_at INTEGER NOT NULL,
  locked_until INTEGER,
  attempt_count INTEGER NOT NULL DEFAULT 0,
  payload_json TEXT NOT NULL DEFAULT '{}',
  cursor_json TEXT,
  last_error TEXT,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX idx_background_jobs_claim ON background_jobs(job_type, status, run_at, locked_until);
CREATE INDEX idx_background_jobs_user ON background_jobs(user_id, job_type, created_at DESC);
```

### 5. `entity_settings`
Unifies `group_settings`, notification preferences, and per-chat/per-profile feature flags.

```sql
CREATE TABLE entity_settings (
  entity_type TEXT NOT NULL, -- 'group' | 'chat' | 'profile' | 'user'
  entity_id TEXT NOT NULL,
  settings_json TEXT NOT NULL DEFAULT '{}',
  updated_at INTEGER NOT NULL DEFAULT (unixepoch()),
  PRIMARY KEY (entity_type, entity_id)
);
```

### 6. `media_attachments`
Unifies `media` ownership/attachment edges across messages, group messages, flicks, notes, and future content types.

```sql
CREATE TABLE media_attachments (
  id TEXT PRIMARY KEY,
  entity_type TEXT NOT NULL, -- 'chat_message' | 'group_message' | 'flick' | 'note'
  entity_id TEXT NOT NULL,
  media_id TEXT NOT NULL REFERENCES media(id) ON DELETE CASCADE,
  position INTEGER NOT NULL DEFAULT 0,
  meta_json TEXT,
  created_at INTEGER NOT NULL DEFAULT (unixepoch()),
  UNIQUE (entity_type, entity_id, media_id)
);
CREATE INDEX idx_media_attachments_entity ON media_attachments(entity_type, entity_id, position);
```

## Migration Order & Rollout Pattern

Apply one domain at a time using **expand → dual-write → backfill → verify → cutover reads → contract**:

1. `rate_limit_counters` (lowest risk, ephemeral counters — no backfill needed)
2. `entity_settings` (small cardinality, easy parity diff)
3. `background_jobs` (low write rate, high auditability)
4. `media_attachments` (append-mostly join edges)
5. `key_envelopes` (security-critical; require cryptographic round-trip parity check before read cutover)
6. `entity_contents` (highest write volume; keep dual-write until p99 query plans and export parity pass)

For each table:
1. **Expand**: create the new generic table + indexes in an additive migration.
2. **Dual-write**: write to both legacy table(s) and the generic table inside the same `db.batch(...)`.
3. **Backfill**: run an idempotent chunked script (`INSERT OR IGNORE`) honoring `db_deletion_budget` / Turso row-read limits.
4. **Verify**: shadow-compare reads or run row-count + checksum scripts until mismatches == 0 for 7 days.
5. **Cutover reads**: switch repository SELECTs behind a feature flag/deploy.
6. **Contract**: stop writing legacy table, wait one release cycle, then drop legacy table in a dedicated migration and update `schema.ts` + `indexes.ts`.
