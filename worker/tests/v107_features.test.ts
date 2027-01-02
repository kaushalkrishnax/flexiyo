import { beforeEach, describe, expect, it } from 'vitest';
import { AesGcmPepperCipherAdapter } from '../src/adapters/aes-gcm-pepper-cipher.adapter.js';
import { R2PresignAdapter } from '../src/adapters/r2-presign.adapter.js';
import type { Clock } from '../src/core/clock.js';
import { buildConfig } from '../src/core/config.js';
import worker from '../src/index.js';
import { AccountResetService } from '../src/modules/account-reset/account-reset.service.js';
import { AccountResetTursoRepository } from '../src/modules/account-reset/account-reset.turso.repository.js';
import {
  EXPORT_GATE_TTL_SECONDS,
  EXPORT_MIN_R2_RETENTION_SECONDS,
  DataExportService,
} from '../src/modules/data-export/data-export.service.js';
import { DataExportTursoRepository } from '../src/modules/data-export/data-export.turso.repository.js';
import {
  crc32Bytes,
  ResumableR2ZipWriter,
  validateZipPath,
  ZIP_PART_SIZE_BYTES,
} from '../src/modules/data-export/zip-stream.js';
import { base64urlEncode, hashPassword, sha256Hex } from '../src/ports/crypto.port.js';
import type { MailMessage, MailPort } from '../src/ports/mail.port.js';
import { encodeR2ObjectKey } from '../src/ports/presign.port.js';
import type {
  StorageMultipartUpload,
  StoragePort,
  StorageUploadedPart,
} from '../src/ports/storage.port.js';
import { db, resetDatabase, seedUser, testEnv, tokenFor } from './support.js';

class MutableClock implements Clock {
  constructor(private currentSec: number) {}
  now(): Date {
    return new Date(this.currentSec * 1000);
  }
  nowMs(): number {
    return this.currentSec * 1000;
  }
  nowSeconds(): number {
    return this.currentSec;
  }
  advance(seconds: number): void {
    this.currentSec += seconds;
  }
  set(epochSec: number): void {
    this.currentSec = epochSec;
  }
}

class MemoryStorage implements StoragePort {
  readonly objects = new Map<string, { data: Uint8Array; contentType?: string }>();
  readonly multiparts = new Map<string, { key: string; parts: Map<number, Uint8Array>; aborted: boolean }>();
  private seq = 0;

  async put(
    key: string,
    value: ReadableStream<Uint8Array> | ArrayBuffer | ArrayBufferView | string | Blob,
    options?: { httpMetadata?: { contentType?: string } },
  ): Promise<void> {
    let data: Uint8Array;
    if (typeof value === 'string') {
      data = new TextEncoder().encode(value);
    } else if (value instanceof Uint8Array) {
      data = new Uint8Array(value);
    } else if (value instanceof ArrayBuffer) {
      data = new Uint8Array(value.slice(0));
    } else if (ArrayBuffer.isView(value)) {
      data = new Uint8Array(value.buffer.slice(value.byteOffset, value.byteOffset + value.byteLength));
    } else if (value instanceof Blob) {
      data = new Uint8Array(await value.arrayBuffer());
    } else {
      const reader = value.getReader();
      const chunks: Uint8Array[] = [];
      let total = 0;
      for (;;) {
        const { done, value: chunk } = await reader.read();
        if (done) break;
        if (chunk) {
          chunks.push(chunk);
          total += chunk.byteLength;
        }
      }
      data = new Uint8Array(total);
      let off = 0;
      for (const c of chunks) {
        data.set(c, off);
        off += c.byteLength;
      }
    }
    this.objects.set(key, { data, contentType: options?.httpMetadata?.contentType });
  }

  async get(key: string) {
    const entry = this.objects.get(key);
    if (!entry) return null;
    const copy = new Uint8Array(entry.data);
    return {
      body: new ReadableStream<Uint8Array>({
        start(controller) {
          controller.enqueue(copy);
          controller.close();
        },
      }),
      size: copy.byteLength,
      httpMetadata: entry.contentType ? { contentType: entry.contentType } : undefined,
      async arrayBuffer() {
        return copy.buffer.slice(copy.byteOffset, copy.byteOffset + copy.byteLength);
      },
    };
  }

  async head(key: string) {
    const entry = this.objects.get(key);
    if (!entry) return null;
    return {
      size: entry.data.byteLength,
      httpMetadata: entry.contentType ? { contentType: entry.contentType } : undefined,
    };
  }

  async delete(key: string): Promise<void> {
    this.objects.delete(key);
  }

  async createMultipartUpload(key: string): Promise<StorageMultipartUpload> {
    this.seq += 1;
    const uploadId = `mp-${this.seq}`;
    this.multiparts.set(uploadId, { key, parts: new Map(), aborted: false });
    return this.resumeMultipartUpload(key, uploadId);
  }

  resumeMultipartUpload(key: string, uploadId: string): StorageMultipartUpload {
    const state = this.multiparts.get(uploadId);
    if (!state) throw new Error('Multipart upload not found');
    return {
      uploadId,
      uploadPart: async (partNumber: number, value: Uint8Array | ArrayBuffer): Promise<StorageUploadedPart> => {
        const bytes = value instanceof Uint8Array ? new Uint8Array(value) : new Uint8Array(value.slice(0));
        state.parts.set(partNumber, bytes);
        return { partNumber, etag: `etag-${partNumber}-${bytes.byteLength}` };
      },
      abort: async () => {
        state.aborted = true;
      },
      complete: async (parts: StorageUploadedPart[]) => {
        const ordered = [...parts].sort((a, b) => a.partNumber - b.partNumber);
        const total = ordered.reduce((acc, p) => acc + (state.parts.get(p.partNumber)?.byteLength ?? 0), 0);
        const out = new Uint8Array(total);
        let offset = 0;
        for (const p of ordered) {
          const chunk = state.parts.get(p.partNumber)!;
          out.set(chunk, offset);
          offset += chunk.byteLength;
        }
        this.objects.set(key, { data: out, contentType: 'application/zip' });
      },
    };
  }
}

class MemoryMail implements MailPort {
  readonly sent: MailMessage[] = [];
  async send(message: MailMessage) {
    this.sent.push(message);
    return { ok: true, status: 201 };
  }
}

interface ParsedZipEntry {
  name: string;
  crc32: number;
  size: number;
  data: Uint8Array;
  hasDataDescriptor: boolean;
}

function parseZipEntries(zipBytes: Uint8Array): Map<string, ParsedZipEntry> {
  const view = new DataView(zipBytes.buffer, zipBytes.byteOffset, zipBytes.byteLength);
  let eocdPos = -1;
  for (let i = zipBytes.length - 22; i >= 0; i -= 1) {
    if (view.getUint32(i, true) === 0x06054b50) {
      eocdPos = i;
      break;
    }
  }
  expect(eocdPos).toBeGreaterThanOrEqual(0);
  const cdSize = view.getUint32(eocdPos + 12, true);
  const cdOffset = view.getUint32(eocdPos + 16, true);
  const dec = new TextDecoder();
  const entries = new Map<string, ParsedZipEntry>();
  let pos = cdOffset;
  while (pos < cdOffset + cdSize) {
    expect(view.getUint32(pos, true)).toBe(0x02014b50);
    const flags = view.getUint16(pos + 8, true);
    const crc32 = view.getUint32(pos + 16, true);
    const size = view.getUint32(pos + 24, true);
    const nameLen = view.getUint16(pos + 28, true);
    const extraLen = view.getUint16(pos + 30, true);
    const commentLen = view.getUint16(pos + 32, true);
    const lfhOffset = view.getUint32(pos + 42, true);
    const name = dec.decode(zipBytes.subarray(pos + 46, pos + 46 + nameLen));

    expect(view.getUint32(lfhOffset, true)).toBe(0x04034b50);
    const lfhNameLen = view.getUint16(lfhOffset + 26, true);
    const lfhExtraLen = view.getUint16(lfhOffset + 28, true);
    const dataStart = lfhOffset + 30 + lfhNameLen + lfhExtraLen;
    const data = zipBytes.subarray(dataStart, dataStart + size);
    const ddPos = dataStart + size;
    const hasDataDescriptor = (flags & 0x0008) !== 0 && view.getUint32(ddPos, true) === 0x08074b50;
    if (hasDataDescriptor) {
      expect(view.getUint32(ddPos + 4, true)).toBe(crc32);
      expect(view.getUint32(ddPos + 8, true)).toBe(size);
      expect(view.getUint32(ddPos + 12, true)).toBe(size);
    }
    expect(crc32Bytes(data)).toBe(crc32);
    entries.set(name, { name, crc32, size, data, hasDataDescriptor });
    pos += 46 + nameLen + extraLen + commentLen;
  }
  return entries;
}

async function offlineWrapMk(userId: string, mk: Uint8Array, phrase: string, salt: Uint8Array) {
  const keyMat = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(phrase.trim().toLowerCase().replace(/\s+/g, ' ')),
    'PBKDF2',
    false,
    ['deriveKey'],
  );
  const vaultKey = await crypto.subtle.deriveKey(
    { name: 'PBKDF2', salt, iterations: 1000, hash: 'SHA-256' },
    keyMat,
    { name: 'AES-GCM', length: 256 },
    false,
    ['encrypt'],
  );
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const aad = new TextEncoder().encode(`flexiyo:mk:v1:${userId}`);
  const ct = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: aad }, vaultKey, mk));
  const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
  return {
    encryptedMk: JSON.stringify({ n: b64(iv), c: b64(ct) }),
    salt: b64(salt),
    kdfAlgo: 'pbkdf2-sha256',
    kdfParams: { iterations: 1000, hashLength: 32 },
    cipherAlgo: 'aes-256-gcm',
  };
}

async function offlineUnwrapMk(userId: string, phrase: string, blob: { encrypted_mk: string; salt: string; kdf_params: { iterations: number } }) {
  const unb64 = (s: string) => {
    const p = s.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(s.length / 4) * 4, '=');
    return Uint8Array.from(atob(p), (c) => c.charCodeAt(0));
  };
  const keyMat = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(phrase.trim().toLowerCase().replace(/\s+/g, ' ')),
    'PBKDF2',
    false,
    ['deriveKey'],
  );
  const vaultKey = await crypto.subtle.deriveKey(
    { name: 'PBKDF2', salt: unb64(blob.salt), iterations: blob.kdf_params.iterations, hash: 'SHA-256' },
    keyMat,
    { name: 'AES-GCM', length: 256 },
    false,
    ['decrypt'],
  );
  const parsed = JSON.parse(blob.encrypted_mk) as { n: string; c: string };
  const aad = new TextEncoder().encode(`flexiyo:mk:v1:${userId}`);
  return new Uint8Array(
    await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: unb64(parsed.n), additionalData: aad },
      vaultKey,
      unb64(parsed.c),
    ),
  );
}

describe('v1.0.7 feature acceptance tests', () => {
  beforeEach(async () => {
    await resetDatabase();
  });

  it('rejects Zip Slip paths', () => {
    expect(() => validateZipPath('../secret')).toThrow();
    expect(() => validateZipPath('/etc/passwd')).toThrow();
    expect(() => validateZipPath('a\\b')).toThrow();
    expect(() => validateZipPath('a\0b')).toThrow();
    expect(validateZipPath('profile/chats/c1/messages-1.json')).toBe('profile/chats/c1/messages-1.json');
  });

  it('supports key vault initialize, offline decrypt, wrong phrase fail, wrapped keys pagination, and passphrase rotation', async () => {
    await seedUser('u1', 'u1@example.com');
    const tok = await tokenFor('u1');
    const mk = crypto.getRandomValues(new Uint8Array(32));
    const phrase1 = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
    const phrase2 = 'legal winner thank year wave sausage worth useful legal winner thank yellow';
    const initPayload = await offlineWrapMk('u1', mk, phrase1, crypto.getRandomValues(new Uint8Array(16)));

    const missingRes = await worker.fetch(
      new Request('http://localhost/api/v1/vault', { headers: { Authorization: `Bearer ${tok}` } }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    expect(missingRes.status).toBe(404);

    const initRes = await worker.fetch(
      new Request('http://localhost/api/v1/vault/initialize', {
        method: 'POST',
        headers: { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(initPayload),
      }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    expect(initRes.status).toBe(201);

    const dupRes = await worker.fetch(
      new Request('http://localhost/api/v1/vault/initialize', {
        method: 'POST',
        headers: { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json' },
        body: JSON.stringify(initPayload),
      }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    expect(dupRes.status).toBe(409);

    const vaultData = (await (
      await worker.fetch(
        new Request('http://localhost/api/v1/vault', { headers: { Authorization: `Bearer ${tok}` } }),
        testEnv,
        { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
      )
    ).json()) as { encryptedMk: string; salt: string; kdfParams: { iterations: number } };

    const decrypted = await offlineUnwrapMk('u1', phrase1, {
      encrypted_mk: vaultData.encryptedMk,
      salt: vaultData.salt,
      kdf_params: vaultData.kdfParams,
    });
    expect(Array.from(decrypted)).toEqual(Array.from(mk));

    await expect(
      offlineUnwrapMk('u1', phrase2, {
        encrypted_mk: vaultData.encryptedMk,
        salt: vaultData.salt,
        kdf_params: vaultData.kdfParams,
      }),
    ).rejects.toThrow();

    const otpToken1 = 'vault-otp-token-conflict-0001';
    const otpToken2 = 'vault-otp-token-rotate-00002';
    const nowSec = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `INSERT INTO vault_otp_tokens (token_hash, user_id, purpose, expires_at, consumed_at, created_at)
         VALUES (?, 'u1', 'change', ?, NULL, ?)`,
      )
      .bind(await sha256Hex(otpToken1), nowSec + 600, nowSec)
      .run();
    await db
      .prepare(
        `INSERT INTO vault_otp_tokens (token_hash, user_id, purpose, expires_at, consumed_at, created_at)
         VALUES (?, 'u1', 'change', ?, NULL, ?)`,
      )
      .bind(await sha256Hex(otpToken2), nowSec + 600, nowSec)
      .run();

    const rotatedPayload = await offlineWrapMk('u1', mk, phrase2, crypto.getRandomValues(new Uint8Array(16)));
    const conflictRes = await worker.fetch(
      new Request('http://localhost/api/v1/vault/passphrase', {
        method: 'PUT',
        headers: { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ expectedVersion: 9, vaultOtpToken: otpToken1, ...rotatedPayload }),
      }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    expect(conflictRes.status).toBe(409);

    const okRotate = await worker.fetch(
      new Request('http://localhost/api/v1/vault/passphrase', {
        method: 'PUT',
        headers: { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ expectedVersion: 1, vaultOtpToken: otpToken2, ...rotatedPayload }),
      }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    expect(okRotate.status).toBe(200);
    const rotated = (await okRotate.json()) as { version: number; encryptedMk: string; salt: string; kdfParams: { iterations: number } };
    expect(rotated.version).toBe(2);
    const decryptedAfter = await offlineUnwrapMk('u1', phrase2, {
      encrypted_mk: rotated.encryptedMk,
      salt: rotated.salt,
      kdf_params: rotated.kdfParams,
    });
    expect(Array.from(decryptedAfter)).toEqual(Array.from(mk));

    const kekV1 = base64urlEncode(crypto.getRandomValues(new Uint8Array(32)));
    const kekV2 = base64urlEncode(crypto.getRandomValues(new Uint8Array(32)));
    const pepper = crypto.getRandomValues(new Uint8Array(32));
    const adapterV1 = new AesGcmPepperCipherAdapter({
      currentKeyBase64Url: kekV1,
      currentVersion: 1,
    });
    const encryptedPepper = await adapterV1.encryptPepper('u1', pepper);
    expect(encryptedPepper.serverKekVersion).toBe(1);

    const adapterV2 = new AesGcmPepperCipherAdapter({
      currentKeyBase64Url: kekV2,
      currentVersion: 2,
      previousKeyBase64Url: kekV1,
      previousVersion: 1,
    });
    const decryptedPepper = await adapterV2.decryptPepper(
      'u1',
      encryptedPepper.perUserPepperEnc,
      encryptedPepper.serverKekVersion,
    );
    expect(Array.from(decryptedPepper)).toEqual(Array.from(pepper));

    const upsertRes = await worker.fetch(
      new Request('http://localhost/api/v1/vault/wrapped-keys', {
        method: 'PUT',
        headers: { Authorization: `Bearer ${tok}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({
          keys: [
            { scopeType: 'chat_epoch', scopeId: 'chat-1', epoch: 1, wrappedKey: 'wk1', cipherAlgo: 'aes-256-gcm' },
            { scopeType: 'flick', scopeId: 'flick-1', epoch: 1, wrappedKey: 'wk2', cipherAlgo: 'aes-256-gcm' },
          ],
        }),
      }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    expect(upsertRes.status).toBe(200);

    const pageRes = await worker.fetch(
      new Request('http://localhost/api/v1/vault/wrapped-keys?limit=1', {
        headers: { Authorization: `Bearer ${tok}` },
      }),
      testEnv,
      { waitUntil: () => {}, passThroughOnException: () => {} } as ExecutionContext,
    );
    const page1 = (await pageRes.json()) as { items: unknown[]; hasNextPage: boolean; nextCursor: string };
    expect(page1.items.length).toBe(1);
    expect(page1.hasNextPage).toBe(true);
    expect(page1.nextCursor).toBeTruthy();
  });

  it('builds streaming STORE ZIP with exact layout, 500 msg paging, FYMEDIA_GROUP expansion, no flick reaction timestamps, and multipart > 5 MiB CRC validity', async () => {
    await seedUser('u1', 'u1@example.com');
    await seedUser('u2', 'u2@example.com');
    const pwHash = await hashPassword('SecretPass123!');
    await db.prepare('UPDATE users SET password_hash = ? WHERE id = ?').bind(pwHash, 'u1').run();
    await db
      .prepare(
        `INSERT INTO user_key_vault (user_id, version, encrypted_mk, salt, kdf_algo, kdf_params_json, cipher_algo, created_at, updated_at)
         VALUES ('u1', 1, '{"n":"a","c":"b"}', 'AAAAAAAAAAAAAAAAAAAAAA', 'pbkdf2-sha256', '{"iterations":1000}', 'aes-256-gcm', 100, 100)`,
      )
      .run();
    await db
      .prepare(`INSERT INTO chats (id, profile_a_id, profile_b_id, created_at) VALUES ('c1', 'profile-u1', 'profile-u2', 100)`)
      .run();
    await db
      .prepare(
        `INSERT INTO media (id, chat_id, sender_profile_id, kind, view_policy, size, mime_type, r2_key, created_at, expires_at)
         VALUES ('m-missing', 'c1', 'profile-u1', 'image', 'unlimited', 10, 'image/jpeg', 'chat/c1/missing', 100, 999999)`,
      )
      .run();
    await db
      .prepare(
        `INSERT INTO flicks (id, profile_id, scope, camera_view, flick_url, created_at, encryption_version, key_epoch)
         VALUES ('f1', 'profile-u1', 'friends', 'rear', 'flicks/profile-u1/f1', 100, 1, 0)`,
      )
      .run();
    await db
      .prepare(
        `INSERT INTO flick_views (id, flick_id, viewer_id, viewer_reaction, viewed_at)
         VALUES ('fv1', 'f1', 'profile-u2', '🔥', 150)`,
      )
      .run();

    const msgBatch = [];
    for (let i = 0; i < 505; i += 1) {
      const payload =
        i === 0
          ? 'FYMEDIA_GROUP:{"v":1,"items":[{"id":"m-missing","kind":"image","m":"image/jpeg"},{"id":"m-present","kind":"image","m":"image/png"}]}'
          : `ct-${i}`;
      msgBatch.push(
        db
          .prepare(
            `INSERT INTO messages (id, chat_id, sender_profile_id, type, created_at, v0_content, is_pinned)
             VALUES (?, 'c1', ?, 'signal', ?, json_object('c', ?, 'n', 'n', 't', 't', 'k', 1), ?)`,
          )
          .bind(`msg-${String(i).padStart(4, '0')}`, i % 2 === 0 ? 'profile-u1' : 'profile-u2', 200 + i, payload, i === 5 ? 1 : 0),
      );
    }
    await db.batch(msgBatch);

    const mediaStore = new MemoryStorage();
    const exportStore = new MemoryStorage();
    const mail = new MemoryMail();
    const clock = new MutableClock(1000);
    const config = buildConfig({
      ...testEnv,
      R2_ACCOUNT_ID: 'acc123',
      EXPORT_BUCKET_NAME: 'flexiyo-exports',
      R2_ACCESS_KEY_ID: 'key123',
      R2_SECRET_ACCESS_KEY: 'secret123',
      EXPORT_GATE_BASE_URL: 'https://flexiyo.test',
    });
    const presign = new R2PresignAdapter({
      accountId: config.r2AccountId,
      bucketName: config.exportBucketName,
      accessKeyId: config.r2AccessKeyId,
      secretAccessKey: config.r2SecretAccessKey,
      nowSeconds: () => clock.nowSeconds(),
    });
    const service = new DataExportService(
      new DataExportTursoRepository(db as never),
      mediaStore,
      exportStore,
      mail,
      presign,
      config,
      clock,
    );

    const created = await service.createExportJob('u1', 'profile-u1');
    clock.advance(30 * 3600);
    const built = await service.buildExportJob(created.id);
    expect(built.status).toBe('emailed');
    expect(built.gateExpiresAt).toBe(built.emailSentAt! + EXPORT_GATE_TTL_SECONDS);
    expect(built.r2PurgeAt).toBe(
      Math.max(created.requestedAt + EXPORT_MIN_R2_RETENTION_SECONDS, built.emailSentAt! + EXPORT_GATE_TTL_SECONDS),
    );
    expect(built.r2PurgeAt).toBeGreaterThan(created.requestedAt + EXPORT_MIN_R2_RETENTION_SECONDS);

    const zipBytes = exportStore.objects.get(built.r2ObjectKey!)!.data;
    const entries = parseZipEntries(zipBytes);
    expect(entries.has('manifest.json')).toBe(true);
    expect(entries.has('key_blob.json')).toBe(true);
    expect(entries.has('profile-u1/keys/wrapped_keys.json')).toBe(true);
    expect(entries.has('profile-u1/profile/profile_info.json')).toBe(true);
    expect(entries.has('profile-u1/profile/followers.json')).toBe(true);
    expect(entries.has('profile-u1/profile/following.json')).toBe(true);
    expect(entries.has('profile-u1/profile/close_friends.json')).toBe(true);
    expect(entries.has('profile-u1/flicks/f1.json')).toBe(true);
    expect(entries.has('profile-u1/chats/index.json')).toBe(true);
    expect(entries.has('profile-u1/chats/c1/messages-1.json')).toBe(true);
    expect(entries.has('profile-u1/chats/c1/messages-2.json')).toBe(true);
    expect(entries.has('profile-u1/chats/c1/pinned_message.json')).toBe(true);

    const manifest = JSON.parse(new TextDecoder().decode(entries.get('manifest.json')!.data));
    expect(manifest.schema_version).toBe(1);
    expect(manifest.counts.messages).toBe(505);
    expect(manifest.counts.media_expired).toBeGreaterThanOrEqual(2);

    const p1 = JSON.parse(new TextDecoder().decode(entries.get('profile-u1/chats/c1/messages-1.json')!.data));
    const p2 = JSON.parse(new TextDecoder().decode(entries.get('profile-u1/chats/c1/messages-2.json')!.data));
    expect(p1.length).toBe(500);
    expect(p2.length).toBe(5);
    expect(p1[0].media_items.length).toBe(2);
    expect(p1[0].media_items[0].media_expired).toBe(true);

    const flickJson = JSON.parse(new TextDecoder().decode(entries.get('profile-u1/flicks/f1.json')!.data));
    expect(flickJson.reactions.length).toBe(1);
    expect(flickJson.reactions[0]).not.toHaveProperty('viewed_at');
    expect(flickJson.reactions[0]).not.toHaveProperty('reactedAt');
    expect(flickJson.reactions[0]).not.toHaveProperty('timestamp');

    expect(mail.sent.length).toBe(1);
    const linkMatch = mail.sent[0]!.text!.match(/token=([^\s&]+)/);
    expect(linkMatch).toBeTruthy();
    expect(mail.sent[0]!.text!).not.toContain('r2.cloudflarestorage.com');
    const rawToken = decodeURIComponent(linkMatch![1]!);

    const htmlRes = await worker.fetch(new Request(`http://localhost/download-export?token=${rawToken}`), testEnv, {
      waitUntil: () => {},
      passThroughOnException: () => {},
    } as ExecutionContext);
    expect(htmlRes.status).toBe(200);
    expect(htmlRes.headers.get('Cache-Control')).toBe('no-store');
    expect(htmlRes.headers.get('Referrer-Policy')).toBe('no-referrer');
    expect(htmlRes.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(htmlRes.headers.get('X-Frame-Options')).toBe('DENY');
    expect(htmlRes.headers.get('Content-Security-Policy')).toContain("default-src 'none'");
    const htmlBody = await htmlRes.text();
    expect(htmlBody).not.toContain('u1@example.com');
    expect(htmlBody).not.toContain('profile-u1');

    for (let i = 0; i < 5; i += 1) {
      await expect(service.unlockExportGate({ token: rawToken, password: 'wrong', clientIp: '1.2.3.4' })).rejects.toThrow();
    }
    await expect(
      service.unlockExportGate({ token: rawToken, password: 'SecretPass123!', clientIp: '1.2.3.4' }),
    ).rejects.toMatchObject({ code: 'GATE_LOCKED' });

    clock.advance(16 * 60);
    const unlocked = await service.unlockExportGate({
      token: rawToken,
      password: 'SecretPass123!',
      clientIp: '1.2.3.4',
    });
    expect(unlocked.downloadUrl).toContain('acc123.r2.cloudflarestorage.com/flexiyo-exports/');
    expect(unlocked.downloadUrl).toContain('X-Amz-Expires=1800');
    expect(unlocked.expiresAt).toBe(clock.nowSeconds() + 1800);

    clock.advance(1900);
    expect(await exportStore.head(built.r2ObjectKey!)).not.toBeNull();
    const reUnlocked = await service.unlockExportGate({
      token: rawToken,
      password: 'SecretPass123!',
      clientIp: '1.2.3.4',
    });
    expect(reUnlocked.downloadUrl).toContain('X-Amz-Expires=1800');

    expect(encodeR2ObjectKey('exports/a+b/file+1.zip')).toBe('exports/a%2Bb/file%2B1.zip');

    clock.set(built.r2PurgeAt! + 1);
    const cleaned = await service.cleanupExpiredExports();
    expect(cleaned).toBe(1);
    expect(await exportStore.head(built.r2ObjectKey!)).toBeNull();

    const bigStore = new MemoryStorage();
    const mpWriter = new ResumableR2ZipWriter(
      bigStore,
      'exports/u1/big.zip',
      'attachment; filename="big.zip"',
      'exports/_tmp/big.cd.json',
      'exports/_tmp/big.tail.bin',
    );
    const bigPayload = new Uint8Array(ZIP_PART_SIZE_BYTES + 128 * 1024);
    for (let i = 0; i < bigPayload.length; i += 4096) bigPayload[i] = i & 0xff;
    await mpWriter.addFile('blob.bin', bigPayload);
    await mpWriter.finish();
    expect(bigStore.multiparts.size).toBe(1);
    const mpState = [...bigStore.multiparts.values()][0]!;
    expect(mpState.parts.get(1)!.byteLength).toBe(ZIP_PART_SIZE_BYTES);
    const parsedBig = parseZipEntries(bigStore.objects.get('exports/u1/big.zip')!.data);
    expect(parsedBig.get('blob.bin')!.size).toBe(bigPayload.length);
  });

  it('enforces account reset cancel keeps export alive, waiting_export gate, data_hidden_before_at, and monthly read budget pause/resume', async () => {
    await seedUser('u1', 'u1@example.com');
    await seedUser('u2', 'u2@example.com');
    await db
      .prepare(
        `INSERT INTO user_key_vault (user_id, version, encrypted_mk, salt, kdf_algo, kdf_params_json, cipher_algo, created_at, updated_at)
         VALUES ('u1', 1, '{"n":"a","c":"b"}', 'AAAAAAAAAAAAAAAAAAAAAA', 'pbkdf2-sha256', '{"iterations":1000}', 'aes-256-gcm', 100, 100)`,
      )
      .run();
    await db.prepare(`INSERT INTO chats (id, profile_a_id, profile_b_id, created_at) VALUES ('c1', 'profile-u1', 'profile-u2', 100)`).run();
    await db.prepare(`INSERT INTO chat_key_epochs (chat_id, epoch, created_at) VALUES ('c1', 1, 100)`).run();
    await db
      .prepare(`INSERT INTO followers (follower_profile_id, following_profile_id, created_at) VALUES ('profile-u1', 'profile-u2', 100)`)
      .run();
    await db
      .prepare(
        `INSERT INTO messages (id, chat_id, sender_profile_id, type, created_at, v0_content, is_pinned)
         VALUES ('m1', 'c1', 'profile-u1', 'signal', 200, json_object('c', 'hi', 'n', 'n', 't', 't', 'k', 1), 1)`,
      )
      .run();
    await db
      .prepare(
        `INSERT INTO messages (id, chat_id, sender_profile_id, type, created_at, v0_content, is_pinned)
         VALUES ('m2', 'c1', 'profile-u2', 'signal', 250, json_object('c', 'yo', 'n', 'n', 't', 't', 'k', 1), 0)`,
      )
      .run();

    const clock = new MutableClock(Date.UTC(2026, 0, 15, 0, 0, 0) / 1000);
    const mediaStore = new MemoryStorage();
    const config = buildConfig({
      ...testEnv,
      RESET_DELETE_MONTHLY_READ_LIMIT: '1',
      RESET_DELETE_BATCH_SIZE: '10',
    });
    const resetSvc = new AccountResetService(
      new AccountResetTursoRepository(db as never),
      mediaStore,
      config,
      clock,
    );

    const first = await resetSvc.scheduleReset({ userId: 'u1', profileId: 'profile-u1', includeExport: true });
    expect(first.exportJobId).toBeTruthy();
    const canceled = await resetSvc.cancelReset('u1');
    expect(canceled.status).toBe('canceled');
    const expRow = await db
      .prepare('SELECT status FROM data_export_jobs WHERE id = ?')
      .bind(first.exportJobId)
      .first<{ status: string }>();
    expect(expRow?.status).toBe('queued');

    const second = await resetSvc.scheduleReset({ userId: 'u1', profileId: 'profile-u1', includeExport: true });
    clock.advance(49 * 3600);
    const waitStep = await resetSvc.advanceDueResets();
    expect(waitStep.waiting).toBe(1);
    const hiddenBefore = await db
      .prepare('SELECT data_hidden_before_at FROM user_profiles WHERE id = ?')
      .bind('profile-u1')
      .first<{ data_hidden_before_at: number | null }>();
    expect(hiddenBefore?.data_hidden_before_at).toBeNull();

    await db
      .prepare(`UPDATE data_export_jobs SET status = 'ready' WHERE id = ?`)
      .bind(second.exportJobId)
      .run();
    const readyStep = await resetSvc.advanceDueResets();
    expect(readyStep.transitioned).toBe(1);

    const hiddenAfter = await db
      .prepare('SELECT data_hidden_before_at FROM user_profiles WHERE id = ?')
      .bind('profile-u1')
      .first<{ data_hidden_before_at: number | null }>();
    expect(hiddenAfter?.data_hidden_before_at).toBe(second.resetAt);

    const step1 = await resetSvc.processBudgetedDeletionBatch();
    expect(step1.processed).toBe(true);
    expect(step1.phase).toBe('pins');

    const paused = await resetSvc.processBudgetedDeletionBatch();
    expect(paused.pausedForBudget).toBe(true);

    let monthIndex = 1;
    clock.set(Date.UTC(2026, monthIndex, 1, 0, 1, 0) / 1000);
    let safety = 0;
    let completed = false;
    while (!completed && safety < 20) {
      const r = await resetSvc.processBudgetedDeletionBatch();
      if (r.pausedForBudget) {
        monthIndex += 1;
        clock.set(Date.UTC(2026, monthIndex, 1, 0, 1, 0) / 1000);
      }
      completed = r.completed;
      safety += 1;
    }
    expect(completed).toBe(true);

    const u1Msg = await db.prepare('SELECT id FROM messages WHERE id = ?').bind('m1').first();
    const u2Msg = await db.prepare('SELECT id FROM messages WHERE id = ?').bind('m2').first();
    expect(u1Msg).toBeNull();
    expect(u2Msg).not.toBeNull();

    const vaultStillExists = await db.prepare('SELECT user_id FROM user_key_vault WHERE user_id = ?').bind('u1').first();
    const epochStillExists = await db.prepare('SELECT epoch FROM chat_key_epochs WHERE chat_id = ?').bind('c1').first();
    const followStillExists = await db
      .prepare('SELECT follower_profile_id FROM followers WHERE follower_profile_id = ?')
      .bind('profile-u1')
      .first();
    expect(vaultStillExists).not.toBeNull();
    expect(epochStillExists).not.toBeNull();
    expect(followStillExists).not.toBeNull();
  });
});
