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
  exportBucketName?: string;
  r2AccountId?: string;
  r2AccessKeyId?: string;
  r2SecretAccessKey?: string;
  exportGateBaseUrl?: string;
  resetDeleteMonthlyReadLimit: number;
  resetDeleteMonthlyWriteLimit: number;
  resetDeleteBatchSize: number;
  serverKekCurrent?: string;
  serverKekVersion: number;
  serverKekPrevious?: string;
  serverKekPreviousVersion?: number;
  maxGroupMembers: number;
  appBaseUrl: string;
}

function parsePositiveInt(raw: string | undefined, fallback: number): number {
  if (!raw) return fallback;
  const parsed = Number.parseInt(raw, 10);
  return Number.isFinite(parsed) && parsed > 0 ? parsed : fallback;
}

export function buildConfig(env: Env): AppConfig {
  const firstAllowedOrigin = env.ALLOWED_ORIGINS?.split(',')[0]?.trim().replace(/\/+$/, '') || 'https://flexiyo.kkrx.dev';
  return {
    jwtSecret: env.JWT_SECRET,
    corsOrigin: firstAllowedOrigin,
    googleOauthClientId: env.GOOGLE_OAUTH_CLIENT_ID?.trim() || undefined,
    brevoApiKey: env.BREVO_API_KEY?.trim() || undefined,
    brevoSenderEmail: (env.BREVO_SENDER_EMAIL || 'noreply@flexiyo.kkrx.dev').trim(),
    brevoSenderName: (env.BREVO_SENDER_NAME || 'Flexiyo').trim(),
    updateGithubRepo: (env.UPDATE_GITHUB_REPO || 'kaushalkrishnax/flexiyo').trim(),
    githubToken: env.GITHUB_TOKEN?.trim() || undefined,
    fcmServiceAccount: env.FCM_SERVICE_ACCOUNT || undefined,
    vapidPublicKey: env.VAPID_PUBLIC_KEY?.trim() || undefined,
    vapidPrivateKey: env.VAPID_PRIVATE_KEY?.trim() || undefined,
    vapidSubject: env.VAPID_SUBJECT?.trim() || 'mailto:noreply.flexiyo@gmail.com',
    userWorkersAiPerDayLimit: parsePositiveInt(env.USER_WORKERS_AI_PER_DAY_LIMIT, 100),
    mediaTtlDays: parsePositiveInt(env.MEDIA_TTL_DAYS, 15),
    mediaDailyUploadBytes: parsePositiveInt(env.MEDIA_DAILY_UPLOAD_BYTES, 52_428_800),
    mediaDailyDownloadBytes: parsePositiveInt(env.MEDIA_DAILY_DOWNLOAD_BYTES, 209_715_200),
    mediaMaxUploadBytes: parsePositiveInt(env.MEDIA_MAX_UPLOAD_BYTES, 26_214_400),
    cloudflareTurnKeyId: env.CLOUDFLARE_TURN_KEY_ID?.trim() || undefined,
    cloudflareTurnApiToken: env.CLOUDFLARE_TURN_API_TOKEN?.trim() || undefined,
    tursoDbUrl: env.TURSO_DB_URL,
    tursoDbToken: env.TURSO_DB_TOKEN,
    exportBucketName: env.EXPORT_BUCKET_NAME?.trim() || undefined,
    r2AccountId: env.R2_ACCOUNT_ID?.trim() || undefined,
    r2AccessKeyId: env.R2_ACCESS_KEY_ID?.trim() || undefined,
    r2SecretAccessKey: env.R2_SECRET_ACCESS_KEY?.trim() || undefined,
    exportGateBaseUrl: env.EXPORT_GATE_BASE_URL?.trim() || undefined,
    resetDeleteMonthlyReadLimit: parsePositiveInt(env.RESET_DELETE_MONTHLY_READ_LIMIT, 50_000_000),
    resetDeleteMonthlyWriteLimit: parsePositiveInt(env.RESET_DELETE_MONTHLY_WRITE_LIMIT, 2_000_000),
    resetDeleteBatchSize: Math.min(parsePositiveInt(env.RESET_DELETE_BATCH_SIZE, 200), 500),
    serverKekCurrent: env.SERVER_KEK_CURRENT?.trim() || undefined,
    serverKekVersion: parsePositiveInt(env.SERVER_KEK_VERSION, 1),
    serverKekPrevious: env.SERVER_KEK_PREVIOUS?.trim() || undefined,
    serverKekPreviousVersion: env.SERVER_KEK_PREVIOUS_VERSION
      ? parsePositiveInt(env.SERVER_KEK_PREVIOUS_VERSION, 0) || undefined
      : undefined,
    maxGroupMembers: parsePositiveInt(env.MAX_GROUP_MEMBERS, 250),
    appBaseUrl: (env.APP_BASE_URL || firstAllowedOrigin).trim().replace(/\/+$/, ''),
  };
}
