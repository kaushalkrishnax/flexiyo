export const CALL_EVENTS = [
  'call_invite',
  'call_answer',
  'call_decline',
  'call_cancel',
  'call_end',
] as const;

export type CallEvent = (typeof CALL_EVENTS)[number];
export type CallType = 'voice' | 'video';

export interface CallChatRecord {
  id: string;
  profileAId: string;
  profileBId: string;
}

export interface CallParticipantState {
  userId: string;
  deactivatedAt: number | null;
}

export interface CallSenderProfile {
  username: string;
  name: string | null;
  avatarUrl: string | null;
}
