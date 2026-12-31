import { AppError } from '../../core/app-error.js';
import { resolveIdOrShortId, uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import type { PushNotification } from '../../ports/push.port.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type { IceServersResult, TurnPort } from '../../ports/turn.port.js';
import type { NotifyCallInput, NotifyCallOutputDto } from './calls.dto.js';
import type { CallsRepository } from './calls.repository.interface.js';

export interface CallsPushDispatcher {
  sendDataOnlyPushToUser(userId: string, data: Record<string, string>): Promise<void>;
  sendWebPushToUser(userId: string, notification: PushNotification): Promise<void>;
}

export class CallsService {
  constructor(
    private readonly callsRepo: CallsRepository,
    private readonly turnPort: TurnPort,
    private readonly realtime: RealtimePort,
    private readonly pushDispatcher: CallsPushDispatcher,
    private readonly clock: Clock,
    private readonly callRoomNamespace?: DurableObjectNamespace,
  ) {}

  getIceServers(): Promise<IceServersResult> {
    return this.turnPort.getIceServers();
  }

  private getCallRoomStub(callId: string): DurableObjectStub {
    if (!this.callRoomNamespace) {
      throw new AppError('CALL_ROOM_UNAVAILABLE', 'Call room service unavailable', 503);
    }
    const id = this.callRoomNamespace.idFromName(callId);
    return this.callRoomNamespace.get(id);
  }

  async startOrJoinCall(input: {
    userId: string;
    profileId: string;
    chatId: string;
    originType: 'chat' | 'group';
    mode: 'audio' | 'video';
    callId?: string;
  }): Promise<{
    callId: string;
    shortCallId: string;
    canonicalCallId: string;
    originChatId: string;
    originType: 'chat' | 'group';
    mode: 'audio' | 'video';
    isGroupCall: boolean;
    participantCount: number;
    startedAt: number;
    joinedExisting: boolean;
  }> {
    const resolvedChatId = resolveIdOrShortId(input.chatId) ?? input.chatId;
    if (input.originType === 'chat') {
      const chat = await this.callsRepo.findChat(resolvedChatId);
      if (
        !chat ||
        (chat.profileAId !== input.profileId &&
          chat.profileBId !== input.profileId)
      ) {
        throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
      }
    } else if (!(await this.callsRepo.isGroupMember(resolvedChatId, input.profileId))) {
      throw new AppError('GROUP_NOT_FOUND', 'Group not found', 404);
    }

    const existing =
      input.originType === 'group'
        ? await this.callsRepo.findGroupActiveCall(resolvedChatId)
        : await this.callsRepo.findChatActiveCall(resolvedChatId);
    if (!existing) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }

    if (existing.activeCallId) {
      if (existing.activeCallParticipantCount >= 8) {
        throw new AppError('call_full', 'Call is full (maximum 8 participants)', 409);
      }
      if (this.callRoomNamespace) {
        await this.getCallRoomStub(existing.activeCallId).fetch('https://internal/init', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            callId: existing.activeCallId,
            originChatId: resolvedChatId,
            originType: input.originType,
            mode: existing.activeCallMode ?? input.mode,
            isGroupCall: existing.activeCallIsGroup,
            startedAt: existing.activeCallStartedAt ?? this.clock.nowSeconds(),
            createdByProfileId: input.profileId,
          }),
        });
      }
      const shortCallId = uuidToBase62(existing.activeCallId);
      const shortOriginChatId = uuidToBase62(resolvedChatId);
      return {
        callId: shortCallId,
        shortCallId,
        canonicalCallId: existing.activeCallId,
        originChatId: shortOriginChatId,
        originType: input.originType,
        mode: existing.activeCallMode ?? input.mode,
        isGroupCall: existing.activeCallIsGroup,
        participantCount: existing.activeCallParticipantCount,
        startedAt: existing.activeCallStartedAt ?? this.clock.nowSeconds(),
        joinedExisting: true,
      };
    }

    const callId = input.callId
      ? (resolveIdOrShortId(input.callId) ?? input.callId)
      : crypto.randomUUID();
    const startedAt = this.clock.nowSeconds();
    const isGroupCall = input.originType === 'group';
    await this.callsRepo.insertCall({
      callId,
      originChatId: resolvedChatId,
      originType: input.originType,
      createdByProfileId: input.profileId,
      mode: input.mode,
      isGroupCall,
      startedAt,
    });

    if (this.callRoomNamespace) {
      const stub = this.getCallRoomStub(callId);
      await stub.fetch('https://internal/init', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json' },
        body: JSON.stringify({
          callId,
          originChatId: resolvedChatId,
          originType: input.originType,
          mode: input.mode,
          isGroupCall,
          startedAt,
          createdByProfileId: input.profileId,
        }),
      });
    }

    const shortCallId = uuidToBase62(callId);
    const shortOriginChatId = uuidToBase62(resolvedChatId);
    return {
      callId: shortCallId,
      shortCallId,
      canonicalCallId: callId,
      originChatId: shortOriginChatId,
      originType: input.originType,
      mode: input.mode,
      isGroupCall,
      participantCount: 0,
      startedAt,
      joinedExisting: false,
    };
  }

  async getCallState(rawCallId: string): Promise<Record<string, unknown>> {
    const callId = resolveIdOrShortId(rawCallId) ?? rawCallId;
    const stub = this.getCallRoomStub(callId);
    const res = await stub.fetch('https://internal/state', { method: 'GET' });
    return (await res.json()) as Record<string, unknown>;
  }

  async inviteToCall(input: {
    userId: string;
    profileId: string;
    callId: string;
    inviteeProfileId: string;
    inviteChatId?: string;
    originChatId?: string;
    originType?: 'chat' | 'group';
    callType?: 'voice' | 'video' | 'audio';
  }): Promise<{ response: Record<string, unknown>; backgroundTask: Promise<void> }> {
    const callId = resolveIdOrShortId(input.callId) ?? input.callId;
    const inviteeProfileId =
      resolveIdOrShortId(input.inviteeProfileId) ?? input.inviteeProfileId;
    const { sender, peer } = await this.callsRepo.findParticipantStates(
      input.profileId,
      inviteeProfileId,
    );
    if (!peer || sender?.deactivatedAt != null || peer.deactivatedAt != null) {
      throw new AppError('ACCOUNT_UNAVAILABLE', 'Account unavailable', 403);
    }
    const blocked = await this.callsRepo.isBlockedEitherWay(input.userId, peer.userId);
    if (blocked) {
      throw new AppError('ACCOUNT_UNAVAILABLE', 'Account unavailable', 403);
    }

    const inviteChatId = input.inviteChatId
      ? (resolveIdOrShortId(input.inviteChatId) ?? input.inviteChatId)
      : ((await this.callsRepo.findOrCreateDirectChatId(input.profileId, inviteeProfileId)) ??
        '');

    const stub = this.getCallRoomStub(callId);
    const inviteBody = JSON.stringify({
      inviteeProfileId,
      inviterProfileId: input.profileId,
      inviteChatId,
    });
    let res = await stub.fetch('https://internal/invite', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: inviteBody,
    });
    if (res.status === 404) {
      const originChatId = input.originChatId
        ? (resolveIdOrShortId(input.originChatId) ?? input.originChatId)
        : inviteChatId;
      if (originChatId) {
        const originType = input.originType ?? 'chat';
        const mode: 'audio' | 'video' = input.callType === 'video' ? 'video' : 'audio';
        const startedAt = this.clock.nowSeconds();
        await this.callsRepo.insertCall({
          callId,
          originChatId,
          originType,
          createdByProfileId: input.profileId,
          mode,
          isGroupCall: true,
          startedAt,
        });
        await stub.fetch('https://internal/init', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            callId,
            originChatId,
            originType,
            mode,
            isGroupCall: true,
            startedAt,
            createdByProfileId: input.profileId,
          }),
        });
        res = await stub.fetch('https://internal/invite', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: inviteBody,
        });
      }
    }
    const data = (await res.json()) as {
      ok?: boolean;
      error?: string;
      isGroupCall?: boolean;
      participantCount?: number;
    };
    if (!res.ok) {
      throw new AppError(data.error ?? 'invite_failed', data.error ?? 'Invite failed', res.status);
    }

    const stateRes = await stub.fetch('https://internal/state', { method: 'GET' });
    const callState = (await stateRes.json()) as { mode?: 'audio' | 'video' };
    const callType: 'voice' | 'video' = callState.mode === 'video' ? 'video' : 'voice';

    const senderProfile = await this.callsRepo.findSenderProfile(input.profileId);
    const inviterUsername = senderProfile?.username ?? 'Someone';
    const inviterName = senderProfile?.name?.trim() || inviterUsername;
    const inviterAvatarUrl = senderProfile?.avatarUrl ?? '';
    const isGroupCall = data.isGroupCall === true;
    const participantCount = data.participantCount ?? 1;
    const now = this.clock.nowMs();

    const backgroundTask = (async () => {
      const relayPayload = {
        type: 'call_signal' as const,
        signalType: 'call_invite',
        callId,
        chatId: inviteChatId,
        callType,
        isGroupCall,
        participantCount,
        senderProfileId: input.profileId,
        senderUserId: input.userId,
        inviterProfileId: input.profileId,
        callerUsername: inviterUsername,
        callerDisplayName: inviterName,
        callerAvatarUrl: inviterAvatarUrl,
        ts: now,
      };
      if (inviteChatId) {
        try {
          await this.realtime.broadcastToRoom(inviteChatId, [relayPayload]);
        } catch {
          // Best effort room relay.
        }
      }
      try {
        await this.realtime.notifyInboxes([peer.userId], () => [relayPayload]);
      } catch {
        // Best effort inbox relay.
      }
      const pushData: Record<string, string> = {
        type: 'call_invite',
        callId,
        chatId: inviteChatId,
        callType,
        isGroupCall: isGroupCall ? '1' : '0',
        participantCount: String(participantCount),
        inviterProfileId: input.profileId,
        callerProfileId: input.profileId,
        callerUsername: inviterUsername,
        callerDisplayName: inviterName,
        callerAvatarUrl: inviterAvatarUrl,
        ts: String(now),
      };
      await this.pushDispatcher.sendDataOnlyPushToUser(peer.userId, pushData);
      await this.pushDispatcher.sendWebPushToUser(peer.userId, {
        title: isGroupCall
          ? `${inviterName} invited you to a group call`
          : `${inviterUsername} is calling`,
        body: isGroupCall
          ? `${participantCount} participants joined`
          : callType === 'video'
            ? 'Incoming video call'
            : 'Incoming audio call',
        tag: `call:${callId}`,
        data: pushData,
      });
    })();

    return {
      response: {
        ok: true,
        callId,
        inviteeProfileId: input.inviteeProfileId,
        isGroupCall,
        participantCount,
      },
      backgroundTask,
    };
  }

  async cancelInvite(input: {
    userId: string;
    profileId: string;
    callId: string;
    inviteeProfileId: string;
    inviteChatId?: string;
  }): Promise<{ response: Record<string, unknown>; backgroundTask: Promise<void> }> {
    const callId = resolveIdOrShortId(input.callId) ?? input.callId;
    const inviteeProfileId =
      resolveIdOrShortId(input.inviteeProfileId) ?? input.inviteeProfileId;
    const stub = this.getCallRoomStub(callId);
    await stub.fetch('https://internal/cancel-invite', {
      method: 'POST',
      headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ inviteeProfileId }),
    });

    const userMap = await this.callsRepo.findProfileUserIds([inviteeProfileId]);
    const inviteeUserId = userMap.get(inviteeProfileId) ?? null;
    const inviteChatId = input.inviteChatId
      ? (resolveIdOrShortId(input.inviteChatId) ?? input.inviteChatId)
      : ((await this.callsRepo.findOrCreateDirectChatId(input.profileId, inviteeProfileId)) ??
        '');
    const now = this.clock.nowMs();

    const backgroundTask = (async () => {
      if (!inviteeUserId) return;
      const relayPayload = {
        type: 'call_signal' as const,
        signalType: 'call_cancel',
        callId,
        chatId: inviteChatId,
        senderProfileId: input.profileId,
        reason: 'cancelled_by_inviter',
        ts: now,
      };
      if (inviteChatId) {
        try {
          await this.realtime.broadcastToRoom(inviteChatId, [relayPayload]);
        } catch {
          // Best effort room relay.
        }
      }
      try {
        await this.realtime.notifyInboxes([inviteeUserId], () => [relayPayload]);
      } catch {
        // Best effort inbox relay.
      }
      await this.pushDispatcher.sendDataOnlyPushToUser(inviteeUserId, {
        type: 'call_cancel',
        callId,
        chatId: inviteChatId,
        callerProfileId: input.profileId,
        reason: 'cancelled_by_inviter',
        ts: String(now),
      });
    })();

    return {
      response: { ok: true, callId, inviteeProfileId: input.inviteeProfileId },
      backgroundTask,
    };
  }

  async notifyCall(input: NotifyCallInput): Promise<{
    response: NotifyCallOutputDto;
    backgroundTask: Promise<void>;
  }> {
    const resolvedChatId = resolveIdOrShortId(input.chatId) ?? input.chatId;
    const resolvedCallId = resolveIdOrShortId(input.callId) ?? input.callId;
    const chatRow = await this.callsRepo.findChat(resolvedChatId);
    if (!chatRow) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }

    const isMember =
      chatRow.profileAId === input.profileId || chatRow.profileBId === input.profileId;
    if (!isMember) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }

    const peerProfileId =
      chatRow.profileAId === input.profileId ? chatRow.profileBId : chatRow.profileAId;

    if (input.event === 'call_invite') {
      const { sender, peer } = await this.callsRepo.findParticipantStates(
        input.profileId,
        peerProfileId,
      );
      if (!peer || sender?.deactivatedAt != null || peer.deactivatedAt != null) {
        throw new AppError('ACCOUNT_UNAVAILABLE', 'Account unavailable', 403);
      }
      const blocked = await this.callsRepo.isBlockedEitherWay(input.userId, peer.userId);
      if (blocked) {
        throw new AppError('ACCOUNT_UNAVAILABLE', 'Account unavailable', 403);
      }
      const callRoom = await this.getCallRoomStub(resolvedCallId).fetch(
        'https://internal/ring',
        {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify({
            inviteeProfileId: peerProfileId,
            inviterProfileId: input.profileId,
            inviteChatId: resolvedChatId,
          }),
        },
      );
      if (!callRoom.ok) {
        const error = (await callRoom.json()) as { error?: string };
        throw new AppError(
          error.error ?? 'call_invite_failed',
          error.error ?? 'Could not invite caller',
          callRoom.status,
        );
      }
    }

    const senderProfile = await this.callsRepo.findSenderProfile(input.profileId);
    const callerUsername = senderProfile?.username ?? 'Someone';
    const callerDisplayName =
      senderProfile?.name && senderProfile.name.trim().length > 0
        ? senderProfile.name.trim()
        : callerUsername;
    const callerAvatarUrl = senderProfile?.avatarUrl ?? '';

    const userMap = await this.callsRepo.findProfileUserIds([input.profileId, peerProfileId]);
    const peerUserId = userMap.get(peerProfileId) ?? null;

    const now = this.clock.nowMs();
    const callType = input.callType ?? 'voice';
    const relayPayload = {
      type: 'call_signal' as const,
      signalType: input.event,
      callId: resolvedCallId,
      chatId: resolvedChatId,
      callType,
      isGroupCall: input.isGroupCall ?? false,
      participantCount: input.participantCount ?? 0,
      senderProfileId: input.profileId,
      senderUserId: input.userId,
      inviterProfileId: input.profileId,
      callerUsername,
      callerDisplayName,
      callerAvatarUrl,
      reason: input.reason ?? '',
      sdp: input.sdp ?? '',
      sdpType: input.sdpType ?? '',
      ts: now,
    };

    const backgroundTask = (async () => {
      let roomDelivered = 0;
      try {
        const res = await this.realtime.broadcastToRoom(resolvedChatId, [relayPayload]);
        roomDelivered = res.ok ? res.delivered : 0;
      } catch {
        roomDelivered = 0;
      }

      if (peerUserId) {
        try {
          await this.realtime.notifyInboxes([peerUserId], () => [relayPayload]);
        } catch {
          // Best effort inbox relay.
        }

        const shouldPush =
          input.event === 'call_invite' ||
          input.event === 'call_cancel' ||
          input.event === 'call_decline' ||
          input.event === 'call_end' ||
          roomDelivered === 0;

        if (shouldPush) {
          const pushData: Record<string, string> = {
            type: input.event,
            callId: resolvedCallId,
            chatId: resolvedChatId,
            callType,
            isGroupCall: input.isGroupCall ? '1' : '0',
            participantCount: String(input.participantCount ?? 0),
            callerProfileId: input.profileId,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            reason: input.reason ?? '',
            ts: String(now),
          };
          await this.pushDispatcher.sendDataOnlyPushToUser(peerUserId, pushData);
          await this.pushDispatcher.sendWebPushToUser(peerUserId, {
            title: `${callerUsername} is calling`,
            body: callType === 'video' ? 'Incoming video call' : 'Incoming voice call',
            tag: `call:${resolvedCallId}`,
            data: pushData,
          });
        }
      }
    })();

    const shortCallId = uuidToBase62(resolvedCallId);
    const shortChatId = uuidToBase62(resolvedChatId);
    return {
      response: {
        ok: true,
        callId: shortCallId,
        chatId: shortChatId,
        event: input.event,
        ts: now,
      },
      backgroundTask,
    };
  }
}
