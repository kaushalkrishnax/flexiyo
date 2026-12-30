import { AppError } from '../../core/app-error.js';
import { utcDayString, type Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import { generateId } from '../../ports/crypto.port.js';
import type { StorageGetResult, StoragePort } from '../../ports/storage.port.js';
import type { LimitsService } from '../limits/limits.service.js';
import type { MediaRepository } from './media.repository.interface.js';
import { decideView, viewLimit, type MediaDto, type MediaKind, type ViewPolicy } from './media.types.js';

const MAX_EXPIRED_MEDIA_PER_RUN = 200;
const MAX_DAILY_USAGE_PRUNE_PER_RUN = 1_000;

export class MediaService {
  constructor(
    private readonly mediaRepo: MediaRepository,
    private readonly limitsService: LimitsService,
    private readonly storage: StoragePort,
    private readonly config: Pick<
      AppConfig,
      'mediaTtlDays' | 'mediaDailyUploadBytes' | 'mediaDailyDownloadBytes' | 'mediaMaxUploadBytes'
    >,
    private readonly clock: Clock,
  ) {}

  get maxUploadBytes(): number {
    return this.config.mediaMaxUploadBytes;
  }

  async authorizeUpload(userId: string, profileId: string, chatId: string): Promise<void> {
    const [verified, isMember] = await Promise.all([
      this.mediaRepo.isEmailVerified(userId),
      this.mediaRepo.isChatMember(chatId, profileId),
    ]);
    if (!verified) {
      throw new AppError('EMAIL_VERIFICATION_REQUIRED', 'Email verification required', 403, {
        legacyBody: {
          error: 'Email verification required',
          code: 'EMAIL_VERIFICATION_REQUIRED',
          feature: 'media',
        },
      });
    }
    if (!isMember) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
  }

  async reserveUploadQuota(userId: string, size: number): Promise<string> {
    const day = utcDayString(this.clock.now());
    const reserved = await this.limitsService.reserve(
      'media_up',
      userId,
      day,
      size,
      this.config.mediaDailyUploadBytes,
    );
    if (reserved == null) {
      throw new AppError('UPLOAD_QUOTA_REACHED', 'Daily upload quota reached', 429);
    }
    return day;
  }

  async releaseUploadQuota(userId: string, day: string, size: number): Promise<void> {
    await this.limitsService.release('media_up', userId, day, size).catch(() => {});
  }

  async reserveDownloadQuota(userId: string, size: number): Promise<void> {
    const day = utcDayString(this.clock.now());
    const reserved = await this.limitsService.reserve(
      'media_down',
      userId,
      day,
      size,
      this.config.mediaDailyDownloadBytes,
    );
    if (reserved == null) {
      throw new AppError('DOWNLOAD_QUOTA_REACHED', 'Daily download quota reached', 429);
    }
  }

  async storeUploadedMedia(params: {
    userId: string;
    profileId: string;
    chatId: string;
    kind: MediaKind;
    viewPolicy: ViewPolicy;
    size: number;
    durationMs: number | null;
    plaintextMime: string | null;
    day: string;
    writeObject: (r2Key: string, metadata: Record<string, string>) => Promise<void>;
  }): Promise<MediaDto> {
    const id = generateId();
    const r2Key = `media/${id}`;
    const now = this.clock.nowSeconds();
    const expiresAt = now + this.config.mediaTtlDays * 86400;
    const mimeType =
      params.plaintextMime && params.plaintextMime.length <= 100
        ? params.plaintextMime
        : 'application/octet-stream';

    try {
      await params.writeObject(r2Key, {
        chatId: params.chatId,
        senderId: params.profileId,
        kind: params.kind,
        viewPolicy: params.viewPolicy,
        size: String(params.size),
      });
    } catch (error) {
      console.error('R2 media put failed', error);
      await this.releaseUploadQuota(params.userId, params.day, params.size);
      throw new AppError('STORAGE_UPLOAD_FAILED', 'Storage upload failed', 500);
    }

    try {
      await this.mediaRepo.insertMedia({
        id,
        chatId: params.chatId,
        senderProfileId: params.profileId,
        kind: params.kind,
        viewPolicy: params.viewPolicy,
        size: params.size,
        mimeType,
        r2Key,
        durationMs: params.durationMs,
        createdAt: now,
        expiresAt,
        consumed: 0,
      });
    } catch (error) {
      await Promise.allSettled([
        this.storage.delete(r2Key),
        this.releaseUploadQuota(params.userId, params.day, params.size),
      ]);
      console.error('Media metadata insert failed', error);
      throw new AppError('STORAGE_UPLOAD_FAILED', 'Storage upload failed', 500);
    }

    return {
      id,
      kind: params.kind,
      viewPolicy: params.viewPolicy,
      size: params.size,
      durationMs: params.durationMs,
      createdAt: now,
    };
  }

  async consume(mediaId: string, r2Key: string): Promise<void> {
    try {
      await this.storage.delete(r2Key);
      await this.mediaRepo.markConsumed(mediaId);
    } catch {
      await this.mediaRepo.markConsumedForRetry(mediaId, this.clock.nowSeconds() + 3_600);
    }
  }

  async prepareMediaDownload(mediaId: string, profileId: string): Promise<{
    r2Key: string;
    size: number;
    isImmutable: boolean;
    viewsRemaining: number | null;
  }> {
    const media = await this.mediaRepo.findById(mediaId);
    if (!media) {
      throw new AppError('MEDIA_NOT_FOUND', 'Media not found', 404);
    }
    if (media.consumed === 1) {
      throw new AppError('MEDIA_EXPIRED', 'Media has expired', 410);
    }

    const isSender = media.senderProfileId === profileId;
    const limit = viewLimit(media.viewPolicy);
    const [isMember, priorViews] = await Promise.all([
      this.mediaRepo.isChatMember(media.chatId, profileId),
      !isSender && limit !== null
        ? this.mediaRepo.getViewCount(mediaId, profileId)
        : Promise.resolve(0),
    ]);

    if (!isMember) {
      throw new AppError('NOT_CHAT_PARTICIPANT', 'Not a chat participant', 403);
    }

    let viewsRemaining: number | null = null;
    if (!isSender && limit !== null) {
      if (priorViews >= limit) {
        throw new AppError('VIEW_LIMIT_REACHED', 'View limit reached', 410);
      }
      viewsRemaining = limit - priorViews;
    }

    return {
      r2Key: media.r2Key,
      size: media.size,
      isImmutable: media.viewPolicy === 'unlimited',
      viewsRemaining,
    };
  }

  async fetchObject(
    mediaId: string,
    r2Key: string,
    isImmutable: boolean,
    ifNoneMatch: string | null,
  ): Promise<StorageGetResult> {
    let object: StorageGetResult | null;
    try {
      object = await this.storage.get(
        r2Key,
        isImmutable && ifNoneMatch ? { onlyIf: { etagDoesNotMatch: ifNoneMatch } } : undefined,
      );
    } catch {
      throw new AppError('MEDIA_UNAVAILABLE', 'Media object unavailable', 503);
    }
    if (!object) {
      await this.consume(mediaId, r2Key);
      throw new AppError('MEDIA_EXPIRED', 'Media has expired', 410);
    }
    return object;
  }

  async markViewed(mediaId: string, profileId: string): Promise<{
    ok: true;
    viewsRemaining: number | null;
    consumed: boolean;
  }> {
    const media = await this.mediaRepo.findById(mediaId);
    if (!media) {
      throw new AppError('MEDIA_NOT_FOUND', 'Media not found', 404);
    }
    const isMember = await this.mediaRepo.isChatMember(media.chatId, profileId);
    if (!isMember) {
      throw new AppError('NOT_CHAT_PARTICIPANT', 'Not a chat participant', 403);
    }

    const limit = viewLimit(media.viewPolicy);
    if (media.senderProfileId === profileId || limit === null) {
      return { ok: true, viewsRemaining: null, consumed: false };
    }

    if (media.consumed === 1) {
      throw new AppError('MEDIA_EXPIRED', 'Media has expired', 410);
    }

    const count = await this.mediaRepo.claimView(
      mediaId,
      profileId,
      this.clock.nowSeconds(),
      limit,
    );
    if (count == null) {
      throw new AppError('VIEW_LIMIT_REACHED', 'View limit reached', 410);
    }

    const decision = decideView(media.viewPolicy, count - 1);
    if (decision.final) {
      await this.consume(mediaId, media.r2Key);
    }
    return {
      ok: true,
      viewsRemaining: decision.remaining,
      consumed: decision.final,
    };
  }

  async purgeMedia(mediaId: string, profileId: string): Promise<{ purged: true }> {
    const target = await this.mediaRepo.findPurgeTarget(mediaId);
    if (target) {
      if (target.senderProfileId !== profileId) {
        throw new AppError('FORBIDDEN', 'Only the sender can purge media', 403);
      }
      await this.consume(target.id, target.r2Key);
      await this.mediaRepo.deleteViews(target.id);
    }
    return { purged: true };
  }

  async purgeExpiredMedia(): Promise<void> {
    const now = this.clock.nowSeconds();
    const rows = await this.mediaRepo.listExpired(now, MAX_EXPIRED_MEDIA_PER_RUN);
    if (rows.length > 0) {
      const outcomes = await Promise.allSettled(rows.map((row) => this.storage.delete(row.r2Key)));
      const removedIds = rows
        .filter((_, index) => outcomes[index]?.status === 'fulfilled')
        .map((row) => row.id);
      const retryIds = rows
        .filter((_, index) => outcomes[index]?.status === 'rejected')
        .map((row) => row.id);
      if (removedIds.length > 0) {
        await this.mediaRepo.deleteByIds(removedIds);
      }
      if (retryIds.length > 0) {
        await this.mediaRepo.markRetryByIds(retryIds, now + 3_600);
      }
    }
    await this.mediaRepo.pruneOldMediaLimits(MAX_DAILY_USAGE_PRUNE_PER_RUN);
  }
}
