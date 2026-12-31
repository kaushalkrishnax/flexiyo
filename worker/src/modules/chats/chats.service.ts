import { AppError } from '../../core/app-error.js';
import { uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import type { PushNotification } from '../../ports/push.port.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type { ChatsRepository } from './chats.repository.interface.js';
import { mapChatRow, type ChatListRow, type ChatScope } from './chats.types.js';

export interface ChatsPushDispatcher {
  sendPushToUser(userId: string, notification: PushNotification): Promise<void>;
}

export class ChatsService {
  constructor(
    private readonly chatsRepo: ChatsRepository,
    private readonly realtime: RealtimePort,
    private readonly pushDispatcher: ChatsPushDispatcher,
    private readonly clock: Clock,
  ) {}

  async createOrGetChat(params: {
    myUserId: string;
    myProfileId: string;
    participantProfileId?: string;
    participantId?: string;
  }) {
    const participant = await this.chatsRepo.resolveParticipantProfile(
      params.participantProfileId,
      params.participantId,
    );
    if (!participant) {
      throw new AppError('PARTICIPANT_NOT_FOUND', 'Participant profile not found', 404);
    }
    if (participant.id === params.myProfileId) {
      throw new AppError('SELF_CHAT', 'Cannot start a chat with yourself', 400);
    }

    const myUsername = await this.chatsRepo.findUsername(params.myProfileId);
    const [profileA, profileB] =
      params.myProfileId < participant.id
        ? [params.myProfileId, participant.id]
        : [participant.id, params.myProfileId];

    const existing = await this.chatsRepo.findExistingChatBetween(
      params.myProfileId,
      profileA,
      profileB,
    );
    if (existing) {
      const otherId =
        existing.profile_a_id === params.myProfileId
          ? existing.profile_b_id
          : existing.profile_a_id;
      return {
        status: 200 as const,
        body: {
          id: uuidToBase62(existing.id),
          shortId: uuidToBase62(existing.id),
          conversant: {
            id: otherId,
            profile_id: otherId,
            username: participant.username,
            name: participant.name ?? null,
            avatar_url: participant.avatar_url ?? null,
          },
          disappearingTimer: existing.disappearing_timer,
          initiatedById: existing.initiated_by_profile_id,
          lastMessageAt: existing.last_message_at,
          unreadCount: existing.unread_count ?? 0,
          createdAt: existing.created_at,
        },
      };
    }

    const isPrivate = await this.chatsRepo.isPrivateProfile(participant.id);
    const iFollowThem = await this.chatsRepo.isFollowing(params.myProfileId, participant.id);
    const theyFollowMe = await this.chatsRepo.isFollowing(participant.id, params.myProfileId);
    if (isPrivate && !iFollowThem) {
      throw new AppError(
        'FOLLOW_REQUIRED',
        'Cannot initiate a message request to a private account',
        403,
      );
    }

    const isMutual = iFollowThem && theyFollowMe;
    const restrictedProfileId = isMutual ? null : participant.id;
    const convId = generateId();
    const publicChatId = uuidToBase62(convId);
    const now = this.clock.nowSeconds();
    await this.chatsRepo.createChat(
      convId,
      profileA,
      profileB,
      params.myProfileId,
      now,
      restrictedProfileId,
    );

    let activeUsers = new Set<string>();
    try {
      const requesterName = myUsername ?? 'unknown';
      activeUsers = await this.realtime.notifyInboxes(
        [params.myUserId, participant.user_id],
        (targetUserId) => [
          {
            type: 'chat_upsert',
            chat: {
              id: publicChatId,
              conversant:
                targetUserId === params.myUserId
                  ? { id: participant.id, username: participant.username }
                  : { id: params.myProfileId, username: requesterName },
              disappearingTimer: 0,
              requestStatus: 'pending',
              initiatedById: params.myProfileId,
              lastMessageAt: null,
              lastMessagePreview: null,
              unreadCount: 0,
              createdAt: now,
              isPinned: false,
              isMuted: false,
              isRestricted: false,
            },
          },
        ],
      );
    } catch {
      // Repairable via REST resync.
    }

    try {
      if (!activeUsers.has(participant.user_id)) {
        await this.pushDispatcher.sendPushToUser(participant.user_id, {
          title: myUsername ?? 'New message request',
          body: 'Sent you a message request',
          data: { type: 'request', chatId: publicChatId },
        });
      }
    } catch {
      // Push failures must not abort chat creation.
    }

    return {
      status: 201 as const,
      body: {
        id: publicChatId,
        conversant: {
          id: participant.id,
          profile_id: participant.id,
          username: participant.username,
          name: participant.name ?? null,
          avatar_url: participant.avatar_url ?? null,
        },
        disappearingTimer: 0,
        requestStatus: 'pending',
        initiatedById: params.myProfileId,
        lastMessageAt: null,
        unreadCount: 0,
        createdAt: now,
        myUsername: myUsername ?? undefined,
      },
    };
  }

  async respondToRequest(params: {
    chatId: string;
    myProfileId: string;
    action: 'accept' | 'reject';
  }) {
    const chat = await this.chatsRepo.findChatForMember(params.chatId, params.myProfileId);
    if (!chat) {
      throw new AppError('REQUEST_NOT_FOUND', 'Message request not found', 404);
    }
    if (chat.initiated_by_profile_id === params.myProfileId) {
      throw new AppError('FORBIDDEN', 'Only the recipient can respond to a request', 403);
    }

    const nextStatus = params.action === 'accept' ? 'accepted' : 'rejected';
    const publicChatId = uuidToBase62(params.chatId);

    try {
      await this.realtime.broadcastToRoom(params.chatId, [
        {
          type: nextStatus === 'accepted' ? 'request_accepted' : 'request_rejected',
          chatId: publicChatId,
          changedBy: params.myProfileId,
        },
      ]);
    } catch {
      // Database status remains authoritative if no room socket is open.
    }

    try {
      const otherProfileId =
        chat.profile_a_id === params.myProfileId ? chat.profile_b_id : chat.profile_a_id;
      const meta = await this.chatsRepo.findRequestBroadcastMeta(
        params.chatId,
        params.myProfileId,
        otherProfileId,
      );
      const names = new Map(meta.profiles.map((u) => [u.id, u.username]));
      const owners = new Map(meta.profiles.map((u) => [u.id, u.user_id]));
      const unreadMap = new Map(meta.unread.map((s) => [s.profile_id, s.unread_count]));
      const myUserId = owners.get(params.myProfileId);
      const otherUserId = owners.get(otherProfileId);

      const upsertEvent = (targetProfileId: string) => ({
        type: 'chat_upsert',
        chat: {
          id: publicChatId,
          conversant: {
            id: targetProfileId === params.myProfileId ? otherProfileId : params.myProfileId,
            username:
              targetProfileId === params.myProfileId
                ? (names.get(otherProfileId) ?? 'unknown')
                : (names.get(params.myProfileId) ?? 'unknown'),
          },
          disappearingTimer: chat.disappearing_timer ?? 0,
          requestStatus: nextStatus,
          initiatedById: chat.initiated_by_profile_id,
          lastMessageAt: chat.last_message_at ?? null,
          lastMessagePreview: null,
          unreadCount: unreadMap.get(targetProfileId) ?? 0,
          createdAt: chat.created_at,
          isPinned: false,
          isMuted: false,
          isRestricted: false,
        },
      });
      const recipients = [
        ...new Set([myUserId, otherUserId].filter((v): v is string => Boolean(v))),
      ];
      await this.realtime.notifyInboxes(recipients, (targetUserId) => [
        upsertEvent(targetUserId === myUserId ? params.myProfileId : otherProfileId),
      ]);
    } catch {
      // Repairable via REST resync.
    }

    return { requestStatus: nextStatus };
  }

  async listChats(
    profileId: string,
    userId: string,
    scope: Exclude<ChatScope, 'all'>,
  ): Promise<ChatListRow[]> {
    const all = await this.chatsRepo.listChatsByScope(profileId, userId, scope);
    if (scope === 'inbox') {
      return all.filter((r) => r.is_restricted !== 1);
    }
    return all;
  }

  async listAllChats(
    profileId: string,
    userId: string,
    options?: { limit?: number; offset?: number; includeMessages?: boolean },
  ) {
    const limit = options?.limit && options.limit > 0 ? Math.min(options.limit, 50) : undefined;
    const offset = options?.offset && options.offset >= 0 ? options.offset : 0;
    const allRows = await this.chatsRepo.listChatsByScope(profileId, userId, 'all', {
      limit: limit ? limit + 1 : undefined,
      offset,
    });
    const hasMore = limit ? allRows.length > limit : false;
    const pageRows = limit && hasMore ? allRows.slice(0, limit) : allRows;
    const chats = pageRows.filter((r) => r.is_restricted !== 1);
    const requests = pageRows.filter((r) => r.is_restricted === 1);
    const initialMessages =
      options?.includeMessages && pageRows.length > 0
        ? await this.chatsRepo.listInitialMessages(
            pageRows.map((c) => c.id),
            this.clock.nowSeconds(),
          )
        : {};
    return { chats, requests, hasMore, initialMessages };
  }

  async getChatDetail(chatId: string, myProfileId: string, myUserId: string) {
    const [row, pinnedMessage] = await Promise.all([
      this.chatsRepo.findChatDetail(chatId, myProfileId, myUserId),
      this.chatsRepo.findPinnedMessage(chatId, this.clock.nowSeconds()),
    ]);
    if (!row) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
    const isAvailable =
      row.conversant_deactivated_at == null && row.is_blocked_by_other !== 1;
    return {
      id: uuidToBase62(row.id),
      conversant: isAvailable
        ? {
            id: row.conversant_id,
            profile_id: row.conversant_id,
            username: row.conversant_username,
            name: row.conversant_name ?? null,
            avatar_url: row.conversant_avatar_url ?? null,
            is_available: true,
          }
        : {
            id: row.conversant_id,
            profile_id: row.conversant_id,
            is_available: false,
          },
      disappearingTimer: row.disappearing_timer,
      initiatedById: row.initiated_by_profile_id,
      lastMessageAt: row.last_message_at,
      lastMessagePreview: null,
      unreadCount: row.is_restricted === 1 ? 0 : row.unread_count,
      peerSeenAt: row.peer_seen_at ?? null,
      lastMessageIsMine: row.last_message_sender_profile_id === myProfileId,
      isRestricted: row.is_restricted === 1,
      isBlockedByMe: row.is_blocked_by_me === 1,
      isAvailable,
      pinnedMessage,
      createdAt: row.created_at,
    };
  }

  async setDisappearingTimer(chatId: string, myProfileId: string, timer: number) {
    const conv = await this.chatsRepo.findChatForMember(chatId, myProfileId);
    if (!conv) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }

    const [, , owners] = await Promise.all([
      this.chatsRepo.updateDisappearingTimer(chatId, timer),
      this.realtime.broadcastToRoom(chatId, [
        {
          type: 'disappearing_timer_changed',
          chatId: uuidToBase62(chatId),
          timer,
          changedBy: myProfileId,
        },
      ]),
      this.chatsRepo.findProfileUserIds([conv.profile_a_id, conv.profile_b_id]),
    ]);

    await this.realtime.notifyInboxes([...new Set(owners.values())], () => [
      { type: 'chat_refresh', chatId: uuidToBase62(chatId) },
    ]);

    return { chatId: uuidToBase62(chatId), disappearingTimer: timer };
  }

  async blockChatPeer(chatId: string, myProfileId: string, myUserId: string) {
    const chat = await this.chatsRepo.findChatForMember(chatId, myProfileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
    const otherProfileId =
      chat.profile_a_id === myProfileId ? chat.profile_b_id : chat.profile_a_id;
    const owners = await this.chatsRepo.findProfileUserIds([otherProfileId]);
    const otherUserId = owners.get(otherProfileId);
    if (!otherUserId) {
      throw new AppError('USER_NOT_FOUND', 'User not found', 404);
    }
    await this.chatsRepo.addBlock(generateId(), myUserId, otherUserId, this.clock.nowSeconds());
    return { blocked: true, profileId: otherProfileId };
  }

  async unblockChatPeer(chatId: string, myProfileId: string, myUserId: string) {
    const chat = await this.chatsRepo.findChatForMember(chatId, myProfileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
    const otherProfileId =
      chat.profile_a_id === myProfileId ? chat.profile_b_id : chat.profile_a_id;
    const owners = await this.chatsRepo.findProfileUserIds([otherProfileId]);
    const otherUserId = owners.get(otherProfileId);
    if (otherUserId) {
      await this.chatsRepo.removeBlock(myUserId, otherUserId);
    }
    return { blocked: false, profileId: otherProfileId };
  }

  async setRestricted(
    chatId: string,
    myProfileId: string,
    myUserId: string,
    restricted: boolean,
  ) {
    const chat = await this.chatsRepo.findChatForMember(chatId, myProfileId);
    if (!chat) {
      throw new AppError('CHAT_NOT_FOUND', 'Chat not found', 404);
    }
    await this.chatsRepo.setRestricted(chatId, chat.profile_a_id === myProfileId, restricted);
    await this.realtime
      .notifyInboxes([myUserId], () => [
        { type: 'chat_refresh', chatId: uuidToBase62(chatId) },
      ])
      .catch(() => {});
    return { chatId: uuidToBase62(chatId), restricted };
  }

  formatChatRow(row: ChatListRow): Record<string, unknown> {
    return mapChatRow(row);
  }
}
