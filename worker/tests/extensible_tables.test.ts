import { beforeEach, describe, expect, it } from 'vitest';
import { db, resetDatabase, seedUser } from './support.js';

async function clearExtensibleTables(): Promise<void> {
  const tables = [
    'entity_contents',
    'key_envelopes',
    'rate_limit_counters',
    'background_jobs',
    'entity_settings',
    'media_attachments',
  ];
  const existingRows = await db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
    .all<{ name: string }>();
  const existing = new Set(existingRows.results.map((r) => r.name));
  const toClear = tables.filter((t) => existing.has(t));
  if (toClear.length > 0) {
    await db.batch(toClear.map((t) => db.prepare(`DELETE FROM ${t}`)));
  }
}

describe('extensible tables (migration 0053)', () => {
  beforeEach(async () => {
    await clearExtensibleTables();
    await resetDatabase();
    await seedUser('ext-user');
  });

  it('supports entity_contents versioning (v0, v1, v2) and is_current switch', async () => {
    const now = 1700000000;
    await db.batch([
      db
        .prepare(
          `INSERT INTO entity_contents (entity_type, entity_id, version, content_json, created_at, updated_at, is_current)
           VALUES ('message', 'm1', 0, ?, ?, ?, 1)`,
        )
        .bind(JSON.stringify({ c: 'v0', n: 'n0', t: 't0', k: 1 }), now, now),
      db
        .prepare(
          `UPDATE entity_contents SET is_current = 0, updated_at = ?
           WHERE entity_type = 'message' AND entity_id = 'm1'`,
        )
        .bind(now + 1),
      db
        .prepare(
          `INSERT INTO entity_contents (entity_type, entity_id, version, content_json, created_at, updated_at, is_current)
           VALUES ('message', 'm1', 1, ?, ?, ?, 1)`,
        )
        .bind(JSON.stringify({ c: 'v1', n: 'n1', t: 't1', k: 1 }), now + 1, now + 1),
      db
        .prepare(
          `UPDATE entity_contents SET is_current = 0, updated_at = ?
           WHERE entity_type = 'message' AND entity_id = 'm1'`,
        )
        .bind(now + 2),
      db
        .prepare(
          `INSERT INTO entity_contents (entity_type, entity_id, version, content_json, created_at, updated_at, is_current)
           VALUES ('message', 'm1', 2, ?, ?, ?, 1)`,
        )
        .bind(JSON.stringify({ c: 'v2', n: 'n2', t: 't2', k: 1 }), now + 2, now + 2),
    ]);

    const current = await db
      .prepare(
        `SELECT version, content_json FROM entity_contents
         WHERE entity_type = 'message' AND entity_id = 'm1' AND is_current = 1`,
      )
      .first<{ version: number; content_json: string }>();

    expect(current?.version).toBe(2);
    expect(JSON.parse(current!.content_json)).toEqual({ c: 'v2', n: 'n2', t: 't2', k: 1 });
  });

  it('supports key_envelopes across chat, group, and private_feed scopes', async () => {
    const now = 1700000000;
    const scopes = ['chat', 'group', 'private_feed'] as const;
    await db.batch(
      scopes.map((scope, idx) =>
        db
          .prepare(
            `INSERT INTO key_envelopes (
               id, scope_type, scope_id, epoch, recipient_user_id, vault_id,
               sender_device_id, ephemeral_public_key, nonce, ciphertext, mac, metadata_json, created_at
             ) VALUES (?, ?, ?, 1, 'ext-user', 'v1', NULL, 'epk', 'nonce', 'ct', 'mac', '{}', ?)`,
          )
          .bind(`env-${idx}`, scope, `scope-${idx}`, now),
      ),
    );

    const rows = await db
      .prepare(`SELECT scope_type FROM key_envelopes WHERE recipient_user_id = 'ext-user' ORDER BY id ASC`)
      .all<{ scope_type: string }>();
    expect(rows.results.map((r) => r.scope_type)).toEqual(['chat', 'group', 'private_feed']);
  });

  it('supports rate_limit_counters, background_jobs, entity_settings, and media_attachments', async () => {
    const now = 1700000000;
    await db.batch([
      db
        .prepare(
          `INSERT INTO rate_limit_counters (
             bucket_key, scope, subject_id, period, used, limit_value, locked_until, window_started_at, updated_at
           ) VALUES ('vault:ext-user', 'vault', 'ext-user', 'hour', 1, 10, NULL, ?, ?)`,
        )
        .bind(now, now),
      db
        .prepare(
          `INSERT INTO background_jobs (
             id, job_type, subject_user_id, status, payload_json, scheduled_at, locked_until, completed_at, last_error, created_at, updated_at
           ) VALUES ('job-1', 'data_export', 'ext-user', 'queued', '{}', ?, NULL, NULL, NULL, ?, ?)`,
        )
        .bind(now, now, now),
      db
        .prepare(
          `INSERT INTO entity_settings (entity_type, entity_id, key, value_json, updated_at)
           VALUES ('user', 'ext-user', 'push_receive', '"everyone"', ?)`,
        )
        .bind(now),
      db
        .prepare(
          `INSERT INTO media_attachments (owner_type, owner_id, media_id, position, metadata_json)
           VALUES ('message', 'm1', 'media-1', 0, '{}')`,
        ),
    ]);

    const rate = await db
      .prepare(`SELECT used FROM rate_limit_counters WHERE bucket_key = 'vault:ext-user'`)
      .first<{ used: number }>();
    const job = await db
      .prepare(`SELECT job_type, status FROM background_jobs WHERE id = 'job-1'`)
      .first<{ job_type: string; status: string }>();
    const setting = await db
      .prepare(`SELECT value_json FROM entity_settings WHERE entity_type = 'user' AND entity_id = 'ext-user' AND key = 'push_receive'`)
      .first<{ value_json: string }>();
    const att = await db
      .prepare(`SELECT media_id FROM media_attachments WHERE owner_type = 'message' AND owner_id = 'm1'`)
      .first<{ media_id: string }>();

    expect(rate?.used).toBe(1);
    expect(job).toEqual({ job_type: 'data_export', status: 'queued' });
    expect(setting?.value_json).toBe('"everyone"');
    expect(att?.media_id).toBe('media-1');
  });

  it('rate_limit_counters replaces dropped export_rate_limits and vault_rate_limits', async () => {
    const now = 1700000000;
    await db
      .prepare(
        `INSERT INTO rate_limit_counters (
           bucket_key, scope, subject_id, period, used, limit_value, locked_until, window_started_at, updated_at
         ) VALUES ('export:rl-1', 'export', 'rl-1', '60s', 3, 5, NULL, ?, ?)`,
      )
      .bind(now, now)
      .run();

    const counter = await db
      .prepare(`SELECT used FROM rate_limit_counters WHERE bucket_key = 'export:rl-1'`)
      .first<{ used: number }>();
    const tables = await db
      .prepare(
        `SELECT name FROM sqlite_master
         WHERE type = 'table' AND name IN ('export_rate_limits', 'vault_rate_limits')`,
      )
      .all<{ name: string }>();

    expect(counter?.used).toBe(3);
    expect(tables.results).toEqual([]);
  });
});
