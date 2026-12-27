# Flexiyo Progress Snapshot

## Project status

Flexiyo (`v1.0.6`) is an end-to-end encrypted messenger across Flutter (Android, macOS, iOS, Web) and Cloudflare Workers / Durable Objects / Turso (libSQL). New messages use conversation-key encryption (XChaCha20-Poly1305) with per-device key envelopes.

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
- **Media Groups, Data-Only FCM, Web Push & Companion Pairing:**
  - Single-message `FYMEDIA_GROUP` multi-photo stacks, optimistic media send, R2 unsend cleanup, data-only FCM with on-device decryption + inline Reply/Like actions, VAPID Web Push (`web/push_sw.js`), and WhatsApp-style companion QR pairing.
- **10 Paired App Themes, App Lock & On-Demand AI Pack (`flexiyo-gdd`):**
  - 10 paired app themes with launcher & dynamic notification icons, biometric + custom PIN App Lock, modular `/api/inbox` hydration, silent deduplicated focus-refresh (Inbox, Chat, Profile), domain migration to `flexiyo.kkrx.dev`, `cf` Worker config + Drizzle schema, and `workers/gdd` dynamic `ai_pack` delivery (with 30s manifest TTL and `productionRelease` variant matching).
- **Pin, Forward, Restrict, Block & Account Deactivation (`0036_pin_forward_restrict.sql`):**
  - Single pinned message per chat with a light/dark-themed top banner and 11-message context jump window (`around/:messageId` + `afterId` pagination).
  - Encrypted message forwarding with subtle `"Forwarded"` labels, caller-scoped restrict/unrestrict routed to Requests with no push/badge, neutral `is_available` profile/chat stripping, deactivation session revocation, and automatic reactivation on login.

## Deferred to future releases

- Group Chats, Group Calls / Meeting UI, Posts Feed, and iOS push notifications.

## Current notes

- Worker secrets `CLOUDFLARE_TURN_KEY_ID` and `CLOUDFLARE_TURN_API_TOKEN` enable Cloudflare Realtime TURN relay fallback for calls (otherwise STUN fallback is used).
- Redeploy the GDD Worker with `bun run gdd:deploy` after updating `ai_pack` splits.
- Stale legacy tests (`v104_beta3_test.dart`, `v105_beta1_test.dart`, `app_update_test.dart`, `seen_status_test.dart`, and October Worker tests) have been removed.
