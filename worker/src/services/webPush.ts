import type { Env } from '../types.js';
import type { SqlDatabase } from '../database/turso.js';
import type { PushNotification } from './push.js';

interface WebPushSubscription {
  endpoint: string;
  keys: {
    p256dh: string;
    auth: string;
  };
}

function base64UrlToBytes(input: string): Uint8Array {
  const padded = input.replace(/-/g, '+').replace(/_/g, '/').padEnd(Math.ceil(input.length / 4) * 4, '=');
  const binary = atob(padded);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i++) bytes[i] = binary.charCodeAt(i);
  return bytes;
}

function bytesToBase64Url(bytes: Uint8Array): string {
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function concatBytes(...arrays: Uint8Array[]): Uint8Array {
  const total = arrays.reduce((sum, a) => sum + a.byteLength, 0);
  const out = new Uint8Array(total);
  let offset = 0;
  for (const arr of arrays) {
    out.set(arr, offset);
    offset += arr.byteLength;
  }
  return out;
}

function toArrayBuffer(bytes: Uint8Array): ArrayBuffer {
  const copy = new Uint8Array(bytes.byteLength);
  copy.set(bytes);
  return copy.buffer;
}

export function parseWebPushSubscription(raw: string): WebPushSubscription | null {
  try {
    const parsed = JSON.parse(raw) as Partial<WebPushSubscription>;
    if (
      typeof parsed?.endpoint !== 'string' ||
      !parsed.endpoint.startsWith('https://') ||
      typeof parsed.keys?.p256dh !== 'string' ||
      typeof parsed.keys?.auth !== 'string' ||
      parsed.keys.p256dh.length < 20 ||
      parsed.keys.auth.length < 10
    ) {
      return null;
    }
    return {
      endpoint: parsed.endpoint,
      keys: {
        p256dh: parsed.keys.p256dh,
        auth: parsed.keys.auth,
      },
    };
  } catch {
    return null;
  }
}

async function createVapidJwt(
  endpoint: string,
  env: Env,
): Promise<string | null> {
  const pubKey = env.VAPID_PUBLIC_KEY?.trim();
  const privKey = env.VAPID_PRIVATE_KEY?.trim();
  if (!pubKey || !privKey) return null;
  const origin = new URL(endpoint).origin;
  const now = Math.floor(Date.now() / 1000);
  const subject = env.VAPID_SUBJECT?.trim() || 'mailto:noreply.flexiyo@gmail.com';

  const pubBytes = base64UrlToBytes(pubKey);
  const privBytes = base64UrlToBytes(privKey);
  if (pubBytes.length !== 65 || pubBytes[0] !== 4 || privBytes.length !== 32) {
    console.error('WebPush invalid VAPID key lengths', {
      pubLen: pubBytes.length,
      privLen: privBytes.length,
      pubPrefix: pubBytes[0],
    });
    return null;
  }

  const jwk: JsonWebKey = {
    kty: 'EC',
    crv: 'P-256',
    x: bytesToBase64Url(pubBytes.slice(1, 33)),
    y: bytesToBase64Url(pubBytes.slice(33, 65)),
    d: bytesToBase64Url(privBytes),
    ext: false,
  };
  const key = await crypto.subtle.importKey(
    'jwk',
    jwk,
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['sign'],
  );

  const enc = new TextEncoder();
  const header = bytesToBase64Url(enc.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
  const claims = bytesToBase64Url(
    enc.encode(JSON.stringify({ aud: origin, exp: now + 12 * 3600, sub: subject })),
  );
  const input = `${header}.${claims}`;
  const sig = new Uint8Array(
    await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, enc.encode(input)),
  );
  return `${input}.${bytesToBase64Url(sig)}`;
}

async function hkdf(salt: Uint8Array, ikm: Uint8Array, info: Uint8Array, length: number): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey('raw', toArrayBuffer(ikm), 'HKDF', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits(
    { name: 'HKDF', hash: 'SHA-256', salt: toArrayBuffer(salt), info: toArrayBuffer(info) },
    key,
    length * 8,
  );
  return new Uint8Array(bits);
}

async function encryptPayload(
  sub: WebPushSubscription,
  payloadBytes: Uint8Array,
): Promise<Uint8Array> {
  const userAgentPub = base64UrlToBytes(sub.keys.p256dh);
  const authSecret = base64UrlToBytes(sub.keys.auth);

  const serverKeyPair = (await crypto.subtle.generateKey(
    { name: 'ECDH', namedCurve: 'P-256' },
    true,
    ['deriveBits'],
  )) as CryptoKeyPair;
  const serverPubRaw = new Uint8Array(
    (await crypto.subtle.exportKey('raw', serverKeyPair.publicKey)) as ArrayBuffer,
  );
  const remoteKey = await crypto.subtle.importKey(
    'raw',
    toArrayBuffer(userAgentPub),
    { name: 'ECDH', namedCurve: 'P-256' },
    false,
    [],
  );
  const sharedSecret = new Uint8Array(
    await crypto.subtle.deriveBits(
      { name: 'ECDH', public: remoteKey } as SubtleCryptoDeriveKeyAlgorithm,
      serverKeyPair.privateKey,
      256,
    ),
  );

  const salt = new Uint8Array(16);
  crypto.getRandomValues(salt);

  const enc = new TextEncoder();
  const keyInfo = concatBytes(enc.encode('WebPush: info\0'), userAgentPub, serverPubRaw);
  const ikm = await hkdf(authSecret, sharedSecret, keyInfo, 32);
  const contentKeyBytes = await hkdf(salt, ikm, enc.encode('Content-Encoding: aes128gcm\0'), 16);
  const nonceBytes = await hkdf(salt, ikm, enc.encode('Content-Encoding: nonce\0'), 12);

  const aesKey = await crypto.subtle.importKey('raw', toArrayBuffer(contentKeyBytes), 'AES-GCM', false, ['encrypt']);
  const padded = concatBytes(payloadBytes, new Uint8Array([2]));
  const ciphertext = new Uint8Array(
    await crypto.subtle.encrypt(
      { name: 'AES-GCM', iv: toArrayBuffer(nonceBytes) },
      aesKey,
      toArrayBuffer(padded),
    ),
  );

  const recordSize = new Uint8Array(4);
  new DataView(recordSize.buffer).setUint32(0, 4096, false);
  const keyIdLen = new Uint8Array([serverPubRaw.length]);
  return concatBytes(salt, recordSize, keyIdLen, serverPubRaw, ciphertext);
}

export async function sendWebPush(
  env: Env,
  db: SqlDatabase,
  rawToken: string,
  notification: PushNotification,
): Promise<'accepted' | 'pruned' | 'failed'> {
  const pubKey = env.VAPID_PUBLIC_KEY?.trim();
  const privKey = env.VAPID_PRIVATE_KEY?.trim();
  if (!pubKey || !privKey) {
    return 'failed';
  }
  const sub = parseWebPushSubscription(rawToken);
  if (!sub) {
    await db.prepare('DELETE FROM push_tokens WHERE token = ?').bind(rawToken).run();
    return 'pruned';
  }

  try {
    const jwt = await createVapidJwt(sub.endpoint, env);
    if (!jwt) return 'failed';
    const payload = new TextEncoder().encode(
      JSON.stringify({
        title: notification.title,
        body: notification.body,
        tag: notification.tag,
        data: notification.data ?? {},
      }),
    );
    const body = await encryptPayload(sub, payload);
    const resp = await fetch(sub.endpoint, {
      method: 'POST',
      headers: {
        Authorization: `vapid t=${jwt}, k=${pubKey}`,
        'Content-Encoding': 'aes128gcm',
        'Content-Type': 'application/octet-stream',
        TTL: '86400',
      },
      body: toArrayBuffer(body),
    });

    if (resp.ok || resp.status === 201) return 'accepted';
    if (resp.status === 404 || resp.status === 410) {
      await db.prepare('DELETE FROM push_tokens WHERE token = ?').bind(rawToken).run();
      return 'pruned';
    }
    const errText = await resp.text().catch(() => '');
    console.error('WebPush rejected', {
      status: resp.status,
      origin: new URL(sub.endpoint).origin,
      body: errText.slice(0, 300),
    });
    return 'failed';
  } catch (err) {
    console.error('WebPush send error', err instanceof Error ? err.message : err);
    return 'failed';
  }
}
