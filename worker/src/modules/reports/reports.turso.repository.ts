import type { SqlDatabase } from '../../core/db.js';
import type { ReportsRepository, ResolvedReportTarget } from './reports.repository.interface.js';
import type { CreateReportRecord, ReportTargetType } from './reports.types.js';

export class ReportsTursoRepository implements ReportsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async resolveTarget(
    targetType: ReportTargetType,
    targetId: string,
    reporterProfileId: string,
  ): Promise<ResolvedReportTarget | null> {
    if (targetType === 'profile') {
      const row = await this.db
        .prepare('SELECT user_id FROM user_profiles WHERE id = ? LIMIT 1')
        .bind(targetId)
        .first<{ user_id: string }>();
      return row ? { ownerUserId: row.user_id } : null;
    }

    if (targetType === 'flick') {
      const row = await this.db
        .prepare(
          `SELECT up.user_id
           FROM flicks f
           JOIN user_profiles up ON up.id = f.profile_id
           WHERE f.id = ?
           LIMIT 1`,
        )
        .bind(targetId)
        .first<{ user_id: string }>();
      return row ? { ownerUserId: row.user_id } : null;
    }

    if (targetType === 'chat') {
      const row = await this.db
        .prepare(
          `SELECT
             CASE WHEN c.profile_a_id = ? THEN upb.user_id ELSE upa.user_id END AS other_user_id
           FROM chats c
           JOIN user_profiles upa ON upa.id = c.profile_a_id
           JOIN user_profiles upb ON upb.id = c.profile_b_id
           WHERE c.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)
           LIMIT 1`,
        )
        .bind(reporterProfileId, targetId, reporterProfileId, reporterProfileId)
        .first<{ other_user_id: string }>();
      return row ? { ownerUserId: row.other_user_id } : null;
    }

    if (targetType === 'group') {
      const row = await this.db
        .prepare(
          `SELECT up.user_id AS owner_user_id
           FROM groups g
           JOIN group_members gm ON gm.group_id = g.id AND gm.profile_id = ? AND gm.status = 'active'
           JOIN user_profiles up ON up.id = g.owner_profile_id
           WHERE g.id = ?
           LIMIT 1`,
        )
        .bind(reporterProfileId, targetId)
        .first<{ owner_user_id: string }>();
      return row ? { ownerUserId: row.owner_user_id } : null;
    }

    if (targetType === 'group_message') {
      const row = await this.db
        .prepare(
          `SELECT up.user_id
           FROM group_messages gm_msg
           JOIN group_members gm ON gm.group_id = gm_msg.group_id AND gm.profile_id = ? AND gm.status = 'active'
           LEFT JOIN user_profiles up ON up.id = gm_msg.sender_profile_id
           WHERE gm_msg.id = ?
           LIMIT 1`,
        )
        .bind(reporterProfileId, targetId)
        .first<{ user_id: string | null }>();
      return row ? { ownerUserId: row.user_id ?? null } : null;
    }

    const row = await this.db
      .prepare(
        `SELECT up.user_id
         FROM messages m
         JOIN chats c ON c.id = m.chat_id
         LEFT JOIN user_profiles up ON up.id = m.sender_profile_id
         WHERE m.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)
         LIMIT 1`,
      )
      .bind(targetId, reporterProfileId, reporterProfileId)
      .first<{ user_id: string | null }>();
    return row ? { ownerUserId: row.user_id ?? null } : null;
  }

  async countRecentByReporter(reporterUserId: string, sinceSec: number): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt
         FROM ugc_reports
         WHERE reporter_user_id = ? AND created_at >= ?`,
      )
      .bind(reporterUserId, sinceSec)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async createReport(record: CreateReportRecord): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO ugc_reports (
           id,
           reporter_user_id,
           target_type,
           target_id,
           target_owner_user_id,
           reason,
           details,
           context_json,
           status,
           created_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, 'open', ?)`,
      )
      .bind(
        record.id,
        record.reporterUserId,
        record.targetType,
        record.targetId,
        record.targetOwnerUserId,
        record.reason,
        record.details,
        record.contextJson ?? null,
        record.createdAt,
      )
      .run();
  }
}
