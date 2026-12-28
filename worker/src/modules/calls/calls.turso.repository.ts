import type { SqlDatabase } from '../../core/db.js';
import type { CallsRepository } from './calls.repository.interface.js';
import type {
  CallChatRecord,
  CallParticipantState,
  CallSenderProfile,
} from './calls.types.js';

export class CallsTursoRepository implements CallsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findChat(chatId: string): Promise<CallChatRecord | null> {
    const row = await this.db
      .prepare('SELECT id, profile_a_id, profile_b_id FROM chats WHERE id = ? LIMIT 1')
      .bind(chatId)
      .first<{ id: string; profile_a_id: string; profile_b_id: string }>();
    if (!row) return null;
    return {
      id: row.id,
      profileAId: row.profile_a_id,
      profileBId: row.profile_b_id,
    };
  }

  async findParticipantStates(
    senderProfileId: string,
    peerProfileId: string,
  ): Promise<{ sender: CallParticipantState | null; peer: CallParticipantState | null }> {
    const [senderRes, peerRes] = await this.db.batch([
      this.db
        .prepare('SELECT user_id, deactivated_at FROM user_profiles WHERE id = ? LIMIT 1')
        .bind(senderProfileId),
      this.db
        .prepare('SELECT user_id, deactivated_at FROM user_profiles WHERE id = ? LIMIT 1')
        .bind(peerProfileId),
    ]);
    const senderRow = senderRes.results?.[0] as
      | { user_id: string; deactivated_at: number | null }
      | undefined;
    const peerRow = peerRes.results?.[0] as
      | { user_id: string; deactivated_at: number | null }
      | undefined;
    return {
      sender: senderRow
        ? { userId: senderRow.user_id, deactivatedAt: senderRow.deactivated_at }
        : null,
      peer: peerRow
        ? { userId: peerRow.user_id, deactivatedAt: peerRow.deactivated_at }
        : null,
    };
  }

  async isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        `SELECT 1 AS ok FROM user_blocks
         WHERE (blocker_id = ? AND blocked_id = ?)
            OR (blocker_id = ? AND blocked_id = ?)
         LIMIT 1`,
      )
      .bind(userAId, userBId, userBId, userAId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async findSenderProfile(profileId: string): Promise<CallSenderProfile | null> {
    const row = await this.db
      .prepare('SELECT username, name, avatar_url FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ username: string; name: string | null; avatar_url: string | null }>();
    if (!row) return null;
    return {
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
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
}
