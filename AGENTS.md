# Flexiyo agent guide

## Core Rules (Always Enforce)

- **Comment policy:** No obvious or common-sense comments; keep only non-obvious "why" notes, single-line. No changelog-style, AI-slop, or speculative commentary.
- **Never discard uncommitted work:** Never run `git checkout --`, `git reset --hard`, or `git stash` on user changes.
- **Backend & DB:** `worker/migrations/*.sql` is the source of truth; keep `worker/src/database/schema.ts` and `indexes.ts` in lockstep (`schema_sync.test.ts`). Keep hot-path message content columns inline (avoid extra Turso read/write rows). Use Zod `.strict()`, safe projections, `v2 > v1 > v0` resolution, hybrid AES-GCM + RSA-OAEP for admin encryption, and 30s `ws_ticket` auth (never `?token=`).
- **Frontend & UI:** Always import `package:material_ui/material_ui.dart` (never `package:flutter/material.dart`). Reuse `FlexiyoTokens` (`FlexiyoColors`/`Spacing`/`Radius`/`Height`/`Text`/`Motion`), `FlexiyoGap`, `showFlexiyoSheet`, `showAppPopup`/`AppPopup`/`ConfirmPopup`, `FlexiyoOptionRow`/`Group`, `FlexiyoFilterBar`, `FlexiyoSpinner`, `FlexiyoAsyncView`, `FlexiyoViewState`, and `HugeIcons`. Zero `print()` in `lib/`. Never hash/send Key Vault passphrases.
- **Commit-time docs workflow:** Before any commit, update the affected docs (`docs/PROGRESS.md` and any changed guide/architecture doc) — skip redundant re-reads for changes you already made in the current session, and inspect only unknown uncommitted diffs. Partition large refactors into readable chronological commits with 3–4 bullets each.

## Guides (Read Before Designing or Refactoring)

- `docs/guides/backend-and-schema.md` — DB migrations, Turso row efficiency, Zod `.strict()`, projections, WS tickets, hybrid encryption, repo layering
- `docs/guides/frontend-and-ui.md` — `material_ui`, tokens, shared primitives (`showFlexiyoSheet`, `AppPopup`, `FlexiyoOptionRow`, `FlexiyoAsyncView`, `FlexiyoViewState`), logout wipe, transport hardening
- `docs/guides/testing-and-commits.md` — test-first contracts, verification commands, token-lean commit-time doc updates, partitioned commit convention

## References

- `docs/PROGRESS.md` — current project status (`v1.0.7-beta.3`), recent changes, and open items
- `docs/architecture.md` — system components and repository layout; Turso/libSQL production DB, D1 fallback for tests/local, profile-based chat identity
- `docs/development.md` — setup, build, and test commands; Turso migration workflow (`scripts/migrate-turso.js`), env vars, Vitest config (`worker/vitest.config.mts`)
- `docs/security.md` — security model, threat boundaries, WS tickets, report encryption, logout wipe, CSP, link preview, APK SHA-256
- `docs/encryption.md` — conversation-key encryption, key epochs, per-user envelopes, Key Vault identity keys
- `docs/UI_PATTERNS.md` — responsive shell, popups, sheets, reports tracking UI, settings layout
- `docs/extensible_schema_design.md` — extensible tables status (`0053`–`0057`) and inline content decision
- `worker/migrations/` — Turso/libSQL schema history through `0057_drop_account_reset_jobs.sql`
