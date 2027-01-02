import type { SqlDatabase } from '../../core/db.js';
import type { ReportsRepository } from './reports.repository.interface.js';
import type {
  CreateReportRecord,
  ReporterReportRow,
  ReportTargetType,
} from './reports.types.js';

export class ReportsTursoRepository implements ReportsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async findProfile(profileId: string): Promise<{ id: string; username: string; name: string | null } | null> {
    return this.db
      .prepare('SELECT id, username, name FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<{ id: string; username: string; name: string | null }>();
  }

  async findFlick(flickId: string): Promise<{ id: string; profileId: string; flickUrl: string; captionCiphertext: string | null } | null> {
    const row = await this.db
      .prepare(
        `SELECT f.id, f.profile_id, f.flick_url, f.caption_ciphertext
         FROM flicks f
         WHERE f.id = ?
         LIMIT 1`,
      )
      .bind(flickId)
      .first<{ id: string; profile_id: string; flick_url: string; caption_ciphertext: string | null }>();
    return row ? {
      id: row.id,
      profileId: row.profile_id,
      flickUrl: row.flick_url,
      captionCiphertext: row.caption_ciphertext,
    } : null;
  }

  async findMessageReportRow(
    messageId: string,
    chatId: string,
  ): Promise<{
    id: string;
    createdAt: number;
    vaultId: string | null;
    v0Content: string | null;
    v1Content: string | null;
    v2Content: string | null;
  } | null> {
    return this.db
      .prepare(
        `SELECT id, created_at, vault_id, v0_content, v1_content, v2_content
         FROM messages
         WHERE id = ? AND chat_id = ?
         LIMIT 1`,
      )
      .bind(messageId, chatId)
      .first<{
        id: string;
        created_at: number;
        vault_id: string | null;
        v0_content: string | null;
        v1_content: string | null;
        v2_content: string | null;
      }>()
      .then((row) => row ? {
        id: row.id,
        createdAt: row.created_at,
        vaultId: row.vault_id,
        v0Content: row.v0_content,
        v1Content: row.v1_content,
        v2Content: row.v2_content,
      } : null);
  }

  async listMessageContext(
    chatId: string,
    anchorCreatedAt: number,
    anchorId: string,
  ): Promise<{ previousCursor: unknown[]; nextCursor: unknown[] }> {
    const [previous, next] = await Promise.all([
      this.db
        .prepare(
          `SELECT id, v0_content, v1_content, v2_content, vault_id
           FROM messages
           WHERE chat_id = ? AND is_reported = 0
             AND (created_at < ? OR (created_at = ? AND id < ?))
           ORDER BY created_at DESC, id DESC
           LIMIT 10`,
        )
        .bind(chatId, anchorCreatedAt, anchorCreatedAt, anchorId)
        .all(),
      this.db
        .prepare(
          `SELECT id, v0_content, v1_content, v2_content, vault_id
           FROM messages
           WHERE chat_id = ? AND is_reported = 0
             AND (created_at > ? OR (created_at = ? AND id > ?))
           ORDER BY created_at ASC, id ASC
           LIMIT 10`,
        )
        .bind(chatId, anchorCreatedAt, anchorCreatedAt, anchorId)
        .all(),
    ]);
    return {
      previousCursor: previous.results ?? [],
      nextCursor: next.results ?? [],
    };
  }

  async listChatContext(chatId: string): Promise<unknown[]> {
    const result = await this.db
      .prepare(
        `SELECT id, v0_content, v1_content, v2_content, vault_id, created_at
         FROM messages
         WHERE chat_id = ?
         ORDER BY created_at DESC, id DESC
         LIMIT 20`,
      )
      .bind(chatId)
      .all();
    return (result.results ?? []).reverse();
  }

  async findChatTarget(
    chatId: string,
    reporterProfileId: string,
  ): Promise<{ otherProfileId: string } | null> {
    const row = await this.db
      .prepare(
        `SELECT CASE WHEN profile_a_id = ? THEN profile_b_id ELSE profile_a_id END AS other_profile_id
         FROM chats
         WHERE id = ? AND (profile_a_id = ? OR profile_b_id = ?)
         LIMIT 1`,
      )
      .bind(reporterProfileId, chatId, reporterProfileId, reporterProfileId)
      .first<{ other_profile_id: string }>();
    return row ? { otherProfileId: row.other_profile_id } : null;
  }

  async findMessageTarget(
    messageId: string,
    reporterProfileId: string,
  ): Promise<{ chatId: string; ownerProfileId: string | null; ownerUserId: string | null; vaultId: string | null } | null> {
    const row = await this.db
      .prepare(
        `SELECT m.chat_id, m.sender_profile_id, up.user_id, m.vault_id
         FROM messages m
         JOIN chats c ON c.id = m.chat_id
         LEFT JOIN user_profiles up ON up.id = m.sender_profile_id
         WHERE m.id = ?
           AND (c.profile_a_id = ? OR c.profile_b_id = ?)
         LIMIT 1`,
      )
      .bind(messageId, reporterProfileId, reporterProfileId)
      .first<{ chat_id: string; sender_profile_id: string; user_id: string | null; vault_id: string | null }>();
    if (!row) return null;
    return {
      chatId: row.chat_id,
      ownerProfileId: row.sender_profile_id,
      ownerUserId: row.user_id,
      vaultId: row.vault_id,
    };
  }

  async holdMessage(messageId: string, chatId: string, isGroup: boolean): Promise<boolean> {
    const updated = await this.db
      .prepare(isGroup
        ? 'UPDATE group_messages SET is_reported = 1, updated_at = unixepoch() WHERE id = ? AND group_id = ?'
        : 'UPDATE messages SET is_reported = 1, updated_at = unixepoch() WHERE id = ? AND chat_id = ?')
      .bind(messageId, chatId)
      .run();
    return (updated.meta.changes ?? 0) === 1;
  }

  async countRecentByReporter(reporterProfileId: string, sinceSec: number): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt
         FROM ugc_reports
         WHERE reporter_profile_id = ? AND created_at >= ?`,
      )
      .bind(reporterProfileId, sinceSec)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async createReport(record: CreateReportRecord): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO ugc_reports (
           id,
           reporter_profile_id,
           reported_profile_id,
           reporter_session_id,
           type,
           reason,
           details,
           status,
           content,
           created_at,
           updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, 'pending', ?, ?, ?)`,
      )
      .bind(
        record.id,
        record.reporterProfileId,
        record.reportedProfileId,
        record.reporterSessionId,
        record.type,
        record.reason,
        record.details,
        record.content,
        record.createdAt,
        record.createdAt,
      )
      .run();
  }

  async listByReporter(
    reporterProfileId: string,
    limit: number,
    beforeCreatedAt?: number | null,
    beforeId?: string | null,
  ): Promise<ReporterReportRow[]> {
    const cursorClause =
      beforeCreatedAt != null && beforeId
        ? 'AND (r.created_at < ? OR (r.created_at = ? AND r.id < ?))'
        : '';
    const binds: unknown[] = [reporterProfileId];
    if (cursorClause) {
      binds.push(beforeCreatedAt, beforeCreatedAt, beforeId);
    }
    binds.push(limit);

    // Never select admin-encrypted content, reporter_session_id, or reported_profile_id.
    const result = await this.db
      .prepare(
        `SELECT
           r.id,
           r.type,
           r.reason,
           r.status,
           r.created_at,
           r.updated_at,
           r.resolved_at,
           r.resolution_note,
           up.username AS target_username,
           up.name AS target_name
         FROM ugc_reports r
         LEFT JOIN user_profiles up ON up.id = r.reported_profile_id
         WHERE r.reporter_profile_id = ?
           ${cursorClause}
         ORDER BY r.created_at DESC, r.id DESC
         LIMIT ?`,
      )
      .bind(...binds)
      .all<{
        id: string;
        type: ReportTargetType;
        reason: string | null;
        status: string;
        created_at: number;
        updated_at: number;
        resolved_at: number | null;
        resolution_note: string | null;
        target_username: string | null;
        target_name: string | null;
      }>();

    return (result.results ?? []).map((row) => ({
      id: row.id,
      type: row.type,
      reason: row.reason,
      status: row.status,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
      resolvedAt: row.resolved_at,
      resolutionNote: row.resolution_note,
      targetUsername: row.target_username,
      targetName: row.target_name,
    }));
  }
}
