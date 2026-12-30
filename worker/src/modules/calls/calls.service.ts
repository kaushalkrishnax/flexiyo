import { AppError } from '../../core/app-error.js';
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
  ) {}

  getIceServers(): Promise<IceServersResult> {
    return this.turnPort.getIceServers();
  }

  async notifyCall(input: NotifyCallInput): Promise<{
    response: NotifyCallOutputDto;
    backgroundTask: Promise<void>;
  }> {
    const chatRow = await this.callsRepo.findChat(input.chatId);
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
      callId: input.callId,
      chatId: input.chatId,
      callType,
      senderProfileId: input.profileId,
      senderUserId: input.userId,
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
        const res = await this.realtime.broadcastToRoom(input.chatId, [relayPayload]);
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
            callId: input.callId,
            chatId: input.chatId,
            callType,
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
            tag: `call:${input.callId}`,
            data: pushData,
          });
        }
      }
    })();

    return {
      response: {
        ok: true,
        callId: input.callId,
        chatId: input.chatId,
        event: input.event,
        ts: now,
      },
      backgroundTask,
    };
  }
}
