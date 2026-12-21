import type { Env } from '../types.js';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { profileUserId } from './profileIdentity.js';
import { sendWebPush } from './webPush.js';

export const MAX_PUSH_TOKENS_PER_USER = 10;

interface ServiceAccount {
  project_id: string;
  client_email: string;
  private_key: string;
}

export interface PushNotification {
  title: string;
  body: string;
  data?: Record<string, string>;
  tag?: string;
}

interface FcmErrorBody {
  error?: {
    status?: string;
    message?: string;
    details?: Array<{ errorCode?: string }>;
  };
}

type FcmOutcome = 'accepted' | 'pruned' | 'auth_error' | 'transient' | 'rejected';

interface FcmAttempt {
  outcome: FcmOutcome;
  status?: number;
  errorCode?: string;
  detail?: string;
}

let cachedAccessToken: { key: string; value: string; expiresAt: number } | null = null;
let warnedMissingConfig = false;

function base64UrlEncode(input: ArrayBuffer | Uint8Array | string): string {
  const bytes =
    typeof input === 'string'
      ? new TextEncoder().encode(input)
      : input instanceof Uint8Array
        ? input
        : new Uint8Array(input);
  let binary = '';
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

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

function parseServiceAccount(secret: string | undefined): ServiceAccount | null {
  if (!secret) {
    if (!warnedMissingConfig) {
      warnedMissingConfig = true;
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
    const parsed = JSON.parse(text) as {
      error?: unknown;
      error_description?: unknown;
    };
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

  const header = base64UrlEncode(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = base64UrlEncode(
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
  const assertion = `${signingInput}.${base64UrlEncode(signature)}`;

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

async function sendToToken(
  db: SqlDatabase,
  account: ServiceAccount,
  accessToken: string,
  token: string,
  notification: PushNotification,
): Promise<FcmAttempt> {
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
        body: JSON.stringify({
          message: {
            token,
            notification: {
              title: notification.title,
              body: notification.body,
            },
            data: notification.data,
            android: {
              priority: 'high',
              notification: {
                icon: 'ic_notification',
                ...(notification.tag ? { tag: notification.tag } : {}),
              },
            },
          },
        }),
      },
    );
  } catch (error) {
    return {
      outcome: 'transient',
      detail: error instanceof Error ? error.message : 'network error',
    };
  }

  if (response.ok) return { outcome: 'accepted', status: response.status };

  const body = await readFcmError(response);
  const errorCode =
    body?.error?.details?.find((detail) => detail?.errorCode)?.errorCode ??
    body?.error?.status;
  const message = body?.error?.message ?? '';

  if (response.status === 401 || response.status === 403) {
    return { outcome: 'auth_error', status: response.status, errorCode, detail: message };
  }

  if (isPermanentTokenFailure(response.status, errorCode, message)) {
    await db.prepare('DELETE FROM push_tokens WHERE token = ?').bind(token).run();
    return { outcome: 'pruned', status: response.status, errorCode, detail: message };
  }

  if (response.status === 429 || response.status >= 500) {
    return { outcome: 'transient', status: response.status, errorCode, detail: message };
  }

  return { outcome: 'rejected', status: response.status, errorCode, detail: message };
}

export async function sendPushToUser(
  env: Env,
  userId: string,
  notification: PushNotification,
): Promise<void> {
  const db = getSqlDb(env);
  try {
    const { results } = await db.prepare(
      'SELECT token, platform FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT ?',
    )
      .bind(userId, MAX_PUSH_TOKENS_PER_USER)
      .all<{ token: string; platform: string }>();
    const rows = results ?? [];
    if (rows.length === 0) {
      console.log(`Push skipped user=${userId}: no registered tokens`);
      return;
    }

    const webRows = rows.filter((r) => r.platform === 'web');
    const mobileRows = rows.filter((r) => r.platform !== 'web');

    if (webRows.length > 0) {
      await Promise.allSettled(
        webRows.map((row) => sendWebPush(env, db, row.token, notification)),
      );
    }

    if (mobileRows.length === 0) return;
    const account = parseServiceAccount(env.FCM_SERVICE_ACCOUNT);
    if (!account) return;
    const tokens = mobileRows.map((row) => row.token);

    let accessToken: string;
    try {
      accessToken = await getAccessToken(account);
    } catch (error) {
      console.error('FCM authentication failed', error);
      return;
    }

    const settlements = await Promise.allSettled(
      tokens.map((token) => sendToToken(db, account, accessToken, token, notification)),
    );

    let accepted = 0;
    let failed = 0;
    let pruned = 0;
    let authError = 0;

    settlements.forEach((settlement, index) => {
      const label = `device #${index + 1}`;
      if (settlement.status === 'rejected') {
        failed += 1;
        console.error(
          `FCM push attempt threw for ${label}:`,
          settlement.reason instanceof Error ? settlement.reason.message : settlement.reason,
        );
        return;
      }

      const attempt = settlement.value;
      switch (attempt.outcome) {
        case 'accepted':
          accepted += 1;
          break;
        case 'pruned':
          pruned += 1;
          console.warn(
            `FCM token removed for ${label}: permanently invalid` +
              ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})`,
          );
          break;
        case 'auth_error':
          authError += 1;
          console.error(
            `FCM rejected push for ${label}: authorization failed` +
              ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})` +
              ' — verify FCM_SERVICE_ACCOUNT project and Firebase Messaging permissions',
          );
          break;
        case 'transient':
          failed += 1;
          console.warn(
            `FCM push temporarily failed for ${label}` +
              ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})` +
              `${attempt.detail ? `: ${attempt.detail}` : ''}`,
          );
          break;
        default:
          failed += 1;
          console.error(
            `FCM rejected push for ${label}` +
              ` (status ${attempt.status ?? 'n/a'}${attempt.errorCode ? `, ${attempt.errorCode}` : ''})` +
              `${attempt.detail ? `: ${attempt.detail}` : ''}`,
          );
      }
    });

    console.log(
      `FCM push user=${userId} tokens=${tokens.length} accepted=${accepted} failed=${failed} pruned=${pruned} authErrors=${authError}`,
    );
  } catch (error) {
    console.error('push delivery failed', error);
  }
}

export async function sendMessagePush(
  env: Env,
  params: {
    senderProfileId: string;
    recipientProfileId: string;
    chatId: string;
    recipientHasActiveSocket: boolean;
    messageId?: string;
    ciphertext?: string;
    nonce?: string;
    authTag?: string;
    keyEpoch?: number;
    senderDeviceId?: number;
    createdAt?: number;
  },
): Promise<void> {
  try {
    const db = getSqlDb(env);
    const recipientUserId = await profileUserId(db, params.recipientProfileId);
    if (!recipientUserId) return;

    const recipient = await db
      .prepare(
        'SELECT push_recieve, push_show_content FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1',
      )
      .bind(recipientUserId)
      .first<{ push_recieve: string | null; push_show_content: string | null }>();
    const receiveMode = recipient?.push_recieve ?? 'everyone';
    if (receiveMode === 'disabled') return;

    const showContentMode = recipient?.push_show_content ?? 'everyone';
    let isFollower: boolean | null = null;
    if (receiveMode === 'followers' || showContentMode === 'followers') {
      const followerRow = await db
        .prepare(
          `SELECT 1 AS ok
           FROM followers f
           WHERE f.follower_profile_id = ? AND f.following_profile_id = ?
           LIMIT 1`,
        )
        .bind(params.senderProfileId, params.recipientProfileId)
        .first<{ ok: number }>();
      isFollower = Boolean(followerRow);
    }

    if (receiveMode === 'followers' && !isFollower) return;

    const allowContent =
      showContentMode === 'everyone' ||
      (showContentMode === 'followers' && isFollower === true);

    const sender = await db
      .prepare('SELECT username, name FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(params.senderProfileId)
      .first<{ username: string; name: string | null }>();

    const senderLabel =
      sender?.name && sender.name.trim().length > 0
        ? sender.name.trim()
        : (sender?.username ?? 'New message');

    const data: Record<string, string> = {
      type: 'chat_message',
      chatId: params.chatId,
      senderId: params.senderProfileId,
      senderName: senderLabel,
      showContent: allowContent ? '1' : '0',
      createdAt: String(params.createdAt ?? Math.floor(Date.now() / 1000)),
    };
    if (params.messageId) data.messageId = params.messageId;
    if (params.ciphertext) data.ciphertext = params.ciphertext;
    if (params.nonce) data.nonce = params.nonce;
    if (params.authTag) data.authTag = params.authTag;
    if (params.keyEpoch !== undefined) data.keyEpoch = String(params.keyEpoch);
    if (params.senderDeviceId !== undefined) {
      data.senderDeviceId = String(params.senderDeviceId);
    }

    await sendDataOnlyPushToUser(env, recipientUserId, data);

    const { results: webRows } = await db
      .prepare(
        'SELECT token FROM push_tokens WHERE user_id = ? AND platform = ? ORDER BY updated_at DESC LIMIT ?',
      )
      .bind(recipientUserId, 'web', MAX_PUSH_TOKENS_PER_USER)
      .all<{ token: string }>();
    if (webRows && webRows.length > 0) {
      await Promise.allSettled(
        webRows.map((row) =>
          sendWebPush(env, db, row.token, {
            title: allowContent ? senderLabel : 'Flexiyo',
            body: allowContent ? 'Sent a message' : 'You have a new message',
            tag: params.chatId,
            data,
          }),
        ),
      );
    }
  } catch (error) {
    console.error('Message push dispatch failed', error);
  }
}

export async function sendRequestPush(
  env: Env,
  params: {
    senderProfileId: string;
    receiverProfileId: string;
    requestId: string;
    requestType: 'follow' | 'message';
  },
): Promise<void> {
  try {
    const db = getSqlDb(env);
    const recipientUserId = await profileUserId(db, params.receiverProfileId);
    if (!recipientUserId) return;

    const recipient = await db
      .prepare(
        'SELECT push_recieve FROM push_tokens WHERE user_id = ? ORDER BY updated_at DESC LIMIT 1',
      )
      .bind(recipientUserId)
      .first<{ push_recieve: string | null }>();
    const receiveMode = recipient?.push_recieve ?? 'everyone';
    if (receiveMode === 'disabled') return;

    const sender = await db
      .prepare('SELECT username, name FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(params.senderProfileId)
      .first<{ username: string; name: string | null }>();
    const displayName =
      sender?.name && sender.name.trim().length > 0
        ? sender.name.trim()
        : (sender?.username ?? 'Someone');
    const actionVerb =
      params.requestType === 'follow' ? 'follow' : 'message';

    await sendPushToUser(env, recipientUserId, {
      title: displayName,
      body: `${displayName} has requested to ${actionVerb} you`,
      tag: `request:${params.requestId}`,
      data: {
        type:
          params.requestType === 'follow'
            ? 'follow_request'
            : 'message_request',
        requestId: params.requestId,
        senderId: params.senderProfileId,
        actions: JSON.stringify(['Accept', 'Decline']),
      },
    });
  } catch (error) {
    console.error('Request push dispatch failed', error);
  }
}

export async function sendDataOnlyPushToUser(
  env: Env,
  userId: string,
  data: Record<string, string>,
): Promise<void> {
  const db = getSqlDb(env);
  try {
    const { results } = await db
      .prepare(
        'SELECT token, platform FROM push_tokens WHERE user_id = ? AND platform != ? ORDER BY updated_at DESC LIMIT ?',
      )
      .bind(userId, 'web', MAX_PUSH_TOKENS_PER_USER)
      .all<{ token: string; platform: string }>();
    const tokens = (results ?? []).map((row) => row.token);
    if (tokens.length === 0) return;

    const account = parseServiceAccount(env.FCM_SERVICE_ACCOUNT);
    if (!account) return;
    let accessToken: string;
    try {
      accessToken = await getAccessToken(account);
    } catch (error) {
      console.error('FCM authentication failed for data push', error);
      return;
    }

    await Promise.allSettled(
      tokens.map(async (token) => {
        const response = await fetch(
          `https://fcm.googleapis.com/v1/projects/${account.project_id}/messages:send`,
          {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${accessToken}`,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({
              message: {
                token,
                data,
                android: {
                  priority: 'high',
                },
              },
            }),
          },
        );
        if (response.ok) return;
        const body = await readFcmError(response);
        const errorCode =
          body?.error?.details?.find((detail) => detail?.errorCode)?.errorCode ??
          body?.error?.status;
        const message = body?.error?.message ?? '';
        if (isPermanentTokenFailure(response.status, errorCode, message)) {
          await db.prepare('DELETE FROM push_tokens WHERE token = ?').bind(token).run();
        }
      }),
    );
  } catch (error) {
    console.error('Data push dispatch failed', error);
  }
}
