import type { ExpiredMediaRef, MediaRecord } from './media.types.js';

export interface MediaRepository {
  isEmailVerified(userId: string): Promise<boolean>;
  isChatMember(chatId: string, profileId: string): Promise<boolean>;
  insertMedia(record: MediaRecord): Promise<void>;
  findById(mediaId: string): Promise<MediaRecord | null>;
  findPurgeTarget(mediaId: string): Promise<{
    id: string;
    chatId: string;
    r2Key: string;
    senderProfileId: string;
  } | null>;
  getViewCount(mediaId: string, profileId: string): Promise<number>;
  markConsumed(mediaId: string): Promise<void>;
  markConsumedForRetry(mediaId: string, retryAt: number): Promise<void>;
  claimView(mediaId: string, profileId: string, nowSec: number, limit: number): Promise<number | null>;
  deleteViews(mediaId: string): Promise<void>;
  listExpired(nowSec: number, limit: number): Promise<ExpiredMediaRef[]>;
  deleteByIds(ids: string[]): Promise<void>;
  markRetryByIds(ids: string[], retryAt: number): Promise<void>;
  pruneOldMediaLimits(limit: number): Promise<void>;
}
