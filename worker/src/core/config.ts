import type { Env } from '../types.js';

export interface AppConfig {
  jwtSecret: string;
  corsOrigin: string;
  googleOauthClientId?: string;
  brevoApiKey?: string;
  brevoSenderEmail: string;
  brevoSenderName: string;
  updateGithubRepo: string;
  githubToken?: string;
  fcmServiceAccount?: string;
  vapidPublicKey?: string;
  vapidPrivateKey?: string;
  vapidSubject: string;
  userWorkersAiPerDayLimit: number;
  mediaTtlDays: number;
  mediaDailyUploadBytes: number;
  mediaDailyDownloadBytes: number;
  mediaMaxUploadBytes: number;
  cloudflareTurnKeyId?: string;
  cloudflareTurnApiToken?: string;
  tursoDbUrl?: string;
  tursoDbToken?: string;
}

function parsePositiveInt(raw: string | undefined, fallback: number): number {
  if (!raw) return fallback;
  const parsed = Number.parseInt(raw, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

export function buildConfig(env: Env): AppConfig {
  return {
    jwtSecret: env.JWT_SECRET,
    corsOrigin: env.CORS_ORIGIN || 'https://flexiyo.kkrx.dev',
    googleOauthClientId: env.GOOGLE_OAUTH_CLIENT_ID?.trim() || undefined,
    brevoApiKey: env.BREVO_API_KEY?.trim() || undefined,
    brevoSenderEmail: (env.BREVO_SENDER_EMAIL || 'no-reply@flexiyo.app').trim(),
    brevoSenderName: (env.BREVO_SENDER_NAME || 'Flexiyo').trim(),
    updateGithubRepo: (env.UPDATE_GITHUB_REPO || 'kaushalkrishnax/flexiyo').trim(),
    githubToken: env.GITHUB_TOKEN?.trim() || undefined,
    fcmServiceAccount: env.FCM_SERVICE_ACCOUNT || undefined,
    vapidPublicKey: env.VAPID_PUBLIC_KEY?.trim() || undefined,
    vapidPrivateKey: env.VAPID_PRIVATE_KEY?.trim() || undefined,
    vapidSubject: env.VAPID_SUBJECT?.trim() || 'mailto:noreply.flexiyo@gmail.com',
    userWorkersAiPerDayLimit: parsePositiveInt(env.USER_WORKERS_AI_PER_DAY_LIMIT, 100),
    mediaTtlDays: parsePositiveInt(env.MEDIA_TTL_DAYS, 14),
    mediaDailyUploadBytes: parsePositiveInt(env.MEDIA_DAILY_UPLOAD_BYTES, 52_428_800),
    mediaDailyDownloadBytes: parsePositiveInt(env.MEDIA_DAILY_DOWNLOAD_BYTES, 209_715_200),
    mediaMaxUploadBytes: parsePositiveInt(env.MEDIA_MAX_UPLOAD_BYTES, 26_214_400),
    cloudflareTurnKeyId: env.CLOUDFLARE_TURN_KEY_ID?.trim() || undefined,
    cloudflareTurnApiToken: env.CLOUDFLARE_TURN_API_TOKEN?.trim() || undefined,
    tursoDbUrl: env.TURSO_DB_URL,
    tursoDbToken: env.TURSO_DB_TOKEN,
  };
}
