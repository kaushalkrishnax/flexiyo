import { AppError } from '../../core/app-error.js';
import { uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import type { RealtimePort } from '../../ports/realtime.port.js';
import type { UpdateP2pStateInput, UpdateP2pStateOutputDto } from './p2p.dto.js';
import type { P2pRepository } from './p2p.repository.interface.js';
import type { P2pMilestoneStatus } from './p2p.types.js';

const RECEIVER_ALLOWED_FROM_INITIAL = new Set<P2pMilestoneStatus>([
  'accepted',
  'declined',
  'expired',
  'cancelled',
  'failed',
]);

const RECEIVER_ALLOWED_FROM_ACCEPTED = new Set<P2pMilestoneStatus>([
  'cancelled',
  'completed',
  'failed',
  'expired',
]);

const SENDER_ALLOWED_FROM_INITIAL = new Set<P2pMilestoneStatus>([
  'cancelled',
  'expired',
  'failed',
]);

const SENDER_ALLOWED_FROM_ACCEPTED = new Set<P2pMilestoneStatus>([
  'cancelled',
  'completed',
  'failed',
]);

function isValidTransition(
  isSender: boolean,
  currentStatus: string | null,
  peerStatus: string | null,
  nextStatus: P2pMilestoneStatus,
): boolean {
  if (currentStatus === nextStatus) return true;
  if (currentStatus === 'completed' || currentStatus === 'declined') {
    return false;
  }
  const effectiveAccepted = currentStatus === 'accepted' || peerStatus === 'accepted';
  if (isSender) {
    return effectiveAccepted
      ? SENDER_ALLOWED_FROM_ACCEPTED.has(nextStatus)
      : SENDER_ALLOWED_FROM_INITIAL.has(nextStatus);
  }
  return effectiveAccepted
    ? RECEIVER_ALLOWED_FROM_ACCEPTED.has(nextStatus)
    : RECEIVER_ALLOWED_FROM_INITIAL.has(nextStatus);
}

export interface P2pPushDispatcher {
  sendDataOnlyPushToUser(userId: string, data: Record<string, string>): Promise<void>;
}

export class P2pService {
  constructor(
    private readonly p2pRepo: P2pRepository,
    private readonly realtime: RealtimePort,
    private readonly pushDispatcher: P2pPushDispatcher,
    private readonly clock: Clock,
  ) {}

  async updateTransferState(input: UpdateP2pStateInput): Promise<{
    response: UpdateP2pStateOutputDto;
    backgroundTask: Promise<void>;
  }> {
    const msgRow = await this.p2pRepo.findMessageContext(input.messageId);
    if (!msgRow) {
      throw new AppError('MESSAGE_NOT_FOUND', 'Message not found', 404);
    }

    const isMember =
      msgRow.profileAId === input.profileId || msgRow.profileBId === input.profileId;
    if (!isMember) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }

    const isSender = msgRow.senderProfileId === input.profileId;
    const otherProfileId =
      msgRow.profileAId === input.profileId ? msgRow.profileBId : msgRow.profileAId;

    const userMap = await this.p2pRepo.findProfileUserIds([input.profileId, otherProfileId]);
    const otherUserId = userMap.get(otherProfileId) ?? null;

    const rows = await this.p2pRepo.findTransferStates(input.messageId);
    const ownRow = rows.find((r) => r.userId === input.userId);
    const peerRow = otherUserId ? rows.find((r) => r.userId === otherUserId) : undefined;

    const existingTransferId = ownRow?.transferId ?? peerRow?.transferId;
    if (existingTransferId && existingTransferId !== input.transferId) {
      throw new AppError(
        'TRANSFER_ID_MISMATCH',
        'Transfer ID does not match existing transfer state',
        409,
      );
    }

    if (
      !isValidTransition(
        isSender,
        ownRow?.status ?? null,
        peerRow?.status ?? null,
        input.status,
      )
    ) {
      throw new AppError(
        'INVALID_TRANSFER_TRANSITION',
        `Invalid transfer state transition to ${input.status}`,
        409,
      );
    }

    const now = this.clock.nowMs();
    const metaJson = input.meta ? JSON.stringify(input.meta) : null;

    await this.p2pRepo.upsertTransferState({
      messageId: input.messageId,
      userId: input.userId,
      transferId: input.transferId,
      status: input.status,
      updatedAt: now,
      metaJson,
    });

    const eventPayload = {
      type: 'p2p_state',
      chatId: uuidToBase62(msgRow.chatId),
      messageId: input.messageId,
      transferId: input.transferId,
      actorProfileId: input.profileId,
      actorUserId: input.userId,
      status: input.status,
      updatedAt: now,
      meta: input.meta ?? null,
    };

    const backgroundTask = (async () => {
      let broadcastDelivered = false;
      try {
        const res = await this.realtime.broadcastToRoom(msgRow.chatId, [eventPayload]);
        broadcastDelivered = res.ok && res.delivered > 0;
      } catch {
        broadcastDelivered = false;
      }

      if (otherUserId && (!broadcastDelivered || input.status === 'accepted')) {
        await this.pushDispatcher.sendDataOnlyPushToUser(otherUserId, {
          type: 'p2p_state',
          chatId: uuidToBase62(msgRow.chatId),
          messageId: input.messageId,
          transferId: input.transferId,
          status: input.status,
          actorProfileId: input.profileId,
          updatedAt: String(now),
        });
      }
    })();

    return {
      response: {
        ok: true,
        messageId: input.messageId,
        transferId: input.transferId,
        status: input.status,
        updatedAt: now,
        meta: input.meta ?? null,
      },
      backgroundTask,
    };
  }
}
