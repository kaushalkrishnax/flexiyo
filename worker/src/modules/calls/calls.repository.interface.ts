import type {
  CallChatRecord,
  CallParticipantState,
  CallSenderProfile,
} from './calls.types.js';

export interface CallsRepository {
  findChat(chatId: string): Promise<CallChatRecord | null>;
  findParticipantStates(
    senderProfileId: string,
    peerProfileId: string,
  ): Promise<{ sender: CallParticipantState | null; peer: CallParticipantState | null }>;
  isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean>;
  findSenderProfile(profileId: string): Promise<CallSenderProfile | null>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
}
