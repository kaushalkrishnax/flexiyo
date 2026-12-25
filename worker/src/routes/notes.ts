import { IRequest, Router } from 'itty-router';
import { getSqlDb, type SqlDatabase } from '../database/turso.js';
import { authMiddleware } from '../middleware/auth.js';
import type { AuthenticatedRequest, Env } from '../types.js';
import { generateId } from '../utils/crypto.js';
import { readJsonBody } from '../utils/http.js';

export const notesRouter = Router({ base: '/api' });

const NOTE_TTL_MS = 86_400_000;
const MAX_NOTE_TEXT_LENGTH = 100;
const MAX_COLOR_LENGTH = 32;
const MAX_MUSIC_JSON_LENGTH = 2048;

type NoteAudience = 'friends' | 'close_friends';

interface NoteMusic {
  trackId: string;
  title: string;
  artist: string;
  artworkUrl: string;
  previewUrl: string;
  durationMs: number;
}

interface NoteRow {
  id: string;
  user_id: string;
  audience: NoteAudience;
  text: string | null;
  color: string | null;
  music_json: string | null;
  created_at: number;
  expires_at: number;
}

interface ActiveNoteQueryRow extends NoteRow {
  username: string;
  name: string | null;
  avatar_url: string | null;
  like_count: number;
  liked_by_me: number;
}

interface NoteLikerRow {
  user_id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
  liked_at: number;
}

function jsonResponse(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

function parseAudience(raw: unknown): NoteAudience | null {
  if (raw === undefined || raw === null || raw === '') return 'friends';
  if (raw === 'friends' || raw === 'close_friends') return raw;
  return null;
}

function parseText(raw: unknown): { ok: true; value: string | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_NOTE_TEXT_LENGTH) return { ok: false };
  return { ok: true, value: trimmed };
}

function parseColor(raw: unknown): { ok: true; value: string | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_COLOR_LENGTH) return { ok: false };
  if (!/^#[0-9a-fA-F]{6,8}$/.test(trimmed) && !/^[a-zA-Z0-9_]+$/.test(trimmed)) {
    return { ok: false };
  }
  return { ok: true, value: trimmed };
}

function parseMusicInput(raw: unknown): { ok: true; value: NoteMusic | null; json: string | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null, json: null };
  if (typeof raw !== 'object' || Array.isArray(raw)) return { ok: false };
  const obj = raw as Record<string, unknown>;
  const trackId = String(obj['trackId'] ?? obj['track_id'] ?? '').trim();
  const title = String(obj['title'] ?? '').trim();
  const artist = String(obj['artist'] ?? '').trim();
  const artworkUrl = String(obj['artworkUrl'] ?? obj['coverUrl'] ?? obj['cover_url'] ?? '').trim();
  const previewUrl = String(obj['previewUrl'] ?? obj['preview_url'] ?? '').trim();
  const rawDuration = obj['durationMs'] ?? obj['duration_ms'];
  const durationMs = typeof rawDuration === 'number' && Number.isFinite(rawDuration)
    ? Math.max(0, Math.round(rawDuration))
    : 0;

  if (!trackId || !title || !previewUrl) return { ok: false };
  if (!previewUrl.startsWith('https://') && !previewUrl.startsWith('http://')) {
    return { ok: false };
  }

  const music: NoteMusic = {
    trackId,
    title,
    artist,
    artworkUrl,
    previewUrl,
    durationMs,
  };
  const json = JSON.stringify(music);
  if (json.length > MAX_MUSIC_JSON_LENGTH) return { ok: false };
  return { ok: true, value: music, json };
}

function parseStoredMusic(raw: string | null): NoteMusic | null {
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw) as Partial<NoteMusic>;
    if (!parsed.trackId || !parsed.title || !parsed.previewUrl) return null;
    return {
      trackId: String(parsed.trackId),
      title: String(parsed.title),
      artist: String(parsed.artist ?? ''),
      artworkUrl: String(parsed.artworkUrl ?? ''),
      previewUrl: String(parsed.previewUrl),
      durationMs: typeof parsed.durationMs === 'number' ? parsed.durationMs : 0,
    };
  } catch {
    return null;
  }
}

async function canViewNote(
  db: SqlDatabase,
  viewerId: string,
  ownerId: string,
  audience: NoteAudience,
): Promise<boolean> {
  if (viewerId === ownerId) return true;
  const row = await db
    .prepare(
      `SELECT 1 AS ok
       FROM followers f1
       INNER JOIN followers f2
         ON f2.follower_profile_id = ?
        AND f2.following_profile_id = ?
       LEFT JOIN close_friends cf
         ON cf.profile_id = ?
        AND cf.friend_profile_id = ?
       WHERE f1.follower_profile_id = ?
         AND f1.following_profile_id = ?
         AND (? = 'friends' OR cf.friend_profile_id IS NOT NULL)
       LIMIT 1`,
    )
    .bind(ownerId, viewerId, ownerId, viewerId, viewerId, ownerId, audience)
    .first<{ ok: number }>();
  return row != null;
}

notesRouter.post(
  '/notes',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const reqObj = request as unknown as Request;
    const parsed = await readJsonBody(reqObj);
    if (!parsed.ok) return parsed.response;

    const body = parsed.body as Record<string, unknown>;
    const textResult = parseText(body['text']);
    if (!textResult.ok) {
      return jsonResponse({ error: `Note text must be at most ${MAX_NOTE_TEXT_LENGTH} characters` }, 400);
    }

    const colorResult = parseColor(body['color']);
    if (!colorResult.ok) {
      return jsonResponse({ error: 'Invalid note color' }, 400);
    }

    const musicResult = parseMusicInput(body['music']);
    if (!musicResult.ok) {
      return jsonResponse({ error: 'Invalid music metadata' }, 400);
    }

    const audience = parseAudience(body['audience']);
    if (!audience) {
      return jsonResponse({ error: 'Invalid audience' }, 400);
    }

    if (textResult.value === null && musicResult.value === null) {
      return jsonResponse({ error: 'Note must include text or music' }, 400);
    }

    const db = getSqlDb(env, reqObj);
    const id = generateId();
    const createdAt = Date.now();
    const expiresAt = createdAt + NOTE_TTL_MS;

    await db.batch([
      db
        .prepare(
          'DELETE FROM note_likes WHERE note_id IN (SELECT id FROM notes WHERE user_id = ?)',
        )
        .bind(callerId),
      db
        .prepare('DELETE FROM notes WHERE user_id = ?')
        .bind(callerId),
      db
        .prepare(
          `INSERT INTO notes (id, user_id, audience, text, color, music_json, created_at, expires_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(id, callerId, audience, textResult.value, colorResult.value, musicResult.json, createdAt, expiresAt),
    ]);

    return jsonResponse(
      {
        id,
        userId: callerId,
        audience,
        text: textResult.value,
        color: colorResult.value,
        music: musicResult.value,
        createdAt,
        expiresAt,
        likeCount: 0,
      },
      201,
    );
  },
);

export interface NotesPageResult {
  notes: Array<Record<string, unknown>>;
  hasMore: boolean;
  nextOffset: number;
}

export async function fetchActiveNotesPage(
  db: SqlDatabase,
  callerId: string,
  options: { limit?: number; offset?: number } = {},
): Promise<NotesPageResult> {
  const limit = Math.min(Math.max(1, Math.floor(options.limit ?? 5)), 20);
  const offset = Math.max(0, Math.floor(options.offset ?? 0));
  const now = Date.now();

  const { results } = await db
    .prepare(
      `SELECT
         n.id,
         n.user_id,
         n.audience,
         n.text,
         n.color,
         n.music_json,
         n.created_at,
         n.expires_at,
         up.username,
         up.name,
         up.avatar_url,
         CASE WHEN n.user_id = ? THEN (
           SELECT COUNT(*) FROM note_likes nl_cnt WHERE nl_cnt.note_id = n.id
         ) ELSE 0 END AS like_count,
         CASE WHEN n.user_id != ? AND EXISTS (
           SELECT 1 FROM note_likes nl_me WHERE nl_me.note_id = n.id AND nl_me.user_id = ?
         ) THEN 1 ELSE 0 END AS liked_by_me
       FROM notes n
       INNER JOIN user_profiles up
         ON up.id = n.user_id
       LEFT JOIN followers f1
         ON f1.follower_profile_id = ?
        AND f1.following_profile_id = n.user_id
       LEFT JOIN followers f2
         ON f2.follower_profile_id = n.user_id
        AND f2.following_profile_id = ?
       LEFT JOIN close_friends cf
         ON cf.profile_id = n.user_id
        AND cf.friend_profile_id = ?
       WHERE n.expires_at > ?
         AND (
           n.user_id = ?
           OR (
             f1.follower_profile_id IS NOT NULL
             AND f2.follower_profile_id IS NOT NULL
             AND (n.audience = 'friends' OR cf.friend_profile_id IS NOT NULL)
           )
         )
       ORDER BY CASE WHEN n.user_id = ? THEN 0 ELSE 1 END, n.created_at DESC
       LIMIT ? OFFSET ?`,
    )
    .bind(
      callerId,
      callerId,
      callerId,
      callerId,
      callerId,
      callerId,
      now,
      callerId,
      callerId,
      limit + 1,
      offset,
    )
    .all<ActiveNoteQueryRow>();

  const hasMore = results.length > limit;
  const pageRows = hasMore ? results.slice(0, limit) : results;

  let ownRecentLikers: Array<{
    userId: string;
    username: string;
    name: string | null;
    avatarUrl: string | null;
    likedAt: number;
  }> = [];
  const ownRow = pageRows.find((row) => row.user_id === callerId);
  if (ownRow && Number(ownRow.like_count ?? 0) > 0) {
    const { results: likerRows } = await db
      .prepare(
        `SELECT
           nl.user_id,
           up.username,
           up.name,
           up.avatar_url,
           nl.created_at AS liked_at
         FROM note_likes nl
         INNER JOIN user_profiles up
           ON up.id = nl.user_id
         WHERE nl.note_id = ?
         ORDER BY nl.created_at DESC
         LIMIT 3`,
      )
      .bind(ownRow.id)
      .all<NoteLikerRow>();
    ownRecentLikers = likerRows.map((row) => ({
      userId: row.user_id,
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
      likedAt: row.liked_at,
    }));
  }

  const notes = pageRows.map((row) => {
    const isMine = row.user_id === callerId;
    const base = {
      id: row.id,
      userId: row.user_id,
      username: row.username,
      displayName: row.name,
      name: row.name,
      avatarUrl: row.avatar_url,
      audience: row.audience,
      text: row.text,
      color: row.color,
      music: parseStoredMusic(row.music_json),
      createdAt: row.created_at,
      expiresAt: row.expires_at,
    };
    if (isMine) {
      return {
        ...base,
        likeCount: Number(row.like_count ?? 0),
        recentLikers: ownRecentLikers,
      };
    }
    return { ...base, likedByMe: row.liked_by_me === 1 };
  });

  return {
    notes,
    hasMore,
    nextOffset: offset + pageRows.length,
  };
}

notesRouter.get(
  '/notes',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const db = getSqlDb(env, request as unknown as Request);
    const url = new URL(request.url);
    const limit = Number(url.searchParams.get('limit') ?? '5');
    const offset = Number(url.searchParams.get('offset') ?? '0');

    const page = await fetchActiveNotesPage(db, callerId, {
      limit: Number.isFinite(limit) ? limit : 5,
      offset: Number.isFinite(offset) ? offset : 0,
    });

    return jsonResponse(page);
  },
);

notesRouter.get(
  '/notes/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const { id: noteId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Date.now();

    const note = await db
      .prepare(
        `SELECT id, user_id, audience, text, color, music_json, created_at, expires_at
         FROM notes
         WHERE id = ? AND expires_at > ?
         LIMIT 1`,
      )
      .bind(noteId, now)
      .first<NoteRow>();

    if (!note) {
      return jsonResponse({ error: 'Note unavailable' }, 404);
    }

    const allowed = await canViewNote(db, callerId, note.user_id, note.audience);
    if (!allowed) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    return jsonResponse({
      id: note.id,
      userId: note.user_id,
      text: note.text,
      color: note.color,
      music: parseStoredMusic(note.music_json),
      createdAt: note.created_at,
      expiresAt: note.expires_at,
    });
  },
);

notesRouter.delete(
  '/notes/:id',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const { id: noteId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);

    const note = await db
      .prepare('SELECT id, user_id FROM notes WHERE id = ? LIMIT 1')
      .bind(noteId)
      .first<{ id: string; user_id: string }>();

    if (!note) {
      return jsonResponse({ error: 'Note not found' }, 404);
    }
    if (note.user_id !== callerId) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    await db.batch([
      db.prepare('DELETE FROM note_likes WHERE note_id = ?').bind(noteId),
      db.prepare('DELETE FROM notes WHERE id = ? AND user_id = ?').bind(noteId, callerId),
    ]);

    return jsonResponse({ deleted: true, id: noteId });
  },
);

async function authorizeNoteLike(
  db: SqlDatabase,
  noteId: string,
  callerId: string,
  now: number,
  selfError: string,
): Promise<Response | undefined> {
  const note = await db
    .prepare(
      'SELECT id, user_id, audience, expires_at FROM notes WHERE id = ? LIMIT 1',
    )
    .bind(noteId)
    .first<Pick<NoteRow, 'id' | 'user_id' | 'audience' | 'expires_at'>>();

  if (!note || note.expires_at <= now) {
    return jsonResponse({ error: 'Note unavailable' }, 404);
  }
  if (note.user_id === callerId) {
    return jsonResponse({ error: selfError }, 400);
  }
  const allowed = await canViewNote(db, callerId, note.user_id, note.audience);
  if (!allowed) {
    return jsonResponse({ error: 'Forbidden' }, 403);
  }
  return undefined;
}

notesRouter.post(
  '/notes/:id/like',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const { id: noteId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Date.now();

    const denied = await authorizeNoteLike(
      db,
      noteId,
      callerId,
      now,
      'Cannot like your own note',
    );
    if (denied) return denied;

    await db
      .prepare(
        'INSERT OR IGNORE INTO note_likes (note_id, user_id, created_at) VALUES (?, ?, ?)',
      )
      .bind(noteId, callerId, now)
      .run();

    return jsonResponse({ likedByMe: true });
  },
);

notesRouter.delete(
  '/notes/:id/like',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const { id: noteId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Date.now();

    const denied = await authorizeNoteLike(
      db,
      noteId,
      callerId,
      now,
      'Cannot unlike your own note',
    );
    if (denied) return denied;

    await db
      .prepare('DELETE FROM note_likes WHERE note_id = ? AND user_id = ?')
      .bind(noteId, callerId)
      .run();

    return jsonResponse({ likedByMe: false });
  },
);

notesRouter.get(
  '/notes/:id/likes',
  (req: IRequest, env: Env) => authMiddleware(req as unknown as Request, env),
  async (request: IRequest, env: Env): Promise<Response> => {
    const authReq = request as unknown as AuthenticatedRequest;
    const callerId = authReq.profileId;
    const { id: noteId } = request.params as { id: string };
    const db = getSqlDb(env, request as unknown as Request);
    const now = Date.now();

    const note = await db
      .prepare('SELECT id, user_id, expires_at FROM notes WHERE id = ? LIMIT 1')
      .bind(noteId)
      .first<Pick<NoteRow, 'id' | 'user_id' | 'expires_at'>>();

    if (!note || note.expires_at <= now) {
      return jsonResponse({ error: 'Note unavailable' }, 404);
    }
    if (note.user_id !== callerId) {
      return jsonResponse({ error: 'Forbidden' }, 403);
    }

    const url = new URL(request.url);
    const rawLimit = Number(url.searchParams.get('limit') ?? '10');
    const rawOffset = Number(url.searchParams.get('offset') ?? '0');
    const limit = Math.min(Math.max(1, Number.isFinite(rawLimit) ? Math.floor(rawLimit) : 10), 10);
    const offset = Math.max(0, Number.isFinite(rawOffset) ? Math.floor(rawOffset) : 0);

    const { results } = await db
      .prepare(
        `SELECT
           nl.user_id,
           up.username,
           up.name,
           up.avatar_url,
           nl.created_at AS liked_at
         FROM note_likes nl
         INNER JOIN user_profiles up
           ON up.id = nl.user_id
         WHERE nl.note_id = ?
         ORDER BY nl.created_at DESC
         LIMIT ? OFFSET ?`,
      )
      .bind(noteId, limit + 1, offset)
      .all<NoteLikerRow>();

    const hasMore = results.length > limit;
    const pageRows = hasMore ? results.slice(0, limit) : results;

    return jsonResponse({
      likes: pageRows.map((row) => ({
        userId: row.user_id,
        username: row.username,
        name: row.name,
        avatarUrl: row.avatar_url,
        likedAt: row.liked_at,
      })),
      hasMore,
      nextOffset: offset + pageRows.length,
    });
  },
);
