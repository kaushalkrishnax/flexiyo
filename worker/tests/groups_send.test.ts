import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { db, resetDatabase, seedUser, testEnv, tokenFor } from './support.js';

const mockCtx = {
  waitUntil: () => {},
  passThroughOnException: () => {},
} as unknown as ExecutionContext;

const VALID_CIPHERTEXT = btoa('group-cipher-v0-0123456789abcdef');
const VALID_NONCE = btoa('0123456789ab0123456789ab');
const VALID_AUTH_TAG = btoa('0123456789abcdef');

const GROUP_ID = '00000000-0000-4000-8000-000000000020';
const MSG_ID = '00000000-0000-4000-8000-000000000021';
const INSTALL_ID = 'inst-alice-group';
const VAULT_ID = 'vault-group-1';

async function clearGroupTables(): Promise<void> {
  const tables = [
    'group_messages',
    'group_key_epochs',
    'group_members',
    'group_user_state',
    'groups',
    'user_key_vault',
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

async function seedGroupWithEpoch(jti: string): Promise<void> {
  const now = Math.floor(Date.now() / 1000);
  await db.batch([
    db
      .prepare(
        `INSERT INTO user_sessions (user_id, installation_id, status, jti, unlocked_vault_ids, created_at)
         VALUES ('alice', ?, 'active', ?, ?, ?)`,
      )
      .bind(INSTALL_ID, jti, JSON.stringify([VAULT_ID]), now),
    db
      .prepare(
        `INSERT INTO user_key_vault (
           vault_id, user_id, version, encrypted_mk, salt, kdf_algo,
           kdf_params_json, cipher_algo, created_at, updated_at
         ) VALUES (?, 'alice', 1, 'enc-mk', 'salt', 'argon2id', '{}', 'aes-256-gcm', ?, ?)`,
      )
      .bind(VAULT_ID, now, now),
    db
      .prepare(
        `INSERT INTO groups (id, name, owner_profile_id, invite_code, key_epoch, created_at, updated_at)
         VALUES (?, 'Contract Group', 'profile-alice', 'INVITE-CONTRACT-1', 3, ?, ?)`,
      )
      .bind(GROUP_ID, now, now),
    db
      .prepare(
        `INSERT INTO group_members (id, group_id, profile_id, role, status, joined_at)
         VALUES ('gm-alice', ?, 'profile-alice', 'admin', 'active', ?)`,
      )
      .bind(GROUP_ID, now),
    db
      .prepare(
        `INSERT INTO group_members (id, group_id, profile_id, role, status, joined_at)
         VALUES ('gm-bob', ?, 'profile-bob', 'regular', 'active', ?)`,
      )
      .bind(GROUP_ID, now),
    db
      .prepare(
        `INSERT INTO group_user_state (group_id, profile_id, unread_count, updated_at)
         VALUES (?, 'profile-alice', 0, ?)`,
      )
      .bind(GROUP_ID, now),
    db
      .prepare(
        `INSERT INTO group_user_state (group_id, profile_id, unread_count, updated_at)
         VALUES (?, 'profile-bob', 0, ?)`,
      )
      .bind(GROUP_ID, now),
    db
      .prepare(
        `INSERT INTO group_key_epochs (group_id, epoch, created_by_device_id, vault_id, created_at)
         VALUES (?, 3, NULL, ?, ?)`,
      )
      .bind(GROUP_ID, VAULT_ID, now),
  ]);
}

describe('groups REST send contract (GroupsTursoRepository.insertMessageBatch)', () => {
  let aliceToken = '';

  beforeEach(async () => {
    await clearGroupTables();
    await resetDatabase();
    await seedUser('alice');
    await seedUser('bob');
    const jti = crypto.randomUUID();
    await seedGroupWithEpoch(jti);
    aliceToken = await tokenFor('alice', jti);
  });

  it('persists v0_content JSON, key_epoch, is_forwarded, is_pinned, and vault_id on POST /api/groups/:id/messages', async () => {
    const sendRes = await worker.fetch(
      new Request(`http://localhost/api/groups/${GROUP_ID}/messages`, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'X-Installation-Id': INSTALL_ID,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          encryptionVersion: 2,
          id: MSG_ID,
          ciphertext: VALID_CIPHERTEXT,
          nonce: VALID_NONCE,
          authTag: VALID_AUTH_TAG,
          keyEpoch: 3,
          isForwarded: true,
        }),
      }),
      testEnv,
      mockCtx,
    );

    expect(sendRes.status).toBe(201);

    const row = await db
      .prepare(
        `SELECT v0_content, key_epoch, is_forwarded, is_pinned, vault_id
         FROM group_messages WHERE id = ?`,
      )
      .bind(MSG_ID)
      .first<{
        v0_content: string;
        key_epoch: number;
        is_forwarded: number;
        is_pinned: number;
        vault_id: string | null;
      }>();

    expect(row).not.toBeNull();
    expect(JSON.parse(row!.v0_content)).toEqual({
      c: VALID_CIPHERTEXT,
      n: VALID_NONCE,
      t: VALID_AUTH_TAG,
      k: 3,
    });
    expect(row!.key_epoch).toBe(3);
    expect(row!.is_forwarded).toBe(1);
    expect(row!.is_pinned).toBe(0);
    expect(row!.vault_id).toBe(VAULT_ID);
  });

  it('GET /api/groups/:id/messages returns latest content consistently (v2 > v1 > v0)', async () => {
    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `INSERT INTO group_messages (
           id, group_id, sender_profile_id, type,
           v0_content, v1_content, v2_content,
           key_epoch, is_forwarded, is_pinned, vault_id, created_at
         ) VALUES (?, ?, 'profile-alice', 'signal', ?, ?, ?, 3, 0, 0, ?, ?)`,
      )
      .bind(
        MSG_ID,
        GROUP_ID,
        JSON.stringify({ c: 'group-cipher-v0', n: 'group-nonce-v0', t: 'group-tag-v0', k: 3 }),
        JSON.stringify({ c: 'group-cipher-v1', n: 'group-nonce-v1', t: 'group-tag-v1', k: 3 }),
        JSON.stringify({ c: 'group-cipher-v2', n: 'group-nonce-v2', t: 'group-tag-v2', k: 3 }),
        VAULT_ID,
        now,
      )
      .run();

    const listRes = await worker.fetch(
      new Request(`http://localhost/api/groups/${GROUP_ID}/messages`, {
        method: 'GET',
        headers: {
          Authorization: `Bearer ${aliceToken}`,
          'X-Installation-Id': INSTALL_ID,
        },
      }),
      testEnv,
      mockCtx,
    );

    expect(listRes.status).toBe(200);
    const body = (await listRes.json()) as {
      messages: Array<{
        id: string;
        ciphertext: string;
        nonce: string;
        authTag: string;
      }>;
    };
    const msg = body.messages.find((m) => m.id === MSG_ID);
    expect(msg).toBeDefined();
    expect(msg!.ciphertext).toBe('group-cipher-v2');
    expect(msg!.nonce).toBe('group-nonce-v2');
    expect(msg!.authTag).toBe('group-tag-v2');
  });
});
