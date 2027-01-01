# Flexiyo Backend Architecture

NestJS + GraphQL-ready modular TypeScript layout running on Cloudflare Workers with Turso/libSQL, R2, Workers AI, and SQLite-backed Durable Objects.

## Folder Tree

```text
worker/src/
  index.ts                 Thin entrypoint (fetch, scheduled, ChatRoom export)
  container.ts             Per-request / per-cron composition root
  types.ts                 Env bindings and shared DB row / DO event types
  core/
    app-error.ts           AppError with stable code, HTTP status, legacyBody
    clock.ts               Clock interface, SystemClock, utcDayString
    config.ts              Typed AppConfig built once from Env
    db.ts                  SqlDatabase / SqlStatement wrapper for libSQL & D1
    http.ts                jsonResponse, errorResponse, appErrorToResponse
    message-rate-limit.ts  Isolate-level anti-surge & duplicate message limiter
    pagination.ts          CursorPage / OffsetPage types and integer parser
    validation.ts          Bounded JSON body parser & UUID validator
  ports/
    ai.port.ts             Image safety moderation contract
    crypto.port.ts         Pure Web Crypto, password hashing, JWT, HMAC, OTP
    mail.port.ts           Email delivery contract
    push.port.ts           FCM + Web Push contract
    realtime.port.ts       Room broadcast, disconnect, inbox notify contract
    releases.port.ts       App release listing contract
    storage.port.ts        Object storage contract
    turn.port.ts           TURN/ICE credential contract
  adapters/
    brevo-mail.adapter.ts        Brevo HTTP v3 email sender
    cloudflare-turn.adapter.ts   Cloudflare Realtime TURN credential fetcher
    durable-object.adapter.ts    DO /broadcast & /disconnect-device adapter
    fcm-web-push.adapter.ts      FCM HTTP v1 + VAPID Web Push sender
    github-releases.adapter.ts   GitHub Releases API client
    r2-storage.adapter.ts        Cloudflare R2 bucket adapter
    workers-ai.adapter.ts        Workers AI vision moderation adapter
  middleware/
    auth.ts                JWT + revocation + profile + installation middleware
    cors.ts                CORS headers, preflight, response wrapper
    device.ts              Request device lookup & v2 active-device checks
    rateLimit.ts           In-memory IP/path limiter (plus unused DB helper)
  realtime/
    chat-room.ts           ChatRoom Durable Object (WebSocket hibernation)
    window-budget.ts       Pure fixed-window counter for WS attachments
  database/
    indexes.ts             Cold-start ensureTursoIndexes DDL guard
    db.ts                  Legacy Drizzle helper (flagged, unused at runtime)
    schema.ts              Legacy Drizzle schema (flagged, unused at runtime)
  modules/                 22 domain modules (see list below)
```

## Domain Modules (`worker/src/modules/`)

- `accounts/` — Account overview, primary email, DOB, password OTP, data-reset/deletion schedules (`/api/account/*`).
- `auth/` — Register, login, logout, Google OAuth, username check, email verification codes (`/api/auth/*`).
- `calls/` — ICE/TURN credentials and call ring/cancel signaling notifications (`/api/calls/*`).
- `chats/` — Chat creation/listing, settings, disappear timer, restrict, pin, block flags (`/api/chats/*`).
- `devices/` — E2EE device registration, identity key lookup, disable/enable/remove/primary transfer (`/api/devices/*`).
- `flicks/` — Close friends, encrypted feed keys, ephemeral photo flicks (`/api/close-friends`, `/api/feed-key/*`, `/api/flicks*`).
- `health/` — Liveness probes (`/health`, `/api/health`).
- `inbox/` — Aggregated inbox snapshot composing chats, notes, and requests (`/api/inbox`).
- `keys/` — Conversation key epochs, device key envelopes, v2 envelope validators (`/api/chats/:id/key-*`).
- `limits/` — Shared daily/windowed quota tracking (`user_limits`).
- `maintenance/` — Hourly pruning of revocations, buckets, OTPs, pairing rows, companion inactivity, scheduled resets/deletions.
- `media/` — Encrypted media upload/download/view-once policy, byte quotas, hourly expired media purge (`/api/media*`).
- `messages/` — Message listing, send, edit, unsend, react, pin, forward, read receipts, expiry cleanup (`/api/chats/:id/messages*`, `/api/chats/:id/read`).
- `notes/` — 24h status notes CRUD and hourly expiry cleanup (`/api/notes*`).
- `p2p/` — P2P file transfer milestone state updates and peer notifications (`/api/p2p/transfers/:messageId/state`).
- `pairing/` — Legacy token pairing, companion QR/manual pairing, encrypted history transfer (`/api/devices/pairing/*`).
- `profiles/` — Multi-profile CRUD, public profiles, avatars/banners, follow/mates graph, mount/unmount, deactivate/reactivate, transfer (`/api/profiles/*`, `/api/users/me/profiles*`).
- `push/` — VAPID public key, FCM & Web Push token registration, message/request/call push dispatch (`/api/push/*`).
- `requests/` — Follow and message request listing, creation, accept/decline (`/api/requests*`).
- `stickers/` — AI-moderated PNG sticker cutouts with inline PNG resize (`/api/stickers/cutouts*`).
- `update/` — Android release version check via GitHub Releases (`/api/update/check`).
- `users/` — Authenticated user summary, notification mode, prefix user search (`/api/users/*`).

## Dependency Rules

- `*.service.ts` may import ONLY: `*.repository.interface.ts`, `*.types.ts`, `*.dto.ts`, `core/{app-error,clock,config,pagination,validation,message-rate-limit}.ts`, `ports/*.ts`, sibling module validators/types/services, and pure module helpers (such as `stickers/png-resize.ts`).
- `*.service.ts` must NEVER import: `Env`, `Request`, `Response`, `R2Bucket`, `ExecutionContext`, `DurableObjectNamespace`, or `@libsql/client/web`.
- ALL SQL lives strictly inside `*.turso.repository.ts` (plus `realtime/chat-room.ts`, `middleware/{auth,device}.ts`, `database/indexes.ts`, and the WS preflight lookup in `index.ts`).
- `*.controller.ts` parses/validates HTTP input, delegates to its service, maps `AppError` via `appErrorToResponse`, and preserves exact legacy JSON/headers/status codes.
- `container.ts` wires all adapters, repositories, and services per request/cron via `createAppContainer(env, ctx)`. No global mutable request or user state is stored.

## Entrypoint Exports (`worker/src/index.ts`)

- Default export: `{ fetch, scheduled }`.
- HTTP routers: `createHealthRouter()` plus 19 domain routers covering all 133 endpoints.
- WebSocket upgrade routes: `/api/ws/inbox` (DO room `inbox:<userId>`) and `/api/ws/:chatId` (DO room `<chatId>`).
- Scheduled cron (`0 * * * *`): runs `runCleanExpiredMessagesJob`, `runCleanExpiredNotesJob`, `runPurgeExpiredMediaJob`, `runPruneOperationalDataJob` with per-task error isolation.
- Named Durable Object export: `export { ChatRoom }` (binding `CHAT_ROOM`, SQLite storage).
- Named router export: `export { router }`.

## Adding a New Domain Module

1. Create `worker/src/modules/<domain>/` with:
   - `<domain>.types.ts` — pure domain types and mappers.
   - `<domain>.dto.ts` — input/output DTOs and lightweight Zod validators (when needed).
   - `<domain>.repository.interface.ts` — persistence contract returning domain types.
   - `<domain>.turso.repository.ts` — parameterized SQL using `SqlDatabase`.
   - `<domain>.service.ts` — pure business logic (no Cloudflare/libSQL imports).
   - `<domain>.controller.ts` — `create<Domain>Router(getService)` thin `itty-router` adapter.
   - `<domain>.jobs.ts` — optional cron adapter if the module owns scheduled tasks.
   - `index.ts` — barrel exports.
2. Wire the repository and service in `worker/src/container.ts` inside `createAppContainer` and expose it on `AppContainer`.
3. Register `create<Domain>Router((req, env) => getRequestContainer(req, env).<domain>Service)` in `worker/src/index.ts`.
4. Add/update characterization tests and run `bun run type-check`.

## Database Migrations & Key Tables

- Migration history: `worker/migrations/0001_core.sql` through `0036_pin_forward_restrict.sql` (note duplicate prefix `0022_notification_preferences.sql` and `0022_rename_bio_work_and_based_in.sql`).
- Core tables:
  - Accounts & sessions: `users`, `user_sessions`, `token_revocations`, `email_verification_codes`, `pairing_sessions`, `companion_pairing_requests`, `user_limits`.
  - Profiles & social: `user_profiles`, `device_profile_mounts`, `followers`, `pending_requests`, `user_blocks`, `close_friends`.
  - Messaging & keys: `chats`, `chat_user_state`, `messages`, `message_reactions`, `chat_key_epochs`, `chat_key_envelopes`, `group_key_envelopes`, `user_identity_keys`.
  - Media, flicks, notes, stickers, push: `media`, `media_views`, `flicks`, `flick_views`, `feed_keys`, `notes`, `sticker_cutouts`, `push_tokens`.
- Notable payload quirks:
  - Timestamps are Unix seconds (integer) everywhere except WS/rate-limit windows (milliseconds).
  - Messages are strictly v2 (`encryptionVersion: 2`, XChaCha20-Poly1305 `ciphertext`/`nonce`/`authTag`/`keyEpoch`). Multi-photo messages accept `mediaIds` (capped at 10) plus legacy `mediaId`.
  - `messages.is_sent_by_me` and `messages.reaction` are computed in SQL queries, not stored columns.
  - `push_tokens.push_recieve` retains its historical typo column name for client compatibility.
  - Flicks TTL is 24 hours (`FLICK_TTL_SECONDS`). Media TTL defaults to `MEDIA_TTL_DAYS` (14 days). Notes expire after 24 hours.
  - `ChatRoom` DO storage key is `room_meta`; WS auto ping/pong frames are `{"type":"ping"}` / `{"type":"pong"}`.
  - Profile/chat block flags return `is_blocked_by_me` and `is_blocked_by_other` so blockers retain view/unblock access while hiding availability from blocked users.

## Active Wrangler Bindings & Config (`worker/cloudflare.config.ts`)

- Worker name: `flexiyo`, compatibility date `2025-09-06`, flags `["nodejs_compat"]`, smart placement, cache enabled, cron `0 * * * *`.
- Bindings: `MEDIA` (R2 `flexiyo-media`), `CHAT_ROOM` (DO `ChatRoom`, SQLite storage), `AI` (Workers AI).
- Text vars: `BREVO_SENDER_EMAIL`, `BREVO_SENDER_NAME`, `CORS_ORIGIN`, `GOOGLE_OAUTH_CLIENT_ID`, `MEDIA_DAILY_DOWNLOAD_BYTES`, `MEDIA_DAILY_UPLOAD_BYTES`, `MEDIA_MAX_UPLOAD_BYTES`, `MEDIA_TTL_DAYS`, `TURSO_DB_URL`, `USER_WORKERS_AI_PER_DAY_LIMIT`.
- Secrets / runtime env: `JWT_SECRET`, `TURSO_DB_TOKEN`, `BREVO_API_KEY`, `GITHUB_TOKEN`, `FCM_SERVICE_ACCOUNT`, `VAPID_PUBLIC_KEY`, `VAPID_PRIVATE_KEY`, `VAPID_SUBJECT`, `CLOUDFLARE_TURN_KEY_ID`, `CLOUDFLARE_TURN_API_TOKEN`, `UPDATE_GITHUB_REPO`, `DB` (D1 fallback for local/Vitest).
