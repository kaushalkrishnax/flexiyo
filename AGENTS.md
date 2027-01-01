# Flexiyo agent guide

## Comment policy

- No obvious or common-sense comments; code should be self-explanatory.
- Keep only non-obvious "why" notes; drop restatements of what the code does.
- Prefer single-line comments; collapse multi-line blocks unless the detail is essential.
- No changelog-style, AI-slop, or speculative commentary.

## References

- `docs/architecture.md` — system components and repository layout; Turso/libSQL production DB, D1 fallback for tests/local, profile-based chat identity
- `docs/development.md` — setup, build, and test commands; Turso migration workflow (`scripts/migrate-turso.js`), env vars, Vitest config (`worker/vitest.config.mts`)
- `docs/security.md` — security model and threat assumptions; Turso/libSQL, distributed limits, rate limiting
- `docs/encryption.md` — conversation-key encryption, key epochs, per-user envelopes, Key Vault identity keys
- `docs/PROGRESS.md` — current project status and open work; v1.0.5 stable release features
- `README.md` — project overview; current version, 4-item navigation, Turso architecture, push content scope
- `worker/migrations/` — Turso/libSQL schema history through `0048_key_vault_per_user_envelopes.sql`
