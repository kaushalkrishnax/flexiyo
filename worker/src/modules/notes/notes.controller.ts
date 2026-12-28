import { IRequest, Router } from 'itty-router';
import { isAppError } from '../../core/app-error.js';
import { appErrorToResponse, jsonResponse } from '../../core/http.js';
import { readJsonBody } from '../../core/validation.js';
import { authMiddleware } from '../../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../../types.js';
import type { NotesService } from './notes.service.js';

export function createNotesRouter(getService: (request: Request, env: Env) => NotesService) {
  const router = Router({ base: '/api' });

  router.post(
    '/notes',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const parsed = await readJsonBody(request);
      if (!parsed.ok) return parsed.response;
      try {
        const result = await getService(request, env).createNote(
          authReq.profileId,
          parsed.body as Record<string, unknown>,
        );
        return jsonResponse(result, 201);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/notes',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const url = new URL(request.url);
      const limit = Number(url.searchParams.get('limit') ?? '5');
      const offset = Number(url.searchParams.get('offset') ?? '0');
      const page = await getService(request, env).fetchActiveNotesPage(authReq.profileId, {
        limit: Number.isFinite(limit) ? limit : 5,
        offset: Number.isFinite(offset) ? offset : 0,
      });
      return jsonResponse(page, 200);
    },
  );

  router.get(
    '/notes/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: noteId } = request.params as { id: string };
      try {
        const note = await getService(request, env).getNoteById(authReq.profileId, noteId);
        return jsonResponse(note, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/notes/:id',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: noteId } = request.params as { id: string };
      try {
        const result = await getService(request, env).deleteNote(authReq.profileId, noteId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.post(
    '/notes/:id/like',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: noteId } = request.params as { id: string };
      try {
        const result = await getService(request, env).likeNote(authReq.profileId, noteId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.delete(
    '/notes/:id/like',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: noteId } = request.params as { id: string };
      try {
        const result = await getService(request, env).unlikeNote(authReq.profileId, noteId);
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  router.get(
    '/notes/:id/likes',
    (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
    async (request: IRequest, env: Env): Promise<Response> => {
      const authReq = request as unknown as AuthenticatedRequest;
      const { id: noteId } = request.params as { id: string };
      const url = new URL(request.url);
      const rawLimit = Number(url.searchParams.get('limit') ?? '10');
      const rawOffset = Number(url.searchParams.get('offset') ?? '0');
      try {
        const result = await getService(request, env).listLikes(
          authReq.profileId,
          noteId,
          rawLimit,
          rawOffset,
        );
        return jsonResponse(result, 200);
      } catch (error) {
        if (isAppError(error)) return appErrorToResponse(error);
        throw error;
      }
    },
  );

  return router;
}
