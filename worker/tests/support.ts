import { env } from 'cloudflare:test';
import { AnyD1Database } from 'drizzle-orm/d1';
import { signJWT } from '../src/ports/crypto.port.js';
import type { Env } from '../src/types.js';

export const testEnv = env as unknown as Env;
export const db: AnyD1Database = testEnv.DB;

export async function resetDatabase(): Promise<void> {
  const tables = [
    'entity_contents',
    'key_envelopes',
    'rate_limit_counters',
    'background_jobs',
    'entity_settings',
    'media_attachments',
    'ugc_reports',
    'data_export_jobs',
    'db_deletion_budget',
    'user_wrapped_keys',
    'private_feed_keys',
    'user_key_vault',
    'user_identity_keys',
    'flick_views',
    'flicks',
    'media_views',
    'group_message_reactions',
    'group_messages',
    'group_key_epochs',
    'group_settings',
    'group_user_state',
    'group_members',
    'groups',
    'message_reactions',
    'device_profile_mounts',
    'chat_key_epochs',
    'chat_user_state',
    'pending_requests',
    'messages',
    'media',
    'chats',
    'push_tokens',
    'user_limits',
    'email_verification_codes',
    'token_revocations',
    'user_blocks',
    'user_sessions',
    'followers',
    'user_profiles',
    'users',
    'worker_meta',
  ];
  const existingRows = await db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
    .all<{ name: string }>();
  const existing = new Set(existingRows.results.map((r) => r.name));
  const toClear = tables.filter((table) => existing.has(table));

  if (toClear.length > 0) {
    await db.batch(toClear.map((table) => db.prepare(`DELETE FROM ${table}`)));
  }
}

export async function seedUser(id: string, email: string | null = null): Promise<void> {
  await db.batch([
    db
      .prepare(`INSERT INTO users (id, password_hash, email, created_at) VALUES (?, 'x', ?, 0)`)
      .bind(id, email),
    db
      .prepare(
        `INSERT INTO user_profiles (id, user_id, username, profile_number, created_at, updated_at)
         VALUES (?, ?, ?, 1, 0, 0)`,
      )
      .bind(`profile-${id}`, id, `user-${id}`),
  ]);
}

/** Access token for a user, signed with the test runtime's JWT secret. */
export function tokenFor(userId: string, jti: string = crypto.randomUUID()): Promise<string> {
  return signJWT({ sub: userId, username: `user-${userId}`, jti }, testEnv.JWT_SECRET);
}

export async function countRows(sql: string, ...binds: unknown[]): Promise<number> {
  const row = await db.prepare(sql).bind(...binds).first<{ n: number }>();
  return row?.n ?? 0;
}
