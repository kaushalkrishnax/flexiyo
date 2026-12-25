import { IRequest, Router } from 'itty-router';
import { getSqlDb } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import { fetchInboxSnapshot } from '../services/inboxFeed.js';
import type { AuthenticatedRequest, Env } from '../types.js';

export const inboxRouter = Router({ base: '/api' });

function parseIntParam(raw: string | null, fallback: number, min: number, max: number): number {
  const n = Number(raw);
  if (!Number.isFinite(n)) return fallback;
  return Math.min(Math.max(min, Math.floor(n)), max);
}

inboxRouter.get(
  '/inbox',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const url = new URL(request.url);
    const db = getSqlDb(env, request as unknown as Request);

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

    const snapshot = await fetchInboxSnapshot(env, db, authReq.profileId, authReq.user.sub, {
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
    });

    return new Response(JSON.stringify(snapshot), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  },
);
