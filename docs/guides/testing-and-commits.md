# Testing, Docs & Commit Workflow

Rules for verifying changes, keeping docs up to date, and making clean commits.

## 1. Test-First & Required Suites

- Write or update contract/widget tests **before** fixing P0 bugs or changing API/schema contracts.
- **Worker (`worker/`):**
  - `npm run type-check` (must be 0 errors)
  - `npm test` (must pass `schema_sync.test.ts`, `stale_cleanup.test.ts`, `client_contract_matrix.test.ts`, `extensible_tables.test.ts`, `reports.test.ts`, `messages_send.test.ts`, `groups_send.test.ts`, `ws_ticket.test.ts`, plus all feature tests)
- **Flutter (root):**
  - `dart analyze` (must report `No issues found!`)
  - `flutter test` (run targeted tests for touched modules; run full suite before major checkpoints)
- Note on local macOS environment: if `npm` is not on default `PATH`, use `PATH=/opt/local/bin:$PATH /opt/local/bin/npm` (Bun is not supported by `@cloudflare/vitest-plugin`).

## 2. Keeping Documentation Current (Commit-Time Rule)

- You do **not** need to update every doc after every small edit.
- **When asked to commit** (single commit or partitioned commits):
  1. If you already wrote the changes in this session, trust that context — don't re-read every untouched file or burn tokens on redundant full-repo checks.
  2. If you do **not** have context on uncommitted/modified files (e.g., prior session work or user edits), inspect `git status --short` and only the relevant diffs so nothing is missed.
  3. Update the relevant docs **before committing**:
     - `docs/PROGRESS.md` — current version status, implemented changes, deferred items
     - `docs/guides/*` — if a new pattern, primitive, or hard rule was introduced
     - `docs/security.md` / `docs/UI_PATTERNS.md` / `docs/extensible_schema_design.md` — only the ones affected by the commit
  4. Partition large refactors into a **small, chronological, readable set of commits** (typically 4–6 commits: backend fixes → DB/schema → security/transport → features → UI primitives → app/docs), each with a clear subject and 3–4 bullet pointers.
  5. Never discard, reset, or stash uncommitted user changes.
  6. Never label a commit `chore(release)` unless the user explicitly says it is a release commit (use `docs:` or fold into the relevant commit when more fixes follow).
