# Flexiyo Progress Snapshot

## Project status

Flexiyo (`v1.0.5`) is a working end-to-end encrypted messenger across Flutter (Android, macOS, iOS, Web) and Cloudflare Workers / Durable Objects / Turso (libSQL). New messages use conversation-key encryption (XChaCha20-Poly1305) with per-device key envelopes.

## Verified project state

Last recorded validation baseline (beta.4):

- `flutter analyze --no-pub` — no issues (as of beta.4).
- `bun run type-check` — clean (`tsc --noEmit`).
- `bun run build:android` — built the beta.4 split release APKs.
- `worker/npm test` — 11 files, 70 tests passed.
- `worker/npm run type-check` — passed.

The v1.0.5 split Android APKs are generated in `dist/release-apks/`.
Remote deployment uses Turso migrations (`bun run db:migrate:remote` via
`scripts/migrate-turso.js`), `bun run worker:deploy`, and
`bun run build:web && bun run pages:deploy`.

## Implemented areas in v1.0.5

- **Multi-Profile, Privacy & Requests System (`0021`–`0028`):** `user_profiles` (`profile_number`, `profile_type`, `is_private`, `username`, `bio_work`, `based_in`, JSON `pronouns` & `bio_links`), `followers` with atomic counter triggers, and `pending_requests` (`follow` / `message` requests with `is_approved`, `is_declined`, and push notifications). `user_blocks` is scoped by `user_id`, notification preferences (`push_recieve`, `push_show_content`) live on `push_tokens`, and `messages` / `chats` / `message_reactions` were cleaned up (dropping `message_effects`, `local_deletions`, `chats.request_status`, and redundant `messages` columns). Migration `0027` adds `device_profile_mounts`, account fields (`account_name`, `dob`, `recovery_email`, `primary_email_verified` dropped via `0028`), and `user_limits` scope columns. Migration `0028` drops `primary_email_verified` from `users` and adds `user_sessions.last_seen_at`.
- **Theme Modularization, `AppPopup` & Follow Requests UI:** Modularized `lib/core/theme/` (`flexiyo_tokens.dart`, `flexiyo_theme.dart`), standardized `AppPopup` / `showAppPopup` dialogs, added `FollowRequestsScreen` (`Today` / `Yesterday` / `Earlier` with `Accept` / `Decline`), Settings `Profile` section (`Profile type` & `Private Account`), inbox top-right avatar `FlexiyoContextMenu`, and `>= 320px` sidebar with subtle grey divider (`docs/DESIGN_CONVENTIONS.md` & `docs/UI_PATTERNS.md`).
- **Apple Glass Profile UI & R2 Media:** Dark/light frosted glass profile card centered on the banner edge, `104px` avatar, `Follow` / `Follow Back` / `Following` + `Message` actions, `/:username` profile routing with skeleton loading, profile switcher, native share, and client-side 1:1 avatar & 3:1 banner WebP croppers moderated by Workers AI (within the 100 Neurons/day user budget) and stored in R2. No `Posts` section.
- **Chat Info Page, Media Viewer & Link Previews (`FYLNK`):** Titleless `ChatInfoScreen` with `Profile`, `Mute/Unmute`, `Options` (including `Unblock`/`Unrestrict`), 3-column **Shared Media** photo grid (opening in `MediaViewerScreen`), and **Shared Links** cards; `FYLNK:` link messages embedding OG metadata with persistent cache and external-link confirmation dialog; redesigned `MediaViewerScreen` with sender header, download toggle, rounded uncropped canvas, reply composer, and `FLAG_SECURE` lock for view-limited media.
- **Zero-Flicker Chat, TTL Media Cache & Inbox Polish:** Replaced whole-chat skeleton with fixed-size element skeletons (including exact Klipy dimensions with watermark), `AutomaticKeepAliveClientMixin` for special messages during scroll, reserved reaction pill space, TTL disk/memory caching (`NetworkMediaCache` + E2EE 14-day TTL + manual reload invalidation) for object-storage stickers, avatars, banners, and unlimited chat images (with live lazy-loading for Klipy GIFs/stickers and Apple Music covers), `UserAvatar` automatic avatar resolution across inbox/top bars/bubbles, compact inbox tiles (`Sent`/`Seen` with 10-week cutoff, `Reacted`, `new message(s)`), and updated reaction pill + emoji drawer tabs/recents.
- **Unified `FlexiyoContextMenu` & People Search:** Shared context menu (dark/light, destructive red states) across profile 3-dot, message long-press, inbox, and requests menus; merged **People** search results with profile tap and quick-message icon.
- **iTunes Music Picker & Vinyl Cards (`v1.0.5-beta.2`):** In-drawer Music browser with 20-track local `.m4a` LRU cache, dominant-color mini-player, and interactive `FYMUS` Vinyl Music Cards.
- **Unified Limits & Sessions (`0018`–`0020`):** Consolidated `user_limits` (`media_up`, `media_down`, `ai_neurons`, `rate_limit`) and `user_sessions` tables, R2-backed AI-moderated `sticker_cutouts`, `FLAG_SECURE` media viewer with explicit view-ping, and 3-state email verification.
- **Carried forward from `v1.0.5-beta.1` / `v1.0.4`:** KLIPY Stickers & GIFs, on-device `edge_sam_3x` cutout studio, 60fps message effects, responsive split-pane layout, conversation-key encryption (v2), and pre-login QR/manual pairing.
- **Profile media disk cache & versioning:** `flutter_cache_manager` 7-day/500 objects cache for avatars/banners; per-profile media versioning to support deactivate/reactivate flows.
- **Notes, Shared Audience Sheet & `FY_PVT_FEED_REPLY:` (`0035_notes.sql`):**
  - Turso migration `0035_notes.sql` adds `notes` (1 active 24h note per profile, `friends` / `close_friends` audience, text max 100 chars, color, `music_json`, `expires_at` index) and `note_likes` (cascade FK, owner-only counts and top-3 `recentLikers`).
  - Worker endpoints (`worker/src/routes/notes.ts`): `POST /api/notes`, `GET /api/notes`, `GET /api/notes/:id`, `DELETE /api/notes/:id`, `POST/DELETE /api/notes/:id/like`, and `GET /api/notes/:id/likes`, plus scheduled expired-note cleanup (`cleanExpiredNotes`) inside `worker/src/services/expiry.ts`.
  - Flutter UI: `NotesTray`, `AddNoteScreen` (paged Bubble Editor, pink→blue gradient progress play/stop ring, double-tap track selection, `ConfirmPopup` discard dialog, random empty/song placeholders), `ViewNoteSheet`, `OwnerNoteSheet`, shared `ShareWithAudienceSheet` (white radio buttons, full-width tap highlights, inline Close Friends editor trigger), and shared `PrivateFeedReplyComposer` / `PrivateFeedReplyBubble` for Notes and Flicks (`FY_PVT_FEED_REPLY:` encrypted chat replies).
- **iTunes Music Picker & Top Songs Charts:** In-drawer `MusicBrowserView` (shared by Chat and Notes) now seeds from Apple's live Top Songs chart RSS (`/in/rss/topsongs/limit=25/json`) batch-hydrated via `/lookup`, supports double-tap select & close, spins mini-player cover art clockwise (matching `VinylMusicCard` at 6s/rotation), stops playback automatically when the app backgrounds, and supports full scroll-to-drag sheet gestures in Chat.
- **Stable-release profile, account & navigation polish:** Added the four-item bottom navigation, Search, Notifications, Settings and Flexiyo Accounts screens; expanded profile discovery and follow-list pagination; added avatar/banner removal and improved profile, chat-drawer, and media-picker behavior.

## Deferred to future releases

- Group Chats, Group Roles/Voting, Posts Feed, and full Reporting moderation backend.

## Current notes

- Push notifications remain Android-only (FCM).
- macOS native `flutter_onnxruntime` builds require Xcode with Swift 6.2 (SPM) or a working `onnxruntime-objc` CocoaPods binary mirror (`download.onnxruntime.ai` currently fails SSL verification).
- `worker/npm test` → 11 files, 70 tests passed; `worker/npm run type-check` passed after test cleanup.
