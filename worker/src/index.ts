import { Router } from 'itty-router';
import { authRouter } from './routes/auth.js';
import { chatsRouter } from './routes/chats.js';
import { devicesRouter } from './routes/devices.js';
import { messagesRouter } from './routes/messages.js';
import { keysRouter } from './routes/keys.js';
import { pairingRouter } from './routes/pairing.js';
import { mediaRouter } from './routes/media.js';
import { stickersRouter } from './routes/stickers.js';
import { usersRouter } from './routes/users.js';
import { accountsRouter } from './routes/accounts.js';
import { profilesRouter } from './routes/profiles.js';
import { requestsRouter } from './routes/requests.js';
import { updateRouter } from './routes/update.js';
import { pushRouter } from './routes/push.js';
import { flicksRouter } from './routes/flicks.js';
import { inboxRouter } from './routes/inbox.js';
import { notesRouter } from './routes/notes.js';
import { p2pRouter } from './routes/p2p.js';
import { callsRouter } from './routes/calls.js';
import { handlePreflight, withCors } from './middleware/cors.js';
import { cleanExpiredMessages, cleanExpiredNotes } from './services/expiry.js';
import { purgeExpiredMedia } from './services/media_purge.js';
import { pruneOperationalData } from './services/maintenance.js';
import { ChatRoom } from './sockets/chatRoom.js';
import type { Env } from './types.js';
import { verifyJWT } from './utils/jwt.js';
import { getSqlDb } from './database/turso.js';
import { ensureTursoIndexes } from './database/indexes.js';

const router = Router();

router.get('/health', () => new Response(JSON.stringify({ ok: true }), {
  status: 200,
  headers: { 'Content-Type': 'application/json' },
}));

router.get('/api/health', () => new Response(JSON.stringify({ ok: true }), {
  status: 200,
  headers: { 'Content-Type': 'application/json' },
}));

const routers = [authRouter, usersRouter, accountsRouter, profilesRouter, requestsRouter, chatsRouter, messagesRouter, keysRouter, pairingRouter, mediaRouter, stickersRouter, devicesRouter, updateRouter, pushRouter, flicksRouter, inboxRouter, notesRouter, p2pRouter, callsRouter];

export default {
  async fetch(request: Request, env: Env, _ctx: ExecutionContext): Promise<Response> {
    if (request.method === 'OPTIONS') {
      return handlePreflight(env, request);
    }

    const db = getSqlDb(env, request);
    _ctx.waitUntil(ensureTursoIndexes(db));
    const url = new URL(request.url);
    const inboxMatch = url.pathname === '/api/ws/inbox';
    const wsMatch = url.pathname.match(/^\/api\/ws\/([^/]+)$/);
    if ((inboxMatch || wsMatch) && request.headers.get('Upgrade')?.toLowerCase() === 'websocket') {
      const token = url.searchParams.get('token');

      if (!token) {
        return new Response(JSON.stringify({ error: 'Missing token' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }

      let payload: Record<string, unknown> | null;
      try {
        payload = await verifyJWT(token, env.JWT_SECRET);
      } catch (error) {
        console.error('WebSocket authentication failed', error);
        return new Response(JSON.stringify({ error: 'Invalid or expired token' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      const userId = payload?.['sub'];
      if (typeof userId !== 'string') {
        return new Response(JSON.stringify({ error: 'Invalid or expired token' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }

      if (inboxMatch) {
        const doId = env.CHAT_ROOM.idFromName(`inbox:${userId}`);
        const stub = env.CHAT_ROOM.get(doId);
        return stub.fetch(new Request(
          `https://internal/ws?token=${encodeURIComponent(token)}`,
          { headers: request.headers, method: request.method },
        ));
      }

      const chatId = wsMatch![1];
      const requestedProfileId =
        url.searchParams.get('profileId') ?? request.headers.get('X-Profile-Id');
      const wsAccess = requestedProfileId
        ? await db
            .prepare(
              `SELECT up.id AS profile_id, c.id AS chat_id
               FROM user_profiles up
               LEFT JOIN chats c ON c.id = ? AND (c.profile_a_id = up.id OR c.profile_b_id = up.id)
               WHERE up.id = ? AND up.user_id = ?
               LIMIT 1`,
            )
            .bind(chatId, requestedProfileId, userId)
            .first<{ profile_id: string; chat_id: string | null }>()
        : await db
            .prepare(
              `SELECT up.id AS profile_id, c.id AS chat_id
               FROM user_profiles up
               LEFT JOIN chats c ON c.id = ? AND (c.profile_a_id = up.id OR c.profile_b_id = up.id)
               WHERE up.user_id = ?
               ORDER BY up.profile_number ASC
               LIMIT 1`,
            )
            .bind(chatId, userId)
            .first<{ profile_id: string; chat_id: string | null }>();

      if (!wsAccess) {
        return new Response(
          JSON.stringify({ error: requestedProfileId ? 'Invalid profile' : 'Profile not found' }),
          {
            status: 403,
            headers: { 'Content-Type': 'application/json' },
          },
        );
      }
      const profileId = wsAccess.profile_id;
      if (!wsAccess.chat_id) {
        return new Response(JSON.stringify({ error: 'Chat not found' }), {
          status: 403,
          headers: { 'Content-Type': 'application/json' },
        });
      }

      const doId = env.CHAT_ROOM.idFromName(chatId);
      const stub = env.CHAT_ROOM.get(doId);

      const deviceIdParam = url.searchParams.get('deviceId');
      const deviceHashParam =
        url.searchParams.get('deviceHash') ?? request.headers.get('X-Device-Rate-Limit-Hash');
      const doUrl = new URL('https://internal/ws');
      doUrl.searchParams.set('token', token);
      doUrl.searchParams.set('profileId', profileId);
      if (deviceIdParam) doUrl.searchParams.set('deviceId', deviceIdParam);
      if (deviceHashParam) doUrl.searchParams.set('deviceHash', deviceHashParam);
      const doRequest = new Request(
        doUrl.toString(),
        {
          headers: request.headers,
          method: request.method,
        },
      );
      return stub.fetch(doRequest);
    }

    try {
      const healthResponse = await router.fetch(request, env, _ctx);
      if (healthResponse) {
        return withCors(healthResponse, env, request);
      }

      for (const routeHandler of routers) {
        const response = await routeHandler.fetch(request, env, _ctx);
        if (response) {
          return withCors(response, env, request);
        }
      }
    } catch (error) {
      console.error('Worker request failed', error);
      return withCors(
        new Response(JSON.stringify({ error: 'Internal server error' }), {
          status: 500,
          headers: { 'Content-Type': 'application/json' },
        }),
        env,
        request,
      );
    }

    return withCors(
      new Response(JSON.stringify({ error: 'Not found' }), {
        status: 404,
        headers: { 'Content-Type': 'application/json' },
      }),
      env,
      request,
    );
  },

  async scheduled(_controller: ScheduledController, env: Env): Promise<void> {
    const db = getSqlDb(env);
    await ensureTursoIndexes(db);
    const tasks: Array<() => Promise<void>> = [
      () => cleanExpiredMessages(env),
      () => cleanExpiredNotes(env),
      () => purgeExpiredMedia(db, env),
      () => pruneOperationalData(env),
    ];
    for (const task of tasks) {
      try {
        await task();
      } catch (error) {
        console.error('Scheduled maintenance task failed', error);
      }
    }
  },
};

export { ChatRoom };
export { router };
