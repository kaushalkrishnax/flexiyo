export const P2P_ALLOWED_STATUSES = [
  'accepted',
  'declined',
  'cancelled',
  'completed',
  'expired',
  'failed',
] as const;

export type P2pMilestoneStatus = (typeof P2P_ALLOWED_STATUSES)[number];

export interface P2pTransferMeta {
  bytesTransferred?: number;
  sha256?: string;
  reason?: string;
}

export interface P2pMessageContext {
  id: string;
  chatId: string;
  senderProfileId: string;
  profileAId: string;
  profileBId: string;
}

export interface P2pTransferStateRecord {
  userId: string;
  status: string;
  transferId: string;
}
