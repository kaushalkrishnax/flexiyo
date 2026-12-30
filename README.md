<div align="center">

<img src="assets/images/logo.png" alt="Flexiyo app icon" width="104" height="104" />

# Flexiyo

### A Private, Encrypted Messenger with Optional Strict E2EE Mode

**Messages are encrypted in transit and at rest with Server-Assisted Recovery on by default, and opt-in Strict E2EE Mode when you want only your Key Vault Passphrase or logged-in devices to unlock chats.**

<br/>

<p>
  <a href="https://github.com/kaushalkrishnax/flexiyo/releases"><img src="https://img.shields.io/github/v/release/kaushalkrishnax/flexiyo?label=Release&color=2563EB&style=flat-square" /></a>
  <a href="https://github.com/kaushalkrishnax/flexiyo/releases"><img src="https://img.shields.io/github/downloads/kaushalkrishnax/flexiyo/total?label=Downloads&color=3DDC84&style=flat-square" /></a>
  <a href="https://github.com/kaushalkrishnax/flexiyo"><img src="https://img.shields.io/github/stars/kaushalkrishnax/flexiyo?label=Stars&color=FAFBFC&style=flat-square" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-AGPL--3.0-10B981?style=flat-square" /></a>
</p>

<p>
  <img src="https://img.shields.io/badge/Flutter-02569B?style=flat-square&logo=flutter&logoColor=white" />
  <img src="https://img.shields.io/badge/Dart-0175C2?style=flat-square&logo=dart&logoColor=white" />
  <img src="https://img.shields.io/badge/XChaCha20--Poly1305-10B981?style=flat-square" />
  <img src="https://img.shields.io/badge/Cloudflare_Workers-F38020?style=flat-square&logo=cloudflare&logoColor=white" />
  <img src="https://img.shields.io/badge/TypeScript-3178C6?style=flat-square&logo=typescript&logoColor=white" />
  <img src="https://img.shields.io/badge/Android-3DDC84?style=flat-square&logo=android&logoColor=white" />
  <img src="https://img.shields.io/badge/macOS-000000?style=flat-square&logo=apple&logoColor=white" />
  <img src="https://img.shields.io/badge/Web-4285F4?style=flat-square&logo=googlechrome&logoColor=white" />
</p>

</div>

---

### Contents

- [⬇ Download](#-download)
- [🆕 What's New in v1.0.6](#-whats-new-in-v106)
- [✨ Highlights](#-highlights)
- [📋 Features](#-features)
- [🏗 Architecture](#-architecture)
- [🔐 Privacy and Security](#-privacy-and-security)
- [📚 Documentation](#-documentation)
- [License](#license)

---

## ⬇ Download

**Current Version:** `v1.0.6` · Android 7.0+ · macOS, iOS, and Web

| Build Variant | Device Compatibility         | Download                                                                                                                                                                                                                               |
| ------------- | ---------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **arm64-v8a** | Modern Android devices       | [![Download arm64-v8a](https://img.shields.io/badge/Download-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kaushalkrishnax/flexiyo/releases/download/v1.0.6/Flexiyo-1.0.6-arm64-v8a-RELEASE.apk) |
| **armeabi-v7a** | Older Android devices      | [![Download armeabi-v7a](https://img.shields.io/badge/Download-5C6BC0?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kaushalkrishnax/flexiyo/releases/download/v1.0.6/Flexiyo-1.0.6-armeabi-v7a-RELEASE.apk) |
| **x86_64**    | Emulators and x86_64 devices | [![Download x86_64](https://img.shields.io/badge/Download-0288D1?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kaushalkrishnax/flexiyo/releases/download/v1.0.6/Flexiyo-1.0.6-x86_64-RELEASE.apk) |

> **Quick Guide:** Not sure? Pick **arm64-v8a**, it covers virtually every phone made since 2017. Emulator users should pick **x86_64**. For building from source, self-setup, and self-hosting, see [`docs/development.md`](docs/development.md).

---

## 🆕 What's New in v1.0.6

Flexiyo v1.0.6 brings real-time 1-to-1 calling, direct STUN-only P2P file sharing,
24-hour Notes and Flicks, 10 paired app themes, App Lock, Web Push, and on-demand
AI Pack delivery.

### Voice & Video Calls

- **Unified 1-to-1 calls:** Seamless voice ↔ video switching mid-call without reconnecting, camera flip, and **screen sharing** (Android `MediaProjection` + Web/Desktop `getDisplayMedia`).
- **STUN + TURN fallback:** Uses Cloudflare Realtime TURN relay for calls while keeping P2P file sharing strictly STUN-only.
- **Native notifications & PiP:** Android `CallStyle` incoming (`Decline` / `Answer`), ongoing (`Mute` / `End call`), and missed (`Message` / `Call back`) notifications with rounded caller avatars, plus draggable in-app & Android PiP minimization.
- **In-chat call cards (`FY_CALL:`):** Compact, theme-aware call cards showing live `Calling...`, `Join`, `Missed`, `Declined`, and completed call states with duration.
- **Web parity:** Browser notifications and Web Push service worker support for incoming and missed call events.

### Direct P2P File Sharing

- **STUN-only WebRTC transfers:** Encrypted direct device-to-device file sharing with 8-byte framing, foreground transfer service on Android, and Web support.
- **Auto-accept controls:** Friends-only auto-accept with max file size, hourly/daily count limits, and Wi-Fi-only rules.
- **User-accessible downloads:** Saves received files to `Downloads/Flexiyo/Transfers` (Android `MediaStore` + desktop Downloads) and opens the folder directly in the default file manager.

### Notes, Flicks & Music

- **Notes:** 24-hour Notes tray with Bubble Editor, `Friends` / `Close Friends` audience sheet, likes, pagination, and scheduled expiry cleanup.
- **Flicks:** Flicks overlay, activity badge, and shared `PrivateFeedReplyComposer` (`FY_PVT_FEED_REPLY:`) for Notes and Flicks replies.
- **Apple Top Songs chart:** Live chart seeding inside the music picker with a spinning mini-player and automatic pause on background.

### Media, Push, Pairing & Dynamic Delivery

- **Multi-photo stacks (`FYMEDIA_GROUP`):** Optimistic media send, single-message stacked galleries, numbered picker, and R2 cleanup on unsend.
- **Data-only FCM & Web Push:** On-device encrypted message decryption with inline Reply/Like actions on Android, plus VAPID Web Push and service worker support.
- **Companion pairing:** WhatsApp-style QR scanner pairing, device roles, and history transfer APIs.
- **On-demand AI Pack (`flexiyo-gdd`):** Dynamic feature module delivery for EdgeSAM sticker cutouts via a self-hosted Cloudflare Worker + R2 backend.

### Themes, App Lock & Performance

- **10 paired app themes:** Matching launcher icons, dynamic notification icons, and full Light/Dark theme token support across calls, chat, profile, and login.
- **App Lock:** Biometric unlock and custom PIN keypad.
- **Modular `/api/inbox` & silent focus refresh:** Single batched inbox hydration plus silent, deduplicated focus-refresh across **Inbox**, **Chat**, and **Profile** with no skeleton flashes.
- **Infrastructure:** Migrated domain to `flexiyo.kkrx.dev`, Worker config to `cf`, and added Drizzle schema support.

See [Features](#-features) for the capability overview and [Download](#-download)
for the Android APKs.

---

## ✨ Highlights

<div align="center">
  <table>
    <tr>
      <td width="50%" align="center">
      <br/>🔒
      <h3>Encrypted by default</h3>
      <sub>Conversation-key encryption (XChaCha20-Poly1305) runs on your device. The server only ever sees ciphertext.</sub>
      <br/><br/>
      </td>
      <td width="50%" align="center">
      <br/>⚡
      <h3>Real-time delivery</h3>
      <sub>WebSockets on Cloudflare Durable Objects with offline sync, typing indicators, and low latency.</sub>
      <br/><br/>
      </td>
    </tr>
    <tr>
      <td width="50%" align="center">
      <br/>🫥
      <h3>Control your messages</h3>
      <sub>Edit, unsend for everyone, delete for yourself, or let a per-chat timer make them disappear.</sub>
      <br/><br/>
      </td>
      <td width="50%" align="center">
      <br/>🎨
      <h3>Modern design</h3>
      <sub>Branded chat UI with adaptive themes, people search, read receipts, and fast media sharing.</sub>
      <br/><br/>
      </td>
    </tr>
  </table>
</div>

---

## 📋 Features

### Messaging

- **Encrypted messaging with optional Strict E2EE Mode:** Messages are encrypted with conversation-key encryption (XChaCha20-Poly1305) in transit and at rest. Server-Assisted Recovery is ON by default so your login password and an email OTP can unlock chats on a new device; enabling Strict E2EE Mode permanently deletes the server recovery wrapper so only your Key Vault Passphrase or an existing logged-in device can decrypt them.
- **Instant, with offline catch-up:** Each conversation gets its own WebSocket hub on a Durable Object, so delivery and typing indicators are real time. Anything sent while you were away syncs the moment you reconnect.
- **Accounts and profiles:** Sign up with a username and password, then manage multiple social profiles from one account. Session tokens live in the platform keychain.
- **Requests and privacy:** Private profiles can require follow approval; follow and message requests have dedicated controls to accept or decline.
- **Find people:** Search for profiles and existing chats from the dedicated Search area.

### Control over what you send

- **Edit:** Fix a sent message within the editing window. The edit is re-encrypted on the client, so the server never sees the new text.
- **Unsend for everyone:** Pulls a message from both sides. The row is deleted from the server and connected devices drop it immediately.
- **Delete for me:** Clears a message from your device only. The other person's chat is untouched.
- **Disappearing messages:** Pick a per-chat timer — disappear immediately, after 1 hour, 6 hours, 24 hours, or 7 days. The countdown starts when the other person reads the message, and the message is then purged from the server and both devices.
- **Copy:** One tap copies the decrypted text to the clipboard.

### Media

- **Encrypted photos and voice notes:** Snap a photo, send a gallery pick directly, edit it before sending, or record a voice note. Media is encrypted on-device (AES-GCM) before upload.
- **View limits:** Mark a photo as view-once or view-twice; the server enforces the limit and purges media when it expires or is unsent.
- **GIFs, stickers, and music:** Search KLIPY media, create sticker cutouts, and share music cards from the in-chat media drawer.

### Experience

- **Familiar, modern chat UI:** Material 3 light/dark themes, long-press message actions, quoted reply cards, and a right-aligned timestamp lane revealed by swiping the open chat area.
- **Read status:** Relative “Seen” timestamps appear in the conversation and inbox; unread badges clear as soon as a conversation is opened.
- **Android notifications:** Firebase Cloud Messaging notifies about messages and requests while the app is closed. Tapping a notification opens its exact conversation; message content is never included.
- **Google sign-in:** Sign in with Google on supported platforms, including the Google-rendered button on web.
- **Branded interface:** Updated app and splash icons, a Flexiyo inbox header with version, and a larger composer with a direct camera action.
- **Profiles and discovery:** Public profile pages, private-account controls, follow requests, profile switching, QR sharing, and mutual suggestions.
- **One codebase, multiple platforms:** Flutter clients for Android, iOS, macOS, and Web, with responsive split-pane layouts on wider screens.

**Device pairing:** Add a device using QR or manual pairing from the login flow. If no existing device is available to pair, locally stored private keys cannot be recovered after reinstalling.

---

## 🔌 Tech

| Area           | Technology                                          |
| -------------- | --------------------------------------------------- |
| Mobile client  | Flutter · Dart                                      |
| State          | Riverpod                                            |
| Routing        | go_router                                           |
| Local storage  | SQLite (`sqflite`) · `flutter_secure_storage`       |
| Cryptography   | `cryptography` (XChaCha20-Poly1305)             |
| Backend        | Cloudflare Workers · TypeScript · `itty-router`     |
| Database       | Turso / libSQL (`@libsql/client`) · Cloudflare R2    |
| Media storage  | Cloudflare R2                                       |
| Real-time      | Cloudflare Durable Objects · WebSockets             |
| Push           | Firebase Cloud Messaging (Android)                   |
| Validation     | Zod                                                 |
| Backend tests  | Vitest                                              |
| Package mgr    | Bun                                                 |

---

## 🏗 Architecture

```
Flutter (Android / iOS)
        │
        │  HTTPS + WebSocket (WSS)
        ▼
Cloudflare Worker (worker/src/)
        │
        ├── Turso / libSQL            encrypted message storage
        └── Durable Objects           per-conversation WebSocket hub
```

Messages are encrypted on the sender's device, routed through the Worker, and decrypted only on the recipient's device. Full detail lives in [`docs/architecture.md`](docs/architecture.md).

---

## 🔐 Privacy and Security

Flexiyo encrypts messages in transit and at rest. With Server-Assisted Recovery ON by default, a recovery wrapper protected by your login password, email OTP, and a `ServerKEK`-encrypted per-user pepper allows account recovery; enabling **Strict E2EE Mode** removes that wrapper permanently.

| Layer                  | What happens                                                                                              |
| ---------------------- | --------------------------------------------------------------------------------------------------------- |
| **Client cryptography** | Key generation, session negotiation, and encryption all happen on-device.                                |
| **Key storage**         | Private identity and session keys live in platform secure storage (iOS Keychain, Android Keystore, browser storage on Web). |
| **Server visibility**   | Public identity keys, ciphertexts, operational metadata, and (when Server-Assisted Recovery is ON) the recovery wrapper protected by `ServerKEK`. |
| **Strict E2EE Mode**    | Permanently removes `recovery_blob` and `per_user_pepper_enc` so Flexiyo cannot recover lost chats. |

> **⚠️ Security boundaries:** E2EE protects content in transit and at rest on the Turso/libSQL server, but security still depends on device integrity. Compromised devices, screen recordings, and external backups sit outside the protocol. Flexiyo has **not** undergone an independent third-party security audit.

Deeper reading: [`docs/encryption.md`](docs/encryption.md) · [`docs/security.md`](docs/security.md)

---

## 📸 Preview

Screenshots coming soon.

---

## 🗺 Roadmap

- [x] Registration, login, and device-isolated tokens
- [x] Conversation-key one-to-one E2EE
- [x] Edit, unsend, delete for me, and copy
- [x] Disappearing messages that purge after the read receipt
- [x] Offline delivery synchronization
- [x] Encrypted photos and voice notes with view limits
- [x] Android push notifications (FCM, on-device decryption + inline actions)
- [x] Web push notifications (VAPID service worker + browser bridge)
- [x] 1-to-1 Voice & Video calls with screen sharing and native CallStyle notifications
- [x] Direct P2P file sharing (STUN-only WebRTC DataChannel)
- [x] Notes, Flicks, and 10 paired app themes
- [x] App Lock (biometrics + custom PIN keypad)
- [x] On-demand AI Pack dynamic feature delivery (`flexiyo-gdd`)
- [ ] iOS push notifications
- [ ] Group calls and meeting UI
- [ ] Expanded platform specific testing
- [ ] Independent security audit

---

## 📚 Documentation

| Document                                        | What it covers                                           |
| ----------------------------------------------- | -------------------------------------------------------- |
| [Architecture Overview](docs/architecture.md)   | System components, data models, WebSocket lifecycle      |
| [Design Conventions](docs/DESIGN_CONVENTIONS.md) | Theme tokens, color palette, typography, and layout rules |
| [UI Patterns](docs/UI_PATTERNS.md)             | Shell, sidebar, popups, menus, and profile/request flows |
| [Development Guide](docs/development.md)        | Self-setup, self-hosting, database, testing, and builds  |
| [Encryption Design](docs/encryption.md)         | Conversation-key encryption, key epochs, envelopes |
| [Security and Threat Model](docs/security.md)   | Security boundaries, trust assumptions, mitigations      |

---

## ⚖ Legal Notice

**Flexiyo is an independent open-source project.** Flexiyo has not been independently audited, so use it accordingly.

---

## License

**AGPL-3.0** © 2026 Flexiyo · See [LICENSE](LICENSE)

- **User freedom:** Run, study, modify, and distribute Flexiyo for any purpose, including commercial use.
- **Source disclosure:** If you convey a modified version, or run one on a server to offer network services, you must make the complete corresponding source available under AGPL-3.0.
- **Copyleft:** Derivative works must also be licensed under AGPL-3.0 (or compatible terms under Section 13).

### Third-Party Attributions

| Component                 | License       | Notes                                                                                     |
| ------------------------- | ------------- | ----------------------------------------------------------------------------------------- |
| `drizzle-orm`             | Apache-2.0    | Attribution                                                                               |
| `itty-router`             | MIT           | Attribution                                                                               |
| `zod`                     | MIT           | Attribution                                                                               |
| `flutter_riverpod`        | MIT           | Attribution                                                                               |
| `go_router`               | BSD-3-Clause  | Attribution                                                                               |
| `flutter_secure_storage`  | BSD-3-Clause  | Attribution                                                                               |
| `sqflite`                 | BSD-2-Clause  | Attribution                                                                               |

See [`docs/encryption.md`](docs/encryption.md) for the full GPL compliance discussion.

---
