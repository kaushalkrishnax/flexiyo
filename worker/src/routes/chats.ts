import { IRequest, Router } from 'itty-router';
import { z } from 'zod';
import type {
  Env,
  AuthenticatedRequest,
  ChatRow,
} from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { generateId } from '../utils/crypto.js';
import {
  listAllChats,
  listChats,
  mapChatRow,
  parseScope,
} from '../services/chatList.js';
import { notifyInboxes } from '../services/inbox.js';
import { sendPushToUser } from '../services/push.js';
import type { InboxEvent } from '../services/inbox.js';
import { readJsonBody } from '../utils/http.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { profileUserMap } from '../services/profileIdentity.js';

export const chatsRouter = Router({ base: '/api/chats' });

const createChatSchema = z
  .object({
    participantId: z.string().uuid('participantId must be a valid UUID').optional(),
    participantProfileId: z.string().min(1).optional(),
  })
  .refine((data) => Boolean(data.participantId || data.participantProfileId), {
    message: 'participantId or participantProfileId is required',
  });
const requestDecisionSchema = z.object({
  action: z.enum(['accept', 'reject']),
});

const VALID_TIMERS = [-1, 0, 3600, 21600, 86400, 604800] as const;
const disappearingTimerSchema = z.object({
  timer: z.union([
    z.literal(0),
    z.literal(-1),
    z.literal(3600),
    z.literal(21600),
    z.literal(86400),
    z.literal(604800),
  ]),
});

interface ParticipantProfileRow {
  id: string;
  user_id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

async function getChatForMember(
  chatId: string,
  profileId: string,
  db: SqlDatabase,
): Promise<ChatRow | null> {
  const conv = await db
    .prepare(
      `SELECT * FROM chats WHERE id = ?
       AND (profile_a_id = ? OR profile_b_id = ?)`,
    )
    .bind(chatId, profileId, profileId)
    .first<ChatRow>();
  return conv ?? null;
}

export interface ChatAccessRow extends ChatRow {
  is_blocked: number;
  peer_deactivated?: number;
}

export async function getChatAccess(
  chatId: string,
  profileId: string,
  db: SqlDatabase,
): Promise<ChatAccessRow | null> {
  const conv = await db
    .prepare(
      `SELECT c.*,
         EXISTS (
           SELECT 1 FROM user_blocks ub
           JOIN user_profiles pa ON pa.id = c.profile_a_id
           JOIN user_profiles pb ON pb.id = c.profile_b_id
           JOIN user_profiles pm ON pm.id = ?
           WHERE (ub.blocker_id = pm.user_id AND ub.blocked_id =
                   CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END)
              OR (ub.blocker_id =
                   CASE WHEN c.profile_a_id = ? THEN pb.user_id ELSE pa.user_id END
                  AND ub.blocked_id = pm.user_id)
         ) AS is_blocked,
         CASE
           WHEN (CASE WHEN c.profile_a_id = ? THEN pb2.deactivated_at ELSE pa2.deactivated_at END) IS NOT NULL
             THEN 1
           ELSE 0
         END AS peer_deactivated
       FROM chats c
       JOIN user_profiles pa2 ON pa2.id = c.profile_a_id
       JOIN user_profiles pb2 ON pb2.id = c.profile_b_id
       WHERE c.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)`,
    )
    .bind(profileId, profileId, profileId, profileId, chatId, profileId, profileId)
    .first<ChatAccessRow>();
  return conv ?? null;
}

async function resolveParticipantProfile(
  db: SqlDatabase,
  profileId: string | undefined,
  userId: string | undefined,
): Promise<ParticipantProfileRow | null> {
  if (profileId) {
    const byProfile = await db
      .prepare('SELECT id, user_id, username, name, avatar_url FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(profileId)
      .first<ParticipantProfileRow>();
    if (byProfile) return byProfile;
  }
  const legacyUserId = userId ?? profileId;
  if (!legacyUserId) return null;
  const byUser = await db
    .prepare(
      `SELECT id, user_id, username, name, avatar_url FROM user_profiles
       WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1`,
    )
    .bind(legacyUserId)
    .first<ParticipantProfileRow>();
  return byUser ?? null;
}

chatsRouter.post(
  '/',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myUserId = authReq.user.sub;
    const myProfileId = authReq.profileId;
    const db = getSqlDb(env, request as unknown as Request);

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const body = bodyResult.body;

    const parsed = createChatSchema.safeParse(body);
    if (!parsed.success) {
      return new Response(
        JSON.stringify({ error: 'Validation failed', details: parsed.error.flatten() }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const participant = await resolveParticipantProfile(
      db,
      parsed.data.participantProfileId,
      parsed.data.participantId,
    );
    if (!participant) {
      return new Response(JSON.stringify({ error: 'Participant profile not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    if (participant.id === myProfileId) {
      return new Response(JSON.stringify({ error: 'Cannot start a chat with yourself' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const myProfile = await db
      .prepare('SELECT username FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(myProfileId)
      .first<{ username: string }>();

    const [profileA, profileB] =
      myProfileId < participant.id
        ? [myProfileId, participant.id]
        : [participant.id, myProfileId];

    const existing = await db.prepare(
      `SELECT c.*, COALESCE(cus.unread_count, 0) AS unread_count
       FROM chats c
       LEFT JOIN chat_user_state cus
         ON cus.chat_id = c.id AND cus.profile_id = ?
       WHERE c.profile_a_id = ? AND c.profile_b_id = ?`,
    )
      .bind(myProfileId, profileA, profileB)
      .first<ChatRow & { unread_count: number }>();

    if (existing) {
      const conversant = {
        id: existing.profile_a_id === myProfileId ? existing.profile_b_id : existing.profile_a_id,
        profile_id: existing.profile_a_id === myProfileId ? existing.profile_b_id : existing.profile_a_id,
        username: participant.username,
        name: participant.name ?? null,
        avatar_url: participant.avatar_url ?? null,
      };

      return new Response(
        JSON.stringify({
          id: existing.id,
          conversant,
          disappearingTimer: existing.disappearing_timer,
          initiatedById: existing.initiated_by_profile_id,
          lastMessageAt: existing.last_message_at,
          unreadCount: existing.unread_count ?? 0,
          createdAt: existing.created_at,
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const participantPrivacy = await db
      .prepare('SELECT is_private FROM user_profiles WHERE id = ? LIMIT 1')
      .bind(participant.id)
      .first<{ is_private: number }>();
    if (participantPrivacy?.is_private === 1) {
      const follows = await db
        .prepare(
          'SELECT 1 AS ok FROM followers WHERE follower_profile_id = ? AND following_profile_id = ? LIMIT 1',
        )
        .bind(myProfileId, participant.id)
        .first<{ ok: number }>();
      if (!follows) {
        return new Response(
          JSON.stringify({ error: 'Follow this private account before sending a message request' }),
          { status: 403, headers: { 'Content-Type': 'application/json' } },
        );
      }
    }

    const convId = generateId();
    const now = Math.floor(Date.now() / 1000);

    await db.batch([
      db.prepare(
        `INSERT INTO chats
           (id, profile_a_id, profile_b_id, initiated_by_profile_id, disappearing_timer, created_at)
         VALUES (?, ?, ?, ?, 0, ?)`,
      ).bind(convId, profileA, profileB, myProfileId, now),
      db.prepare(
        `INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count)
         VALUES (?, ?, 0)`,
      ).bind(convId, profileA),
      db.prepare(
        `INSERT OR IGNORE INTO chat_user_state (chat_id, profile_id, unread_count)
         VALUES (?, ?, 0)`,
      ).bind(convId, profileB),
    ]);

    let activeUsers = new Set<string>();
    try {
      const requesterName = myProfile?.username ?? 'unknown';
      activeUsers = await notifyInboxes(env, [myUserId, participant.user_id], (targetUserId) => [
        {
          type: 'chat_upsert',
          chat: {
            id: convId,
            conversant:
              targetUserId === myUserId
                ? { id: participant.id, username: participant.username }
                : { id: myProfileId, username: requesterName },
            disappearingTimer: 0,
            requestStatus: 'pending',
            initiatedById: myProfileId,
            lastMessageAt: null,
            lastMessagePreview: null,
            unreadCount: 0,
            createdAt: now,
            isPinned: false,
            isMuted: false,
            isRestricted: false,
          },
        } as InboxEvent,
      ]);
    } catch {
      // List stays repairable via REST resync.
    }

    try {
      if (!activeUsers.has(participant.user_id)) {
        await sendPushToUser(env, participant.user_id, {
          title: myProfile?.username ?? 'New message request',
          body: 'Sent you a message request',
          data: { type: 'request', chatId: convId },
        });
      }
    } catch {
      // Push failures must not abort chat creation.
    }

    return new Response(
      JSON.stringify({
        id: convId,
        conversant: {
          id: participant.id,
          profile_id: participant.id,
          username: participant.username,
          name: participant.name ?? null,
          avatar_url: participant.avatar_url ?? null,
        },
        disappearingTimer: 0,
        requestStatus: 'pending',
        initiatedById: myProfileId,
        lastMessageAt: null,
        unreadCount: 0,
        createdAt: now,
        myUsername: myProfile?.username,
      }),
      { status: 201, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

chatsRouter.patch(
  '/:id/request',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const chat = await getChatForMember(id, myProfileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Message request not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = requestDecisionSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return new Response(JSON.stringify({ error: 'Invalid request action' }), {
        status: 400,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    if (chat.initiated_by_profile_id === myProfileId) {
      return new Response(JSON.stringify({ error: 'Only the recipient can respond to a request' }), {
        status: 403,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const nextStatus = parsed.data.action === 'accept' ? 'accepted' : 'rejected';

    try {
      await postChatRoomJson(env, id, '/broadcast', {
        events: [
          {
            type: nextStatus === 'accepted' ? 'request_accepted' : 'request_rejected',
            chatId: id,
            changedBy: myProfileId,
          },
        ],
      });
    } catch {
      // Database status remains authoritative if no room socket is open.
    }

    try {
      const otherProfileId =
        chat.profile_a_id === myProfileId ? chat.profile_b_id : chat.profile_a_id;
      const [namesResult, stateResult] = await db.batch([
        db.prepare(
          `SELECT id, username, user_id FROM user_profiles
           WHERE id IN (?, ?)`,
        ).bind(myProfileId, otherProfileId),
        db.prepare(
          `SELECT profile_id, unread_count FROM chat_user_state
           WHERE chat_id = ? AND profile_id IN (?, ?)`,
        ).bind(id, myProfileId, otherProfileId),
      ]);
      const profileRows = (namesResult.results ?? []) as Array<{
        id: string;
        username: string;
        user_id: string;
      }>;
      const names = new Map(profileRows.map((u) => [u.id, u.username]));
      const owners = new Map(profileRows.map((u) => [u.id, u.user_id]));
      const unreadMap = new Map(
        ((stateResult.results ?? []) as Array<{ profile_id: string; unread_count: number }>).map(
          (s) => [s.profile_id, s.unread_count],
        ),
      );
      const myUserId = owners.get(myProfileId);
      const otherUserId = owners.get(otherProfileId);

      const upsertEvent = (targetProfileId: string) => ({
        type: 'chat_upsert',
        chat: {
          id,
          conversant: {
            id: targetProfileId === myProfileId ? otherProfileId : myProfileId,
            username:
              targetProfileId === myProfileId
                ? names.get(otherProfileId) ?? 'unknown'
                : names.get(myProfileId) ?? 'unknown',
          },
          disappearingTimer: chat.disappearing_timer ?? 0,
          requestStatus: nextStatus,
          initiatedById: chat.initiated_by_profile_id,
          lastMessageAt: chat.last_message_at ?? null,
          lastMessagePreview: null,
          unreadCount: unreadMap.get(targetProfileId) ?? 0,
          createdAt: chat.created_at,
          isPinned: false,
          isMuted: false,
          isRestricted: false,
        },
      });
      const recipients = [...new Set([myUserId, otherUserId].filter((v): v is string => Boolean(v)))];
      await notifyInboxes(env, recipients, (targetUserId) =>
        [upsertEvent(targetUserId === myUserId ? myProfileId : otherProfileId) as InboxEvent],
      );
    } catch {
      // Repairable via REST resync on next refresh.
    }

    return new Response(JSON.stringify({ requestStatus: nextStatus }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

chatsRouter.get(
  '/',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const profileId = authReq.profileId;
    const userId = authReq.user.sub;
    const url = new URL(request.url);
    const scope = parseScope(url);

    if (scope === 'all') {
      const rawLimit = Number(url.searchParams.get('limit') ?? '0');
      const rawOffset = Number(url.searchParams.get('offset') ?? '0');
      const includeMessages = url.searchParams.get('includeMessages') === '1';
      const { chats, requests, hasMore, initialMessages } = await listAllChats(
        env,
        profileId,
        userId,
        {
          limit: Number.isFinite(rawLimit) && rawLimit > 0 ? rawLimit : undefined,
          offset: Number.isFinite(rawOffset) && rawOffset >= 0 ? rawOffset : 0,
          includeMessages,
        },
      );
      return new Response(
        JSON.stringify({
          chats: chats.map((row) => mapChatRow(row)),
          requests: requests.map((row) => mapChatRow(row)),
          hasMore,
          initialMessages,
        }),
        { status: 200, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const rows = await listChats(env, profileId, userId, scope);
    return new Response(JSON.stringify(rows.map((row) => mapChatRow(row))), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

chatsRouter.get(
  '/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const row = await db.prepare(
      `SELECT
         c.id,
         c.disappearing_timer,
         c.initiated_by_profile_id,
         c.last_message_at,
         c.last_message_sender_profile_id,
         c.created_at,
         CASE WHEN c.profile_a_id = ? THEN c.profile_a_restricted ELSE c.profile_b_restricted END AS is_restricted,
         COALESCE(cus.unread_count, 0) AS unread_count,
         cus.peer_seen_at,
         p.id AS conversant_id,
         COALESCE(p.username, 'unknown') AS conversant_username,
         p.name AS conversant_name,
         p.avatar_url AS conversant_avatar_url,
         p.deactivated_at AS conversant_deactivated_at,
         EXISTS (
           SELECT 1 FROM user_blocks ub
           WHERE (ub.blocker_id = ? AND ub.blocked_id = p.user_id)
              OR (ub.blocker_id = p.user_id AND ub.blocked_id = ?)
         ) AS is_blocked_either
       FROM chats c
       JOIN user_profiles p
         ON p.id = CASE WHEN c.profile_a_id = ? THEN c.profile_b_id ELSE c.profile_a_id END
       LEFT JOIN chat_user_state cus
         ON cus.chat_id = c.id AND cus.profile_id = ?
       WHERE c.id = ? AND (c.profile_a_id = ? OR c.profile_b_id = ?)`,
    )
      .bind(
        myProfileId,
        authReq.user.sub,
        authReq.user.sub,
        myProfileId,
        myProfileId,
        id,
        myProfileId,
        myProfileId,
      )
      .first<{
        id: string;
        disappearing_timer: number;
        initiated_by_profile_id: string | null;
        last_message_at: number | null;
        last_message_sender_profile_id: string | null;
        created_at: number;
        is_restricted: number;
        unread_count: number;
        peer_seen_at: number | null;
        conversant_id: string;
        conversant_username: string;
        conversant_name: string | null;
        conversant_avatar_url: string | null;
        conversant_deactivated_at: number | null;
        is_blocked_either: number;
      }>();

    if (!row) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const isAvailable =
      row.conversant_deactivated_at == null && row.is_blocked_either !== 1;

    return new Response(
      JSON.stringify({
        id: row.id,
        conversant: isAvailable
          ? {
              id: row.conversant_id,
              profile_id: row.conversant_id,
              username: row.conversant_username,
              name: row.conversant_name ?? null,
              avatar_url: row.conversant_avatar_url ?? null,
              is_available: true,
            }
          : {
              id: row.conversant_id,
              profile_id: row.conversant_id,
              is_available: false,
            },
        disappearingTimer: row.disappearing_timer,
        initiatedById: row.initiated_by_profile_id,
        lastMessageAt: row.last_message_at,
        lastMessagePreview: null,
        unreadCount: row.is_restricted === 1 ? 0 : row.unread_count,
        peerSeenAt: row.peer_seen_at ?? null,
        lastMessageIsMine: row.last_message_sender_profile_id === myProfileId,
        isRestricted: row.is_restricted === 1,
        isAvailable,
        createdAt: row.created_at,
      }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

chatsRouter.patch(
  '/:id/disappearing',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const conv = await getChatForMember(id, myProfileId, db);
    if (!conv) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;
    const parsed = disappearingTimerSchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return new Response(
        JSON.stringify({
          error: 'Validation failed',
          details: parsed.error.flatten(),
          validValues: VALID_TIMERS,
        }),
        { status: 400, headers: { 'Content-Type': 'application/json' } },
      );
    }

    const { timer } = parsed.data;

    const updateStmts = [
      db.prepare('UPDATE chats SET disappearing_timer = ? WHERE id = ?').bind(timer, id),
      ...(timer === 0
        ? [db.prepare('UPDATE messages SET expires_at = NULL WHERE chat_id = ?').bind(id)]
        : []),
    ];

    const [, , owners] = await Promise.all([
      db.batch(updateStmts),
      postChatRoomJson(env, id, '/broadcast', {
        events: [
          {
            type: 'disappearing_timer_changed',
            chatId: id,
            timer,
            changedBy: myProfileId,
          },
        ],
      }),
      profileUserMap(db, [conv.profile_a_id, conv.profile_b_id]),
    ]);
    await notifyInboxes(env, [...new Set(owners.values())], () => [
      { type: 'chat_refresh', chatId: id },
    ]);

    return new Response(
      JSON.stringify({ chatId: id, disappearingTimer: timer }),
      { status: 200, headers: { 'Content-Type': 'application/json' } },
    );
  },
);

chatsRouter.post(
  '/:id/block',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const chat = await getChatForMember(id, myProfileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const otherProfileId =
      chat.profile_a_id === myProfileId ? chat.profile_b_id : chat.profile_a_id;
    const owners = await profileUserMap(db, [otherProfileId]);
    const otherUserId = owners.get(otherProfileId);
    if (!otherUserId) {
      return new Response(JSON.stringify({ error: 'User not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    const blockId = generateId();
    const now = Math.floor(Date.now() / 1000);

    await db.prepare(
      `INSERT OR IGNORE INTO user_blocks (id, blocker_id, blocked_id, created_at)
       VALUES (?, ?, ?, ?)`,
    )
      .bind(blockId, authReq.user.sub, otherUserId, now)
      .run();

    return new Response(JSON.stringify({ blocked: true, profileId: otherProfileId }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

chatsRouter.delete(
  '/:id/block',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const chat = await getChatForMember(id, myProfileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const otherProfileId =
      chat.profile_a_id === myProfileId ? chat.profile_b_id : chat.profile_a_id;
    const owners = await profileUserMap(db, [otherProfileId]);
    const otherUserId = owners.get(otherProfileId);
    if (otherUserId) {
      await db.prepare(
        'DELETE FROM user_blocks WHERE blocker_id = ? AND blocked_id = ?',
      )
        .bind(authReq.user.sub, otherUserId)
        .run();
    }

    return new Response(JSON.stringify({ blocked: false, profileId: otherProfileId }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

chatsRouter.post(
  '/:id/restrict',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const chat = await getChatForMember(id, myProfileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const col =
      chat.profile_a_id === myProfileId
        ? 'profile_a_restricted'
        : 'profile_b_restricted';
    await db
      .prepare(`UPDATE chats SET ${col} = 1 WHERE id = ?`)
      .bind(id)
      .run();

    await notifyInboxes(env, [authReq.user.sub], () => [
      { type: 'chat_refresh', chatId: id },
    ]).catch(() => {});

    return new Response(JSON.stringify({ chatId: id, restricted: true }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

chatsRouter.delete(
  '/:id/restrict',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const myProfileId = authReq.profileId;
    const { id } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const chat = await getChatForMember(id, myProfileId, db);
    if (!chat) {
      return new Response(JSON.stringify({ error: 'Chat not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      });
    }

    const col =
      chat.profile_a_id === myProfileId
        ? 'profile_a_restricted'
        : 'profile_b_restricted';
    await db
      .prepare(`UPDATE chats SET ${col} = 0 WHERE id = ?`)
      .bind(id)
      .run();

    await notifyInboxes(env, [authReq.user.sub], () => [
      { type: 'chat_refresh', chatId: id },
    ]).catch(() => {});

    return new Response(JSON.stringify({ chatId: id, restricted: false }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);

export { getChatForMember };
