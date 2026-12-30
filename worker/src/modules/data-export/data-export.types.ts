export type ExportJobStatus =
  | 'queued'
  | 'processing'
  | 'ready'
  | 'emailed'
  | 'expired'
  | 'failed';

export interface ExportJobRecord {
  id: string;
  userId: string;
  profileId: string;
  resetJobId: string | null;
  status: ExportJobStatus;
  snapshotAt: number;
  requestedAt: number;
  cursorJson: string | null;
  r2ObjectKey: string | null;
  multipartUploadId: string | null;
  sizeBytes: number;
  emailSentAt: number | null;
  gateExpiresAt: number | null;
  r2PurgeAt: number | null;
  gateTokenHash: string | null;
  failedGateAttempts: number;
  gateLockedUntil: number | null;
  lockedUntil: number | null;
  attemptCount: number;
  lastError: string | null;
  createdAt: number;
  updatedAt: number;
}

export interface ExportJobPublicDto {
  id: string;
  status: ExportJobStatus;
  snapshotAt: number;
  requestedAt: number;
  sizeBytes: number;
  emailSentAt: number | null;
  gateExpiresAt: number | null;
  r2PurgeAt: number | null;
  lastError: string | null;
  createdAt: number;
  updatedAt: number;
}

export interface ExportMediaItem {
  media_id: string;
  media_ref: string;
  media_type: string;
  mime_type: string | null;
  duration_ms: number | null;
  media_expired: boolean;
}

export interface ExportUserAuthRow {
  id: string;
  email: string | null;
  recoveryEmail: string | null;
  recoveryEmailVerified: number;
  passwordHash: string;
}

export interface ExportProfileRow {
  id: string;
  userId: string;
  username: string;
  displayName: string | null;
  bioText: string | null;
  joinedAt: number;
  avatarUrl: string | null;
  bannerUrl: string | null;
  followersCount: number;
  followingCount: number;
  postsCount: number;
}

export interface ExportRelationRow {
  user_id: string;
  profile_id: string;
  username: string;
  display_name: string | null;
  avatar_ref_note: string | null;
  added_at: number;
}

export interface ExportFlickRow {
  id: string;
  profileId: string;
  scope: string;
  createdAt: number;
  encryptionVersion: number;
  keyEpoch: number;
  caption: string | null;
  captionCiphertext: string | null;
  captionNonce: string | null;
  captionAuthTag: string | null;
  mediaNonce: string | null;
  mediaAuthTag: string | null;
  flickUrl: string;
}

export interface ExportFlickReactionRow {
  flick_id: string;
  user_id: string;
  profile_id: string;
  username: string;
  display_name: string | null;
  reaction: string;
}

export interface ExportChatSummaryRow {
  id: string;
  profileAId: string;
  profileBId: string;
  createdAt: number;
  lastMessageAt: number | null;
  isBlocked: number;
  blockedByMe: number;
}

export interface ExportParticipantRow {
  user_id: string;
  profile_id: string;
  username: string;
  display_name: string | null;
}

export interface ExportMessageRow {
  id: string;
  chat_id: string;
  sender_profile_id: string;
  sender_user_id: string;
  type: string;
  reply_to_id: string | null;
  created_at: number;
  expires_at: number | null;
  ciphertext: string | null;
  nonce: string | null;
  auth_tag: string | null;
  key_epoch: number | null;
  is_forwarded: number;
  is_pinned: number;
  reactions_json: string | null;
}

export interface ExportMediaRow {
  id: string;
  chat_id: string;
  sender_profile_id: string;
  kind: string;
  mime_type: string | null;
  r2_key: string;
  duration_ms: number | null;
  created_at: number;
}

export function toExportJobPublicDto(job: ExportJobRecord): ExportJobPublicDto {
  return {
    id: job.id,
    status: job.status,
    snapshotAt: job.snapshotAt,
    requestedAt: job.requestedAt,
    sizeBytes: job.sizeBytes,
    emailSentAt: job.emailSentAt,
    gateExpiresAt: job.gateExpiresAt,
    r2PurgeAt: job.r2PurgeAt,
    lastError: job.lastError,
    createdAt: job.createdAt,
    updatedAt: job.updatedAt,
  };
}

export function formatExportFilename(profileId: string, snapshotAtSec: number): string {
  const datePart = new Date(snapshotAtSec * 1000).toISOString().slice(0, 10);
  const safeProfile = profileId.replace(/[^A-Za-z0-9_-]/g, '_');
  return `flexiyo-export-${safeProfile}-${datePart}.zip`;
}

// Expands plaintext FYMEDIA_GROUP and FYMEDIA payloads into normalized media items when present.
export function extractMediaItemsFromPayload(
  ciphertext: string | null,
  expiredLookup: Map<string, boolean>,
): ExportMediaItem[] {
  if (!ciphertext) return [];
  if (ciphertext.startsWith('FYMEDIA_GROUP:')) {
    try {
      const parsed = JSON.parse(ciphertext.slice('FYMEDIA_GROUP:'.length)) as {
        items?: Array<Record<string, unknown>>;
      };
      if (!Array.isArray(parsed.items)) return [];
      const items: ExportMediaItem[] = [];
      for (const raw of parsed.items) {
        const id = typeof raw.id === 'string' ? raw.id : null;
        if (!id) continue;
        const kind = typeof raw.kind === 'string' ? raw.kind : 'image';
        const mime = typeof raw.m === 'string' ? raw.m : null;
        const durationMs = typeof raw.d === 'number' ? raw.d : null;
        items.push({
          media_id: id,
          media_ref: `media/${id}`,
          media_type: kind,
          mime_type: mime,
          duration_ms: durationMs,
          media_expired: expiredLookup.get(id) ?? true,
        });
      }
      return items;
    } catch {
      return [];
    }
  }
  if (ciphertext.startsWith('FYMEDIA:')) {
    try {
      const raw = JSON.parse(ciphertext.slice('FYMEDIA:'.length)) as Record<string, unknown>;
      const id = typeof raw.id === 'string' ? raw.id : null;
      if (!id) return [];
      return [
        {
          media_id: id,
          media_ref: `media/${id}`,
          media_type: typeof raw.kind === 'string' ? raw.kind : 'image',
          mime_type: typeof raw.m === 'string' ? raw.m : null,
          duration_ms: typeof raw.d === 'number' ? raw.d : null,
          media_expired: expiredLookup.get(id) ?? true,
        },
      ];
    } catch {
      return [];
    }
  }
  return [];
}
