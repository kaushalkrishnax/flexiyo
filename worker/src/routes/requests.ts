import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import { getSqlDb } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import { notifyInboxes, type InboxEvent } from '../services/inbox.js';
import { profileUserMap } from '../services/profileIdentity.js';
import { sendRequestPush } from '../services/push.js';
import type { AuthenticatedRequest, Env, PendingRequestRow } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';

export const requestsRouter = Router({ base: '/api/requests' });

const respondSchema = z.object({
  action: z.enum(['accept', 'decline']),
});

const createMessageRequestSchema = z.object({
  receiverProfileId: z.string().min(1),
  content: z.string().trim().min(1).max(2000),
});

function json(payload: unknown, status = 200): Response {
  return new Response(JSON.stringify(payload), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

requestsRouter.get(
  '/',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const myUserId = authReq.user.sub;
    const db = getSqlDb(env, request as unknown as Request);
    const url = new URL(request.url);
    const typeParam = url.searchParams.get('type');
    const filterType =
      typeParam === 'follow' || typeParam === 'message' ? typeParam : null;

    const whereType = filterType ? 'AND pr.type = ?' : '';
    const binds: unknown[] = [myProfileId];
    if (filterType) binds.push(filterType);
    binds.push(myUserId, myUserId);

    const rows = await db
      .prepare(
        `SELECT
           pr.id,
           pr.sender_id,
           pr.receiver_id,
           pr.type,
           pr.content,
           pr.is_approved,
           pr.created_at,
           up.username AS sender_username,
           up.name AS sender_name,
           up.avatar_url AS sender_avatar_url
         FROM pending_requests pr
         JOIN user_profiles up ON up.id = pr.sender_id
         LEFT JOIN user_blocks ub
           ON (ub.blocker_id = ? AND ub.blocked_id = up.user_id)
           OR (ub.blocker_id = up.user_id AND ub.blocked_id = ?)
         WHERE pr.receiver_id = ?
           AND pr.is_declined = 0
           AND pr.is_approved = 0
           AND ub.id IS NULL
           ${whereType}
         ORDER BY pr.created_at DESC`,
      )
      .bind(myUserId, myUserId, myProfileId, ...(filterType ? [filterType] : []))
      .all<{
        id: string;
        sender_id: string;
        receiver_id: string;
        type: 'follow' | 'message';
        content: string | null;
        is_approved: number;
        created_at: number;
        sender_username: string;
        sender_name: string | null;
        sender_avatar_url: string | null;
      }>();

    return json({
      requests: (rows.results ?? []).map((r) => ({
        id: r.id,
        senderId: r.sender_id,
        receiverId: r.receiver_id,
        type: r.type,
        content: r.content ?? null,
        isApproved: r.is_approved === 1,
        createdAt: r.created_at,
        sender: {
          id: r.sender_id,
          profile_id: r.sender_id,
          username: r.sender_username,
          name: r.sender_name ?? null,
          avatar_url: r.sender_avatar_url ?? null,
        },
      })),
    });
  },
);

requestsRouter.post(
  '/message',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const myUserId = authReq.user.sub;
    const db = getSqlDb(env, request as unknown as Request);

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = createMessageRequestSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return json({ error: 'Validation failed', details: parsed.error.flatten() }, 400);
    }

    const { receiverProfileId, content } = parsed.data;
    if (receiverProfileId === myProfileId) {
      return json({ error: 'Cannot send a message request to yourself' }, 400);
    }

    const receiver = await db
      .prepare('SELECT id, user_id, username, name, avatar_url, is_private FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(receiverProfileId)
      .first<{
        id: string;
        user_id: string;
        username: string;
        name: string | null;
        avatar_url: string | null;
        is_private: number;
      }>();

    if (!receiver) {
      return json({ error: 'Recipient profile not found' }, 404);
    }

    const blocked = await db
      .prepare(
        `SELECT 1 AS ok FROM user_blocks
         WHERE (blocker_id = ? AND blocked_id = ?)
            OR (blocker_id = ? AND blocked_id = ?) LIMIT 1`,
      )
      .bind(myUserId, receiver.user_id, receiver.user_id, myUserId)
      .first<{ ok: number }>();
    if (blocked) {
      return json({ error: 'Cannot message this user' }, 403);
    }

    const [profileA, profileB] =
      myProfileId < receiver.id
        ? [myProfileId, receiver.id]
        : [receiver.id, myProfileId];
    const existingChat = await db
      .prepare('SELECT id FROM chats WHERE profile_a_id = ? AND profile_b_id = ? LIMIT 1')
      .bind(profileA, profileB)
      .first<{ id: string }>();
    if (existingChat) {
      return json({ error: 'Chat already exists', chatId: existingChat.id }, 409);
    }

    if (receiver.is_private === 1) {
      const follows = await db
        .prepare(
          'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
        )
        .bind(myProfileId, receiver.id)
        .first<{ ok: number }>();
      if (!follows) {
        return json(
          { error: 'Follow this private account before sending a message request' },
          403,
        );
      }
    }

    const existingReq = await db
      .prepare(
        `SELECT id, is_declined FROM pending_requests
         WHERE sender_id = ? AND receiver_id = ? AND type = 'message' LIMIT 1`,
      )
      .bind(myProfileId, receiver.id)
      .first<{ id: string; is_declined: number }>();

    if (existingReq?.is_declined === 1) {
      return json({ error: 'This message request was declined' }, 403);
    }
    if (existingReq) {
      return json({ requested: true, requestId: existingReq.id }, 200);
    }

    const requestId = generateId();
    const now = Math.floor(Date.now() / 1000);
    await db
      .prepare(
        `INSERT INTO pending_requests
           (id, sender_id, receiver_id, type, content, is_approved, is_declined, created_at)
         VALUES (?, ?, ?, 'message', ?, 0, 0, ?)`,
      )
      .bind(requestId, myProfileId, receiver.id, content, now)
      .run();

    await sendRequestPush(env, {
      senderProfileId: myProfileId,
      receiverProfileId: receiver.id,
      requestId,
      requestType: 'message',
    });

    return json({ requested: true, requestId }, 201);
  },
);

requestsRouter.post(
  '/:id/respond',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = respondSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return json({ error: 'Invalid action' }, 400);
    }

    const reqRow = await db
      .prepare(
        `SELECT * FROM pending_requests
         WHERE id = ? AND receiver_id = ? AND is_declined = 0 LIMIT 1`,
      )
      .bind(id, myProfileId)
      .first<PendingRequestRow>();

    if (!reqRow) {
      return json({ error: 'Request not found' }, 404);
    }

    if (reqRow.type === 'follow') {
      if (parsed.data.action === 'accept') {
        await db.batch([
          db.prepare('DELETE FROM pending_requests WHERE id = ?').bind(reqRow.id),
          db
            .prepare(
              'INSERT OR IGNORE INTO followers (follower_profile_id, following_profile_id) VALUES (?, ?)',
            )
            .bind(reqRow.sender_id, reqRow.receiver_id),
        ]);
        return json({ accepted: true, type: 'follow' });
      }
      await db.prepare('DELETE FROM pending_requests WHERE id = ?').bind(reqRow.id).run();
      return json({ declined: true, type: 'follow' });
    }

    if (parsed.data.action === 'decline') {
      await db
        .prepare('UPDATE pending_requests SET is_declined = 1 WHERE id = ?')
        .bind(reqRow.id)
        .run();
      return json({ declined: true, type: 'message' });
    }

    const [profileA, profileB] =
      reqRow.sender_id < reqRow.receiver_id
        ? [reqRow.sender_id, reqRow.receiver_id]
        : [reqRow.receiver_id, reqRow.sender_id];
    const chatId = generateId();
    const now = Math.floor(Date.now() / 1000);

    await db.batch([
      db.prepare('DELETE FROM pending_requests WHERE id = ?').bind(reqRow.id),
      db
        .prepare(
          `INSERT OR IGNORE INTO chats
             (id, profile_a_id, profile_b_id, initiated_by_profile_id, disappearing_timer, created_at)
           VALUES (?, ?, ?, ?, 0, ?)`,
        )
        .bind(chatId, profileA, profileB, reqRow.sender_id, now),
      db
        .prepare(
          'INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)',
        )
        .bind(chatId, profileA),
      db
        .prepare(
          'INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count) VALUES (?, ?, 0)',
        )
        .bind(chatId, profileB),
    ]);

    try {
      const profiles = await db
        .prepare('SELECT id, user_id, username, name, avatar_url FROM user_profiles WHERE id IN (?, ?)')
        .bind(reqRow.sender_id, reqRow.receiver_id)
        .all<{
          id: string;
          user_id: string;
          username: string;
          name: string | null;
          avatar_url: string | null;
        }>();
      const byId = new Map((profiles.results ?? []).map((p) => [p.id, p]));
      const senderProf = byId.get(reqRow.sender_id);
      const receiverProf = byId.get(reqRow.receiver_id);
      const owners = await profileUserMap(db, [reqRow.sender_id, reqRow.receiver_id]);
      const senderUserId = owners.get(reqRow.sender_id);
      const receiverUserId = owners.get(reqRow.receiver_id);
      const recipients = [...new Set([senderUserId, receiverUserId].filter((v): v is string => Boolean(v)))];
      await notifyInboxes(env, recipients, (targetUserId) => {
        const peer = targetUserId === receiverUserId ? senderProf : receiverProf;
        if (!peer) return [];
        return [
          {
            type: 'chat_upsert',
            chat: {
              id: chatId,
              conversant: {
                id: peer.id,
                profile_id: peer.id,
                username: peer.username,
                name: peer.name ?? null,
                avatar_url: peer.avatar_url ?? null,
              },
              disappearingTimer: 0,
              initiatedById: reqRow.sender_id,
              lastMessageAt: null,
              lastMessagePreview: reqRow.content ?? null,
              unreadCount: 0,
              createdAt: now,
              isPinned: false,
              isMuted: false,
              isRestricted: false,
            },
          } as InboxEvent,
        ];
      });
    } catch {
      // Repairable via REST resync.
    }

    return json({
      accepted: true,
      type: 'message',
      chatId,
      initialContent: reqRow.content ?? null,
    });
  },
);
