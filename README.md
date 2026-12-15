<div align="center">

<img src="assets/images/logo.png" alt="Flexiyo app icon" width="104" height="104" />

# Flexiyo

### A Privacy-First, End-to-End Encrypted Messenger

**Your messages. Your keys. Your conversation, readable only by you and the person you send it to.**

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
- [🆕 What's New in v1.0.5](#-whats-new-in-v105)
- [✨ Highlights](#-highlights)
- [📋 Features](#-features)
- [🏗 Architecture](#-architecture)
- [🔐 Privacy and Security](#-privacy-and-security)
- [🚀 Quick Start](#-quick-start)
- [📚 Documentation](#-documentation)
- [License](#license)

---

## ⬇ Download

**Current Version:** `v1.0.5` · Android 7.0+ · macOS, iOS, and Web

| Build Variant | Device Compatibility         | Download                                                                                                                                                                                                                               |
| ------------- | ---------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **arm64-v8a** | Modern Android devices       | [![Download arm64-v8a](https://img.shields.io/badge/Download-3DDC84?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kaushalkrishnax/flexiyo/releases/download/v1.0.5/Flexiyo-1.0.5-arm64-v8a-RELEASE.apk) |
| **armeabi-v7a** | Older Android devices      | [![Download armeabi-v7a](https://img.shields.io/badge/Download-5C6BC0?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kaushalkrishnax/flexiyo/releases/download/v1.0.5/Flexiyo-1.0.5-armeabi-v7a-RELEASE.apk) |
| **x86_64**    | Emulators and x86_64 devices | [![Download x86_64](https://img.shields.io/badge/Download-0288D1?style=for-the-badge&logo=android&logoColor=white)](https://github.com/kaushalkrishnax/flexiyo/releases/download/v1.0.5/Flexiyo-1.0.5-x86_64-RELEASE.apk) |

> **Quick Guide:** Not sure? Pick **arm64-v8a**, it covers virtually every phone made since 2017. Emulator users should pick **x86_64**. iOS and macOS users can build from source, see [Quick Start](#-quick-start).

---

## 🆕 What's New in v1.0.5

Flexiyo v1.0.5 is a major release focused on profile identity and privacy, richer
chat and media features, and a faster, more cohesive experience across platforms.

### Profiles, Accounts & Discovery

- **Profile-based identity:** Manage multiple social profiles from one account,
  with profile types, public/private visibility, profile switching, and a
  dedicated Flexiyo Accounts screen.
- **Follow and message requests:** Private profiles can require follow approval.
  Review follow requests in one inbox, accept or decline requests, and discover
  profiles with mutual-follow suggestions and paginated follower lists.
- **Profile tools:** Edit and remove profile photos and banners, add profile
  details and links, share a profile QR code, and manage account email addresses.
- **Four-item navigation:** Chats, Search, Notifications, and Settings each have
  a dedicated destination.

### Chat & Shared Content

- **Chat Info:** View profile details, shared photos, and shared links, including
  link-preview cards.
- **More reliable messaging:** Recover automatically from missing chat-key
  provisioning and rotate keys when a device session is renewed.
- **Conversation polish:** Improved message requests, replies, reaction details,
  read status, chat search, media viewing, and keyboard and drawer behavior.

### GIFs, Stickers & Music

- **KLIPY GIFs and stickers:** Search, preview, and send GIFs or stickers from
  the in-chat media drawer.
- **Sticker creation:** Create cutouts on-device with EdgeSAM, refine them in the
  sticker editor, and use moderated cloud cutouts stored in R2.
- **Music cards:** Browse tracks with the in-chat music picker and share
  interactive vinyl cards.
- **Media loading:** Added skeleton states and caching for profile images,
  banners, stickers, GIFs, and other shared media.

### Improvements & Security

- **Responsive UI:** Added split-pane layouts for wider screens and refined
  navigation, inbox, profile, drawer, and scrolling behavior.
- **Backend performance:** Improved Turso query batching, caching, and index
  usage, and optimized media delivery through R2.
- **Encryption and pairing:** Messaging uses conversation-key encryption
  (XChaCha20-Poly1305). Add a device using QR or manual pairing from the login
  flow.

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

- **End-to-end encrypted by design:** Every message is encrypted on the sender's device with conversation-key encryption (XChaCha20-Poly1305) and decrypted only on the recipient's. The server stores ciphertext it has no way to read.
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

Flexiyo is built around zero-knowledge message transport.

| Layer                  | What happens                                                                                              |
| ---------------------- | --------------------------------------------------------------------------------------------------------- |
| **Client cryptography** | Key generation, session negotiation, and encryption all happen on-device.                                |
| **Key storage**         | Private identity and session keys live in hardware-backed storage (iOS Keychain, Android Keystore) and never reach the backend. |
| **Server visibility**   | Public identity keys, ciphertexts, and operational metadata (delivery timestamps, user IDs). |
| **Server blind spots**  | Message contents. The server cannot decrypt or inspect them.                                              |

> **⚠️ Security boundaries:** E2EE protects content in transit and at rest on the Turso/libSQL server, but security still depends on device integrity. Compromised devices, screen recordings, and external backups sit outside the protocol. Flexiyo has **not** undergone an independent third-party security audit.

Deeper reading: [`docs/encryption.md`](docs/encryption.md) · [`docs/security.md`](docs/security.md)

---

## 📸 Preview

Screenshots coming soon.

---

## 🚀 Quick Start

### Prerequisites

| Requirement            | Version  | Download                                                |
| ---------------------- | -------- | ------------------------------------------------------- |
| **Flutter**            | ≥ 3.19.0 | [flutter.dev](https://flutter.dev/)                     |
| **Dart**               | ≥ 3.3.0  | Bundled with Flutter                                    |
| **Bun**                | ≥ 1.0.1  | [bun.sh](https://bun.sh/)                               |
| **Wrangler**           | ≥ 4.0.0  | Installed via `bun install`                             |
| **Cloudflare account** | Free tier works | [cloudflare.com](https://www.cloudflare.com/)   |
| **Turso account**      | —        | [turso.tech](https://turso.tech/)                       |
| **Android Studio**     | Latest   | [developer.android.com](https://developer.android.com/studio) |
| **Xcode** *(iOS only)* | Latest   | Mac App Store                                           |

### 1. Backend

```bash
git clone https://github.com/kaushalkrishnax/flexiyo.git
cd flexiyo

bun install
```

Configure Turso libSQL, then copy the database URL from the output into `worker/wrangler.toml` under `[vars]`:

```bash
TURSO_DB_URL=libsql://flexiyo-db-kaushalkrishnax.aws-ap-south-1.turso.io
TURSO_DB_TOKEN=...
```

Apply Turso migrations:

```bash
bun run db:migrate:remote
```

Create a `.dev.vars` file (not committed) with your local secrets:

```
JWT_SECRET=your-local-dev-secret-at-least-32-chars
CORS_ORIGIN=http://localhost:8787
TURSO_DB_TOKEN=...
BREVO_API_KEY=...
```

Start the Worker:

```bash
bun run dev
```

The Worker is now available at `http://localhost:8787`.

### 2. Flutter app

```bash
flutter pub get
```

Point the app at your Worker with `API_BASE_URL`, using the right address for your target:

| Target                    | Command                                                              |
| ------------------------- | -------------------------------------------------------------------- |
| **Android emulator**      | `flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8787` |
| **iOS simulator**         | `flutter run --dart-define=API_BASE_URL=http://localhost:8787`       |
| **Physical device**       | `flutter run --dart-define=API_BASE_URL=http://<your-local-ip>:8787` |

> **💡 Tip:** For a physical device, use your machine's LAN IP (for example `192.168.1.10`) and make sure the phone is on the same network.

---

## ⌨ Commands

| Command                     | Description                                   |
| --------------------------- | --------------------------------------------- |
| `bun install`               | Install JS dependencies                       |
| `bun run dev`               | Start local Worker (Wrangler)                 |
| `bun run test`              | Run backend tests (Vitest)                    |
| `bun run type-check`        | TypeScript type checking                      |
| `bun run db:migrate:remote` | Apply Turso SQL migrations to remote          |
| `flutter pub get`           | Install Flutter dependencies                  |
| `flutter test`              | Run Flutter tests                             |
| `flutter analyze`           | Static analysis                               |
| `flutter build apk`         | Build Android APK                             |
| `flutter build ios`         | Build iOS (requires macOS and Xcode)          |
| `bun run release:android`   | Build and archive split-per-ABI release APKs  |
| `bun run release:ios`       | Build and archive the iOS IPA (macOS/Xcode)   |
| `bun run bump:release`      | Bump the app version for a stable release     |
| `bun run bump:beta`         | Bump the app version for a beta release       |

---

## ⚙ Environment Variables

See [`.env.example`](.env.example) for the full template.

| Variable         | Where                   | Description                  |
| ---------------- | ----------------------- | ---------------------------- |
| `JWT_SECRET`     | Wrangler secret         | HS256 signing key for JWTs   |
| `FCM_SERVICE_ACCOUNT` | Wrangler secret    | Firebase service-account JSON for Android push (optional) |
| `TURSO_DB_URL` | `worker/wrangler.toml` (`[vars]`) / `.env` | Turso libSQL database URL   |
| `CORS_ORIGIN`    | `worker/wrangler.toml` vars | Allowed CORS origin      |
| `API_BASE_URL`   | Flutter `--dart-define` | Override API URL for dev     |

---

## ☁ Deployment

> **⚠️ Warning:** Do not deploy without setting all required secrets (TURSO_DB_URL, TURSO_DB_TOKEN, JWT_SECRET, BREVO_SENDER_EMAIL, BREVO_SENDER_NAME, CORS_ORIGIN), and do not run `worker:deploy` without explicit intent.

```bash
# 1. Set production secrets (from worker/)
cd worker
bunx wrangler secret put JWT_SECRET
# Optional — Android push notifications (Firebase Cloud Messaging):
# paste the service-account JSON when prompted
bunx wrangler secret put FCM_SERVICE_ACCOUNT

# 2. Apply remote migrations and deploy the Worker
bun run db:migrate:remote
bun run worker:deploy

# 3. Build and deploy the web app (from the repo root)
cd ..
bun run build:web && bun run pages:deploy
```

After deploying, build the app against your production URL:

```bash
flutter build apk --dart-define=API_BASE_URL=https://your-worker.workers.dev
```

---

## 🛠 Troubleshooting

<details>
<summary><b>📱 App cannot reach the local Worker</b></summary>

- Android emulator must use `10.0.2.2`, not `localhost`
- Physical devices need your machine's LAN IP and the same Wi-Fi network
- Confirm the Worker is running with `bun run dev`
- Plain HTTP is only for local dev, use HTTPS in production

</details>

<details>
<summary><b>🔔 Push notifications not arriving (Android)</b></summary>

- `FCM_SERVICE_ACCOUNT` must be set as a Wrangler secret: Firebase console → Project settings → Service accounts → Generate new private key, then paste the whole JSON on one line
- The device registers its token when the user signs in — sign in again after installing a new build
- Android 13+ asks for notification permission on first sign-in; if denied, enable it in system settings
- iOS push is not wired up yet (needs `GoogleService-Info.plist` + APNs keys)

</details>

<details>
<summary><b>🔑 Login fails or every request returns 401</b></summary>

1. Check that `.dev.vars` exists and `JWT_SECRET` is at least 32 characters
2. Restart `bun run dev` after changing `.dev.vars`
3. For production, confirm the secret was set with `wrangler secret put JWT_SECRET`

</details>

<details>
<summary><b>🗄️ Database errors or missing tables</b></summary>

- Run `bun run db:migrate:remote` for remote Turso migrations
- Confirm `TURSO_DB_URL` in `worker/wrangler.toml` matches your Turso database
- For local development, ensure `TURSO_DB_TOKEN` is set in `worker/.dev.vars`

</details>

<details>
<summary><b>🔐 Messages fail to decrypt after reinstalling</b></summary>

Private keys live on the device. Before reinstalling or clearing app data, pair the new installation from an existing device using the login screen's QR or manual pairing flow. Without an existing device to pair, the old local keys cannot be restored.

</details>

<details>
<summary><b>🐘 Build / Gradle issues</b></summary>

```bash
flutter clean
flutter pub get
cd android && ./gradlew clean && cd ..
flutter run
```

</details>

---

## 🗺 Roadmap

- [x] Registration, login, and device-isolated tokens
- [x] Conversation-key one-to-one E2EE
- [x] Edit, unsend, delete for me, and copy
- [x] Disappearing messages that purge after the read receipt
- [x] Offline delivery synchronization
- [x] Encrypted photos and voice notes with view limits
- [x] Android push notifications (FCM, content scope configurable)
- [ ] iOS and web push notifications
- [ ] File attachments
- [ ] Expanded platform specific testing
- [ ] Independent security audit

---

## 📚 Documentation

| Document                                        | What it covers                                           |
| ----------------------------------------------- | -------------------------------------------------------- |
| [Architecture Overview](docs/architecture.md)   | System components, data models, WebSocket lifecycle      |
| [Design Conventions](docs/DESIGN_CONVENTIONS.md) | Theme tokens, color palette, typography, and layout rules |
| [UI Patterns](docs/UI_PATTERNS.md)             | Shell, sidebar, popups, menus, and profile/request flows |
| [Development Guide](docs/development.md)        | Prerequisites, database setup, testing, build workflows  |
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
