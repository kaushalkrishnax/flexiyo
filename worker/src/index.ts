import { attachRequestContainer, createAppContainer, getRequestContainer } from './container.js';
import { resolveIdOrShortId } from './core/base62.js';
import { ensureTursoIndexes } from './database/indexes.js';
import { handlePreflight, withCors } from './middleware/cors.js';
import { createAccountsRouter } from './modules/accounts/index.js';
import {
  createAccountResetRouter,
  runAdvanceResetsJob,
  runBudgetedResetDeletionJob,
} from './modules/account-reset/index.js';
import { createAuthRouter, createAuthV1Router } from './modules/auth/index.js';
import { createCallsRouter } from './modules/calls/index.js';
import { createChatsRouter } from './modules/chats/index.js';
import {
  createDataExportRouter,
  runBuildExportsJob,
  runCleanupExpiredExportsJob,
} from './modules/data-export/index.js';
import { createDevicesRouter } from './modules/devices/index.js';
import { createFlicksRouter } from './modules/flicks/index.js';
import { createGroupsRouter } from './modules/groups/index.js';
import { createHealthRouter } from './modules/health/index.js';
import { createInboxRouter } from './modules/inbox/index.js';
import { createKeyVaultRouter } from './modules/key-vault/index.js';
import { createKeysRouter } from './modules/keys/index.js';
import {
  runDeleteExpiredPurgedVaultsJob,
  runPruneOperationalDataJob,
} from './modules/maintenance/index.js';
import { createMediaRouter, runPurgeExpiredMediaJob } from './modules/media/index.js';
import { createMessagesRouter, runCleanExpiredMessagesJob } from './modules/messages/index.js';
import { createNotesRouter, runCleanExpiredNotesJob } from './modules/notes/index.js';
import { createNotificationsRouter } from './modules/notifications/index.js';
import { createP2pRouter } from './modules/p2p/index.js';
import { createProfilesRouter } from './modules/profiles/index.js';
import { createPushRouter } from './modules/push/index.js';
import { createReportsRouter } from './modules/reports/index.js';
import { createRequestsRouter } from './modules/requests/index.js';
import { createStickersRouter } from './modules/stickers/index.js';
import { createUpdateRouter } from './modules/update/index.js';
import { createUsersRouter } from './modules/users/index.js';
import { verifyJWT } from './ports/crypto.port.js';
import { ChatRoom } from './realtime/chat-room.js';
import { CallRoom } from './realtime/call-room.js';
import { GroupRoom } from './realtime/group-room.js';
import type { Env } from './types.js';

const router = createHealthRouter();

const routers = [
  createAuthRouter((req, env) => getRequestContainer(req, env).authService),
  createAuthV1Router((req, env) => getRequestContainer(req, env).authService),
  createUsersRouter((req, env) => getRequestContainer(req, env).usersService),
  createAccountsRouter((req, env) => getRequestContainer(req, env).accountsService),
  createProfilesRouter((req, env) => getRequestContainer(req, env).profilesService),
  createReportsRouter((req, env) => getRequestContainer(req, env).reportsService),
  createRequestsRouter((req, env) => getRequestContainer(req, env).requestsService),
  createChatsRouter((req, env) => getRequestContainer(req, env).chatsService),
  createGroupsRouter((req, env) => getRequestContainer(req, env).groupsService),
  createMessagesRouter((req, env) => getRequestContainer(req, env).messagesService),
  createKeysRouter((req, env) => getRequestContainer(req, env).keysService),
  createKeyVaultRouter((req, env) => getRequestContainer(req, env).keyVaultService),
  createDataExportRouter((req, env) => getRequestContainer(req, env).dataExportService),
  createAccountResetRouter((req, env) => getRequestContainer(req, env).accountResetService),
  createMediaRouter((req, env) => getRequestContainer(req, env).mediaService),
  createStickersRouter((req, env) => getRequestContainer(req, env).stickersService),
  createDevicesRouter((req, env) => getRequestContainer(req, env).devicesService),
  createUpdateRouter((req, env) => getRequestContainer(req, env).updateService),
  createPushRouter((req, env) => getRequestContainer(req, env).pushService),
  createFlicksRouter((req, env) => getRequestContainer(req, env).flicksService),
  createInboxRouter((req, env) => getRequestContainer(req, env).inboxService),
  createNotesRouter((req, env) => getRequestContainer(req, env).notesService),
  createNotificationsRouter((req, env) => getRequestContainer(req, env).notificationsService),
  createP2pRouter((req, env) => getRequestContainer(req, env).p2pService),
  createCallsRouter((req, env) => getRequestContainer(req, env).callsService),
];

export default {
  async fetch(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
    if (request.method === 'OPTIONS') {
      return handlePreflight(env, request);
    }

    const container = createAppContainer(env, ctx);
    attachRequestContainer(request, container);
    const db = container.db;
    ctx.waitUntil(ensureTursoIndexes(db));

    const url = new URL(request.url);
    const groupInvitePageMatch = url.pathname.match(/^\/j\/([0-9A-Za-z]{22})$/);
    if (groupInvitePageMatch && request.method === 'GET') {
      const code = groupInvitePageMatch[1];
      const escapeHtml = (value: string) =>
        value
          .replace(/&/g, '&amp;')
          .replace(/</g, '&lt;')
          .replace(/>/g, '&gt;')
          .replace(/"/g, '&quot;')
          .replace(/'/g, '&#39;');
      try {
        const preview = await container.groupsService.getInvitePreview(code, null);
        const title = escapeHtml(`${preview.name} • Flexiyo Group`);
        const rawDesc =
          preview.description?.trim() ||
          `Join ${preview.name} on Flexiyo (${preview.memberCount} members).`;
        const desc = escapeHtml(rawDesc);
        const inviteUrl = escapeHtml(preview.inviteUrl);
        const image = preview.avatarUrl && /^https?:\/\//i.test(preview.avatarUrl)
          ? escapeHtml(preview.avatarUrl)
          : `${escapeHtml(container.config.appBaseUrl)}/icons/Icon-512.png`;
        const html = `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width,initial-scale=1" />
  <title>${title}</title>
  <meta name="description" content="${desc}" />
  <meta name="robots" content="index,follow" />
  <link rel="canonical" href="${inviteUrl}" />
  <meta property="og:site_name" content="Flexiyo" />
  <meta property="og:type" content="website" />
  <meta property="og:title" content="${title}" />
  <meta property="og:description" content="${desc}" />
  <meta property="og:url" content="${inviteUrl}" />
  <meta property="og:image" content="${image}" />
  <meta name="twitter:card" content="summary_large_image" />
  <meta name="twitter:title" content="${title}" />
  <meta name="twitter:description" content="${desc}" />
  <meta name="twitter:image" content="${image}" />
</head>
<body>
  <main>
    <h1>${escapeHtml(preview.name)}</h1>
    <p>${desc}</p>
    <p>${preview.memberCount} members</p>
    <a href="flexiyo://j/${escapeHtml(preview.inviteCode)}">Open in Flexiyo</a>
  </main>
</body>
</html>`;
        return new Response(html, {
          status: 200,
          headers: {
            'Content-Type': 'text/html; charset=utf-8',
            'Cache-Control': 'public, max-age=300',
          },
        });
      } catch {
        return new Response('Group invite not found', {
          status: 404,
          headers: { 'Content-Type': 'text/plain; charset=utf-8' },
        });
      }
    }

    const inboxMatch = url.pathname === '/api/ws/inbox';
    const callWsMatch = url.pathname.match(/^\/api\/ws\/call\/([^/]+)$/);
    if (callWsMatch) {
      const ticket = url.searchParams.get('ticket');
      if (!ticket) {
        return new Response(JSON.stringify({ error: 'Missing ticket' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      let payload: Record<string, unknown> | null = null;
      try {
        payload = await verifyJWT(ticket, env.JWT_SECRET);
      } catch {
        payload = null;
      }
      if (!payload || payload.typ !== 'ws_ticket' || typeof payload.sub !== 'string') {
        return new Response(JSON.stringify({ error: 'Invalid or expired ticket' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      const userId = payload.sub;
      const callId = resolveIdOrShortId(callWsMatch[1]) ?? callWsMatch[1];
      const requestedProfileId =
        url.searchParams.get('profileId') ?? request.headers.get('X-Profile-Id');
      const profileRow = requestedProfileId
        ? await db
            .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
            .bind(requestedProfileId, userId)
            .first<{ id: string }>()
        : await db
            .prepare('SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1')
            .bind(userId)
            .first<{ id: string }>();
      if (!profileRow) {
        return new Response(JSON.stringify({ error: 'Profile not found' }), {
          status: 403,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      const doId = env.CALL_ROOM.idFromName(callId);
      const stub = env.CALL_ROOM.get(doId);
      const doUrl = new URL('https://internal/ws');
      doUrl.searchParams.set('ticket', ticket);
      doUrl.searchParams.set('callId', callId);
      doUrl.searchParams.set('profileId', profileRow.id);
      return stub.fetch(
        new Request(doUrl.toString(), {
          headers: request.headers,
          method: request.method,
        }),
      );
    }
    const groupWsMatch = url.pathname.match(/^\/api\/ws\/groups\/([^/]+)$/);
    const wsMatch = !groupWsMatch ? url.pathname.match(/^\/api\/ws\/([^/]+)$/) : null;
    if ((inboxMatch || groupWsMatch || wsMatch) && request.headers.get('Upgrade')?.toLowerCase() === 'websocket') {
      const ticket = url.searchParams.get('ticket');

      if (!ticket) {
        return new Response(JSON.stringify({ error: 'Missing ticket' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }

      let payload: Record<string, unknown> | null;
      try {
        payload = await verifyJWT(ticket, env.JWT_SECRET);
      } catch (error) {
        console.error('WebSocket authentication failed', error);
        return new Response(JSON.stringify({ error: 'Invalid or expired ticket' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }
      const userId = payload?.['sub'];
      if (!payload || payload['typ'] !== 'ws_ticket' || typeof userId !== 'string') {
        return new Response(JSON.stringify({ error: 'Invalid or expired ticket' }), {
          status: 401,
          headers: { 'Content-Type': 'application/json' },
        });
      }

      if (inboxMatch) {
        const doId = env.CHAT_ROOM.idFromName(`inbox:${userId}`);
        const stub = env.CHAT_ROOM.get(doId);
        return stub.fetch(
          new Request(`https://internal/ws?ticket=${encodeURIComponent(ticket)}`, {
            headers: request.headers,
            method: request.method,
          }),
        );
      }

      if (groupWsMatch) {
        const groupId = resolveIdOrShortId(groupWsMatch[1]) ?? groupWsMatch[1];
        const requestedProfileId =
          url.searchParams.get('profileId') ?? request.headers.get('X-Profile-Id');
        const profileRow = requestedProfileId
          ? await db
              .prepare('SELECT id FROM user_profiles WHERE id = ? AND user_id = ? LIMIT 1')
              .bind(requestedProfileId, userId)
              .first<{ id: string }>()
          : await db
              .prepare('SELECT id FROM user_profiles WHERE user_id = ? ORDER BY profile_number ASC LIMIT 1')
              .bind(userId)
              .first<{ id: string }>();
        if (!profileRow) {
          return new Response(JSON.stringify({ error: 'Profile not found' }), {
            status: 403,
            headers: { 'Content-Type': 'application/json' },
          });
        }
        const doId = env.GROUP_ROOM.idFromName(groupId);
        const stub = env.GROUP_ROOM.get(doId);
        const doUrl = new URL('https://internal/ws');
        doUrl.searchParams.set('ticket', ticket);
        doUrl.searchParams.set('groupId', groupId);
        doUrl.searchParams.set('profileId', profileRow.id);
        const deviceIdParam = url.searchParams.get('deviceId');
        if (deviceIdParam) doUrl.searchParams.set('deviceId', deviceIdParam);
        return stub.fetch(
          new Request(doUrl.toString(), {
            headers: request.headers,
            method: request.method,
          }),
        );
      }

      const chatId = resolveIdOrShortId(wsMatch![1]) ?? wsMatch![1];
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
      doUrl.searchParams.set('ticket', ticket);
      doUrl.searchParams.set('profileId', profileId);
      if (deviceIdParam) doUrl.searchParams.set('deviceId', deviceIdParam);
      if (deviceHashParam) doUrl.searchParams.set('deviceHash', deviceHashParam);
      return stub.fetch(
        new Request(doUrl.toString(), {
          headers: request.headers,
          method: request.method,
        }),
      );
    }

    try {
      const healthResponse = await router.fetch(request, env, ctx);
      if (healthResponse) {
        return withCors(healthResponse, env, request);
      }

      for (const routeHandler of routers) {
        const response = await routeHandler.fetch(request, env, ctx);
        if (response) {
          if (url.pathname === '/download-export') {
            return response;
          }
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
    const container = createAppContainer(env);
    await ensureTursoIndexes(container.db);
    const tasks: Array<() => Promise<void>> = [
      () => runCleanExpiredMessagesJob(container.messagesService),
      () => runCleanExpiredNotesJob(container.notesService),
      () => runPurgeExpiredMediaJob(container.mediaService),
      () => runPruneOperationalDataJob(container.maintenanceService),
      () => runDeleteExpiredPurgedVaultsJob(container.maintenanceService),
      () => runBuildExportsJob(container.dataExportService),
      () => runCleanupExpiredExportsJob(container.dataExportService),
      () => runAdvanceResetsJob(container.accountResetService),
      () => runBudgetedResetDeletionJob(container.accountResetService),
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

export { CallRoom, ChatRoom, GroupRoom };
export { router };
