import { describe, expect, it } from 'vitest';
import { db } from './support.js';

const workerSrcFiles = import.meta.glob('../src/**/*.ts', {
  query: '?raw',
  import: 'default',
  eager: true,
}) as Record<string, string>;

const DROPPED_COLUMNS: Array<{ table: string; column: string }> = [
  { table: 'calls', column: 'ended_at' },
  { table: 'calls', column: 'status' },
  { table: 'call_participants', column: 'invited_by_profile_id' },
  { table: 'call_participants', column: 'invite_chat_id' },
  { table: 'p2p_transfer_states', column: 'meta_json' },
  { table: 'chat_user_state', column: 'active_call_id' },
  { table: 'chat_user_state', column: 'active_call_mode' },
  { table: 'chat_user_state', column: 'active_call_is_group' },
  { table: 'chat_user_state', column: 'active_call_participant_count' },
  { table: 'chat_user_state', column: 'active_call_started_at' },
  { table: 'group_user_state', column: 'active_call_id' },
  { table: 'group_user_state', column: 'active_call_mode' },
  { table: 'group_user_state', column: 'active_call_is_group' },
  { table: 'group_user_state', column: 'active_call_participant_count' },
  { table: 'group_user_state', column: 'active_call_started_at' },
  { table: 'pending_requests', column: 'is_approved' },
  { table: 'pending_requests', column: 'is_declined' },
  { table: 'user_profiles', column: 'posts_count' },
  { table: 'user_key_vault', column: 'recovery_updated_at' },
];

describe('stale column cleanup (migration 0052)', () => {
  it('dropped columns do not exist in migrated SQLite tables', async () => {
    const missing: string[] = [];
    for (const { table, column } of DROPPED_COLUMNS) {
      const cols = await db.prepare(`PRAGMA table_info("${table}")`).all<{ name: string }>();
      if (cols.results.some((c) => c.name === column)) {
        missing.push(`${table}.${column}`);
      }
    }
    expect(missing).toEqual([]);
  });

  it('pending_requests exposes status and resolved_at', async () => {
    const cols = await db.prepare('PRAGMA table_info("pending_requests")').all<{ name: string }>();
    const names = new Set(cols.results.map((c) => c.name));
    expect(names.has('status')).toBe(true);
    expect(names.has('resolved_at')).toBe(true);
    expect(names.has('is_approved')).toBe(false);
    expect(names.has('is_declined')).toBe(false);
  });

  it('no worker/src file writes active_call_* to chat_user_state or group_user_state', () => {
    const offenders: string[] = [];
    const writePattern = /UPDATE\s+(?:chat_user_state|group_user_state)\s+SET[\s\S]*?active_call_/i;
    for (const [file, content] of Object.entries(workerSrcFiles)) {
      if (writePattern.test(content)) {
        offenders.push(file);
      }
    }
    expect(offenders).toEqual([]);
  });

  it('no worker/src SQL references removed columns on pending_requests or p2p_transfer_states', () => {
    const offenders: string[] = [];
    const forbidden = [
      /\b(?:pr\.)?is_approved\b/,
      /\b(?:pr\.)?is_declined\b/,
      /\bp2p_transfer_states[\s\S]{0,200}\bmeta_json\b/i,
      /\binvited_by_profile_id\b/,
      /\binvite_chat_id\b/,
      /\bcalls\.ended_at\b/,
      /\bcalls\.status\b/,
    ];
    for (const [file, content] of Object.entries(workerSrcFiles)) {
      if (file.endsWith('schema.ts')) continue;
      for (const pattern of forbidden) {
        if (pattern.test(content)) {
          offenders.push(`${file}: ${pattern}`);
        }
      }
    }
    expect(offenders).toEqual([]);
  });
});
