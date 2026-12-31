import type {
  CallChatRecord,
  CallParticipantState,
  CallSenderProfile,
} from './calls.types.js';

export interface CallsRepository {
  findChat(chatId: string): Promise<CallChatRecord | null>;
  findGroupActiveCall(groupId: string): Promise<{
    activeCallId: string | null;
    activeCallMode: 'audio' | 'video' | null;
    activeCallIsGroup: boolean;
    activeCallParticipantCount: number;
    activeCallStartedAt: number | null;
  } | null>;
  isGroupMember(groupId: string, profileId: string): Promise<boolean>;
  findChatActiveCall(chatId: string): Promise<{
    activeCallId: string | null;
    activeCallMode: 'audio' | 'video' | null;
    activeCallIsGroup: boolean;
    activeCallParticipantCount: number;
    activeCallStartedAt: number | null;
  } | null>;
  findOrCreateDirectChatId(profileAId: string, profileBId: string): Promise<string | null>;
  insertCall(params: {
    callId: string;
    originChatId: string;
    originType: 'chat' | 'group';
    createdByProfileId: string;
    mode: 'audio' | 'video';
    isGroupCall: boolean;
    startedAt: number;
  }): Promise<void>;
  findParticipantStates(
    senderProfileId: string,
    peerProfileId: string,
  ): Promise<{ sender: CallParticipantState | null; peer: CallParticipantState | null }>;
  isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean>;
  findSenderProfile(profileId: string): Promise<CallSenderProfile | null>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
}
