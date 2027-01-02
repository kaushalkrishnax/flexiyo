import { beforeEach, describe, expect, it } from 'vitest';
import worker from '../src/index.js';
import { db, resetDatabase, testEnv, tokenFor } from './support.js';

const mockCtx = {
  waitUntil: () => {},
  passThroughOnException: () => {},
} as unknown as ExecutionContext;

const VALID_CIPHERTEXT = btoa('ciphertext-v0-0123456789abcdef');
const VALID_NONCE = btoa('0123456789ab0123456789ab');
const VALID_AUTH_TAG = btoa('0123456789abcdef');

const CHAT_ID = '00000000-0000-4000-8000-000000000010';
const MSG_ID = '00000000-0000-4000-8000-000000000011';
const ALICE_ID = '00000000-0000-4000-8000-0000000000a1';
const BOB_ID = '00000000-0000-4000-8000-0000000000b1';
const ALICE_PROFILE_ID = '00000000-0000-4000-8000-0000000000a2';
const BOB_PROFILE_ID = '00000000-0000-4000-8000-0000000000b2';
const INSTALL_ID = 'inst-alice';
const VAULT_ID = 'vault-alice-1';

async function clearMessagingTables(): Promise<void> {
  const tables = ['messages', 'chat_key_epochs', 'chat_user_state', 'chats', 'user_key_vault'];
  const existingRows = await db
    .prepare("SELECT name FROM sqlite_master WHERE type = 'table'")
    .all<{ name: string }>();
  const existing = new Set(existingRows.results.map((r) => r.name));
  const toClear = tables.filter((t) => existing.has(t));
  if (toClear.length > 0) {
    await db.batch(toClear.map((t) => db.prepare(`DELETE FROM ${t}`)));
  }
}

async function seedChatWithEpoch(jti: string): Promise<void> {
  const now = Math.floor(Date.now() / 1000);
  await db.batch([
    db
      .prepare(`INSERT INTO users (id, password_hash, created_at) VALUES (?, 'x', 0)`)
      .bind(ALICE_ID),
    db
      .prepare(
        `INSERT INTO user_profiles (id, user_id, username, profile_number, created_at, updated_at)
         VALUES (?, ?, 'alice-contract', 1, 0, 0)`,
      )
      .bind(ALICE_PROFILE_ID, ALICE_ID),
    db
      .prepare(`INSERT INTO users (id, password_hash, created_at) VALUES (?, 'x', 0)`)
      .bind(BOB_ID),
    db
      .prepare(
        `INSERT INTO user_profiles (id, user_id, username, profile_number, created_at, updated_at)
         VALUES (?, ?, 'bob-contract', 1, 0, 0)`,
      )
      .bind(BOB_PROFILE_ID, BOB_ID),
    db
      .prepare(
        `INSERT INTO user_sessions (user_id, installation_id, status, jti, unlocked_vault_ids, created_at)
         VALUES (?, ?, 'active', ?, ?, ?)`,
      )
      .bind(ALICE_ID, INSTALL_ID, jti, JSON.stringify([VAULT_ID]), now),
    db
      .prepare(
        `INSERT INTO user_key_vault (
           vault_id, user_id, version, encrypted_mk, salt, kdf_algo,
           kdf_params_json, cipher_algo, created_at, updated_at
         ) VALUES (?, ?, 1, 'enc-mk', 'salt', 'argon2id', '{}', 'aes-256-gcm', ?, ?)`,
      )
      .bind(VAULT_ID, ALICE_ID, now, now),
    db
      .prepare(
        `INSERT INTO chats (id, profile_a_id, profile_b_id, key_epoch, created_at)
         VALUES (?, ?, ?, 2, ?)`,
      )
      .bind(CHAT_ID, ALICE_PROFILE_ID, BOB_PROFILE_ID, now),
    db
      .prepare(
        `INSERT INTO chat_key_epochs (chat_id, epoch, created_by_device_id, vault_id, created_at)
         VALUES (?, 2, NULL, ?, ?)`,
      )
      .bind(CHAT_ID, VAULT_ID, now),
  ]);
}

describe('messages REST send contract (MessagesTursoRepository.insertMessageBatch)', () => {
  let aliceToken = '';

  beforeEach(async () => {
    await clearMessagingTables();
    await resetDatabase();
    const jti = crypto.randomUUID();
    await seedChatWithEpoch(jti);
    aliceToken = await tokenFor(ALICE_ID, jti);
  });

  it('persists v0_content JSON, key_epoch, is_forwarded, is_pinned, and vault_id on POST /api/chats/:id/messages', async () => {
    const sendRes = await worker.fetch(
      new Request(`http://localhost/api/chats/${CHAT_ID}/messages`, {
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
          keyEpoch: 2,
          recipientId: BOB_PROFILE_ID,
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
         FROM messages WHERE id = ?`,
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
      k: 2,
    });
    expect(row!.key_epoch).toBe(2);
    expect(row!.is_forwarded).toBe(1);
    expect(row!.is_pinned).toBe(0);
    expect(row!.vault_id).toBe(VAULT_ID);
  });

  it('GET /api/chats/:id/messages returns latest content consistently (v2 > v1 > v0)', async () => {
    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `INSERT INTO messages (
           id, chat_id, sender_profile_id, type,
           v0_content, v1_content, v2_content,
           key_epoch, is_forwarded, is_pinned, vault_id, created_at
         ) VALUES (?, ?, ?, 'signal', ?, ?, ?, 2, 0, 0, ?, ?)`,
      )
      .bind(
        MSG_ID,
        CHAT_ID,
        ALICE_PROFILE_ID,
        JSON.stringify({ c: 'cipher-v0', n: 'nonce-v0', t: 'tag-v0', k: 2 }),
        JSON.stringify({ c: 'cipher-v1', n: 'nonce-v1', t: 'tag-v1', k: 2 }),
        JSON.stringify({ c: 'cipher-v2', n: 'nonce-v2', t: 'tag-v2', k: 2 }),
        VAULT_ID,
        now,
      )
      .run();

    const listRes = await worker.fetch(
      new Request(`http://localhost/api/chats/${CHAT_ID}/messages`, {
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
    expect(msg!.ciphertext).toBe('cipher-v2');
    expect(msg!.nonce).toBe('nonce-v2');
    expect(msg!.authTag).toBe('tag-v2');
  });
});
