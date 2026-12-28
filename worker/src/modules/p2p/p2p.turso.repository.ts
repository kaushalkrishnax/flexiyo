import type { SqlDatabase } from '../../core/db.js';
import type { P2pRepository } from './p2p.repository.interface.js';
import type {
  P2pMessageContext,
  P2pMilestoneStatus,
  P2pTransferStateRecord,
} from './p2p.types.js';

export class P2pTursoRepository implements P2pRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findMessageContext(messageId: string): Promise<P2pMessageContext | null> {
    const row = await this.db
      .prepare(
        `SELECT m.id, m.chat_id, m.sender_profile_id, c.profile_a_id, c.profile_b_id
         FROM messages m
         JOIN chats c ON c.id = m.chat_id
         WHERE m.id = ?
         LIMIT 1`,
      )
      .bind(messageId)
      .first<{
        id: string;
        chat_id: string;
        sender_profile_id: string;
        profile_a_id: string;
        profile_b_id: string;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      chatId: row.chat_id,
      senderProfileId: row.sender_profile_id,
      profileAId: row.profile_a_id,
      profileBId: row.profile_b_id,
    };
  }

  async findProfileUserIds(profileIds: string[]): Promise<Map<string, string>> {
    const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return new Map();
    const placeholders = unique.map(() => '?').join(', ');
    const rows = await this.db
      .prepare(`SELECT id, user_id FROM user_profiles WHERE id IN (${placeholders})`)
      .bind(...unique)
      .all<{ id: string; user_id: string }>();
    return new Map((rows.results ?? []).map((row) => [row.id, row.user_id]));
  }

  async findTransferStates(messageId: string): Promise<P2pTransferStateRecord[]> {
    const { results } = await this.db
      .prepare(
        `SELECT user_id, status, transfer_id
         FROM p2p_transfer_states
         WHERE message_id = ?`,
      )
      .bind(messageId)
      .all<{ user_id: string; status: string; transfer_id: string }>();
    return (results ?? []).map((row) => ({
      userId: row.user_id,
      status: row.status,
      transferId: row.transfer_id,
    }));
  }

  async upsertTransferState(params: {
    messageId: string;
    userId: string;
    transferId: string;
    status: P2pMilestoneStatus;
    updatedAt: number;
    metaJson: string | null;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO p2p_transfer_states
           (message_id, user_id, transfer_id, status, updated_at, meta_json)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT(message_id, user_id) DO UPDATE SET
           transfer_id = excluded.transfer_id,
           status = excluded.status,
           updated_at = excluded.updated_at,
           meta_json = excluded.meta_json`,
      )
      .bind(
        params.messageId,
        params.userId,
        params.transferId,
        params.status,
        params.updatedAt,
        params.metaJson,
      )
      .run();
  }
}
