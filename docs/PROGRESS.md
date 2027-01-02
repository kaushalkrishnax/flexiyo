# Flexiyo Progress Snapshot

## Project status

Flexiyo (`v1.0.7-beta.3`) is an end-to-end encrypted messenger across Flutter (Android, macOS, iOS, Web) and Cloudflare Workers / Durable Objects / Turso (libSQL). New messages use conversation-key encryption (XChaCha20-Poly1305) with per-user key envelopes.

## Implemented in v1.0.7-beta.3

- **Reports Tracking & Safety (`lib/screens/settings/reports_screen.dart`, `lib/widgets/safety/report_sheet.dart`, `worker/src/modules/reports/`):**
  - Added `GET /api/v1/reports` with safe caller projection (`id`, `type`, `reason`, `status`, `createdAt`, `updatedAt`, `targetLabel`, `timeline`, `resolvedNote`), migration `0051_reports_read_and_reason.sql`, and hybrid AES-256-GCM + RSA-OAEP admin payload encryption.
  - Removed `argon2idHash` / passphrase hashing from both client and server; added `/settings/reports` order-tracking UI with filters and status stepper popup, and restyled `report_sheet.dart` on `AppPopup` with no default reason.
- **Database Cleanup & Extensible Tables (`worker/migrations/0052`–`0057`):**
  - Fixed broken `insertMessageBatch` SQL in messages & groups repos and unified `v2 > v1 > v0` content resolution across REST responses and data exports.
  - Replaced `pending_requests.{is_approved, is_declined}` with `status` + `resolved_at`, dropped dead call/p2p/user_state/`posts_count`/`recovery_updated_at` columns, and removed stale `delete-for-me` route.
  - Cut over `export_rate_limits` + `vault_rate_limits` → `rate_limit_counters`, `chat_key_envelopes` + `group_key_envelopes` + `private_feed_key_envelopes` → `key_envelopes`, and `account_reset_jobs` → `background_jobs` (kept `v0/v1/v2_content` inline on message tables to avoid extra row reads).
  - Synced Drizzle `schema.ts` and `indexes.ts` with migrations via `schema_sync.test.ts`, `stale_cleanup.test.ts`, and `extensible_tables.test.ts`.
- **Security Hardening:**
  - Added `POST /api/auth/ws-ticket` (30s JWT) and rejected raw access JWTs in WebSocket query strings.
  - Expanded logout cleanup to delete per-vault MK/passphrase keys, user `SharedPreferences`, decrypted media cache, and `BetaDiagnostics`.
  - Added `Content-Security-Policy`, `Permissions-Policy`, and `X-Frame-Options: DENY` in `web/_headers`; blocked private/local hosts in `LinkPreviewService` (in-memory cache only); added APK SHA-256 verification before `installApk`; removed raw `print()` logs.
- **UI Standardization Foundation:**
  - Extended `FlexiyoSpacing`/`Radius`/`Height`/`Text` tokens and added `FlexiyoGap`, `FlexiyoViewState`, `showFlexiyoSheet`, `FlexiyoOptionRow`/`Group`, `FlexiyoFilterBar`, and `FlexiyoAsyncView`.
  - Tokenized `FlexiyoAppBar`/`FlexiyoActionButton`, delegated `ConfirmPopup.show` to `showAppPopup`, fixed hardcoded dark sheet color in `share_with_audience_sheet.dart`, and migrated 5 high-traffic sheets onto `showFlexiyoSheet`.
- **Prod / Dev Environments & Production CI/CD:**
  - Split `worker/cloudflare.config.ts` into `flexiyo` (`api.flexiyo.kkrx.dev`) and `--mode dev` `flexiyo-dev` (`api-dev.flexiyo.kkrx.dev`) with isolated R2 buckets, DO bindings, and `TURSO_DB_URL` secret on dev.
  - Switched Worker CORS to env-driven `ALLOWED_ORIGINS` (prod `https://flexiyo.kkrx.dev`, dev `https://main.flexiyo.pages.dev`) with no Android app ID checks.
  - Drove Flutter `API_BASE_URL` / `APP_ENV` / `APP_BASE_URL` via `--dart-define`, switched Android dev flavor to `com.flexiyo.flexiyo.dev` (`Flexiyo Dev`), moved `autoVerify` App Links to `production` manifest only, and added `worker:deploy:dev` / `build:android:dev`.
  - Added `.github/workflows/prod-release.yml` for the `prod` branch and `workflow_dispatch` targets (`all`, `github-apk`, `play-store`, `backend`) with version check, Turso migrations, Worker deploy, GitHub APK release, and fail-fast Play Store AAB upload.
- **Calls, Flicks, Auth & UI Polish:**
  - Fixed WS ticket `jti` mismatch (eliminating `403` on chat WS connect), removed legacy Server-Assisted Recovery toggle (`DELETE /recovery`), added GDD R2 upload step to `prod-release.yml`, and wired Play Feature Delivery `REQUIRES_USER_CONFIRMATION` dialog.
  - Added persistent `isPassphraseSavedByUser` Key Vault backup `AppPopup` with biometric/PIN reveal, routed Google signups straight to Step 2 with derived username, renamed `UnlockKeyVaultScreen` and `LoggedInDevicesScreen`, lightened light-theme neutral tokens, and added luminance-based `onPrimary`/`onSecondary` contrast across all 10 themes.
  - Added Call UI polish (low-opacity pill, full-height feeds, `Call back` button, `strokeRoundedCallRinging03` hang-up icon, active-speaker mini popup with tap/hover controls, animated speaking bars, Android→Web camera renegotiation fix), Flicks 30s long-press video recording with OS-level thumbnail extraction, 3-state persistent view policy toggle, anticlockwise viewing countdown ring, sender view-limited image card, Aperture nav icons, and circular avatar/initial fallbacks on local notifications.
  - Updated 1:1 inbox seen status to relative `seenStatusLabel` (keeping `Seen by …` without `@` for groups), simplified the in-chat E2EE notice, animated the Flicks shutter into a rounded-square stop button while recording, inset the preview mute button away from the aperture radius, raised `MAX_FLICK_BYTES` to `25 MB` with `video/mp4` MIME type, and removed the fake local-save offline fallback on Flick upload failure.
  - Fixed call join/leave and realtime state: shortened titlebar button to `Join`, broadcast `call_state_changed` directly to open chat rooms (with `chatsProvider` fallback), opened outgoing (`Initiating call...`) and `joinCall` (`Connecting...`) UIs immediately before awaiting `/api/calls/start`, kept group calls alive when one participant leaves (`call_leave`), and added drag/edge-snap gestures to the maximized self-view PiP while refining minimized PiP control spacing/icon sizing.
  - Fixed call invitations (`X-Profile-Id` header, accurate `originType`, rollback on error, and failure snackbar), reused `CompactSearchBar` in `InviteToCallSheet`, made `joinCall()`/`acceptIncomingCall()` switch to `CallPhase.connecting` synchronously for desktop web, fixed the red `Stop Sharing` tap interception and concurrent screen sharing, enabled group-grid-only `speaking_start`/`speaking_stop` wave bars via WebRTC `audioLevel`, reduced Flicks video-hold threshold to `120ms` with dip-then-normalize stop button animation, fixed media `Invalid upload length` by removing `FixedLengthStream`, and wired PR merge release notes into `prod-release.yml` for GitHub Releases and Google Play (`en-GB`).

## Implemented areas in v1.0.6

- **1-to-1 Voice & Video Calls (`lib/features/calls/`, `worker/src/routes/calls.ts`):**
  - Unified voice/video session with mid-call camera toggle, camera flip, **screen sharing** (Android `MediaProjection` + Web/Desktop `getDisplayMedia`), and audio routing (`Bluetooth` → `Ear Speaker` → `Speaker`).
  - **STUN + TURN fallback (Cloudflare Realtime)** via `/api/calls/ice-servers`, strictly isolated from P2P file sharing (STUN-only).
  - Encrypted in-chat `FY_CALL:` snapshot cards (`Calling...`, `Join`, `Missed`, `Declined`, `Ended` with duration), `No one joined` timeout screen, `45s` ring timeout, and `assets/audio/call_ringing.mp3` loop.
  - Minimizable floating 9:16 in-app PiP + Android native PiP (`supportsPictureInPicture`), `FlexiyoContextMenu` options (Share Screen, audio routing with BT device name), and theme-token Light/Dark support.
  - Native Android `CallStyle` notifications (Incoming Decline/Answer, Ongoing Mute/Unmute & End Call, Missed audio/video call Message/Call back) with rounded caller avatars, plus Web Push / browser notification parity.
- **Direct P2P File Sharing (`lib/features/p2p_transfer/`, `worker/src/routes/p2p.ts`):**
  - STUN-only WebRTC DataChannel transfers with 8-byte framing, Android foreground transfer service, Web support, and Friends-only auto-accept settings.
  - Saves received files to user-accessible `Downloads/Flexiyo/Transfers` (`MediaStore.Downloads` on Android 10+) and opens the folder directly in the default file manager.
- **Notes, Flicks & Apple Top Songs Music Picker:**
  - 24h Notes tray, Bubble Editor, `Friends`/`Close Friends` audience sheet, likes, pagination, scheduled expiry cleanup, Flicks overlay + badge, and shared `PrivateFeedReplyComposer` (`FY_PVT_FEED_REPLY:`).
- **Media Groups, Data-Only FCM & Web Push:**
  - Single-message `FYMEDIA_GROUP` multi-photo stacks, optimistic media send, R2 unsend cleanup, data-only FCM with on-device decryption + inline Reply/Like actions, and VAPID Web Push (`web/push_sw.js`).
- **10 Paired App Themes, App Lock & On-Demand AI Pack (`flexiyo-gdd`):**
  - 10 paired app themes with launcher & dynamic notification icons, biometric + custom PIN App Lock, modular `/api/inbox` hydration, silent deduplicated focus-refresh (Inbox, Chat, Profile), domain migration to `flexiyo.kkrx.dev`, `cf` Worker config + Drizzle schema, and `workers/gdd` dynamic `ai_pack` delivery (with 30s manifest TTL and `productionRelease` variant matching).
- **Pin, Forward, Restrict, Block & Account Deactivation (`0036_pin_forward_restrict.sql`):**
  - Single pinned message per chat with a light/dark-themed top banner and 11-message context jump window (`around/:messageId` + `afterId` pagination).
  - Encrypted message forwarding with subtle `"Forwarded"` labels, caller-scoped restrict/unrestrict routed to Requests with no push/badge, neutral `is_available` profile/chat stripping, deactivation session revocation, and automatic reactivation on login.

## Deferred to future releases

- Group Calls / Meeting UI, Posts Feed, and iOS push notifications.

## Current notes

- Worker secrets `CLOUDFLARE_TURN_KEY_ID` and `CLOUDFLARE_TURN_API_TOKEN` enable Cloudflare Realtime TURN relay fallback for calls (otherwise STUN fallback is used).
- Redeploy the GDD Worker with `bun run gdd:deploy` after updating `ai_pack` splits.
- Stale legacy tests (`v104_beta3_test.dart`, `v105_beta1_test.dart`, `app_update_test.dart`, `seen_status_test.dart`, and October Worker tests) have been removed.
