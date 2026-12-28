import { AppError } from '../../core/app-error.js';
import { utcDayString, type Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import type { AiModerationPort } from '../../ports/ai.port.js';
import { generateId } from '../../ports/crypto.port.js';
import type { StorageGetResult, StoragePort } from '../../ports/storage.port.js';
import { isPng, resizePngIfNeeded } from './png-resize.js';
import type { LimitsService } from '../limits/limits.service.js';
import type { StickersRepository } from './stickers.repository.interface.js';
import type { StickerCutoutRecord } from './stickers.types.js';

export const MAX_STICKER_UPLOAD_BYTES = 5 * 1024 * 1024;

export class StickersService {
  constructor(
    private readonly stickersRepo: StickersRepository,
    private readonly limitsService: LimitsService,
    private readonly aiModeration: AiModerationPort,
    private readonly storage: StoragePort,
    private readonly config: Pick<AppConfig, 'userWorkersAiPerDayLimit'>,
    private readonly clock: Clock,
  ) {}

  async createCutout(params: {
    userId: string;
    origin: string;
    rawBytes: Uint8Array | null;
  }) {
    const day = utcDayString(this.clock.now());
    const [verified, usedBefore] = await Promise.all([
      this.stickersRepo.isEmailVerified(params.userId),
      this.limitsService.getUsed('ai_neurons', params.userId, day),
    ]);

    if (!verified) {
      throw new AppError('EMAIL_VERIFICATION_REQUIRED', 'Email verification required', 403, {
        legacyBody: {
          error: 'Email verification required',
          code: 'EMAIL_VERIFICATION_REQUIRED',
          feature: 'sticker cutouts',
        },
      });
    }

    if (!params.rawBytes || !isPng(params.rawBytes)) {
      throw new AppError('INVALID_PNG', 'Valid PNG file (<= 5 MB) is required', 400);
    }

    let resizedPng: Uint8Array;
    try {
      resizedPng = await resizePngIfNeeded(params.rawBytes, 512);
    } catch (err) {
      throw new AppError(
        'INVALID_PNG',
        err instanceof Error ? err.message : 'Invalid PNG image',
        400,
      );
    }

    if (!this.aiModeration.isConfigured()) {
      throw new AppError('AI_NOT_CONFIGURED', 'Workers AI binding is not configured', 503);
    }

    const neuronCap = this.config.userWorkersAiPerDayLimit;
    if (usedBefore >= neuronCap) {
      throw new AppError(
        'AI_LIMIT_REACHED',
        `Daily AI limit reached (${neuronCap} neurons/day). Come back tomorrow!`,
        429,
      );
    }

    let moderation;
    try {
      moderation = await this.aiModeration.checkImageSafety(
        resizedPng,
        'image/png',
        'transparent sticker cutout image',
        {
          defaultTitle: 'Custom sticker cutout',
          maxTokens: 120,
          promptVariant: 'sticker',
        },
      );
    } catch (err) {
      console.error('Workers AI sticker moderation failed', err);
      throw new AppError(
        'AI_UNAVAILABLE',
        'Sticker safety check unavailable; please try again',
        502,
      );
    }

    const neuronsUsedToday = await this.limitsService.addUsage(
      'ai_neurons',
      params.userId,
      day,
      moderation.neurons,
    );

    if (!moderation.safe) {
      throw new AppError(
        'UNSAFE_IMAGE',
        moderation.reason || 'Sticker rejected by safety check',
        400,
      );
    }

    const id = generateId();
    const r2Key = `stickers/${params.userId}/${id}.png`;
    const cutoutUrl = `${params.origin}/api/stickers/cutouts/${id}`;
    const createdAt = this.clock.nowSeconds();

    await Promise.all([
      this.storage.put(r2Key, resizedPng, {
        httpMetadata: { contentType: 'image/png' },
      }),
      this.stickersRepo.createCutout({
        id,
        creator_id: params.userId,
        title: moderation.title,
        cutout_url: cutoutUrl,
        created_at: createdAt,
      }),
    ]);

    return {
      id,
      creator_id: params.userId,
      title: moderation.title,
      cutout_url: cutoutUrl,
      created_at: createdAt,
      neurons_charged: moderation.neurons,
      neurons_used_today: neuronsUsedToday,
      neurons_limit_today: neuronCap,
    };
  }

  async listByIds(rawIds: string): Promise<{ cutouts: StickerCutoutRecord[] }> {
    const ids = Array.from(
      new Set(
        rawIds
          .split(',')
          .map((s) => s.trim())
          .filter(Boolean)
          .slice(0, 30),
      ),
    );
    if (ids.length === 0) return { cutouts: [] };
    const results = await this.stickersRepo.findByIds(ids);
    const byId = new Map(results.map((r) => [r.id, r]));
    const ordered = ids
      .map((id) => byId.get(id))
      .filter((r): r is NonNullable<typeof r> => r != null);
    return { cutouts: ordered };
  }

  async listMine(creatorId: string): Promise<{ cutouts: StickerCutoutRecord[] }> {
    const cutouts = await this.stickersRepo.listByCreator(creatorId, 50);
    return { cutouts };
  }

  async fetchCutoutAsset(id: string, ifNoneMatch?: string | null): Promise<StorageGetResult> {
    const creatorId = await this.stickersRepo.findCreatorId(id);
    if (!creatorId) {
      throw new AppError('STICKER_NOT_FOUND', 'Sticker not found', 404);
    }
    const obj = await this.storage.get(
      `stickers/${creatorId}/${id}.png`,
      ifNoneMatch ? { onlyIf: { etagDoesNotMatch: ifNoneMatch } } : undefined,
    );
    if (!obj) {
      throw new AppError('STICKER_ASSET_MISSING', 'Sticker asset missing', 404);
    }
    return obj;
  }
}
