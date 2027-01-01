import { AppError } from '../../core/app-error.js';
import { resolveIdOrShortId, uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import type { AppConfig } from '../../core/config.js';
import { buildCompactProfileDisplay } from '../../core/profile-display.js';
import { generateId } from '../../ports/crypto.port.js';
import { validateChatEnvelope } from '../keys/keys.validation.js';
import type {
  CreateGroupInput,
  GroupKeyEnvelopeInput,
  GroupMessageInput,
  UpdateGroupInput,
  UpdateGroupSettingsInput,
} from './groups.dto.js';
import type { GroupsTursoRepository } from './groups.turso.repository.js';
import {
  DEFAULT_GROUP_SETTINGS,
  hasRoleAtLeast,
  parseGroupSettings,
  rowToGroupMessageResponse,
  type GroupMemberStatus,
  type GroupRole,
} from './groups.types.js';

export class GroupsService {
  constructor(
    private readonly repo: GroupsTursoRepository,
    private readonly config: Pick<AppConfig, 'maxGroupMembers' | 'appBaseUrl'>,
    private readonly env: { GROUP_ROOM: DurableObjectNamespace },
    private readonly clock: Clock,
  ) {}

  private resolveGroupId(raw: string): string {
    const id = resolveIdOrShortId(raw);
    if (!id) throw new AppError('INVALID_GROUP_ID', 'Invalid group ID', 400);
    return id;
  }

  private inviteUrl(inviteCode: string): string {
    return `${this.config.appBaseUrl}/j/${inviteCode}`;
  }

  private async broadcastToGroupRoom(groupId: string, events: Array<Record<string, unknown>>): Promise<void> {
    try {
      const doId = this.env.GROUP_ROOM.idFromName(groupId);
      const stub = this.env.GROUP_ROOM.get(doId);
      await stub.fetch('https://internal/broadcast', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({ events }),
      });
    } catch {
      // Realtime delivery is best-effort; REST remains authoritative.
    }
  }

  async createGroup(params: { ownerProfileId: string; input: CreateGroupInput }) {
    const uniqueMembers = [
      params.ownerProfileId,
      ...new Set(params.input.memberProfileIds.filter((id) => id !== params.ownerProfileId)),
    ];
    if (uniqueMembers.length < 3) {
      throw new AppError(
        'MIN_MEMBERS_REQUIRED',
        'A group chat requires at least 3 members including you',
        400,
      );
    }
    if (uniqueMembers.length > this.config.maxGroupMembers) {
      throw new AppError(
        'MAX_MEMBERS_EXCEEDED',
        `A group chat can have at most ${this.config.maxGroupMembers} members`,
        400,
      );
    }

    const profiles = await this.repo.findExistingProfiles(uniqueMembers);
    if (profiles.length !== uniqueMembers.length) {
      throw new AppError('MEMBER_NOT_FOUND', 'One or more selected profiles do not exist', 404);
    }

    const defaultName = profiles
      .slice(0, 3)
      .map((p) => p.name?.trim() || p.username)
      .join(', ');
    const groupId = generateId();
    const inviteCode = uuidToBase62(generateId());
    const nowSec = this.clock.nowSeconds();
    const memberIds = new Map(uniqueMembers.map((pid) => [pid, generateId()]));

    await this.repo.createGroup({
      groupId,
      ownerProfileId: params.ownerProfileId,
      name: params.input.name?.trim() || defaultName.slice(0, 64),
      description: params.input.description?.trim() || null,
      avatarUrl: params.input.avatarUrl ?? null,
      inviteCode,
      requireApproval: params.input.requireApproval ? 1 : 0,
      memberProfileIds: uniqueMembers,
      settingsJson: JSON.stringify(DEFAULT_GROUP_SETTINGS),
      nowSec,
      memberIds,
    });

    return {
      id: uuidToBase62(groupId),
      shortId: uuidToBase62(groupId),
      name: params.input.name?.trim() || defaultName.slice(0, 64),
      description: params.input.description?.trim() || null,
      avatarUrl: params.input.avatarUrl ?? null,
      inviteCode,
      inviteUrl: this.inviteUrl(inviteCode),
      requireApproval: Boolean(params.input.requireApproval),
      keyEpoch: 0,
      keyRotationRequired: false,
      memberCount: uniqueMembers.length,
      myRole: 'admin' as GroupRole,
      createdAt: nowSec,
      updatedAt: nowSec,
    };
  }

  async listGroups(profileId: string) {
    const rows = await this.repo.listGroupsForProfile(profileId);
    return rows.map((row) => ({
      id: uuidToBase62(row.id),
      shortId: uuidToBase62(row.id),
      ownerProfileId: row.owner_profile_id,
      name: row.name,
      description: row.description,
      avatarUrl: row.avatar_url,
      inviteCode: row.invite_code,
      inviteUrl: this.inviteUrl(row.invite_code),
      requireApproval: row.require_approval === 1,
      disappearingTimer: row.disappearing_timer,
      keyEpoch: row.key_epoch,
      keyRotationRequired: row.key_rotation_required === 1,
      unreadCount: row.is_restricted === 1 ? 0 : row.unread_count,
      isMuted: row.is_muted === 1,
      isRestricted: row.is_restricted === 1,
      isBlocked: row.is_blocked === 1,
      readReceiptsEnabled: row.read_receipts_enabled === 1,
      typingIndicatorEnabled: row.typing_indicator_enabled === 1,
      memberCount: row.member_count,
      myRole: row.my_role,
      lastMessageAt: row.last_message_at,
      lastMessageSenderProfileId: row.last_message_sender_profile_id,
      activeCallId: row.active_call_id ? uuidToBase62(row.active_call_id) : null,
      activeCallMode: row.active_call_mode ?? null,
      activeCallIsGroup: row.active_call_is_group === 1,
      activeCallParticipantCount: row.active_call_participant_count ?? 0,
      activeCallStartedAt: row.active_call_started_at ?? null,
      createdAt: row.created_at,
      updatedAt: row.updated_at,
    }));
  }

  async listInitialMessages(groupIds: string[], profileId: string) {
    const resolvedIds = groupIds.map((id) => this.resolveGroupId(id));
    const grouped = await this.repo.listInitialMessages(
      resolvedIds,
      profileId,
      this.clock.nowSeconds(),
    );
    const out: Record<string, ReturnType<typeof rowToGroupMessageResponse>[]> = {};
    for (const [groupId, rows] of Object.entries(grouped)) {
      out[groupId] = rows.map(rowToGroupMessageResponse);
    }
    return out;
  }

  async getGroupDetail(rawGroupId: string, profileId: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [group, member, state, settingsRaw, members] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, profileId),
      this.repo.getUserState(groupId, profileId),
      this.repo.getSettingsRaw(groupId),
      this.repo.listMembers(groupId, profileId),
    ]);
    if (!group || !member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    const activeMembers = members.filter((m) => m.status === 'active');
    return {
      id: uuidToBase62(group.id),
      shortId: uuidToBase62(group.id),
      ownerProfileId: group.owner_profile_id,
      name: group.name,
      description: group.description,
      avatarUrl: group.avatar_url,
      inviteCode: group.invite_code,
      inviteUrl: this.inviteUrl(group.invite_code),
      requireApproval: group.require_approval === 1,
      disappearingTimer: group.disappearing_timer,
      keyEpoch: group.key_epoch,
      keyRotationRequired: group.key_rotation_required === 1,
      settings: parseGroupSettings(settingsRaw),
      myRole: member.role,
      myNickname: member.nickname,
      myNicknameEditOpen: member.nickname_edit_open === 1,
      state: {
        unreadCount: state?.unread_count ?? 0,
        readReceiptsEnabled: (state?.read_receipts_enabled ?? 1) === 1,
        typingIndicatorEnabled: (state?.typing_indicator_enabled ?? 1) === 1,
        isMuted: (state?.is_muted ?? 0) === 1,
        isRestricted: (state?.is_restricted ?? 0) === 1,
        isBlocked: (state?.is_blocked ?? 0) === 1,
        lastReadAt: state?.last_read_at ?? null,
        peerSeenAt: state?.peer_seen_at ?? null,
      },
      memberCount: activeMembers.length,
      members: members.map((m) => {
        const display = buildCompactProfileDisplay(m.display_name, m.username ?? '');
        return {
          id: m.id,
          profileId: m.profile_id,
          username: m.username ?? '',
          name: m.display_name ?? null,
          title: display.title,
          subtitle: display.subtitle,
          avatarUrl: m.avatar_url ?? null,
          role: m.role,
          status: m.status,
          nickname: m.nickname,
          nicknameEditOpen: m.nickname_edit_open === 1,
          isFollowing: m.is_following === 1,
          joinedAt: m.joined_at,
        };
      }),
      lastMessageAt: group.last_message_at,
      createdAt: group.created_at,
      updatedAt: group.updated_at,
    };
  }

  async updateGroup(rawGroupId: string, profileId: string, input: UpdateGroupInput) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [group, member, settingsRaw] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, profileId),
      this.repo.getSettingsRaw(groupId),
    ]);
    if (!group || !member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    const settings = parseGroupSettings(settingsRaw);
    if (!hasRoleAtLeast(member.role, settings.whoCanEditInfo)) {
      throw new AppError('FORBIDDEN', 'Insufficient role to update group info', 403);
    }
    const nowSec = this.clock.nowSeconds();
    await this.repo.updateGroup({
      groupId,
      name: input.name,
      description: input.description,
      avatarUrl: input.avatarUrl,
      requireApproval: input.requireApproval,
      disappearingTimer: input.disappearingTimer,
      nowSec,
    });
    await this.broadcastToGroupRoom(groupId, [
      { type: 'group_updated', groupId, changedBy: profileId },
    ]);
    return this.getGroupDetail(groupId, profileId);
  }

  async updateSettings(rawGroupId: string, profileId: string, input: UpdateGroupSettingsInput) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    if (!hasRoleAtLeast(member.role, 'admin')) {
      throw new AppError('FORBIDDEN', 'Only admins can update group settings', 403);
    }
    const current = parseGroupSettings(await this.repo.getSettingsRaw(groupId));
    const next = {
      inviteEnabled: input.inviteEnabled ?? current.inviteEnabled,
      whoCanAddMembers: input.whoCanAddMembers ?? current.whoCanAddMembers,
      whoCanEditInfo: input.whoCanEditInfo ?? current.whoCanEditInfo,
    };
    await this.repo.saveSettingsRaw(groupId, JSON.stringify(next), this.clock.nowSeconds());
    return { groupId, settings: next };
  }

  async resetInviteLink(rawGroupId: string, profileId: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    if (!hasRoleAtLeast(member.role, 'staff')) {
      throw new AppError('FORBIDDEN', 'Only admins or staff can reset the invite link', 403);
    }
    const inviteCode = uuidToBase62(generateId());
    await this.repo.updateGroup({
      groupId,
      inviteCode,
      nowSec: this.clock.nowSeconds(),
    });
    return { groupId, inviteCode, inviteUrl: this.inviteUrl(inviteCode) };
  }

  async getInvitePreview(inviteCode: string, viewerProfileId: string | null) {
    const group = await this.repo.findGroupByInviteCode(inviteCode.trim());
    if (!group) throw new AppError('INVITE_NOT_FOUND', 'Invite link not found or expired', 404);
    const settings = parseGroupSettings(await this.repo.getSettingsRaw(group.id));
    if (!settings.inviteEnabled) {
      throw new AppError('INVITE_DISABLED', 'Invite link is disabled for this group', 403);
    }
    const [memberCount, followedCount, viewerMember] = await Promise.all([
      this.repo.countActiveMembers(group.id),
      viewerProfileId ? this.repo.countFollowedActiveMembers(group.id, viewerProfileId) : Promise.resolve(0),
      viewerProfileId ? this.repo.findMember(group.id, viewerProfileId) : Promise.resolve(null),
    ]);
    return {
      groupId: uuidToBase62(group.id),
      shortId: uuidToBase62(group.id),
      inviteCode: group.invite_code,
      inviteUrl: this.inviteUrl(group.invite_code),
      name: group.name,
      avatarUrl: group.avatar_url,
      description: group.description,
      memberCount,
      followedCount,
      requireApproval: group.require_approval === 1,
      isJoined: viewerMember?.status === 'active',
      isPending: viewerMember?.status === 'pending',
    };
  }

  async joinByInvite(inviteCode: string, profileId: string) {
    const group = await this.repo.findGroupByInviteCode(inviteCode.trim());
    if (!group) throw new AppError('INVITE_NOT_FOUND', 'Invite link not found or expired', 404);
    const settings = parseGroupSettings(await this.repo.getSettingsRaw(group.id));
    if (!settings.inviteEnabled) {
      throw new AppError('INVITE_DISABLED', 'Invite link is disabled for this group', 403);
    }
    const existing = await this.repo.findMember(group.id, profileId);
    if (existing?.status === 'banned') {
      throw new AppError('BANNED', 'You are banned from this group', 403);
    }
    if (existing?.status === 'active') {
      return {
        status: 'active' as GroupMemberStatus,
        groupId: uuidToBase62(group.id),
        shortId: uuidToBase62(group.id),
      };
    }
    const activeCount = await this.repo.countActiveMembers(group.id);
    if (activeCount >= this.config.maxGroupMembers) {
      throw new AppError('GROUP_FULL', `This group has reached the ${this.config.maxGroupMembers} member limit`, 409);
    }

    const nextStatus: GroupMemberStatus = group.require_approval === 1 ? 'pending' : 'active';
    const nowSec = this.clock.nowSeconds();
    await this.repo.upsertMember({
      id: existing?.id ?? generateId(),
      groupId: group.id,
      profileId,
      role: 'rookie',
      status: nextStatus,
      nowSec,
    });
    if (nextStatus === 'active') {
      await this.repo.markKeyRotationRequired(group.id, nowSec);
      await this.broadcastToGroupRoom(group.id, [
        { type: 'group_member_joined', groupId: group.id, profileId },
      ]);
    }
    return {
      status: nextStatus,
      groupId: uuidToBase62(group.id),
      shortId: uuidToBase62(group.id),
      requireApproval: group.require_approval === 1,
    };
  }

  async addMembers(rawGroupId: string, actorProfileId: string, profileIds: string[]) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [group, actor, settingsRaw] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, actorProfileId),
      this.repo.getSettingsRaw(groupId),
    ]);
    if (!group || !actor || actor.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    const settings = parseGroupSettings(settingsRaw);
    if (!hasRoleAtLeast(actor.role, settings.whoCanAddMembers)) {
      throw new AppError('FORBIDDEN', 'Insufficient role to add members', 403);
    }
    const currentCount = await this.repo.countActiveMembers(groupId);
    const unique = [...new Set(profileIds)];
    if (currentCount + unique.length > this.config.maxGroupMembers) {
      throw new AppError('MAX_MEMBERS_EXCEEDED', `Group limit is ${this.config.maxGroupMembers} members`, 400);
    }
    const nowSec = this.clock.nowSeconds();
    let added = 0;
    for (const pid of unique) {
      const existing = await this.repo.findMember(groupId, pid);
      if (existing?.status === 'banned' || existing?.status === 'active') continue;
      await this.repo.upsertMember({
        id: existing?.id ?? generateId(),
        groupId,
        profileId: pid,
        role: 'rookie',
        status: 'active',
        nowSec,
      });
      added += 1;
    }
    if (added > 0) {
      await this.repo.markKeyRotationRequired(groupId, nowSec);
      await this.broadcastToGroupRoom(groupId, [
        { type: 'group_member_joined', groupId, profileIds: unique },
      ]);
    }
    return { added };
  }

  async removeOrLeaveMember(rawGroupId: string, actorProfileId: string, targetProfileId: string, ban = false) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [group, actor, target] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, actorProfileId),
      this.repo.findMember(groupId, targetProfileId),
    ]);
    if (!group || !actor || actor.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    if (!target) {
      throw new AppError('MEMBER_NOT_FOUND', 'Member not found', 404);
    }
    const isSelf = actorProfileId === targetProfileId;
    if (!isSelf && !hasRoleAtLeast(actor.role, 'staff')) {
      throw new AppError('FORBIDDEN', 'Insufficient role to remove member', 403);
    }
    if (!isSelf && target.profile_id === group.owner_profile_id) {
      throw new AppError('FORBIDDEN', 'Cannot remove the group owner', 403);
    }
    const nowSec = this.clock.nowSeconds();
    if (ban && !isSelf) {
      await this.repo.updateMemberStatus(groupId, targetProfileId, 'banned');
    } else {
      await this.repo.removeMember(groupId, targetProfileId);
    }
    await this.repo.markKeyRotationRequired(groupId, nowSec);
    await this.broadcastToGroupRoom(groupId, [
      { type: 'group_member_left', groupId, profileId: targetProfileId, banned: ban && !isSelf },
    ]);
    return { ok: true, banned: ban && !isSelf };
  }

  async updateMemberRole(rawGroupId: string, actorProfileId: string, targetProfileId: string, role: GroupRole) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [actor, target] = await Promise.all([
      this.repo.findMember(groupId, actorProfileId),
      this.repo.findMember(groupId, targetProfileId),
    ]);
    if (!actor || actor.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    if (!hasRoleAtLeast(actor.role, 'admin')) {
      throw new AppError('FORBIDDEN', 'Only admins can change member roles', 403);
    }
    if (!target || target.status !== 'active') {
      throw new AppError('MEMBER_NOT_FOUND', 'Member not found', 404);
    }
    await this.repo.updateMemberRole(groupId, targetProfileId, role);
    return { groupId, profileId: targetProfileId, role };
  }

  async updateMemberStatus(rawGroupId: string, actorProfileId: string, targetProfileId: string, status: 'active' | 'rejected' | 'banned') {
    const groupId = this.resolveGroupId(rawGroupId);
    const [actor, target] = await Promise.all([
      this.repo.findMember(groupId, actorProfileId),
      this.repo.findMember(groupId, targetProfileId),
    ]);
    if (!actor || actor.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    if (!hasRoleAtLeast(actor.role, 'staff')) {
      throw new AppError('FORBIDDEN', 'Insufficient role to update member status', 403);
    }
    if (!target) throw new AppError('MEMBER_NOT_FOUND', 'Member not found', 404);
    await this.repo.updateMemberStatus(groupId, targetProfileId, status);
    const nowSec = this.clock.nowSeconds();
    if (status === 'active' || status === 'banned') {
      await this.repo.markKeyRotationRequired(groupId, nowSec);
    }
    return { groupId, profileId: targetProfileId, status };
  }

  async updateNickname(rawGroupId: string, actorProfileId: string, targetProfileId: string, nickname: string | null) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [actor, target] = await Promise.all([
      this.repo.findMember(groupId, actorProfileId),
      this.repo.findMember(groupId, targetProfileId),
    ]);
    if (!actor || actor.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    if (!target || target.status !== 'active') throw new AppError('MEMBER_NOT_FOUND', 'Member not found', 404);
    const isSelf = actorProfileId === targetProfileId;
    if (!isSelf && target.nickname_edit_open === 0 && !hasRoleAtLeast(actor.role, 'admin')) {
      throw new AppError('FORBIDDEN', 'Only this member can edit their nickname', 403);
    }
    const clean = nickname?.trim() || null;
    if (clean && clean.length > 32) {
      throw new AppError('INVALID_NICKNAME', 'Nickname must be 32 characters or fewer', 400);
    }
    await this.repo.updateNickname(groupId, targetProfileId, clean);
    await this.broadcastToGroupRoom(groupId, [
      { type: 'group_nickname_updated', groupId, profileId: targetProfileId, nickname: clean },
    ]);
    return { groupId, profileId: targetProfileId, nickname: clean };
  }

  async updateNicknamePermission(rawGroupId: string, profileId: string, open: boolean) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    await this.repo.updateNicknamePermission(groupId, profileId, open);
    return { groupId, profileId, nicknameEditOpen: open };
  }

  async updateUserState(rawGroupId: string, profileId: string, input: {
    readReceiptsEnabled?: boolean;
    typingIndicatorEnabled?: boolean;
    isMuted?: boolean;
    isRestricted?: boolean;
    isBlocked?: boolean;
  }) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    await this.repo.upsertUserState({
      groupId,
      profileId,
      ...input,
      nowSec: this.clock.nowSeconds(),
    });
    await this.broadcastToGroupRoom(groupId, [
      { type: 'group_state_updated', groupId, profileId },
    ]);
    const state = await this.repo.getUserState(groupId, profileId);
    return {
      groupId,
      readReceiptsEnabled: (state?.read_receipts_enabled ?? 1) === 1,
      typingIndicatorEnabled: (state?.typing_indicator_enabled ?? 1) === 1,
      isMuted: (state?.is_muted ?? 0) === 1,
      isRestricted: (state?.is_restricted ?? 0) === 1,
      isBlocked: (state?.is_blocked ?? 0) === 1,
    };
  }

  async listDeviceKeys(rawGroupId: string, profileId: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    const identities = await this.repo.listActiveDeviceIdsForGroup(groupId);
    const recipients = identities.map((identity) => ({
      recipientUserId: identity.userId,
      profileId: identity.profileId,
      identityPublicKey: identity.identityPublicKey,
      vaultId: identity.vaultId,
    }));
    return { groupId, devices: recipients };
  }

  async listKeyEpochs(rawGroupId: string, profileId: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [group, member] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, profileId),
    ]);
    if (!group || !member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    const epochs = await this.repo.listEpochs(groupId);
    return {
      groupId,
      currentEpoch: group.key_epoch,
      keyRotationRequired: group.key_rotation_required === 1,
      epochs,
    };
  }

  async publishEpoch(params: {
    rawGroupId: string;
    profileId: string;
    senderDeviceId: number;
    epoch: number;
    vaultId?: string | null;
    envelopes: GroupKeyEnvelopeInput[];
  }) {
    const groupId = this.resolveGroupId(params.rawGroupId);
    const [group, member] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, params.profileId),
    ]);
    if (!group || !member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    if (params.epoch !== group.key_epoch + 1) {
      throw new AppError('epoch_conflict', 'epoch_conflict', 409, {
        legacyBody: { error: 'epoch_conflict', currentEpoch: group.key_epoch },
      });
    }
    const [activeUsers, identities] = await Promise.all([
      this.repo.listActiveUserIdsForGroup(groupId),
      this.repo.listActiveDeviceIdsForGroup(groupId),
    ]);
    const allowed = new Set(activeUsers);
    if (identities.length !== activeUsers.length) {
      throw new AppError(
        'group_member_key_vault_required',
        'Every group member must initialize a Key Vault identity',
        409,
      );
    }
    const uniqueEnvelopes = new Map<string, GroupKeyEnvelopeInput>();
    for (const env of params.envelopes) {
      if (!allowed.has(env.recipientUserId)) {
        throw new AppError('unknown_user', 'unknown_user', 400);
      }
      if (!uniqueEnvelopes.has(env.recipientUserId)) {
        uniqueEnvelopes.set(env.recipientUserId, env);
      }
    }
    const envelopes = [...uniqueEnvelopes.values()];
    if (envelopes.length !== allowed.size) {
      throw new AppError('missing_user_envelopes', 'Every group member needs an envelope', 409);
    }
    const ok = await this.repo.publishEpoch({
      groupId,
      expectedEpoch: group.key_epoch,
      newEpoch: params.epoch,
      senderDeviceId: params.senderDeviceId,
      vaultId: params.vaultId ?? null,
      envelopes: envelopes.map((e) => ({ ...e, id: generateId() })),
      nowSec: this.clock.nowSeconds(),
    });
    if (!ok) {
      throw new AppError('epoch_conflict', 'epoch_conflict', 409);
    }
    await this.broadcastToGroupRoom(groupId, [
      { type: 'group_key_epoch', groupId, epoch: params.epoch },
    ]);
    return { groupId, epoch: params.epoch, envelopes: envelopes.length };
  }

  async listEnvelopes(
    rawGroupId: string,
    profileId: string,
    userId: string,
    epoch: number | null,
  ) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [group, member] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, profileId),
    ]);
    if (!group || !member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    const envelopes = await this.repo.listEnvelopesForUser(
      groupId,
      userId,
      epoch,
    );
    return { groupId, currentEpoch: group.key_epoch, envelopes };
  }

  async listMessages(rawGroupId: string, profileId: string, limit: number, before?: string | null) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    let beforeCreatedAt: number | null = null;
    let beforeId: string | null = null;
    if (before) {
      const cursor = await this.repo.findMessage(groupId, before);
      if (cursor) {
        beforeCreatedAt = cursor.created_at;
        beforeId = cursor.id;
      }
    }
    const rows = await this.repo.listMessages({
      groupId,
      profileId,
      nowSec: this.clock.nowSeconds(),
      beforeCreatedAt,
      beforeId,
      limit,
    });
    return rows.map(rowToGroupMessageResponse);
  }

  async sendMessage(params: {
    rawGroupId: string;
    profileId: string;
    deviceId: number | null;
    input: GroupMessageInput;
  }) {
    const groupId = this.resolveGroupId(params.rawGroupId);
    if (params.deviceId == null) {
      throw new AppError('DEVICE_REQUIRED', 'Active device required', 403);
    }
    const [group, member] = await Promise.all([
      this.repo.findGroupById(groupId),
      this.repo.findMember(groupId, params.profileId),
    ]);
    if (!group || !member || member.status !== 'active') {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }
    const envCheck = validateChatEnvelope(params.input as unknown as Record<string, unknown>);
    if (!envCheck.ok) {
      throw new AppError('INVALID_ENVELOPE', envCheck.error, 400);
    }
    if (group.key_rotation_required === 1) {
      throw new AppError('key_rotation_required', 'key_rotation_required', 409);
    }
    if (params.input.keyEpoch !== group.key_epoch || group.key_epoch < 1) {
      throw new AppError('key_epoch_conflict', 'key_epoch_conflict', 409, {
        legacyBody: { error: 'key_epoch_conflict', currentEpoch: group.key_epoch },
      });
    }
    const nowSec = this.clock.nowSeconds();
    await this.repo.insertMessageBatch({
      id: params.input.id,
      groupId,
      senderProfileId: params.profileId,
      senderDeviceId: params.deviceId,
      replyToId: params.input.replyToId ?? null,
      effectId: params.input.effectId ?? null,
      ciphertext: params.input.ciphertext,
      nonce: params.input.nonce,
      authTag: params.input.authTag,
      keyEpoch: params.input.keyEpoch,
      isForwarded: params.input.isForwarded === true,
      nowSec,
      expiresAt: group.disappearing_timer > 0 ? nowSec + group.disappearing_timer : null,
    });
    const event = {
      type: 'group_new_message',
      messageId: params.input.id,
      groupId,
      senderId: params.profileId,
      senderDeviceId: params.deviceId,
      encryptionVersion: 2,
      ciphertext: params.input.ciphertext,
      nonce: params.input.nonce,
      authTag: params.input.authTag,
      keyEpoch: params.input.keyEpoch,
      messageType: params.input.messageType ?? 'signal',
      replyToId: params.input.replyToId ?? null,
      effectId: params.input.effectId ?? null,
      isForwarded: params.input.isForwarded === true,
      isPinned: false,
      createdAt: nowSec,
    };
    await this.broadcastToGroupRoom(groupId, [event]);
    return {
      ...event,
      id: params.input.id,
      isSentByMe: true,
    };
  }

  async editMessage(rawGroupId: string, messageId: string, profileId: string, input: {
    ciphertext: string;
    nonce: string;
    authTag: string;
    keyEpoch: number;
  }) {
    const groupId = this.resolveGroupId(rawGroupId);
    const msg = await this.repo.findMessage(groupId, messageId);
    if (!msg) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);
    if (msg.sender_profile_id !== profileId) {
      throw new AppError('FORBIDDEN', 'Only the sender can edit', 403);
    }
    const nowSec = this.clock.nowSeconds();
    if (nowSec - msg.created_at >= 15 * 60) {
      throw new AppError('EDIT_EXPIRED', 'Message edit window has expired', 409);
    }
    if (msg.v2_content) {
      throw new AppError('EDIT_LIMIT_REACHED', 'A message can be edited at most twice', 409);
    }
    await this.repo.updateMessageEnvelope({
      groupId,
      messageId,
      senderProfileId: profileId,
      version: msg.v1_content ? 2 : 1,
      updatedAt: nowSec,
      ...input,
    });
    await this.broadcastToGroupRoom(groupId, [
      {
        type: 'group_message_edited',
        groupId,
        messageId,
        encryptionVersion: 2,
        ...input,
        editedAt: nowSec,
      },
    ]);
    return { id: messageId, groupId, ...input, editedAt: nowSec };
  }

  async deleteMessage(rawGroupId: string, messageId: string, profileId: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [member, msg] = await Promise.all([
      this.repo.findMember(groupId, profileId),
      this.repo.findMessage(groupId, messageId),
    ]);
    if (!member || member.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    if (!msg) throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);
    if (msg.sender_profile_id !== profileId && !hasRoleAtLeast(member.role, 'staff')) {
      throw new AppError('FORBIDDEN', 'Not allowed to delete this message', 403);
    }
    await this.repo.deleteMessage(groupId, messageId);
    await this.broadcastToGroupRoom(groupId, [
      { type: 'group_message_deleted', groupId, messageId },
    ]);
    return { deleted: true };
  }

  async toggleReaction(rawGroupId: string, messageId: string, profileId: string, emoji: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const member = await this.repo.findMember(groupId, profileId);
    if (!member || member.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    const result = await this.repo.toggleReaction({
      reactionId: generateId(),
      messageId,
      profileId,
      emoji,
      nowSec: this.clock.nowSeconds(),
    });
    await this.broadcastToGroupRoom(groupId, [
      {
        type: 'group_message_reaction',
        groupId,
        messageId,
        userId: profileId,
        emoji: result.reacted ? emoji : null,
        reaction: result.reaction,
      },
    ]);
    return { success: true, ...result };
  }

  async markRead(rawGroupId: string, profileId: string) {
    const groupId = this.resolveGroupId(rawGroupId);
    const [member, state] = await Promise.all([
      this.repo.findMember(groupId, profileId),
      this.repo.getUserState(groupId, profileId),
    ]);
    if (!member || member.status !== 'active') throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    const readReceiptsEnabled = (state?.read_receipts_enabled ?? 1) === 1;
    const nowSec = this.clock.nowSeconds();
    await this.repo.markRead(groupId, profileId, readReceiptsEnabled, nowSec);
    if (readReceiptsEnabled) {
      await this.broadcastToGroupRoom(groupId, [
        { type: 'group_messages_read', groupId, readBy: profileId, readAt: nowSec },
      ]);
    }
    return { read: true, readReceiptsEnabled, readAt: readReceiptsEnabled ? nowSec : state?.last_read_at ?? null };
  }

  async suggestProfiles(profileId: string, query: string) {
    const mutuals = await this.repo.listMutualFriends(profileId, query, 10);
    const remaining = Math.max(0, 10 - mutuals.length);
    const extras =
      query.trim().length > 0 && remaining > 0
        ? await this.repo.listPublicNonFriends(
            profileId,
            query,
            mutuals.map((m) => m.id),
            remaining,
          )
        : [];
    return [...mutuals, ...extras].slice(0, 10).map((p) => ({
      id: p.id,
      username: p.username,
      name: p.name,
      avatarUrl: p.avatar_url,
      isMutual: p.is_mutual === 1,
    }));
  }
}
