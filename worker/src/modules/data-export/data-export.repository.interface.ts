import type { VaultRecord, WrappedKeyRecord } from '../key-vault/key-vault.types.js';
import type {
  ExportChatSummaryRow,
  ExportFlickReactionRow,
  ExportFlickRow,
  ExportJobRecord,
  ExportJobStatus,
  ExportMediaRow,
  ExportMessageRow,
  ExportParticipantRow,
  ExportProfileRow,
  ExportRelationRow,
  ExportUserAuthRow,
} from './data-export.types.js';

export interface DataExportRepository {
  findActiveJobForUser(userId: string): Promise<ExportJobRecord | null>;
  findLatestJobForUser(userId: string): Promise<ExportJobRecord | null>;
  findJobById(jobId: string): Promise<ExportJobRecord | null>;
  findJobByGateTokenHash(tokenHash: string): Promise<ExportJobRecord | null>;
  insertJob(job: ExportJobRecord): Promise<void>;
  claimNextQueuedOrStaleJob(nowSec: number, lockUntilSec: number): Promise<ExportJobRecord | null>;
  updateJobProgress(params: {
    jobId: string;
    cursorJson: string | null;
    multipartUploadId: string | null;
    lockedUntil: number | null;
    updatedAt: number;
  }): Promise<void>;
  markJobReady(params: {
    jobId: string;
    r2ObjectKey: string;
    sizeBytes: number;
    r2PurgeAt: number;
    updatedAt: number;
  }): Promise<void>;
  markJobEmailed(params: {
    jobId: string;
    gateTokenHash: string;
    emailSentAt: number;
    gateExpiresAt: number;
    r2PurgeAt: number;
    updatedAt: number;
  }): Promise<void>;
  markJobFailed(params: {
    jobId: string;
    lastError: string;
    status: ExportJobStatus;
    attemptCount: number;
    r2PurgeAt: number;
    updatedAt: number;
  }): Promise<void>;
  recordGateFailure(jobId: string, maxAttempts: number, lockUntilSec: number, nowSec: number): Promise<void>;
  resetGateFailures(jobId: string, nowSec: number): Promise<void>;
  consumeIpRateLimit(params: {
    rateKey: string;
    limit: number;
    windowSec: number;
    nowSec: number;
  }): Promise<boolean>;
  listExpiredForCleanup(nowSec: number, limit: number): Promise<ExportJobRecord[]>;
  markJobExpired(jobId: string, nowSec: number): Promise<void>;
  hasVault(userId: string): Promise<boolean>;
  getVaultSnapshot(userId: string): Promise<VaultRecord | null>;
  listWrappedKeysSnapshot(userId: string, snapshotAt: number): Promise<WrappedKeyRecord[]>;
  getUserAuthRow(userId: string): Promise<ExportUserAuthRow | null>;
  getProfileSnapshot(profileId: string): Promise<ExportProfileRow | null>;
  listFollowers(profileId: string): Promise<ExportRelationRow[]>;
  listFollowing(profileId: string): Promise<ExportRelationRow[]>;
  listCloseFriends(profileId: string): Promise<ExportRelationRow[]>;
  listFlicksSnapshot(profileId: string, snapshotAt: number): Promise<ExportFlickRow[]>;
  listFlickReactions(flickIds: string[]): Promise<ExportFlickReactionRow[]>;
  listChatsForProfile(profileId: string, userId: string, snapshotAt: number): Promise<ExportChatSummaryRow[]>;
  listChatParticipants(profileIds: string[]): Promise<Map<string, ExportParticipantRow>>;
  countChatMessages(chatId: string, snapshotAt: number): Promise<number>;
  listChatMessagesPage(params: {
    chatId: string;
    snapshotAt: number;
    cursorCreatedAt?: number;
    cursorId?: string;
    limit: number;
  }): Promise<ExportMessageRow[]>;
  findPinnedMessage(chatId: string, snapshotAt: number): Promise<ExportMessageRow | null>;
  listChatMedia(chatId: string, snapshotAt: number): Promise<ExportMediaRow[]>;
}
