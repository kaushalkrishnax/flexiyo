import type { SqlDatabase } from '../../core/db.js';
import type { RequestsRepository } from './requests.repository.interface.js';
import type {
  IncomingRequestItem,
  RequestParticipantProfile,
  RequestReceiverProfile,
  RequestRow,
  RequestType,
} from './requests.types.js';

export class RequestsTursoRepository implements RequestsRepository {
  constructor(private readonly db: SqlDatabase) {}

  async listIncoming(
    myProfileId: string,
    myUserId: string,
    filterType: RequestType | null,
  ): Promise<IncomingRequestItem[]> {
    const whereType = filterType ? 'AND pr.type = ?' : '';
    const rows = await this.db
      .prepare(
        `SELECT
           pr.id,
           pr.sender_id,
           pr.receiver_id,
           pr.type,
           pr.content,
           pr.is_approved,
           pr.created_at,
           up.username AS sender_username,
           up.name AS sender_name,
           up.avatar_url AS sender_avatar_url
         FROM pending_requests pr
         JOIN user_profiles up ON up.id = pr.sender_id
         LEFT JOIN user_blocks ub
           ON (ub.blocker_id = ? AND ub.blocked_id = up.user_id)
           OR (ub.blocker_id = up.user_id AND ub.blocked_id = ?)
         WHERE pr.receiver_id = ?
           AND pr.is_declined = 0
           AND pr.is_approved = 0
           AND ub.id IS NULL
           ${whereType}
         ORDER BY pr.created_at DESC`,
      )
      .bind(myUserId, myUserId, myProfileId, ...(filterType ? [filterType] : []))
      .all<{
        id: string;
        sender_id: string;
        receiver_id: string;
        type: RequestType;
        content: string | null;
        is_approved: number;
        created_at: number;
        sender_username: string;
        sender_name: string | null;
        sender_avatar_url: string | null;
      }>();

    return (rows.results ?? []).map((r) => ({
      id: r.id,
      senderId: r.sender_id,
      receiverId: r.receiver_id,
      type: r.type,
      content: r.content ?? null,
      isApproved: r.is_approved === 1,
      createdAt: r.created_at,
      sender: {
        id: r.sender_id,
        profile_id: r.sender_id,
        username: r.sender_username,
        name: r.sender_name ?? null,
        avatar_url: r.sender_avatar_url ?? null,
      },
    }));
  }

  async findReceiverProfile(profileId: string): Promise<RequestReceiverProfile | null> {
    const row = await this.db
      .prepare(
        'SELECT id, user_id, username, name, avatar_url, is_private FROM user_profiles WHERE id = ? LIMIT 1',
      )
      .bind(profileId)
      .first<{
        id: string;
        user_id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
        is_private: number;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
      isPrivate: row.is_private === 1,
    };
  }

  async isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        `SELECT 1 AS ok FROM user_blocks
         WHERE (blocker_id = ? AND blocked_id = ?)
            OR (blocker_id = ? AND blocked_id = ?) LIMIT 1`,
      )
      .bind(userAId, userBId, userBId, userAId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async findExistingChatId(profileA: string, profileB: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT id FROM chats WHERE profile_a_id = ? AND profile_b_id = ? LIMIT 1')
      .bind(profileA, profileB)
      .first<{ id: string }>();
    return row?.id ?? null;
  }

  async isFollowing(followerProfileId: string, followingProfileId: string): Promise<boolean> {
    const row = await this.db
      .prepare(
        'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
      )
      .bind(followerProfileId, followingProfileId)
      .first<{ ok: number }>();
    return Boolean(row);
  }

  async findExistingMessageRequest(
    senderProfileId: string,
    receiverProfileId: string,
  ): Promise<{ id: string; isDeclined: number } | null> {
    const row = await this.db
      .prepare(
        `SELECT id, is_declined FROM pending_requests
         WHERE sender_id = ? AND receiver_id = ? AND type = 'message' LIMIT 1`,
      )
      .bind(senderProfileId, receiverProfileId)
      .first<{ id: string; is_declined: number }>();
    if (!row) return null;
    return { id: row.id, isDeclined: row.is_declined };
  }

  async createMessageRequest(params: {
    id: string;
    senderId: string;
    receiverId: string;
    content: string;
    createdAt: number;
  }): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO pending_requests
           (id, sender_id, receiver_id, type, content, is_approved, is_declined, created_at)
         VALUES (?, ?, ?, 'message', ?, 0, 0, ?)`,
      )
      .bind(params.id, params.senderId, params.receiverId, params.content, params.createdAt)
      .run();
  }

  async findPendingForReceiver(
    requestId: string,
    receiverProfileId: string,
  ): Promise<RequestRow | null> {
    const row = await this.db
      .prepare(
        `SELECT id, sender_id, receiver_id, type, content, is_approved, is_declined, created_at
         FROM pending_requests
         WHERE id = ? AND receiver_id = ? AND is_declined = 0 LIMIT 1`,
      )
      .bind(requestId, receiverProfileId)
      .first<{
        id: string;
        sender_id: string;
        receiver_id: string;
        type: RequestType;
        content: string | null;
        is_approved: number;
        is_declined: number;
        created_at: number;
      }>();
    if (!row) return null;
    return {
      id: row.id,
      senderId: row.sender_id,
      receiverId: row.receiver_id,
      type: row.type,
      content: row.content,
      isApproved: row.is_approved,
      isDeclined: row.is_declined,
      createdAt: row.created_at,
    };
  }

  async acceptFollowRequest(
    requestId: string,
    senderId: string,
    receiverId: string,
  ): Promise<void> {
    await this.db.batch([
      this.db.prepare('DELETE FROM pending_requests WHERE id = ?').bind(requestId),
      this.db
        .prepare(
          'INSERT OR IGNORE INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)',
        )
        .bind(senderId, receiverId),
    ]);
  }

  async deleteRequest(requestId: string): Promise<void> {
    await this.db.prepare('DELETE FROM pending_requests WHERE id = ?').bind(requestId).run();
  }

  async declineMessageRequest(requestId: string): Promise<void> {
    await this.db
      .prepare('UPDATE pending_requests SET is_declined = 1 WHERE id = ?')
      .bind(requestId)
      .run();
  }

  async acceptMessageRequest(params: {
    requestId: string;
    chatId: string;
    profileA: string;
    profileB: string;
    initiatedByProfileId: string;
    nowSec: number;
  }): Promise<void> {
    await this.db.batch([
      this.db.prepare('DELETE FROM pending_requests WHERE id = ?').bind(params.requestId),
      this.db
        .prepare(
          `INSERT OR IGNORE INTO chats
             (id, profile_a_id, profile_b_id, initiated_by_profile_id, disappearing_timer, created_at)
           VALUES (?, ?, ?, ?, 0, ?)`,
        )
        .bind(
          params.chatId,
          params.profileA,
          params.profileB,
          params.initiatedByProfileId,
          params.nowSec,
        ),
      this.db
        .prepare(
          'INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)',
        )
        .bind(params.chatId, params.profileA),
      this.db
        .prepare(
          'INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)',
        )
        .bind(params.chatId, params.profileB),
    ]);
  }

  async findParticipantProfiles(profileIds: string[]): Promise<RequestParticipantProfile[]> {
    const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return [];
    const placeholders = unique.map(() => '?').join(', ');
    const { results } = await this.db
      .prepare(
        `SELECT id, user_id, username, name, avatar_url FROM user_profiles WHERE id IN (${placeholders})`,
      )
      .bind(...unique)
      .all<{
        id: string;
        user_id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
      }>();
    return (results ?? []).map((p) => ({
      id: p.id,
      userId: p.user_id,
      username: p.username,
      name: p.name,
      avatarUrl: p.avatar_url,
    }));
  }
}
