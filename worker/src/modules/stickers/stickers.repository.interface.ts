import type { StickerCutoutRecord } from './stickers.types.js';

export interface StickersRepository {
  isEmailVerified(userId: string): Promise<boolean>;
  createCutout(record: StickerCutoutRecord): Promise<void>;
  findByIds(ids: string[]): Promise<StickerCutoutRecord[]>;
  listByCreator(creatorId: string, limit: number): Promise<StickerCutoutRecord[]>;
  findCreatorId(id: string): Promise<string | null>;
}
