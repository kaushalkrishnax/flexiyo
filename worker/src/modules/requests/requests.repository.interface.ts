import type {
  IncomingRequestItem,
  RequestParticipantProfile,
  RequestReceiverProfile,
  RequestRow,
  RequestType,
} from './requests.types.js';

export interface RequestsRepository {
  listIncoming(
    myProfileId: string,
    myUserId: string,
    filterType: RequestType | null,
  ): Promise<IncomingRequestItem[]>;
  findReceiverProfile(profileId: string): Promise<RequestReceiverProfile | null>;
  isBlockedEitherWay(userAId: string, userBId: string): Promise<boolean>;
  findExistingChatId(profileA: string, profileB: string): Promise<string | null>;
  isFollowing(followerProfileId: string, followingProfileId: string): Promise<boolean>;
  findExistingMessageRequest(
    senderProfileId: string,
    receiverProfileId: string,
  ): Promise<{ id: string; isDeclined: number } | null>;
  createMessageRequest(params: {
    id: string;
    senderId: string;
    receiverId: string;
    content: string;
    createdAt: number;
  }): Promise<void>;
  findPendingForReceiver(requestId: string, receiverProfileId: string): Promise<RequestRow | null>;
  acceptFollowRequest(requestId: string, senderId: string, receiverId: string): Promise<void>;
  deleteRequest(requestId: string): Promise<void>;
  declineMessageRequest(requestId: string): Promise<void>;
  acceptMessageRequest(params: {
    requestId: string;
    chatId: string;
    profileA: string;
    profileB: string;
    initiatedByProfileId: string;
    nowSec: number;
  }): Promise<void>;
  findParticipantProfiles(profileIds: string[]): Promise<RequestParticipantProfile[]>;
}
