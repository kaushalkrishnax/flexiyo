import { Router, IRequest } from 'itty-router';
import { z } from 'zod';
import type { AuthenticatedRequest, Env } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { readJsonBody } from '../utils/http.js';
import { getSqlDb } from '../database/turso.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { sendDataOnlyPushToUser } from '../services/push.js';
import { profileUserMap } from '../services/profileIdentity.js';

export const p2pRouter = Router({ base: '/api/p2p' });

const ALLOWED_STATUSES = [
  'accepted',
  'declined',
  'cancelled',
  'completed',
  'expired',
  'failed',
] as const;

type P2pMilestoneStatus = (typeof ALLOWED_STATUSES)[number];

const stateUpdateSchema = z.object({
  transferId: z.string().uuid('transferId must be a valid UUID'),
  status: z.enum(ALLOWED_STATUSES),
  meta: z
    .object({
      bytesTransferred: z.number().int().nonnegative().optional(),
      sha256: z.string().min(1).max(128).optional(),
      reason: z.string().min(1).max(160).optional(),
    })
    .optional(),
});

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
  const effectiveAccepted =
    currentStatus === 'accepted' || peerStatus === 'accepted';
  if (isSender) {
    return effectiveAccepted
      ? SENDER_ALLOWED_FROM_ACCEPTED.has(nextStatus)
      : SENDER_ALLOWED_FROM_INITIAL.has(nextStatus);
  }
  return effectiveAccepted
    ? RECEIVER_ALLOWED_FROM_ACCEPTED.has(nextStatus)
    : RECEIVER_ALLOWED_FROM_INITIAL.has(nextStatus);
}

p2pRouter.post(
  '/transfers/:messageId/state',
  authMiddleware,
  async (request: IRequest, env: Env, ctx?: ExecutionContext) => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;
    const messageId = request.params['messageId'];

    if (!messageId || !/^[0-9a-f-]{36}$/i.test(messageId)) {
      return Response.json({ error: 'Invalid message ID' }, { status: 400 });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;

    const parsed = stateUpdateSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return Response.json(
        { error: parsed.error.issues[0]?.message ?? 'Invalid payload' },
        { status: 400 },
      );
    }

    const { transferId, status, meta } = parsed.data;
    const db = getSqlDb(env, request);

    const msgRow = await db
      .prepare(
        `SELECT m.id, m.chat_id, m.sender_profile_id, c.profile_a_id, c.profile_b_id
         FROM messages m
         JOIN chats c ON c.id = m.chat_id
         WHERE m.id = ?
         LIMIT 1`,
      )
      .bind(messageId)
      .first<{
        id: string;
        chat_id: string;
        sender_profile_id: string;
        profile_a_id: string;
        profile_b_id: string;
      }>();

    if (!msgRow) {
      return Response.json({ error: 'Message not found' }, { status: 404 });
    }

    const isMember =
      msgRow.profile_a_id === profileId || msgRow.profile_b_id === profileId;
    if (!isMember) {
      return Response.json({ error: 'Forbidden' }, { status: 403 });
    }

    const isSender = msgRow.sender_profile_id === profileId;
    const otherProfileId =
      msgRow.profile_a_id === profileId
        ? msgRow.profile_b_id
        : msgRow.profile_a_id;

    const userMap = await profileUserMap(db, [profileId, otherProfileId]);
    const otherUserId = userMap.get(otherProfileId) ?? null;

    const { results: existingRows } = await db
      .prepare(
        `SELECT user_id, status, transfer_id
         FROM p2p_transfer_states
         WHERE message_id = ?`,
      )
      .bind(messageId)
      .all<{ user_id: string; status: string; transfer_id: string }>();

    const rows = existingRows ?? [];
    const ownRow = rows.find((r) => r.user_id === userId);
    const peerRow = otherUserId
      ? rows.find((r) => r.user_id === otherUserId)
      : undefined;

    const existingTransferId = ownRow?.transfer_id ?? peerRow?.transfer_id;
    if (existingTransferId && existingTransferId !== transferId) {
      return Response.json(
        { error: 'Transfer ID does not match existing transfer state' },
        { status: 409 },
      );
    }

    if (
      !isValidTransition(
        isSender,
        ownRow?.status ?? null,
        peerRow?.status ?? null,
        status,
      )
    ) {
      return Response.json(
        { error: `Invalid transfer state transition to ${status}` },
        { status: 409 },
      );
    }

    const now = Date.now();
    const metaJson = meta ? JSON.stringify(meta) : null;

    await db
      .prepare(
        `INSERT INTO p2p_transfer_states
           (message_id, user_id, transfer_id, status, updated_at, meta_json)
         VALUES (?, ?, ?, ?, ?, ?)
         ON CONFLICT(message_id, user_id) DO UPDATE SET
           transfer_id = excluded.transfer_id,
           status = excluded.status,
           updated_at = excluded.updated_at,
           meta_json = excluded.meta_json`,
      )
      .bind(messageId, userId, transferId, status, now, metaJson)
      .run();

    const eventPayload = {
      type: 'p2p_state',
      chatId: msgRow.chat_id,
      messageId,
      transferId,
      actorProfileId: profileId,
      actorUserId: userId,
      status,
      updatedAt: now,
      meta: meta ?? null,
    };

    const notifyTask = (async () => {
      let broadcastDelivered = false;
      try {
        const doRes = await postChatRoomJson(
          env,
          msgRow.chat_id,
          '/broadcast',
          { events: [eventPayload] },
        );
        if (doRes.ok) {
          const body = (await doRes.json().catch(() => null)) as {
            delivered?: number;
          } | null;
          broadcastDelivered = (body?.delivered ?? 0) > 0;
        }
      } catch {
        broadcastDelivered = false;
      }

      if (otherUserId && (!broadcastDelivered || status === 'accepted')) {
        await sendDataOnlyPushToUser(env, otherUserId, {
          type: 'p2p_state',
          chatId: msgRow.chat_id,
          messageId,
          transferId,
          status,
          actorProfileId: profileId,
          updatedAt: String(now),
        });
      }
    })();

    if (ctx) {
      ctx.waitUntil(notifyTask);
    } else {
      await notifyTask;
    }

    return Response.json({
      ok: true,
      messageId,
      transferId,
      status,
      updatedAt: now,
      meta: meta ?? null,
    });
  },
);
