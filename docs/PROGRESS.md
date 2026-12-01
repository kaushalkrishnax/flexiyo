# Flexiyo Progress Snapshot

## Project status

Flexiyo (`v1.0.4-beta.3`) is a working end-to-end encrypted messenger across Flutter (Android, macOS, iOS, Web) and Cloudflare Workers / Durable Objects / Turso (libSQL). New messages use conversation-key encryption (XChaCha20-Poly1305) with per-device key envelopes.

## Verified project state

Last verified locally:

- `flutter analyze` — no issues.
- `flutter test` — 69 tests passed.
- `bun run type-check` — clean (`tsc --noEmit`).
- `bun run build:android` — builds split release APKs (`arm64-v8a`, `armeabi-v7a`, `x86_64`).

Remote deployment uses Turso migrations (`bun run db:migrate:remote` via `scripts/migrate-turso.js`), `bun run worker:deploy`, and `bun run build:web && bun run pages:deploy`.

## Implemented areas (`v1.0.4-beta.3`)

- **Conversation-key encryption (v2):** one ciphertext per message; XChaCha20-Poly1305 with a 24-byte nonce; associated data binds conversation id, message id, and key epoch. Conversation keys are random 32-byte secrets wrapped per device with X25519 + HKDF-SHA256.
- **Pre-login QR/manual device pairing & unpair cascade:** trusted devices issue a 3-minute token via `POST /api/devices/pairing/init` (displaying `flexiyo://pair?id=...&sec=...` + manual code); new devices claim it pre-login via `POST /api/devices/pairing/claim` to receive a paired session JWT and encrypted account keypair. Unpairing any device marks other paired devices `revalidation_required`, revokes their sessions, and forces `key_epoch + 1` rotation. See [pairing.md](pairing.md).
- **Single-session enforcement & device fingerprinting:** `flutter_udid` + SHA-256 computes `sessionDeviceHash` and `deviceRateLimitHash` client-side. Normal login revokes prior non-paired sessions and cleans up stale reinstall sessions.
- **Message Effects:** standalone `message_effects` table in Turso (`0016_v104_beta3.sql`), composer magic-wand toggle with live preview selector, and animated bubble rendering for 5 effects (`hearts`, `fire`, `water`, `pet_fur`, `sparkle`).
- **KLIPY GIFs:** direct client-side KLIPY integration (`"Search KLIPY"`, 500ms debounce, hashed `customer_id`, Share Trigger on send, E2EE `FYGIF:` payload), gated behind email verification.
- **In-memory spam & rate limiting:** Worker and `ChatRoom` DO sliding-window surge limits (`userId` + `deviceRateLimitHash`: 15/10s, 60/60s), per-chat 5s burst cap (5 msgs), and 30s duplicate-ciphertext block (4th identical `SHA-256(ciphertext)`), returning `RATE_LIMITED` with `retryAfterMs`.
- **Messaging:** Edit message (context menu below Reply, `"Editing message"` banner, identical-text rejection, `Edited` label), unsend for everyone, delete for me, copy, reactions, replies, and disappearing messages.
- **Email verification & Brevo fix:** structured Brevo error reporting; Google Sign-In auto-verifies both new and existing users; unverified accounts can send 1-to-1 plain-text messages (requests) and react, while media, GIFs, and Message Effects are gated with a red dot on Settings and an in-Settings verification flow reusing the auth email form.

## Deferred to `v1.0.5`

- Stickers, Group Chats, Group Roles/Voting, User Profiles, Friend Relationships, Music (Spotify/YouTube Music), and Reporting System.

## Current notes

- `bun run test` (Vitest) requires a D1 `DB` binding in `tests/apply-migrations.ts` that was removed from `worker/wrangler.toml` during the Turso migration.
- Push notifications remain Android-only (FCM).
