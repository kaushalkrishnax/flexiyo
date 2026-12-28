import type {
  P2pMessageContext,
  P2pMilestoneStatus,
  P2pTransferStateRecord,
} from './p2p.types.js';

export interface P2pRepository {
  findMessageContext(messageId: string): Promise<P2pMessageContext | null>;
  findProfileUserIds(profileIds: string[]): Promise<Map<string, string>>;
  findTransferStates(messageId: string): Promise<P2pTransferStateRecord[]>;
  upsertTransferState(params: {
    messageId: string;
    userId: string;
    transferId: string;
    status: P2pMilestoneStatus;
    updatedAt: number;
    metaJson: string | null;
  }): Promise<void>;
}
