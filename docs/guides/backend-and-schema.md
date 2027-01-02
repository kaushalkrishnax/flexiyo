# Backend & Schema Design Guide

Authoritative rules for `worker/` and `worker/migrations/`. Read before adding or changing endpoints, queries, tables, or migrations.

## 1. Database & Migration Rules

- **Source of truth:** `worker/migrations/*.sql` is the authoritative runtime DDL for both Turso/libSQL (prod) and D1 (local/tests).
- **Lockstep metadata:** Whenever you add/edit a migration, update `worker/src/database/schema.ts` and `worker/src/database/indexes.ts` in the same change. `worker/tests/schema_sync.test.ts` enforces exact table + column parity.
- **Migration lifecycle:** Always use **expand → backfill → contract**:
  1. Add new columns/tables as nullable or defaulted.
  2. Backfill existing rows deterministically (e.g., `resolved_at = created_at` for non-pending rows).
  3. Update all SQL callers and types; run `stale_cleanup.test.ts`.
  4. Drop old columns/tables only after zero remaining references in `worker/src/` and `lib/`.
- **Turso row-read/write discipline:**
  - Keep hot-path columns **inline** on the owning table (e.g., `messages.{v0,v1,v2}_content`, `group_messages.{v0,v1,v2}_content`) — do not force an extra JOIN on every message read or extra write on every send.
  - Reuse existing extensible tables (`rate_limit_counters`, `key_envelopes`, `background_jobs`, `entity_settings`, `media_attachments`) for low-cardinality or cross-domain entities instead of adding single-purpose tables.
  - Do not keep dead legacy tables or zero-ref columns; client, worker, and DB are updated together.
- **SQL hygiene:** Count columns, placeholders, and `.bind(...)` arguments on every `INSERT`. Always add a contract test exercising the real REST repository path (not only DO paths).

## 2. API & Security Contracts

- **Validation:** Use Zod `.strict()` schemas on request bodies so unexpected/legacy fields (like `argon2idHash`) fail fast with `400`.
- **Safe projections:** Return **only** fields the client needs. Never return admin-encrypted `content`, `reporter_session_id`, `reported_profile_id`, passphrase hashes, or unused internal IDs.
- **Content resolution:** Always resolve latest encrypted message payload with `resolveLatestMessageContent(v0, v1, v2)` (`v2 > v1 > v0`) across REST reads and data exports.
- **WebSocket auth:** Require short-lived tickets (`POST /api/auth/ws-ticket`, 30s TTL, `typ: 'ws_ticket'`) via `?ticket=`. Never accept raw access JWTs in query strings (`?token=`).
- **Admin encryption:** Never encrypt arbitrary-size JSON directly with raw RSA-OAEP (2048/SHA-256 caps at 190 bytes). Use hybrid **AES-256-GCM + RSA-OAEP**.
- **Client/server parity:** Every path called from `lib/**/*.dart` must exist on a controller with matching HTTP method (`worker/tests/client_contract_matrix.test.ts`). Remove dead server routes when client wrappers are retired.

## 3. Repository & Module Structure

- Keep modules thin and layered: `*.controller.ts` (HTTP/Zod/auth) → `*.service.ts` (business rules) → `*.turso.repository.ts` (SQL only) + `*.types.ts` (DTOs/mappers).
- Do not add `// : STUB` placeholders or unreferenced helper methods.
