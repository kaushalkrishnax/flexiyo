import type { SqlDatabase } from '../../core/db.js';
import type { StickersRepository } from './stickers.repository.interface.js';
import type { StickerCutoutRecord } from './stickers.types.js';

export class StickersTursoRepository implements StickersRepository {
  constructor(private readonly db: SqlDatabase) {}

  async isEmailVerified(userId: string): Promise<boolean> {
    const row = await this.db
      .prepare('SELECT email FROM users WHERE id = ? LIMIT 1')
      .bind(userId)
      .first<{ email: string | null }>();
    return Boolean(row?.email && row.email.trim().length > 0);
  }

  async createCutout(record: StickerCutoutRecord): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO sticker_cutouts (id, creator_id, title, cutout_url, created_at)
         VALUES (?, ?, ?, ?, ?)`,
      )
      .bind(record.id, record.creator_id, record.title, record.cutout_url, record.created_at)
      .run();
  }

  async findByIds(ids: string[]): Promise<StickerCutoutRecord[]> {
    if (ids.length === 0) return [];
    const placeholders = ids.map(() => '?').join(', ');
    const { results } = await this.db
      .prepare(
        `SELECT id, creator_id, title, cutout_url, created_at
         FROM sticker_cutouts
         WHERE id IN (${placeholders})`,
      )
      .bind(...ids)
      .all<StickerCutoutRecord>();
    return results ?? [];
  }

  async listByCreator(creatorId: string, limit: number): Promise<StickerCutoutRecord[]> {
    const { results } = await this.db
      .prepare(
        `SELECT id, creator_id, title, cutout_url, created_at
         FROM sticker_cutouts
         WHERE creator_id = ?
         ORDER BY created_at DESC
         LIMIT ?`,
      )
      .bind(creatorId, limit)
      .all<StickerCutoutRecord>();
    return results ?? [];
  }

  async findCreatorId(id: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT creator_id FROM sticker_cutouts WHERE id = ?')
      .bind(id)
      .first<{ creator_id: string }>();
    return row?.creator_id ?? null;
  }
}
