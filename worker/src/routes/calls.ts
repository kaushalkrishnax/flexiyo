import { Router, IRequest } from 'itty-router';
import { z } from 'zod';
import type { AuthenticatedRequest, Env } from '../types.js';
import { authMiddleware } from '../middleware/auth.js';
import { readJsonBody } from '../utils/http.js';
import { getSqlDb } from '../database/turso.js';
import { postChatRoomJson } from '../utils/durableObject.js';
import { notifyInboxes, type InboxEvent } from '../services/inbox.js';
import { sendDataOnlyPushToUser } from '../services/push.js';
import { sendWebPush } from '../services/webPush.js';
import { profileUserMap } from '../services/profileIdentity.js';

export const callsRouter = Router({ base: '/api/calls' });

const DEFAULT_STUN_SERVERS = [
  'stun:stun.cloudflare.com:3478',
  'stun:stun.l.google.com:19302',
];

const CALL_EVENTS = [
  'call_invite',
  'call_answer',
  'call_decline',
  'call_cancel',
  'call_end',
] as const;

const callNotifySchema = z.object({
  chatId: z.string().min(1).max(128),
  callId: z.string().uuid('callId must be a valid UUID'),
  event: z.enum(CALL_EVENTS),
  callType: z.enum(['voice', 'video']).optional(),
  reason: z.string().max(80).optional(),
  sdp: z.string().max(65536).optional(),
  sdpType: z.string().max(32).optional(),
});

callsRouter.post(
  '/ice-servers',
  authMiddleware,
  async (_request: IRequest, env: Env) => {
    const keyId = env.CLOUDFLARE_TURN_KEY_ID?.trim();
    const apiToken = env.CLOUDFLARE_TURN_API_TOKEN?.trim();

    if (keyId && apiToken) {
      try {
        const res = await fetch(
          `https://rtc.live.cloudflare.com/v1/turn/keys/${encodeURIComponent(keyId)}/credentials/generate-ice-servers`,
          {
            method: 'POST',
            headers: {
              Authorization: `Bearer ${apiToken}`,
              'Content-Type': 'application/json',
            },
            body: JSON.stringify({ ttl: 3600 }),
          },
        );
        if (res.ok) {
          const data = (await res.json()) as {
            iceServers?: Array<{
              urls: string | string[];
              username?: string;
              credential?: string;
            }>;
          };
          if (Array.isArray(data.iceServers) && data.iceServers.length > 0) {
            return Response.json({
              iceServers: data.iceServers,
              turnEnabled: true,
            });
          }
        }
      } catch (err) {
        console.warn('Cloudflare Realtime TURN fetch failed', err);
      }
    }

    return Response.json({
      iceServers: [{ urls: DEFAULT_STUN_SERVERS }],
      turnEnabled: false,
    });
  },
);

callsRouter.post(
  '/notify',
  authMiddleware,
  async (request: IRequest, env: Env, ctx?: ExecutionContext) => {
    const authReq = request as unknown as AuthenticatedRequest;
    const userId = authReq.user.sub;
    const profileId = authReq.profileId;

    const bodyResult = await readJsonBody(request);
    if (!bodyResult.ok) return bodyResult.response;

    const parsed = callNotifySchema.safeParse(bodyResult.body);
    if (!parsed.success) {
      return Response.json(
        { error: parsed.error.issues[0]?.message ?? 'Invalid call payload' },
        { status: 400 },
      );
    }

    const { chatId, callId, event, callType, reason, sdp, sdpType } = parsed.data;
    const db = getSqlDb(env, request);

    const chatRow = await db
      .prepare(
        `SELECT id, profile_a_id, profile_b_id
         FROM chats
         WHERE id = ?
         LIMIT 1`,
      )
      .bind(chatId)
      .first<{ id: string; profile_a_id: string; profile_b_id: string }>();

    if (!chatRow) {
      return Response.json({ error: 'Chat not found' }, { status: 404 });
    }

    const isMember =
      chatRow.profile_a_id === profileId || chatRow.profile_b_id === profileId;
    if (!isMember) {
      return Response.json({ error: 'Forbidden' }, { status: 403 });
    }

    const peerProfileId =
      chatRow.profile_a_id === profileId
        ? chatRow.profile_b_id
        : chatRow.profile_a_id;

    if (event === 'call_invite') {
      const [senderCheck, peerCheck] = await db.batch([
        db
          .prepare('SELECT user_id, deactivated_at FROM user_profiles WHERE id = ? LIMIT 1')
          .bind(profileId),
        db
          .prepare('SELECT user_id, deactivated_at FROM user_profiles WHERE id = ? LIMIT 1')
          .bind(peerProfileId),
      ]);
      const senderState = senderCheck.results?.[0] as
        | { user_id: string; deactivated_at: number | null }
        | undefined;
      const peerState = peerCheck.results?.[0] as
        | { user_id: string; deactivated_at: number | null }
        | undefined;
      if (!peerState || senderState?.deactivated_at != null || peerState.deactivated_at != null) {
        return Response.json({ error: 'Account unavailable' }, { status: 403 });
      }
      const blockedRow = await db
        .prepare(
          `SELECT 1 AS ok FROM user_blocks
           WHERE (blocker_id = ? AND blocked_id = ?)
              OR (blocker_id = ? AND blocked_id = ?)
           LIMIT 1`,
        )
        .bind(userId, peerState.user_id, peerState.user_id, userId)
        .first<{ ok: number }>();
      if (blockedRow) {
        return Response.json({ error: 'Account unavailable' }, { status: 403 });
      }
    }

    const senderProfile = await db
      .prepare(
        `SELECT username, name, avatar_url
         FROM user_profiles
         WHERE id = ?
         LIMIT 1`,
      )
      .bind(profileId)
      .first<{ username: string; name: string | null; avatar_url: string | null }>();

    const callerUsername = senderProfile?.username ?? 'Someone';
    const callerDisplayName =
      senderProfile?.name && senderProfile.name.trim().length > 0
        ? senderProfile.name.trim()
        : callerUsername;
    const callerAvatarUrl = senderProfile?.avatar_url ?? '';

    const userMap = await profileUserMap(db, [profileId, peerProfileId]);
    const peerUserId = userMap.get(peerProfileId) ?? null;

    const now = Date.now();
    const relayPayload: InboxEvent = {
      type: 'call_signal',
      signalType: event,
      callId,
      chatId,
      callType: callType ?? 'voice',
      senderProfileId: profileId,
      senderUserId: userId,
      callerUsername,
      callerDisplayName,
      callerAvatarUrl,
      reason: reason ?? '',
      sdp: sdp ?? '',
      sdpType: sdpType ?? '',
      ts: now,
    };

    const dispatch = (async () => {
      let roomDelivered = 0;
      try {
        const doRes = await postChatRoomJson(env, chatId, '/broadcast', {
          events: [relayPayload],
        });
        if (doRes.ok) {
          const body = (await doRes.json().catch(() => null)) as {
            delivered?: number;
          } | null;
          roomDelivered = body?.delivered ?? 0;
        }
      } catch {
        roomDelivered = 0;
      }

      if (peerUserId) {
        try {
          await notifyInboxes(env, [peerUserId], () => [relayPayload]);
        } catch {
          // Best effort inbox relay
        }

        const shouldPush =
          event === 'call_invite' ||
          event === 'call_cancel' ||
          event === 'call_decline' ||
          event === 'call_end' ||
          roomDelivered === 0;

        if (shouldPush) {
          const pushData: Record<string, string> = {
            type: event,
            callId,
            chatId,
            callType: callType ?? 'voice',
            callerProfileId: profileId,
            callerUsername,
            callerDisplayName,
            callerAvatarUrl,
            reason: reason ?? '',
            ts: String(now),
          };
          await sendDataOnlyPushToUser(env, peerUserId, pushData);
          const { results: webRows } = await db
            .prepare(
              'SELECT token FROM push_tokens WHERE user_id = ? AND platform = ?',
            )
            .bind(peerUserId, 'web')
            .all<{ token: string }>();
          const webTokens = (webRows ?? []).map((row) => row.token);
          if (webTokens.length > 0) {
            await Promise.allSettled(
              webTokens.map((webToken) =>
                sendWebPush(env, db, webToken, {
                  title: `${callerUsername} is calling`,
                  body:
                    callType === 'video'
                      ? 'Incoming video call'
                      : 'Incoming voice call',
                  tag: `call:${callId}`,
                  data: pushData,
                }),
              ),
            );
          }
        }
      }
    })();

    if (ctx) {
      ctx.waitUntil(dispatch);
    } else {
      await dispatch;
    }

    return Response.json({
      ok: true,
      callId,
      chatId,
      event,
      ts: now,
    });
  },
);
