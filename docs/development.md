# Development Guide

## Prerequisites

| Tool | Version | Install |
|---|---|---|
| Flutter | ≥ 3.19.0 | https://docs.flutter.dev/get-started/install |
| Dart | ≥ 3.3.0 | Included with Flutter |
| Bun | ≥ 1.0.0 | `curl -fsSL https://bun.sh/install \| bash` |
| `cf` CLI | ≥ 1.0.0 | `bun add -g cf` (or installed via `worker/package.json`) |
| Cloudflare account | — | https://dash.cloudflare.com/sign-up |

---

## First-Time Setup

### 1. Install JS dependencies

```bash
bun install
```

### 2. Configure Turso & local secrets

1. Create `.env` at the repository root (see [`.env.example`](.env.example)):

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
   ALLOWED_ORIGINS=http://localhost:8787
   TURSO_DB_TOKEN=...
   BREVO_API_KEY=...
   ```

### 4. Start the Worker development server

```bash
bun run dev
# → http://localhost:8787
```

### 5. Install Flutter dependencies

```bash
flutter pub get
```

---

## Environment Variables

See [`.env.example`](.env.example) for the full template.

| Variable | Target Location | Description |
|---|---|---|
| `JWT_SECRET` | `worker/.dev.vars` (local) / Worker secret (prod) | HS256 secret key for signing auth tokens |
| `TURSO_DB_URL` | `worker/cloudflare.config.ts` / `.env` | Turso libSQL database URL (e.g. `libsql://org/db.region.turso.io`) |
| `TURSO_DB_TOKEN` | `worker/.dev.vars` / Worker secret / `.env` | Turso auth token; required for all DB operations |
| `BREVO_API_KEY` | `worker/.dev.vars` / Worker secret | Brevo transactional email API key |
| `BREVO_SENDER_EMAIL` | `worker/cloudflare.config.ts` | Verified Brevo sender email |
| `BREVO_SENDER_NAME` | `worker/cloudflare.config.ts` | Verified Brevo sender name |
| `ALLOWED_ORIGINS` | `worker/cloudflare.config.ts` | Allowed CORS origins (comma-separated) |
| `KLIPY_API_KEY` | `.env` (`--dart-define-from-file=.env`) | KLIPY GIF API key (client-side only) |
| `API_BASE_URL` | Flutter `--dart-define` | Optional API base URL override for dev |

---

## Common Commands

| Task | Command | Description |
|---|---|---|
| Dependencies | `bun install` | Install JS dependencies |
| Backend Dev | `bun run dev` | Start local Worker dev server via `cf` |
| Backend Deploy | `bun run worker:deploy` | Deploy Cloudflare Worker |
| Backend Types | `bun run type-check` | Run TypeScript compiler checks |
| Turso Migrate | `bun run db:migrate:remote` | Apply `worker/migrations/*.sql` to Turso libSQL |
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

---

## Running Tests

### Backend (Vitest)

```bash
bun run test
# or in watch mode:
bun run test:watch
```

The Vitest config lives in `worker/vitest.config.mts` and uses
`@cloudflare/vitest-plugin` with a local D1 binding for integration tests.
Production uses Turso/libSQL; the D1 test database is not production data.
Test migrations are read from `worker/migrations/`, and fixed test secrets are
defined in the config.

### TypeScript type check

```bash
bun run type-check
```

### Flutter

```bash
flutter test
```

```bash
flutter analyze
```

---

## Load Testing

`scripts/loadtest` drives a compressed day of real API traffic (signup, devices,
conversations, WebSockets, messages, reads) for N daily active users and
projects the totals onto the Cloudflare free-plan limits.

```bash
bun run dev              # terminal 1 (leave running)
bun run loadtest         # terminal 2: 50 users/day, default scenario
bun run loadtest --users 200 --messages 30
bun run loadtest --reuse # repeat without creating new accounts
bun run loadtest --help  # all options
```

The report prints per-user-day traffic and modeled Durable Object costs.
Its database row and storage projections still model the pre-migration D1
backend and must not be used to estimate production Turso usage. See
`scripts/loadtest/README.md` for the scenario definition and other caveats.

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

### Web

```bash
bun run build:web && bun run pages:deploy
```

---

## Database Operations

### Apply remote migrations

```bash
bun run db:migrate:remote
```

This runs `scripts/migrate-turso.js`, which reads `worker/migrations/*.sql` and
applies them to the Turso database configured by `TURSO_DB_URL` and `TURSO_DB_TOKEN`
in `worker/cloudflare.config.ts` or environment variables. Migrations are tracked in the
`_turso_migrations` table; only unapplied migrations run.

### Inspect the Turso database

Use the Turso CLI or the Turso dashboard to inspect the production database.
Wrangler database commands target Cloudflare D1, not the production Turso
database.

### Create a new migration

Create a numbered file in `worker/migrations/`:

```bash
# e.g., worker/migrations/0029_add_notification_status.sql
```

Migrations are applied in filename order. The `migrate-turso.js` script detects
the existing schema and marks applied migrations in `_turso_migrations`. New
migrations must be forward-only (no DROP of existing columns/tables).

---

## Cloudflare CLI Authentication

To deploy or manage Worker secrets, log in first:

```bash
bunx cf auth login
```

This opens a browser for OAuth with your Cloudflare account.

---

## Project Linting

```bash
# TypeScript
bun run type-check

# Flutter
flutter analyze
flutter format --set-exit-if-changed lib/
```