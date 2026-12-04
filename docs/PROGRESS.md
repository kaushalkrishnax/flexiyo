# Flexiyo Progress Snapshot

## Project status

Flexiyo (`v1.0.5-beta.1`) is a working end-to-end encrypted messenger across Flutter (Android, macOS, iOS, Web) and Cloudflare Workers / Durable Objects / Turso (libSQL). New messages use conversation-key encryption (XChaCha20-Poly1305) with per-device key envelopes.

## Verified project state

Last verified locally:

- `flutter analyze` — no issues.
- `flutter test test/v104_beta3_test.dart test/v105_beta1_test.dart` — 7 tests passed.
- `bun run type-check` — clean (`tsc --noEmit`).
- `flutter build web --release --dart-define-from-file=.env` — builds `build/web`.

Remote deployment uses Turso migrations (`bun run db:migrate:remote` via `scripts/migrate-turso.js`), `bun run worker:deploy`, and `bun run build:web && bun run pages:deploy`.

## Implemented areas (`v1.0.5-beta.1`)

- **KLIPY Stickers & GIF Ads:** Ad-free **Stickers** tab (`/stickers/trending`, `/stickers/search`, `/stickers/share/{slug}`) alongside **GIFs** with embedded HTML/WebView `type == 'ad'` tiles and `"Search KLIPY"` 500ms debounced search.
- **On-device `edge_sam_3x` Sticker Cutouts:** Dynamic model delivery (`CutoutModelManager`) caching `edge_sam_3x_encoder.onnx` and `edge_sam_3x_decoder.onnx` (~38 MB) on demand (`ApplicationSupport/models/edge_sam_3x/` on native, `CacheStorage` on Web), with **Delete Cutout Pack** in Settings -> Storage. Strict `1:1` square `BoxFit.contain` cutout studio with closed-loop lasso, in-place dimmed background + aligned cutout overlay, tap-anywhere positive point restore, two-mode **Eraser** (**Free Hand** brush + **Point Eraser**), `6 px` white die-cut outline, and **My Stickers** shelf.
- **Upgraded Message Effects:** Smoother 60fps `CustomPainter` particle/fluid physics (`hearts`, `fire`, `water`, `pet_fur`, `sparkle`) with rounded-perimeter tangent sampling, glow layers, and eased motion.
- **Responsive Desktop/Web Split-Pane & macOS Setup:** Width-adaptive two-pane inbox + conversation layout (`ResponsiveChatsShell`) on wide screens while keeping single-pane navigation on compact screens; updated macOS entitlements (`network.client`, `audio-input`, `files.user-selected.read-only`), `NSMicrophoneUsageDescription`, `14.0` deployment target, and `MacOsOptions(usesDataProtectionKeychain: false)` for ad-hoc signed builds.
- **Standalone ONNX Cutout Benchmark (`tool/cutout-tester/`):** Browser-based EdgeSAM / MobileSAM / EdgeTAM tester with IndexedDB model caching, `PointerEvents` loop drawing, and real-time post-processing controls.
- **Conversation-key encryption (v2), Pre-login QR/manual pairing, Spam/Rate limiting, Edit/Reply/Reactions, and Email Verification:** Carried forward from `v1.0.4-beta.3`.

## Deferred to future releases

- Group Chats, Group Roles/Voting, User Profiles, Friend Relationships, Music (Spotify/YouTube Music), and Reporting System.

## Current notes

- `bun run test` (Vitest) requires a D1 `DB` binding in `tests/apply-migrations.ts` that was removed from `worker/wrangler.toml` during the Turso migration.
- Push notifications remain Android-only (FCM).
- macOS native `flutter_onnxruntime` builds require Xcode with Swift 6.2 (SPM) or a working `onnxruntime-objc` CocoaPods binary mirror (`download.onnxruntime.ai` currently fails SSL verification).
