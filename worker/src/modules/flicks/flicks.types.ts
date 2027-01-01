export const MAX_FLICK_BYTES = 10 * 1024 * 1024;
export const MAX_CAPTION_LENGTH = 100;
export const MAX_REACTION_LENGTH = 32;
export const FLICK_TTL_SECONDS = 24 * 60 * 60;

export type CameraView = 'front' | 'rear';
export type FeedScope = 'friends' | 'close_friends';

export interface FlickQueryRow {
  id: string;
  profile_id: string;
  scope: FeedScope;
  camera_view: CameraView;
  caption: string | null;
  flick_url: string;
  created_at: number;
  encryption_version: number;
  key_epoch: number;
  media_nonce: string | null;
  media_auth_tag: string | null;
  caption_ciphertext: string | null;
  caption_nonce: string | null;
  caption_auth_tag: string | null;
  vault_id: string | null;
  env_recipient_user_id: string | null;
  env_vault_id: string | null;
  env_ephemeral_public_key: string | null;
  env_nonce: string | null;
  env_ciphertext: string | null;
  env_mac: string | null;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

export interface MyFlickReactionRow {
  flick_id: string;
  viewer_id: string;
  viewer_reaction: string | null;
  viewed_at: number;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

export interface FeedKeyEnvelopeItem {
  recipientUserId: string;
  vaultId: string;
  ephemeralPublicKey: string;
  nonce: string;
  ciphertext: string;
  mac: string;
}

export function mapFlickEnvelope(row: {
  key_epoch: number;
  env_recipient_user_id: string | null;
  env_vault_id: string | null;
  env_ephemeral_public_key: string | null;
  env_nonce: string | null;
  env_ciphertext: string | null;
  env_mac: string | null;
}) {
  if (
    !row.env_recipient_user_id ||
    !row.env_vault_id ||
    !row.env_ephemeral_public_key ||
    !row.env_nonce ||
    !row.env_ciphertext ||
    !row.env_mac
  ) {
    return null;
  }
  return {
    epoch: row.key_epoch,
    recipientUserId: row.env_recipient_user_id,
    vaultId: row.env_vault_id,
    ephemeralPublicKey: row.env_ephemeral_public_key,
    nonce: row.env_nonce,
    ciphertext: row.env_ciphertext,
    mac: row.env_mac,
  };
}

export function parseCameraView(raw: unknown): CameraView | null {
  if (raw === 'front' || raw === 'rear') return raw;
  return null;
}

export function parseFeedScope(raw: unknown): FeedScope | null {
  if (raw === undefined || raw === null || raw === '') return 'friends';
  if (raw === 'friends' || raw === 'close_friends') return raw;
  return null;
}

export function parseCaption(raw: unknown): { ok: true; value: string | null } | { ok: false } {
  if (raw == null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_CAPTION_LENGTH) return { ok: false };
  return { ok: true, value: trimmed };
}

export function parseReaction(raw: unknown): { ok: true; value: string | null } | { ok: false } {
  if (raw == null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_REACTION_LENGTH) return { ok: false };
  return { ok: true, value: trimmed };
}

export function parseOptionalId(raw: unknown): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  return /^[a-zA-Z0-9_-]{8,64}$/.test(trimmed) ? trimmed : null;
}

export function parseOptionalStr(raw: unknown, maxLen = 512): string | null {
  if (typeof raw !== 'string') return null;
  const trimmed = raw.trim();
  return trimmed.length > 0 && trimmed.length <= maxLen ? trimmed : null;
}
