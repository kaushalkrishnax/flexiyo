import type { SqlDatabase } from '../../core/db.js';
import { serializeMessageContent } from '../../core/message-content.js';
import type { GroupKeyEnvelopeInput } from './groups.dto.js';
import type {
  GroupMemberRow,
  GroupMemberStatus,
  GroupMessageRow,
  GroupRole,
  GroupRow,
  GroupUserStateRow,
} from './groups.types.js';

export class GroupsTursoRepository {
  constructor(private readonly db: SqlDatabase) {}

  async createGroup(params: {
    groupId: string;
    ownerProfileId: string;
    name: string;
    description: string | null;
    avatarUrl: string | null;
    inviteCode: string;
    requireApproval: number;
    memberProfileIds: string[];
    settingsJson: string;
    nowSec: number;
    memberIds: Map<string, string>;
  }): Promise<void> {
    const stmts = [
      this.db
        .prepare(
          `INSERT INTO groups (
             id, owner_profile_id, name, description, avatar_url, invite_code,
             require_approval, disappearing_timer, key_epoch, key_rotation_required,
             created_at, updated_at
           ) VALUES (?, ?, ?, ?, ?, ?, ?, 0, 0, 0, ?, ?)`,
        )
        .bind(
          params.groupId,
          params.ownerProfileId,
          params.name,
          params.description,
          params.avatarUrl,
          params.inviteCode,
          params.requireApproval,
          params.nowSec,
          params.nowSec,
        ),
      this.db
        .prepare(
          `INSERT INTO group_settings (group_id, settings, updated_at) VALUES (?, ?, ?)`,
        )
        .bind(params.groupId, params.settingsJson, params.nowSec),
      ...params.memberProfileIds.map((profileId) =>
        this.db
          .prepare(
            `INSERT INTO group_members (
               id, group_id, profile_id, role, status, nickname_edit_open, joined_at
             ) VALUES (?, ?, ?, ?, 'active', 1, ?)`,
          )
          .bind(
            params.memberIds.get(profileId)!,
            params.groupId,
            profileId,
            profileId === params.ownerProfileId ? 'admin' : 'rookie',
            params.nowSec,
          ),
      ),
      ...params.memberProfileIds.map((profileId) =>
        this.db
          .prepare(
            `INSERT OR IGNORE INTO group_user_state (
               group_id, profile_id, unread_count, read_receipts_enabled,
               typing_indicator_enabled, is_muted, is_restricted, is_blocked, updated_at
             ) VALUES (?, ?, 0, 1, 1, 0, 0, 0, ?)`,
          )
          .bind(params.groupId, profileId, params.nowSec),
      ),
    ];
    await this.db.batch(stmts);
  }

  async findExistingProfiles(profileIds: string[]): Promise<Array<{ id: string; user_id: string; username: string; name: string | null }>> {
    const unique = [...new Set(profileIds.filter((id) => id.length > 0))];
    if (unique.length === 0) return [];
    const ph = unique.map(() => '?').join(', ');
    const res = await this.db
      .prepare(`SELECT id, user_id, username, name FROM user_profiles WHERE id IN (${ph})`)
      .bind(...unique)
      .all<{ id: string; user_id: string; username: string; name: string | null }>();
    return res.results ?? [];
  }

  async listGroupsForProfile(profileId: string): Promise<Array<GroupRow & {
    unread_count: number;
    is_muted: number;
    is_restricted: number;
    is_blocked: number;
    read_receipts_enabled: number;
    typing_indicator_enabled: number;
    member_count: number;
    my_role: GroupRole;
  }>> {
    const res = await this.db
      .prepare(
        `SELECT g.*,
           COALESCE(gus.unread_count, 0) AS unread_count,
           COALESCE(gus.is_muted, 0) AS is_muted,
           COALESCE(gus.is_restricted, 0) AS is_restricted,
           COALESCE(gus.is_blocked, 0) AS is_blocked,
           COALESCE(gus.read_receipts_enabled, 1) AS read_receipts_enabled,
           COALESCE(gus.typing_indicator_enabled, 1) AS typing_indicator_enabled,
           gm.role AS my_role,
           (SELECT COUNT(*) FROM group_members m2 WHERE m2.group_id = g.id AND m2.status = 'active') AS member_count
         FROM groups g
         JOIN group_members gm ON gm.group_id = g.id AND gm.profile_id = ? AND gm.status = 'active'
         LEFT JOIN group_user_state gus ON gus.group_id = g.id AND gus.profile_id = ?
         ORDER BY COALESCE(g.last_message_at, g.created_at) DESC`,
      )
      .bind(profileId, profileId)
      .all<any>();
    return res.results ?? [];
  }

  async findGroupById(groupId: string): Promise<GroupRow | null> {
    return this.db
      .prepare('SELECT * FROM groups WHERE id = ? LIMIT 1')
      .bind(groupId)
      .first<GroupRow>();
  }

  async findGroupByInviteCode(inviteCode: string): Promise<GroupRow | null> {
    return this.db
      .prepare('SELECT * FROM groups WHERE invite_code = ? LIMIT 1')
      .bind(inviteCode)
      .first<GroupRow>();
  }

  async getSettingsRaw(groupId: string): Promise<string | null> {
    const row = await this.db
      .prepare('SELECT settings FROM group_settings WHERE group_id = ? LIMIT 1')
      .bind(groupId)
      .first<{ settings: string }>();
    return row?.settings ?? null;
  }

  async saveSettingsRaw(groupId: string, settingsJson: string, nowSec: number): Promise<void> {
    await this.db
      .prepare(
        `INSERT INTO group_settings (group_id, settings, updated_at)
         VALUES (?, ?, ?)
         ON CONFLICT(group_id) DO UPDATE SET settings = excluded.settings, updated_at = excluded.updated_at`,
      )
      .bind(groupId, settingsJson, nowSec)
      .run();
  }

  async findMember(groupId: string, profileId: string): Promise<GroupMemberRow | null> {
    return this.db
      .prepare('SELECT * FROM group_members WHERE group_id = ? AND profile_id = ? LIMIT 1')
      .bind(groupId, profileId)
      .first<GroupMemberRow>();
  }

  async countActiveMembers(groupId: string): Promise<number> {
    const row = await this.db
      .prepare(`SELECT COUNT(*) AS cnt FROM group_members WHERE group_id = ? AND status = 'active'`)
      .bind(groupId)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async countFollowedActiveMembers(groupId: string, viewerProfileId: string): Promise<number> {
    const row = await this.db
      .prepare(
        `SELECT COUNT(*) AS cnt
         FROM group_members gm
         JOIN followers f ON f.follower_profile_id = ? AND f.following_profile_id = gm.profile_id
         WHERE gm.group_id = ? AND gm.status = 'active' AND gm.profile_id <> ?`,
      )
      .bind(viewerProfileId, groupId, viewerProfileId)
      .first<{ cnt: number }>();
    return Number(row?.cnt ?? 0);
  }

  async listMembers(groupId: string, viewerProfileId: string): Promise<GroupMemberRow[]> {
    const res = await this.db
      .prepare(
        `SELECT gm.*,
           up.username,
           up.name AS display_name,
           up.avatar_url,
           up.user_id,
           EXISTS (
             SELECT 1 FROM followers f
             WHERE f.follower_profile_id = ? AND f.following_profile_id = gm.profile_id
           ) AS is_following
         FROM group_members gm
         JOIN user_profiles up ON up.id = gm.profile_id
         WHERE gm.group_id = ? AND gm.status IN ('active', 'pending')
         ORDER BY
           CASE gm.role WHEN 'admin' THEN 0 WHEN 'staff' THEN 1 WHEN 'regular' THEN 2 ELSE 3 END,
           gm.joined_at ASC`,
      )
      .bind(viewerProfileId, groupId)
      .all<GroupMemberRow>();
    return res.results ?? [];
  }

  async getUserState(groupId: string, profileId: string): Promise<GroupUserStateRow | null> {
    return this.db
      .prepare('SELECT * FROM group_user_state WHERE group_id = ? AND profile_id = ? LIMIT 1')
      .bind(groupId, profileId)
      .first<GroupUserStateRow>();
  }

  async upsertUserState(params: {
    groupId: string;
    profileId: string;
    readReceiptsEnabled?: boolean;
    typingIndicatorEnabled?: boolean;
    isMuted?: boolean;
    isRestricted?: boolean;
    isBlocked?: boolean;
    nowSec: number;
  }): Promise<void> {
    const current = await this.getUserState(params.groupId, params.profileId);
    await this.db
      .prepare(
        `INSERT INTO group_user_state (
           group_id, profile_id, unread_count, read_receipts_enabled,
           typing_indicator_enabled, is_muted, is_restricted, is_blocked,
           last_read_at, peer_seen_at, updated_at
         ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(group_id, profile_id) DO UPDATE SET
           read_receipts_enabled = excluded.read_receipts_enabled,
           typing_indicator_enabled = excluded.typing_indicator_enabled,
           is_muted = excluded.is_muted,
           is_restricted = excluded.is_restricted,
           is_blocked = excluded.is_blocked,
           updated_at = excluded.updated_at`,
      )
      .bind(
        params.groupId,
        params.profileId,
        current?.unread_count ?? 0,
        params.readReceiptsEnabled === undefined
          ? (current?.read_receipts_enabled ?? 1)
          : params.readReceiptsEnabled ? 1 : 0,
        params.typingIndicatorEnabled === undefined
          ? (current?.typing_indicator_enabled ?? 1)
          : params.typingIndicatorEnabled ? 1 : 0,
        params.isMuted === undefined ? (current?.is_muted ?? 0) : params.isMuted ? 1 : 0,
        params.isRestricted === undefined
          ? (current?.is_restricted ?? 0)
          : params.isRestricted ? 1 : 0,
        params.isBlocked === undefined ? (current?.is_blocked ?? 0) : params.isBlocked ? 1 : 0,
        current?.last_read_at ?? null,
        current?.peer_seen_at ?? null,
        params.nowSec,
      )
      .run();
  }

  async updateGroup(params: {
    groupId: string;
    name?: string;
    description?: string | null;
    avatarUrl?: string | null;
    requireApproval?: boolean;
    disappearingTimer?: number;
    inviteCode?: string;
    keyRotationRequired?: boolean;
    nowSec: number;
  }): Promise<void> {
    const sets: string[] = ['updated_at = ?'];
    const binds: unknown[] = [params.nowSec];
    if (params.name !== undefined) {
      sets.push('name = ?');
      binds.push(params.name);
    }
    if (params.description !== undefined) {
      sets.push('description = ?');
      binds.push(params.description);
    }
    if (params.avatarUrl !== undefined) {
      sets.push('avatar_url = ?');
      binds.push(params.avatarUrl);
    }
    if (params.requireApproval !== undefined) {
      sets.push('require_approval = ?');
      binds.push(params.requireApproval ? 1 : 0);
    }
    if (params.disappearingTimer !== undefined) {
      sets.push('disappearing_timer = ?');
      binds.push(params.disappearingTimer);
    }
    if (params.inviteCode !== undefined) {
      sets.push('invite_code = ?');
      binds.push(params.inviteCode);
    }
    if (params.keyRotationRequired !== undefined) {
      sets.push('key_rotation_required = ?');
      binds.push(params.keyRotationRequired ? 1 : 0);
    }
    binds.push(params.groupId);
    await this.db
      .prepare(`UPDATE groups SET ${sets.join(', ')} WHERE id = ?`)
      .bind(...binds)
      .run();
  }

  async upsertMember(params: {
    id: string;
    groupId: string;
    profileId: string;
    role: GroupRole;
    status: GroupMemberStatus;
    nowSec: number;
  }): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO group_members (
             id, group_id, profile_id, role, status, nickname_edit_open, joined_at
           ) VALUES (?, ?, ?, ?, ?, 1, ?)
           ON CONFLICT(group_id, profile_id) DO UPDATE SET
             status = excluded.status,
             role = CASE WHEN excluded.status = 'active' AND group_members.status <> 'active'
                         THEN excluded.role ELSE group_members.role END,
             joined_at = excluded.joined_at`,
        )
        .bind(params.id, params.groupId, params.profileId, params.role, params.status, params.nowSec),
      this.db
        .prepare(
          `INSERT OR IGNORE INTO group_user_state (
             group_id, profile_id, unread_count, read_receipts_enabled,
             typing_indicator_enabled, is_muted, is_restricted, is_blocked, updated_at
           ) VALUES (?, ?, 0, 1, 1, 0, 0, 0, ?)`,
        )
        .bind(params.groupId, params.profileId, params.nowSec),
    ]);
  }

  async updateMemberRole(groupId: string, profileId: string, role: GroupRole): Promise<void> {
    await this.db
      .prepare('UPDATE group_members SET role = ? WHERE group_id = ? AND profile_id = ?')
      .bind(role, groupId, profileId)
      .run();
  }

  async updateMemberStatus(groupId: string, profileId: string, status: GroupMemberStatus): Promise<void> {
    await this.db
      .prepare('UPDATE group_members SET status = ? WHERE group_id = ? AND profile_id = ?')
      .bind(status, groupId, profileId)
      .run();
  }

  async removeMember(groupId: string, profileId: string): Promise<void> {
    await this.db.batch([
      this.db
        .prepare('DELETE FROM group_members WHERE group_id = ? AND profile_id = ?')
        .bind(groupId, profileId),
      this.db
        .prepare('DELETE FROM group_user_state WHERE group_id = ? AND profile_id = ?')
        .bind(groupId, profileId),
    ]);
  }

  async updateNickname(groupId: string, profileId: string, nickname: string | null): Promise<void> {
    await this.db
      .prepare('UPDATE group_members SET nickname = ? WHERE group_id = ? AND profile_id = ?')
      .bind(nickname, groupId, profileId)
      .run();
  }

  async updateNicknamePermission(groupId: string, profileId: string, open: boolean): Promise<void> {
    await this.db
      .prepare('UPDATE group_members SET nickname_edit_open = ? WHERE group_id = ? AND profile_id = ?')
      .bind(open ? 1 : 0, groupId, profileId)
      .run();
  }

  async markKeyRotationRequired(groupId: string, nowSec: number): Promise<void> {
    await this.db
      .prepare('UPDATE groups SET key_rotation_required = 1, updated_at = ? WHERE id = ?')
      .bind(nowSec, groupId)
      .run();
  }

  async listActiveDeviceIdsForGroup(groupId: string): Promise<Array<{ userId: string; profileId: string; identityPublicKey: string; vaultId: string }>> {
    const res = await this.db
      .prepare(
        `SELECT DISTINCT ik.user_id, gm.profile_id, ik.public_key, ik.vault_id
         FROM group_members gm
         JOIN user_profiles up ON up.id = gm.profile_id
         JOIN user_identity_keys ik ON ik.user_id = up.user_id
         JOIN user_key_vault v
           ON v.user_id = ik.user_id AND v.vault_id = ik.vault_id
         WHERE gm.group_id = ? AND gm.status = 'active'
           AND v.purged_at IS NULL
         ORDER BY ik.user_id ASC`,
      )
      .bind(groupId)
      .all<{ user_id: string; profile_id: string; public_key: string; vault_id: string }>();
    const seen = new Set<string>();
    const devices: Array<{ userId: string; profileId: string; identityPublicKey: string; vaultId: string }> = [];
    for (const r of res.results ?? []) {
      if (seen.has(r.user_id)) continue;
      seen.add(r.user_id);
      devices.push({
        userId: r.user_id,
        profileId: r.profile_id,
        identityPublicKey: r.public_key,
        vaultId: r.vault_id,
      });
    }
    return devices;
  }

  async listActiveUserIdsForGroup(groupId: string): Promise<string[]> {
    const rows = await this.db
      .prepare(
        `SELECT DISTINCT up.user_id
         FROM group_members gm
         JOIN user_profiles up ON up.id = gm.profile_id
         WHERE gm.group_id = ? AND gm.status = 'active'`,
      )
      .bind(groupId)
      .all<{ user_id: string }>();
    return (rows.results ?? []).map((row) => row.user_id);
  }

  async listEpochs(groupId: string) {
    const res = await this.db
      .prepare(
        `SELECT epoch, created_by_device_id, vault_id, created_at
         FROM group_key_epochs WHERE group_id = ? ORDER BY epoch ASC`,
      )
      .bind(groupId)
      .all<{ epoch: number; created_by_device_id: number | null; vault_id: string | null; created_at: number }>();
    return res.results ?? [];
  }

  async publishEpoch(params: {
    groupId: string;
    expectedEpoch: number;
    newEpoch: number;
    senderDeviceId: number;
    vaultId: string | null;
    envelopes: Array<GroupKeyEnvelopeInput & { id: string }>;
    nowSec: number;
  }): Promise<boolean> {
    const stmts = [
      this.db
        .prepare(
          `UPDATE groups
           SET key_epoch = ?, key_rotation_required = 0, updated_at = ?
           WHERE id = ? AND key_epoch = ?`,
        )
        .bind(params.newEpoch, params.nowSec, params.groupId, params.expectedEpoch),
      this.db
        .prepare(
          `INSERT INTO group_key_epochs (group_id, epoch, created_by_device_id, vault_id, created_at)
           SELECT ?, ?, ?, ?, ?
           WHERE EXISTS (SELECT 1 FROM groups WHERE id = ? AND key_epoch = ?)`,
        )
        .bind(
          params.groupId,
          params.newEpoch,
          params.senderDeviceId,
          params.vaultId,
          params.nowSec,
          params.groupId,
          params.newEpoch,
        ),
      ...params.envelopes.map((env) =>
        this.db
          .prepare(
            `INSERT INTO key_envelopes (
               id, scope_type, scope_id, epoch, recipient_user_id, sender_device_id,
               ephemeral_public_key, nonce, ciphertext, mac, vault_id, metadata_json, created_at
             )
             SELECT ?, 'group', ?, ?, ?, ?, ?, ?, ?, ?, ?, '{}', ?
             WHERE EXISTS (SELECT 1 FROM group_key_epochs WHERE group_id = ? AND epoch = ?)`,
          )
          .bind(
            env.id,
            params.groupId,
            params.newEpoch,
            env.recipientUserId,
            params.senderDeviceId,
            env.ephemeralPublicKey,
            env.nonce,
            env.ciphertext,
            env.mac,
            env.vaultId ?? params.vaultId,
            params.nowSec,
            params.groupId,
            params.newEpoch,
          ),
      ),
    ];
    try {
      const results = await this.db.batch(stmts);
      return (results[0].meta.changes ?? 0) === 1;
    } catch (error) {
      console.error('publishEpoch failed', error);
      return false;
    }
  }

  async listEnvelopesForUser(
    groupId: string,
    userId: string,
    epoch: number | null,
  ) {
    const epochClause = epoch == null ? '' : ' AND epoch = ?';
    const epochBind = epoch == null ? [] : [Number.isInteger(epoch) ? epoch : -1];
    const res = await this.db
      .prepare(
        `SELECT scope_id AS group_id, epoch, recipient_user_id, ephemeral_public_key, nonce, ciphertext, mac, vault_id
         FROM key_envelopes
         WHERE scope_type = 'group' AND scope_id = ? AND recipient_user_id = ?${epochClause}
         ORDER BY epoch ASC`,
      )
      .bind(groupId, userId, ...epochBind)
      .all<Record<string, unknown>>();
    return (res.results ?? []).map((row) => ({
      groupId: row.group_id as string,
      epoch: row.epoch as number,
      recipientUserId: row.recipient_user_id as string,
      ephemeralPublicKey: row.ephemeral_public_key as string,
      nonce: row.nonce as string,
      ciphertext: row.ciphertext as string,
      mac: row.mac as string,
      vaultId: (row.vault_id as string | null) ?? null,
    }));
  }

  async listMessages(params: {
    groupId: string;
    profileId: string;
    nowSec: number;
    beforeCreatedAt?: number | null;
    beforeId?: string | null;
    limit: number;
  }): Promise<GroupMessageRow[]> {
    const res =
      params.beforeCreatedAt != null && params.beforeId != null
        ? await this.db
            .prepare(
              `SELECT m.*,
                 (m.sender_profile_id = ?) AS is_sent_by_me,
                 COALESCE(NULLIF(TRIM(gm.nickname), ''), NULLIF(TRIM(up.name), ''), up.username) AS sender_label
               FROM group_messages m
               LEFT JOIN group_members gm
                 ON gm.group_id = m.group_id AND gm.profile_id = m.sender_profile_id
               LEFT JOIN user_profiles up
                 ON up.id = m.sender_profile_id
               WHERE m.group_id = ?
                 AND (m.expires_at IS NULL OR m.expires_at > ?)
                 AND (m.created_at < ? OR (m.created_at = ? AND m.id < ?))
               ORDER BY m.created_at DESC, m.id DESC
               LIMIT ?`,
            )
            .bind(
              params.profileId,
              params.groupId,
              params.nowSec,
              params.beforeCreatedAt,
              params.beforeCreatedAt,
              params.beforeId,
              params.limit,
            )
            .all<GroupMessageRow>()
        : await this.db
            .prepare(
              `SELECT m.*,
                 (m.sender_profile_id = ?) AS is_sent_by_me,
                 COALESCE(NULLIF(TRIM(gm.nickname), ''), NULLIF(TRIM(up.name), ''), up.username) AS sender_label
               FROM group_messages m
               LEFT JOIN group_members gm
                 ON gm.group_id = m.group_id AND gm.profile_id = m.sender_profile_id
               LEFT JOIN user_profiles up
                 ON up.id = m.sender_profile_id
               WHERE m.group_id = ?
                 AND (m.expires_at IS NULL OR m.expires_at > ?)
               ORDER BY m.created_at DESC, m.id DESC
               LIMIT ?`,
            )
            .bind(params.profileId, params.groupId, params.nowSec, params.limit)
            .all<GroupMessageRow>();
    return res.results ?? [];
  }

  async listInitialMessages(
    groupIds: string[],
    profileId: string,
    nowSec: number,
  ): Promise<Record<string, GroupMessageRow[]>> {
    const grouped: Record<string, GroupMessageRow[]> = {};
    if (groupIds.length === 0) return grouped;
    const placeholders = groupIds.map(() => '?').join(', ');
    const res = await this.db
      .prepare(
        `WITH ranked AS (
           SELECT m.*,
             (m.sender_profile_id = ?) AS is_sent_by_me,
             COALESCE(NULLIF(TRIM(gm.nickname), ''), NULLIF(TRIM(up.name), ''), up.username) AS sender_label,
             ROW_NUMBER() OVER (
               PARTITION BY m.group_id
               ORDER BY m.created_at DESC, m.id DESC
             ) AS rn
           FROM group_messages m
           LEFT JOIN group_members gm
             ON gm.group_id = m.group_id AND gm.profile_id = m.sender_profile_id
           LEFT JOIN user_profiles up
             ON up.id = m.sender_profile_id
           WHERE m.group_id IN (${placeholders})
             AND (m.expires_at IS NULL OR m.expires_at > ?)
         )
         SELECT * FROM ranked WHERE rn <= 5
         ORDER BY group_id, created_at DESC, id DESC`,
      )
      .bind(profileId, ...groupIds, nowSec)
      .all<GroupMessageRow>();
    for (const row of res.results ?? []) {
      const list = (grouped[row.group_id] ??= []);
      list.push(row);
    }
    return grouped;
  }

  async findMessage(groupId: string, messageId: string): Promise<GroupMessageRow | null> {
    return this.db
      .prepare('SELECT * FROM group_messages WHERE id = ? AND group_id = ? LIMIT 1')
      .bind(messageId, groupId)
      .first<GroupMessageRow>();
  }

  async insertMessageBatch(params: {
    id: string;
    groupId: string;
    senderProfileId: string;
    senderDeviceId: number;
    replyToId: string | null;
    effectId: string | null;
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
    isForwarded: boolean;
    nowSec: number;
    expiresAt: number | null;
  }): Promise<void> {
    const v0Content = serializeMessageContent(
      params.ciphertext,
      params.nonce,
      params.authTag,
      params.keyEpoch,
    );
    await this.db.batch([
      this.db
        .prepare(
          `INSERT INTO group_messages (
             id, group_id, sender_profile_id, sender_device_id, type,
             reply_to_id, effect_id, v0_content, key_epoch,
             is_forwarded, is_pinned, created_at, expires_at, vault_id
           ) VALUES (?, ?, ?, ?, 'signal', ?, ?, ?, ?, ?, 0, ?, ?,
             (SELECT vault_id FROM group_key_epochs WHERE group_id = ? AND epoch = ?))`,
        )
        .bind(
          params.id,
          params.groupId,
          params.senderProfileId,
          params.senderDeviceId,
          params.replyToId,
          params.effectId,
          v0Content,
          params.keyEpoch,
          params.isForwarded ? 1 : 0,
          params.nowSec,
          params.expiresAt,
          params.groupId,
          params.keyEpoch,
        ),
      this.db
        .prepare(
          `UPDATE groups
           SET last_message_at = ?, last_message_sender_profile_id = ?, updated_at = ?
           WHERE id = ?`,
        )
        .bind(params.nowSec, params.senderProfileId, params.nowSec, params.groupId),
      this.db
        .prepare(
          `UPDATE group_user_state
           SET unread_count = unread_count + 1, updated_at = ?
           WHERE group_id = ? AND profile_id <> ? AND is_restricted = 0 AND is_blocked = 0
             AND EXISTS (
               SELECT 1 FROM group_members gm
               WHERE gm.group_id = group_user_state.group_id
                 AND gm.profile_id = group_user_state.profile_id
                 AND gm.status = 'active'
             )`,
        )
        .bind(params.nowSec, params.groupId, params.senderProfileId),
    ]);
  }

  async updateMessageEnvelope(params: {
    groupId: string;
    messageId: string;
    senderProfileId: string;
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
    version: number;
    updatedAt: number;
  }): Promise<boolean> {
    const versionJson = serializeMessageContent(
      params.ciphertext,
      params.nonce,
      params.authTag,
      params.keyEpoch,
    );
    const res = await this.db
      .prepare(params.version === 1
        ? `UPDATE group_messages
           SET v1_content = ?, updated_at = ?
           WHERE id = ? AND group_id = ? AND sender_profile_id = ?
             AND v1_content IS NULL`
        : `UPDATE group_messages
           SET v2_content = ?, updated_at = ?
           WHERE id = ? AND group_id = ? AND sender_profile_id = ?
             AND v1_content IS NOT NULL
             AND v2_content IS NULL`)
      .bind(
        versionJson,
        params.updatedAt,
        params.messageId,
        params.groupId,
        params.senderProfileId,
      )
      .run();
    return (res.meta.changes ?? 0) === 1;
  }

  async deleteMessage(groupId: string, messageId: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM group_messages WHERE id = ? AND group_id = ?')
      .bind(messageId, groupId)
      .run();
  }

  async toggleReaction(params: {
    reactionId: string;
    messageId: string;
    profileId: string;
    emoji: string;
    nowSec: number;
  }): Promise<{ reacted: boolean; reaction: string | null }> {
    const existing = await this.db
      .prepare('SELECT id, emoji FROM group_message_reactions WHERE message_id = ? AND profile_id = ?')
      .bind(params.messageId, params.profileId)
      .first<{ id: string; emoji: string }>();

    let reacted = true;
    if (existing && existing.emoji === params.emoji) {
      await this.db
        .prepare('DELETE FROM group_message_reactions WHERE id = ?')
        .bind(existing.id)
        .run();
      reacted = false;
    } else {
      await this.db
        .prepare(
          `INSERT INTO group_message_reactions (id, message_id, profile_id, emoji, created_at, updated_at)
           VALUES (?, ?, ?, ?, ?, ?)
           ON CONFLICT(message_id, profile_id) DO UPDATE SET emoji = excluded.emoji, updated_at = excluded.updated_at`,
        )
        .bind(
          existing?.id ?? params.reactionId,
          params.messageId,
          params.profileId,
          params.emoji,
          params.nowSec,
          params.nowSec,
        )
        .run();
    }

    const rows = await this.db
      .prepare(
        `SELECT profile_id, emoji FROM group_message_reactions
         WHERE message_id = ? ORDER BY updated_at DESC`,
      )
      .bind(params.messageId)
      .all<{ profile_id: string; emoji: string }>();
    const list = rows.results ?? [];
    const reactionJson =
      list.length === 0
        ? null
        : JSON.stringify(Object.fromEntries(list.map((r) => [r.profile_id, r.emoji])));

    await this.db
      .prepare('UPDATE group_messages SET reaction = ? WHERE id = ?')
      .bind(reactionJson, params.messageId)
      .run();

    return { reacted, reaction: reactionJson };
  }

  async markRead(groupId: string, profileId: string, readReceiptsEnabled: boolean, nowSec: number): Promise<void> {
    if (readReceiptsEnabled) {
      await this.db
        .prepare(
          `INSERT INTO group_user_state (
             group_id, profile_id, unread_count, read_receipts_enabled,
             typing_indicator_enabled, is_muted, is_restricted, is_blocked,
             last_read_at, updated_at
           ) VALUES (?, ?, 0, 1, 1, 0, 0, 0, ?, ?)
           ON CONFLICT(group_id, profile_id) DO UPDATE SET
             unread_count = 0,
             last_read_at = MAX(COALESCE(group_user_state.last_read_at, 0), excluded.last_read_at),
             updated_at = excluded.updated_at`,
        )
        .bind(groupId, profileId, nowSec, nowSec)
        .run();
    } else {
      await this.db
        .prepare(
          `UPDATE group_user_state
           SET unread_count = 0, updated_at = ?
           WHERE group_id = ? AND profile_id = ?`,
        )
        .bind(nowSec, groupId, profileId)
        .run();
    }
  }

  async listMutualFriends(profileId: string, query: string, limit: number): Promise<Array<{
    id: string;
    username: string;
    name: string | null;
    avatar_url: string | null;
    is_mutual: number;
  }>> {
    const q = query.trim().toLowerCase();
    const pattern = q ? `%${q}%` : '%';
    const res = await this.db
      .prepare(
        `SELECT up.id, up.username, up.name, up.avatar_url, 1 AS is_mutual
         FROM followers f1
         JOIN followers f2
           ON f2.follower_profile_id = f1.following_profile_id
          AND f2.following_profile_id = f1.follower_profile_id
         JOIN user_profiles up ON up.id = f1.following_profile_id
         WHERE f1.follower_profile_id = ?
           AND up.deactivated_at IS NULL
           AND (lower(up.username) LIKE ? OR lower(COALESCE(up.name, '')) LIKE ?)
         ORDER BY up.username ASC
         LIMIT ?`,
      )
      .bind(profileId, pattern, pattern, limit)
      .all<any>();
    return res.results ?? [];
  }

  async listPublicNonFriends(profileId: string, query: string, excludeIds: string[], limit: number): Promise<Array<{
    id: string;
    username: string;
    name: string | null;
    avatar_url: string | null;
    is_mutual: number;
  }>> {
    if (limit <= 0) return [];
    const q = query.trim().toLowerCase();
    const pattern = q ? `%${q}%` : '%';
    const excludes = [...new Set([profileId, ...excludeIds])];
    const ph = excludes.map(() => '?').join(', ');
    const res = await this.db
      .prepare(
        `SELECT up.id, up.username, up.name, up.avatar_url, 0 AS is_mutual
         FROM user_profiles up
         WHERE up.id NOT IN (${ph})
           AND up.is_private = 0
           AND up.deactivated_at IS NULL
           AND (lower(up.username) LIKE ? OR lower(COALESCE(up.name, '')) LIKE ?)
         ORDER BY up.username ASC
         LIMIT ?`,
      )
      .bind(...excludes, pattern, pattern, limit)
      .all<any>();
    return res.results ?? [];
  }

}
