import { base64urlDecode, base64urlEncode } from '../ports/crypto.port.js';
import type {
  FcmSendResult,
  PushNotification,
  PushPort,
  WebPushSubscription,
} from '../ports/push.port.js';

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

interface FcmErrorBody {
  error?: {
    status?: string;
    message?: string;
    details?: Array<{ errorCode?: string }>;
  };
}

export interface PushAdapterConfig {
  fcmServiceAccount?: string;
  vapidPublicKey?: string;
  vapidPrivateKey?: string;
  vapidSubject: string;
}

// Reused across warm isolates strictly for OAuth bearer tokens keyed by service account email.
let cachedAccessToken: { key: string; value: string; expiresAt: number } | null = null;
let warnedMissingFcmConfig = false;

function privateKeyToArrayBuffer(pem: string): ArrayBuffer {
  const base64 = pem
    .replace('-----BEGIN PRIVATE KEY-----', '')
    .replace('-----END PRIVATE KEY-----', '')
    .replace(/\s+/g, '');
  const binary = atob(base64);
  const bytes = new Uint8Array(binary.length);
  for (let i = 0; i < binary.length; i += 1) bytes[i] = binary.charCodeAt(i);
  return bytes.buffer;
}

function truncate(value: string, max = 200): string {
  return value.length <= max ? value : `${value.slice(0, max)}…`;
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

async function hkdf(
  salt: Uint8Array,
  ikm: Uint8Array,
  info: Uint8Array,
  length: number,
): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey('raw', toArrayBuffer(ikm), 'HKDF', false, ['deriveBits']);
  const bits = await crypto.subtle.deriveBits(
    { name: 'HKDF', hash: 'SHA-256', salt: toArrayBuffer(salt), info: toArrayBuffer(info) },
    key,
    length * 8,
  );
  return new Uint8Array(bits);
}

function parseServiceAccount(secret: string | undefined): ServiceAccount | null {
  if (!secret) {
    if (!warnedMissingFcmConfig) {
      warnedMissingFcmConfig = true;
      console.warn('FCM_SERVICE_ACCOUNT is not configured; push notifications are disabled');
    }
    return null;
  }

  let parsed: Partial<ServiceAccount>;
  try {
    parsed = JSON.parse(secret) as Partial<ServiceAccount>;
  } catch {
    console.error('FCM_SERVICE_ACCOUNT is not valid JSON; push notifications are disabled');
    return null;
  }

  if (!parsed.project_id || !parsed.client_email || !parsed.private_key) {
    console.error(
      'FCM_SERVICE_ACCOUNT is missing project_id, client_email or private_key; push notifications are disabled',
    );
    return null;
  }

  return {
    project_id: parsed.project_id,
    client_email: parsed.client_email,
    private_key: parsed.private_key,
  };
}

async function readOAuthError(response: Response): Promise<string> {
  const text = await response.text().catch(() => '');
  try {
    const parsed = JSON.parse(text) as { error?: unknown; error_description?: unknown };
    const parts = [parsed.error, parsed.error_description].filter(
      (value): value is string => typeof value === 'string' && value.length > 0,
    );
    return parts.length > 0 ? truncate(parts.join(': ')) : '';
  } catch {
    return '';
  }
}

async function getAccessToken(account: ServiceAccount): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (
    cachedAccessToken &&
    cachedAccessToken.key === account.client_email &&
    cachedAccessToken.expiresAt - 60 > now
  ) {
    return cachedAccessToken.value;
  }

  const header = base64urlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = base64urlEncode(
    JSON.stringify({
      iss: account.client_email,
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: 'https://oauth2.googleapis.com/token',
      iat: now,
      exp: now + 3600,
    }),
  );
  const signingInput = `${header}.${claims}`;

  const key = await crypto.subtle.importKey(
    'pkcs8',
    privateKeyToArrayBuffer(account.private_key),
    { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signature = await crypto.subtle.sign(
    'RSASSA-PKCS1-v1_5',
    key,
    new TextEncoder().encode(signingInput),
  );
  const assertion = `${signingInput}.${base64urlEncode(signature)}`;

  const tokenResponse = await fetch('https://oauth2.googleapis.com/token', {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: `grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer&assertion=${assertion}`,
  });
  if (!tokenResponse.ok) {
    const detail = await readOAuthError(tokenResponse);
    throw new Error(
      `FCM OAuth token exchange failed (${tokenResponse.status})${detail ? `: ${detail}` : ''}`,
    );
  }
  const tokenData = (await tokenResponse.json()) as {
    access_token: string;
    expires_in?: number;
  };
  cachedAccessToken = {
    key: account.client_email,
    value: tokenData.access_token,
    expiresAt: now + (tokenData.expires_in ?? 3600),
  };
  return cachedAccessToken.value;
}

async function readFcmError(response: Response): Promise<FcmErrorBody | null> {
  try {
    const text = await response.text();
    if (!text) return null;
    return JSON.parse(text) as FcmErrorBody;
  } catch {
    return null;
  }
}

function isPermanentTokenFailure(
  status: number,
  errorCode: string | undefined,
  message: string,
): boolean {
  if (status === 404) return true;
  if (errorCode === 'UNREGISTERED') return true;
  if (status === 400 && errorCode === 'INVALID_ARGUMENT') return true;
  if (status === 400 && /registration token|invalid.*token/i.test(message)) return true;
  return false;
}

export function parseWebPushSubscriptionRaw(raw: string): WebPushSubscription | null {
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

export class FcmWebPushAdapter implements PushPort {
  constructor(private readonly config: PushAdapterConfig) {}

  isFcmConfigured(): boolean {
    return Boolean(this.config.fcmServiceAccount);
  }

  isWebPushConfigured(): boolean {
    return Boolean(this.config.vapidPublicKey?.trim() && this.config.vapidPrivateKey?.trim());
  }

  parseWebPushSubscription(raw: string): WebPushSubscription | null {
    return parseWebPushSubscriptionRaw(raw);
  }

  async sendFcmNotification(
    tokens: string[],
    notification: PushNotification,
  ): Promise<Map<string, FcmSendResult>> {
    return this.sendFcmBatch(tokens, (token) => ({
      message: {
        token,
        notification: {
          title: notification.title,
          body: notification.body,
          ...(notification.image ? { image: notification.image } : {}),
        },
        data: notification.data,
        android: {
          priority: 'high',
          notification: {
            icon: 'ic_notification',
            ...(notification.image ? { image: notification.image } : {}),
            ...(notification.tag ? { tag: notification.tag } : {}),
          },
        },
      },
    }));
  }

  async sendFcmData(
    tokens: string[],
    data: Record<string, string>,
  ): Promise<Map<string, FcmSendResult>> {
    return this.sendFcmBatch(tokens, (token) => ({
      message: {
        token,
        data,
        android: {
          priority: 'high',
        },
      },
    }));
  }

  private async sendFcmBatch(
    tokens: string[],
    buildBody: (token: string) => Record<string, unknown>,
  ): Promise<Map<string, FcmSendResult>> {
    const outcomes = new Map<string, FcmSendResult>();
    if (tokens.length === 0) return outcomes;
    const account = parseServiceAccount(this.config.fcmServiceAccount);
    if (!account) return outcomes;

    let accessToken: string;
    try {
      accessToken = await getAccessToken(account);
    } catch (error) {
      console.error('FCM authentication failed', error);
      return outcomes;
    }

    const settlements = await Promise.allSettled(
      tokens.map(async (token) => {
        let response: Response;
        try {
          response = await fetch(
            `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`,
            {
              method: 'POST',
              headers: {
                Authorization: `Bearer ${accessToken}`,
                'Content-Type': 'application/json',
              },
              body: JSON.stringify(buildBody(token)),
            },
          );
        } catch (error) {
          return {
            token,
            result: {
              outcome: 'transient' as const,
              detail: error instanceof Error ? error.message : 'network error',
            },
          };
        }

        if (response.ok) {
          return { token, result: { outcome: 'accepted' as const, status: response.status } };
        }

        const body = await readFcmError(response);
        const errorCode =
          body?.error?.details?.find((detail) => detail?.errorCode)?.errorCode ??
          body?.error?.status;
        const message = body?.error?.message ?? '';

        if (response.status === 401 || response.status === 403) {
          return {
            token,
            result: {
              outcome: 'auth_error' as const,
              status: response.status,
              errorCode,
              detail: message,
            },
          };
        }

        if (isPermanentTokenFailure(response.status, errorCode, message)) {
          return {
            token,
            result: {
              outcome: 'pruned' as const,
              status: response.status,
              errorCode,
              detail: message,
            },
          };
        }

        if (response.status === 429 || response.status >= 500) {
          return {
            token,
            result: {
              outcome: 'transient' as const,
              status: response.status,
              errorCode,
              detail: message,
            },
          };
        }

        return {
          token,
          result: {
            outcome: 'rejected' as const,
            status: response.status,
            errorCode,
            detail: message,
          },
        };
      }),
    );

    settlements.forEach((settlement, index) => {
      const token = tokens[index];
      if (settlement.status === 'fulfilled') {
        outcomes.set(settlement.value.token, settlement.value.result);
      } else {
        outcomes.set(token, {
          outcome: 'transient',
          detail:
            settlement.reason instanceof Error
              ? settlement.reason.message
              : String(settlement.reason),
        });
      }
    });

    return outcomes;
  }

  async sendWebPush(
    rawSubscription: string,
    notification: PushNotification,
  ): Promise<'accepted' | 'pruned' | 'failed'> {
    const pubKey = this.config.vapidPublicKey?.trim();
    const privKey = this.config.vapidPrivateKey?.trim();
    if (!pubKey || !privKey) return 'failed';

    const sub = this.parseWebPushSubscription(rawSubscription);
    if (!sub) return 'pruned';

    try {
      const jwt = await this.createVapidJwt(sub.endpoint, pubKey, privKey);
      if (!jwt) return 'failed';
      const payload = new TextEncoder().encode(
        JSON.stringify({
          title: notification.title,
          body: notification.body,
          ...(notification.image ? { image: notification.image } : {}),
          tag: notification.tag,
          data: notification.data ?? {},
        }),
      );
      const body = await this.encryptWebPushPayload(sub, payload);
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
      if (resp.status === 404 || resp.status === 410) return 'pruned';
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

  private async createVapidJwt(
    endpoint: string,
    pubKey: string,
    privKey: string,
  ): Promise<string | null> {
    const origin = new URL(endpoint).origin;
    const now = Math.floor(Date.now() / 1000);
    const subject = this.config.vapidSubject || 'mailto:noreply.flexiyo@gmail.com';
    const pubBytes = base64urlDecode(pubKey);
    const privBytes = base64urlDecode(privKey);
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
      x: base64urlEncode(pubBytes.slice(1, 33)),
      y: base64urlEncode(pubBytes.slice(33, 65)),
      d: base64urlEncode(privBytes),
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
    const header = base64urlEncode(enc.encode(JSON.stringify({ typ: 'JWT', alg: 'ES256' })));
    const claims = base64urlEncode(
      enc.encode(JSON.stringify({ aud: origin, exp: now + 12 * 3600, sub: subject })),
    );
    const input = `${header}.${claims}`;
    const sig = new Uint8Array(
      await crypto.subtle.sign({ name: 'ECDSA', hash: 'SHA-256' }, key, enc.encode(input)),
    );
    return `${input}.${base64urlEncode(sig)}`;
  }

  private async encryptWebPushPayload(
    sub: WebPushSubscription,
    payloadBytes: Uint8Array,
  ): Promise<Uint8Array> {
    const userAgentPub = base64urlDecode(sub.keys.p256dh);
    const authSecret = base64urlDecode(sub.keys.auth);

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

    const aesKey = await crypto.subtle.importKey(
      'raw',
      toArrayBuffer(contentKeyBytes),
      'AES-GCM',
      false,
      ['encrypt'],
    );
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
}
