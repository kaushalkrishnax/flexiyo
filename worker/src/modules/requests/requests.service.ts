import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type { CreateMessageRequestInput, RespondRequestInput } from './requests.dto.js';
import type { RequestsRepository } from './requests.repository.interface.js';
import type { IncomingRequestItem, RequestType } from './requests.types.js';

export interface RequestPushDispatcher {
  sendRequestPush(params: {
    senderProfileId: string;
    receiverProfileId: string;
    requestId: string;
    requestType: 'follow' | 'message';
  }): Promise<void>;
}

export class RequestsService {
  constructor(
    private readonly requestsRepo: RequestsRepository,
    private readonly realtime: RealtimePort,
    private readonly pushDispatcher: RequestPushDispatcher,
    private readonly clock: Clock,
  ) {}

  async listIncoming(
    myProfileId: string,
    myUserId: string,
    filterType: RequestType | null,
  ): Promise<{ requests: IncomingRequestItem[] }> {
    const requests = await this.requestsRepo.listIncoming(myProfileId, myUserId, filterType);
    return { requests };
  }

  async createMessageRequest(
    input: CreateMessageRequestInput,
  ): Promise<{ status: 200 | 201; body: { requested: true; requestId: string } }> {
    if (input.receiverProfileId === input.myProfileId) {
      throw new AppError('SELF_REQUEST', 'Cannot send a message request to yourself', 400);
    }

    const receiver = await this.requestsRepo.findReceiverProfile(input.receiverProfileId);
    if (!receiver) {
      throw new AppError('RECEIVER_NOT_FOUND', 'Recipient profile not found', 404);
    }

    const blocked = await this.requestsRepo.isBlockedEitherWay(input.myUserId, receiver.userId);
    if (blocked) {
      throw new AppError('BLOCKED', 'Cannot message this user', 403);
    }

    const [profileA, profileB] =
      input.myProfileId < receiver.id
        ? [input.myProfileId, receiver.id]
        : [receiver.id, input.myProfileId];
    const existingChatId = await this.requestsRepo.findExistingChatId(profileA, profileB);
    if (existingChatId) {
      throw new AppError('CHAT_EXISTS', 'Chat already exists', 409, {
        legacyBody: { error: 'Chat already exists', chatId: existingChatId },
      });
    }

    if (receiver.isPrivate) {
      const follows = await this.requestsRepo.isFollowing(input.myProfileId, receiver.id);
      if (!follows) {
        throw new AppError(
          'FOLLOW_REQUIRED',
          'Follow this private account before sending a message request',
          403,
        );
      }
    }

    const existingReq = await this.requestsRepo.findExistingMessageRequest(
      input.myProfileId,
      receiver.id,
    );
    if (existingReq?.isDeclined === 1) {
      throw new AppError('REQUEST_DECLINED', 'This message request was declined', 403);
    }
    if (existingReq) {
      return { status: 200, body: { requested: true, requestId: existingReq.id } };
    }

    const requestId = generateId();
    const now = this.clock.nowSeconds();
    await this.requestsRepo.createMessageRequest({
      id: requestId,
      senderId: input.myProfileId,
      receiverId: receiver.id,
      content: input.content,
      createdAt: now,
    });

    await this.pushDispatcher.sendRequestPush({
      senderProfileId: input.myProfileId,
      receiverProfileId: receiver.id,
      requestId,
      requestType: 'message',
    });

    return { status: 201, body: { requested: true, requestId } };
  }

  async respondToRequest(input: RespondRequestInput): Promise<Record<string, unknown>> {
    const reqRow = await this.requestsRepo.findPendingForReceiver(
      input.requestId,
      input.myProfileId,
    );
    if (!reqRow) {
      throw new AppError('REQUEST_NOT_FOUND', 'Request not found', 404);
    }

    if (reqRow.type === 'follow') {
      if (input.action === 'accept') {
        await this.requestsRepo.acceptFollowRequest(
          reqRow.id,
          reqRow.senderId,
          reqRow.receiverId,
        );
        return { accepted: true, type: 'follow' };
      }
      await this.requestsRepo.deleteRequest(reqRow.id);
      return { declined: true, type: 'follow' };
    }

    if (input.action === 'decline') {
      await this.requestsRepo.declineMessageRequest(reqRow.id);
      return { declined: true, type: 'message' };
    }

    const [profileA, profileB] =
      reqRow.senderId < reqRow.receiverId
        ? [reqRow.senderId, reqRow.receiverId]
        : [reqRow.receiverId, reqRow.senderId];
    const chatId = generateId();
    const now = this.clock.nowSeconds();

    await this.requestsRepo.acceptMessageRequest({
      requestId: reqRow.id,
      chatId,
      profileA,
      profileB,
      initiatedByProfileId: reqRow.senderId,
      nowSec: now,
    });

    try {
      const profiles = await this.requestsRepo.findParticipantProfiles([
        reqRow.senderId,
        reqRow.receiverId,
      ]);
      const byId = new Map(profiles.map((p) => [p.id, p]));
      const senderProf = byId.get(reqRow.senderId);
      const receiverProf = byId.get(reqRow.receiverId);
      const senderUserId = senderProf?.userId;
      const receiverUserId = receiverProf?.userId;
      const recipients = [
        ...new Set([senderUserId, receiverUserId].filter((v): v is string => Boolean(v))),
      ];
      await this.realtime.notifyInboxes(recipients, (targetUserId) => {
        const peer = targetUserId === receiverUserId ? senderProf : receiverProf;
        if (!peer) return [];
        return [
          {
            type: 'chat_upsert',
            chat: {
              id: chatId,
              conversant: {
                id: peer.id,
                profile_id: peer.id,
                username: peer.username,
                name: peer.name ?? null,
                avatar_url: peer.avatarUrl ?? null,
              },
              disappearingTimer: 0,
              initiatedById: reqRow.senderId,
              lastMessageAt: null,
              lastMessagePreview: reqRow.content ?? null,
              unreadCount: 0,
              createdAt: now,
              isPinned: false,
              isMuted: false,
              isRestricted: false,
            },
          },
        ];
      });
    } catch {
      // Repairable via REST resync.
    }

    return {
      accepted: true,
      type: 'message',
      chatId,
      initialContent: reqRow.content ?? null,
    };
  }
}
