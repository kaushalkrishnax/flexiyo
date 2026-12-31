import { IRequest, Router } from 'itty-router';
import { createSqlDatabase } from '../../core/db.js';
import { jsonResponse } from '../../core/http.js';
import { parseIntParam } from '../../core/pagination.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import { getSessionVaultVisibility } from '../key-vault/session-vault-visibility.js';
import type { InboxService } from './inbox.service.js';

export function createInboxRouter(getService: (request: Request, env: Env) => InboxService) {
  const router = Router({ base: '/api' });

  router.get(
    '/inbox',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);

      const rawInclude = url.searchParams.get('include');
      const includeSet = new Set(
        (rawInclude && rawInclude.trim().length > 0
          ? rawInclude
          : 'chats,requests,blocked,notes,flicks,messages'
        )
          .split(',')
          .map((s) => s.trim().toLowerCase())
          .filter((s) => s.length > 0),
      );

      const vaultVisibility = includeSet.has('messages')
        ? await getSessionVaultVisibility(
            createSqlDatabase(env),
            authReq.user.sub,
            authReq.user.jti,
          )
        : undefined;

      const snapshot = await getService(request, env).getSnapshot(
        authReq.profileId,
        authReq.user.sub,
        {
          includeChats: includeSet.has('chats'),
          includeRequests: includeSet.has('requests'),
          includeBlocked: includeSet.has('blocked'),
          includeMessages: includeSet.has('messages'),
          includeNotes: includeSet.has('notes'),
          includeFlicks: includeSet.has('flicks'),
          chatsLimit: parseIntParam(url.searchParams.get('chatsLimit'), 10, 1, 50),
          chatsOffset: parseIntParam(url.searchParams.get('chatsOffset'), 0, 0, 10000),
          notesLimit: parseIntParam(url.searchParams.get('notesLimit'), 5, 1, 20),
          notesOffset: parseIntParam(url.searchParams.get('notesOffset'), 0, 0, 10000),
          flicksLimit: parseIntParam(url.searchParams.get('flicksLimit'), 5, 1, 5),
        },
        vaultVisibility,
      );

      return jsonResponse(snapshot, 200);
    },
  );

  return router;
}
