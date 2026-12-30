import type { SqlDatabase } from '../../core/db.js';
import type { NotesRepository } from './notes.repository.interface.js';
import type {
  ActiveNoteRecord,
  NoteAudience,
  NoteLikerRecord,
  NoteRecord,
} from './notes.types.js';

interface NoteRowRaw {
  id: string;
  user_id: string;
  audience: NoteAudience;
  text: string | null;
  color: string | null;
  music_json: string | null;
  created_at: number;
  expires_at: number;
}

interface ActiveNoteRowRaw extends NoteRowRaw {
  username: string;
  name: string | null;
  avatar_url: string | null;
  like_count: number;
  liked_by_me: number;
}

interface NoteLikerRowRaw {
  user_id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
  liked_at: number;
}

export class NotesTursoRepository implements NotesRepository {
  constructor(private readonly db: SqlDatabase) {}

  async replaceNoteForUser(note: NoteRecord): Promise<void> {
    await this.db.batch([
      this.db
        .prepare('DELETE FROM note_likes WHERE note_id IN (SELECT id FROM notes WHERE user_id = ?)')
        .bind(note.userId),
      this.db.prepare('DELETE FROM notes WHERE user_id = ?').bind(note.userId),
      this.db
        .prepare(
          `INSERT INTO notes (id, user_id, audience, text, color, music_json, created_at, expires_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(
          note.id,
          note.userId,
          note.audience,
          note.text,
          note.color,
          note.musicJson,
          note.createdAt,
          note.expiresAt,
        ),
    ]);
  }

  async listActivePage(
    callerId: string,
    nowMs: number,
    limit: number,
    offset: number,
  ): Promise<ActiveNoteRecord[]> {
    const { results } = await this.db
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
        nowMs,
        callerId,
        callerId,
        limit,
        offset,
      )
      .all<ActiveNoteRowRaw>();

    return (results ?? []).map((row) => ({
      id: row.id,
      userId: row.user_id,
      audience: row.audience,
      text: row.text,
      color: row.color,
      musicJson: row.music_json,
      createdAt: row.created_at,
      expiresAt: row.expires_at,
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
      likeCount: Number(row.like_count ?? 0),
      likedByMe: row.liked_by_me === 1,
    }));
  }

  async listNoteLikes(
    noteId: string,
    limit: number,
    offset: number,
  ): Promise<NoteLikerRecord[]> {
    const { results } = await this.db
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
      .bind(noteId, limit, offset)
      .all<NoteLikerRowRaw>();
    return (results ?? []).map((row) => ({
      userId: row.user_id,
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
      likedAt: row.liked_at,
    }));
  }

  async findActiveById(noteId: string, nowMs: number): Promise<NoteRecord | null> {
    const row = await this.db
      .prepare(
        `SELECT id, user_id, audience, text, color, music_json, created_at, expires_at
         FROM notes
         WHERE id = ? AND expires_at > ?
         LIMIT 1`,
      )
      .bind(noteId, nowMs)
      .first<NoteRowRaw>();
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      audience: row.audience,
      text: row.text,
      color: row.color,
      musicJson: row.music_json,
      createdAt: row.created_at,
      expiresAt: row.expires_at,
    };
  }

  async findOwnerById(noteId: string): Promise<{ id: string; userId: string } | null> {
    const row = await this.db
      .prepare('SELECT id, user_id FROM notes WHERE id = ? LIMIT 1')
      .bind(noteId)
      .first<{ id: string; user_id: string }>();
    return row ? { id: row.id, userId: row.user_id } : null;
  }

  async findForLike(
    noteId: string,
  ): Promise<{ id: string; userId: string; audience: NoteAudience; expiresAt: number } | null> {
    const row = await this.db
      .prepare('SELECT id, user_id, audience, expires_at FROM notes WHERE id = ? LIMIT 1')
      .bind(noteId)
      .first<{ id: string; user_id: string; audience: NoteAudience; expires_at: number }>();
    if (!row) return null;
    return {
      id: row.id,
      userId: row.user_id,
      audience: row.audience,
      expiresAt: row.expires_at,
    };
  }

  async canViewNote(viewerId: string, ownerId: string, audience: NoteAudience): Promise<boolean> {
    if (viewerId === ownerId) return true;
    const row = await this.db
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

  async deleteNoteWithLikes(noteId: string, ownerId: string): Promise<void> {
    await this.db.batch([
      this.db.prepare('DELETE FROM note_likes WHERE note_id = ?').bind(noteId),
      this.db.prepare('DELETE FROM notes WHERE id = ? AND user_id = ?').bind(noteId, ownerId),
    ]);
  }

  async addLike(noteId: string, userId: string, nowMs: number): Promise<void> {
    await this.db
      .prepare('INSERT OR IGNORE INTO note_likes (note_id, user_id, created_at) VALUES (?, ?, ?)')
      .bind(noteId, userId, nowMs)
      .run();
  }

  async removeLike(noteId: string, userId: string): Promise<void> {
    await this.db
      .prepare('DELETE FROM note_likes WHERE note_id = ? AND user_id = ?')
      .bind(noteId, userId)
      .run();
  }

  async cleanExpired(nowMs: number): Promise<void> {
    await this.db.batch([
      this.db
        .prepare(
          'DELETE FROM note_likes WHERE note_id IN (SELECT id FROM notes WHERE expires_at <= ?)',
        )
        .bind(nowMs),
      this.db.prepare('DELETE FROM notes WHERE expires_at <= ?').bind(nowMs),
    ]);
  }
}
