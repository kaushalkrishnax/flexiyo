export type RequestType = 'follow' | 'message';

export interface IncomingRequestItem {
  id: string;
  senderId: string;
  receiverId: string;
  type: RequestType;
  content: string | null;
  isApproved: boolean;
  createdAt: number;
  sender: {
    id: string;
    profile_id: string;
    username: string;
    name: string | null;
    avatar_url: string | null;
  };
}

export interface RequestReceiverProfile {
  id: string;
  userId: string;
  username: string;
  name: string | null;
  avatarUrl: string | null;
  isPrivate: boolean;
}

export interface RequestRow {
  id: string;
  senderId: string;
  receiverId: string;
  type: RequestType;
  content: string | null;
  isApproved: number;
  isDeclined: number;
  createdAt: number;
}

export interface RequestParticipantProfile {
  id: string;
  userId: string;
  username: string;
  name: string | null;
  avatarUrl: string | null;
}
