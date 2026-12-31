import type { ChatRow } from '../../types.js';
import type {
  ChatAccessRow,
  ChatDetailRow,
  ChatListRow,
  ChatScope,
  ParticipantProfileRow,
} from './chats.types.js';

export interface ChatsRepository {
  findChatForMember(chatId: string, profileId: string): Promise<ChatRow | null>;
  findChatAccess(chatId: string, profileId: string): Promise<ChatAccessRow | null>;
  resolveParticipantProfile(
    profileId: string | undefined,
    userId: string | undefined,
  ): Promise<ParticipantProfileRow | null>;
  findUsername(profileId: string): Promise<string | null>;
  findExistingChatBetween(
    myProfileId: string,
    profileA: string,
    profileB: string,
  ): Promise<(ChatRow & { unread_count: number }) | null>;
  isPrivateProfile(profileId: string): Promise<boolean>;
  isFollowing(followerProfileId: string, followingProfileId: string): Promise<boolean>;
  createChat(
    convId: string,
    profileA: string,
    profileB: string,
    initiatedBy: string,
    nowSec: number,
    restrictedProfileId?: string | null,
  ): Promise<void>;
  findRequestBroadcastMeta(
    chatId: string,
    myProfileId: string,
    otherProfileId: string,
  ): Promise<{
    profiles: Array<{ id: string; username: string; user_id: string }>;
    unread: Array<{ profile_id: string; unread_count: number }>;
  }>;
  listChatsByScope(
    profileId: string,
    userId: string,
    scope: ChatScope,
    options?: { limit?: number; offset?: number },
  ): Promise<ChatListRow[]>;
  listInitialMessages(
    chatIds: string[],
    nowSec: number,
  ): Promise<Record<string, Record<string, unknown>[]>>;
  findChatDetail(chatId: string, myProfileId: string, myUserId: string): Promise<ChatDetailRow | null>;
  findPinnedMessage(chatId: string, nowSec: number): Promise<Record<string, unknown> | null>;
  updateDisappearingTimer(chatId: string, timer: number): Promise<void>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
  addBlock(blockId: string, blockerId: string, blockedId: string, nowSec: number): Promise<void>;
  removeBlock(blockerId: string, blockedId: string): Promise<void>;
  setRestricted(chatId: string, isProfileA: boolean, restricted: boolean): Promise<void>;
}
