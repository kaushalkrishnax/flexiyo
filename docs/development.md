# Development Guide

## Prerequisites

| Tool | Version | Install |
|---|---|---|
| Flutter | ≥ 3.19.0 | https://docs.flutter.dev/get-started/install |
| Dart | ≥ 3.3.0 | Included with Flutter |
| Bun | ≥ 1.0.0 | `curl -fsSL https://bun.sh/install \| bash` |
| Wrangler | ≥ 4.0.0 | `bun add -g wrangler` |
| Cloudflare account | — | https://dash.cloudflare.com/sign-up |

---

## First-Time Setup

### 1. Install JS dependencies

```bash
bun install
```

### 2. Configure Turso & local secrets

1. Create `.env` at the repository root (see [`.env.example`](../.env.example)):
   ```
   TURSO_DB_URL=libsql://...
   KLIPY_API_KEY=your_klipy_api_key
   ```
2. Set `TURSO_DB_TOKEN` (in `.env`, `worker/.dev.vars`, or environment) and apply Turso SQL migrations:
   ```bash
   bun run db:migrate:remote
   ```
3. Create `worker/.dev.vars` (not committed) for local Worker dev:
   ```
   JWT_SECRET=dev-local-secret-at-least-32-characters-long
   CORS_ORIGIN=http://localhost:8787
   TURSO_DB_TOKEN=...
   BREVO_API_KEY=...
   ```

### 3. Start the Worker development server

```bash
bun run dev
# → http://localhost:8787
```

### 4. Install Flutter dependencies

```bash
flutter pub get
```

---

## Environment Variables

See [`.env.example`](../.env.example) for the complete template.

| Variable | Target Location | Description |
|---|---|---|
| `JWT_SECRET` | `worker/.dev.vars` (local) / Wrangler secret (prod) | HS256 secret key for signing auth tokens |
| `TURSO_DB_URL` | `worker/wrangler.toml` (`[vars]`) / `.env` | Turso libSQL database URL |
| `TURSO_DB_TOKEN` | `worker/.dev.vars` / Wrangler secret / `.env` | Turso auth token |
| `BREVO_API_KEY` | `worker/.dev.vars` / Wrangler secret | Brevo transactional email API key |
| `BREVO_SENDER_EMAIL` | `worker/wrangler.toml` (`[vars]`) | Verified Brevo sender email |
| `CORS_ORIGIN` | `worker/wrangler.toml` (`[vars]`) | Allowed CORS origin |
| `KLIPY_API_KEY` | `.env` (`--dart-define-from-file=.env`) | KLIPY GIF API key (client-side only) |
| `API_BASE_URL` | Flutter `--dart-define` | Optional API base URL override |

---

## Common Commands

| Task | Command | Description |
|---|---|---|
| Dependencies | `bun install` | Install backend JS/TS dependencies |
| Backend Dev | `bun run dev` | Start local Worker dev server via Wrangler |
| Backend Deploy | `bun run worker:deploy` | Deploy Cloudflare Worker |
| Backend Types | `bun run type-check` | Run TypeScript compiler checks |
| Turso Migrate | `bun run db:migrate:remote` | Apply `worker/migrations/*.sql` to Turso |
| Load Test | `bun run loadtest` | Simulate traffic and project Cloudflare usage |
| Flutter Deps | `flutter pub get` | Install Flutter package dependencies |
| Flutter Tests | `flutter test` | Run client unit and widget test suite |
| Flutter Analysis | `flutter analyze` | Run Dart analyzer static checks |
| Build Android APKs | `bun run build:android` | Build split release APKs (`--dart-define-from-file=.env`) |
| Build Android AAB | `bun run build:aab` | Build universal Android App Bundle |
| Build iOS App | `bun run build:ios` | Build unsigned iOS `.app` |
| Build iOS IPA | `bun run build:app` | Build signed App Store IPA |
| Build macOS Universal | `bun run build:macos` | Build universal macOS `.app` (`arm64` + `x86_64`) |
| Build Web | `bun run build:web` | Build Flutter web release (`--dart-define-from-file=.env`) |
| Deploy Web | `bun run pages:deploy` | Deploy `build/web` to Cloudflare Pages |

## Running Tests

### Backend (Vitest)

```bash
bun run test
# or in watch mode:
bun run test:watch
```

### TypeScript type check

```bash
bun run type-check
```

### Flutter

```bash
flutter test
```

### Flutter analysis

```bash
flutter analyze
```

---

## Load Testing

`scripts/loadtest` drives a compressed day of real API traffic (signup, devices,
conversations, WebSockets, messages, reads) for N daily active users and
projects the totals onto the Cloudflare free-plan limits.

```bash
bun run dev              # terminal 1
bun run loadtest         # terminal 2: 50 users/day
bun run loadtest --users 200 --messages 30
bun run loadtest --reuse # repeat without creating new accounts
```

The report prints per-user-day traffic, the modeled Durable Object and D1 costs,
and the daily user count at which each cap is reached. See
`scripts/loadtest/README.md` for the scenario definition, what is measured vs.
modeled, and the caveats (local D1 storage granularity, unenforced CPU limits,
excluded push traffic).

---

## Running the Flutter App

### Android emulator

The Android emulator uses `10.0.2.2` to reach the host's localhost:

```bash
flutter run --dart-define=API_BASE_URL=http://10.0.2.2:8787
```

### iOS simulator

```bash
flutter run --dart-define=API_BASE_URL=http://localhost:8787
```

### Physical Android device

Find your machine's local IP address:

```bash
# macOS
ipconfig getifaddr en0
```

Then:

```bash
flutter run --dart-define=API_BASE_URL=http://192.168.X.X:8787
```

The device and machine must be on the same network.

### Physical iOS device

Same as Android — use your machine's LAN IP address.

Note: iOS requires the local server to use HTTPS or be listed in `NSAppTransportSecurity` exemptions in `Info.plist`. For local dev without TLS, add:

```xml
<!-- ios/Runner/Info.plist (dev only — remove for production) -->
<key>NSAppTransportSecurity</key>
<dict>
  <key>NSAllowsArbitraryLoads</key>
  <true/>
</dict>
```

---

## Building

### Android

Create a release keystore once and keep it backed up securely. The keystore
certificate must remain the same for every future APK or Android will reject
updates over an existing installation.

```bash
keytool -genkeypair -v \
  -keystore android/upload-keystore.jks \
  -alias upload \
  -keyalg RSA \
  -keysize 2048 \
  -validity 10000
cp android/key.properties.example android/key.properties
```

Replace every placeholder in `android/key.properties` with the values used for
the keystore. `key.properties` and `*.jks` are ignored by Git. Do not commit
either file or its passwords.

```bash
flutter build apk --release
# APK at: build/app/outputs/flutter-apk/app-release.apk
```

Or split per ABI:

```bash
flutter build apk --split-per-abi --release
```

### iOS

Requires macOS with Xcode installed:

```bash
flutter build ios --release
```

Then open Xcode and archive for distribution.

---

## Database Operations

### Apply local migrations

```bash
bunx wrangler d1 migrations apply flexiyo-db --local
```

### Apply remote migrations

```bash
bunx wrangler d1 migrations apply flexiyo-db --remote
```

⚠️ This modifies the **production** D1 database. Only run with intent.

### Inspect local D1

```bash
bunx wrangler d1 execute flexiyo-db --local --command "SELECT * FROM users LIMIT 10"
```

### Create a new migration

Create a numbered file in `worker/migrations/`:

```bash
# e.g., worker/migrations/0003_add_column.sql
```

Wrangler applies migrations in filename order.

---

## Wrangler Authentication

To deploy or apply remote migrations, log in first:

```bash
bunx wrangler login
```

This opens a browser for OAuth with your Cloudflare account.

---

## Deploying to Production

> ⚠️ Only deploy after all tests pass and secrets are set.

```bash
# 1. Set JWT secret (prompted interactively)
bunx wrangler secret put JWT_SECRET

# 2. Apply migrations to remote D1
bun run db:migrate:remote

# 3. Deploy Worker
bunx wrangler deploy
```

The Worker will be live at `https://flexiyo.kaushalkrishnax.workers.dev`.

---

## Troubleshooting

### `wrangler: command not found`

Ensure `~/.bun/bin` is in your PATH, or use `bunx wrangler`.

### D1 `database_id` is a placeholder

You need to run `bunx wrangler d1 create flexiyo-db` and paste the real ID into `wrangler.toml`.

### JWT_SECRET not set

Create `.dev.vars` at the root with `JWT_SECRET=...` for local development.

### WebSocket connection fails

Check that:
1. The Worker dev server is running (`bun run dev`)
2. `API_BASE_URL` is set correctly for your device type
3. The Durable Object class `ChatRoom` is exported from `worker/src/index.ts`

### Message decryption fails after reinstall

Conversation keys are stored in the local sqflite database. After reinstalling the app (clearing local storage), all keys are lost. You must re-register a device:
- The app will automatically regenerate keys and re-register on first login after reinstall.
- Old conversations with other users will need new messages sent to re-establish shared keys.

---

## Code Conventions

- **Dart**: Follow `flutter analyze` (no warnings)
- **TypeScript**: `strict: true`, no `any` without justification
- **SQL**: Prepared statements only, no string interpolation
- **Naming**: camelCase for variables/functions, PascalCase for classes, snake_case for DB columns
- **Indentation**: 2 spaces (TypeScript), 2 spaces (Dart)
- **Comments**: Explain *why*, not *what*

---

## Project Linting

```bash
# TypeScript
bun run type-check

# Flutter
flutter analyze
flutter format --set-exit-if-changed lib/
```
