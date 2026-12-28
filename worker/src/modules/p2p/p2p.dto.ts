import { z } from 'zod';
import { P2P_ALLOWED_STATUSES, type P2pMilestoneStatus, type P2pTransferMeta } from './p2p.types.js';

export const p2pStateUpdateSchema = z.object({
  transferId: z.string().uuid('transferId must be a valid UUID'),
  status: z.enum(P2P_ALLOWED_STATUSES),
  meta: z
    .object({
      bytesTransferred: z.number().int().nonnegative().optional(),
      sha256: z.string().min(1).max(128).optional(),
      reason: z.string().min(1).max(160).optional(),
    })
    .optional(),
});

export interface UpdateP2pStateInput {
  userId: string;
  profileId: string;
  messageId: string;
  transferId: string;
  status: P2pMilestoneStatus;
  meta?: P2pTransferMeta;
}

export interface UpdateP2pStateOutputDto {
  ok: true;
  messageId: string;
  transferId: string;
  status: P2pMilestoneStatus;
  updatedAt: number;
  meta: P2pTransferMeta | null;
}
