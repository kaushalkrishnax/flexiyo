import { AppError } from '../../core/app-error.js';
import type { Clock } from '../../core/clock.js';
import { generateId } from '../../ports/crypto.port.js';
import {
  parseNoteAudience,
  parseNoteColor,
  parseNoteMusicInput,
  parseNoteText,
  parseStoredNoteMusic,
} from './notes.dto.js';
import type { SocialNotifier } from '../notifications/notifications.service.js';
import type { NotesRepository } from './notes.repository.interface.js';
import { MAX_NOTE_TEXT_LENGTH, NOTE_TTL_MS, type NotesPageResult } from './notes.types.js';

export class NotesService {
  constructor(
    private readonly notesRepo: NotesRepository,
    private readonly clock: Clock,
    private readonly notifier?: SocialNotifier,
  ) {}

  async createNote(callerId: string, body: Record<string, unknown>) {
    const textResult = parseNoteText(body['text']);
    if (!textResult.ok) {
      throw new AppError(
        'NOTE_TEXT_TOO_LONG',
        `Note text must be at most ${MAX_NOTE_TEXT_LENGTH} characters`,
        400,
      );
    }

    const colorResult = parseNoteColor(body['color']);
    if (!colorResult.ok) {
      throw new AppError('INVALID_NOTE_COLOR', 'Invalid note color', 400);
    }

    const musicResult = parseNoteMusicInput(body['music']);
    if (!musicResult.ok) {
      throw new AppError('INVALID_NOTE_MUSIC', 'Invalid music metadata', 400);
    }

    const audience = parseNoteAudience(body['audience']);
    if (!audience) {
      throw new AppError('INVALID_AUDIENCE', 'Invalid audience', 400);
    }

    if (textResult.value === null && musicResult.value === null) {
      throw new AppError('EMPTY_NOTE', 'Note must include text or music', 400);
    }

    const id = generateId();
    const createdAt = this.clock.nowMs();
    const expiresAt = createdAt + NOTE_TTL_MS;

    await this.notesRepo.replaceNoteForUser({
      id,
      userId: callerId,
      audience,
      text: textResult.value,
      color: colorResult.value,
      musicJson: musicResult.json,
      createdAt,
      expiresAt,
    });

    if (this.notifier) {
      await this.notifier.notifyNoteShared({
        actorProfileId: callerId,
        scope: audience,
        noteId: id,
      });
    }

    return {
      id,
      userId: callerId,
      audience,
      text: textResult.value,
      color: colorResult.value,
      music: musicResult.value,
      createdAt,
      expiresAt,
      likeCount: 0,
    };
  }

  async fetchActiveNotesPage(
    callerId: string,
    options: { limit?: number; offset?: number } = {},
  ): Promise<NotesPageResult> {
    const limit = Math.min(Math.max(1, Math.floor(options.limit ?? 5)), 20);
    const offset = Math.max(0, Math.floor(options.offset ?? 0));
    const now = this.clock.nowMs();

    const results = await this.notesRepo.listActivePage(callerId, now, limit + 1, offset);
    const hasMore = results.length > limit;
    const pageRows = hasMore ? results.slice(0, limit) : results;

    let ownRecentLikers: Array<{
      userId: string;
      username: string;
      name: string | null;
      avatarUrl: string | null;
      likedAt: number;
    }> = [];
    const ownRow = pageRows.find((row) => row.userId === callerId);
    if (ownRow && ownRow.likeCount > 0) {
      ownRecentLikers = await this.notesRepo.listNoteLikes(ownRow.id, 3, 0);
    }

    const notes = pageRows.map((row) => {
      const isMine = row.userId === callerId;
      const base = {
        id: row.id,
        userId: row.userId,
        username: row.username,
        displayName: row.name,
        name: row.name,
        avatarUrl: row.avatarUrl,
        audience: row.audience,
        text: row.text,
        color: row.color,
        music: parseStoredNoteMusic(row.musicJson),
        createdAt: row.createdAt,
        expiresAt: row.expiresAt,
      };
      if (isMine) {
        return {
          ...base,
          likeCount: row.likeCount,
          recentLikers: ownRecentLikers,
        };
      }
      return { ...base, likedByMe: row.likedByMe };
    });

    return {
      notes,
      hasMore,
      nextOffset: offset + pageRows.length,
    };
  }

  async getNoteById(callerId: string, noteId: string) {
    const note = await this.notesRepo.findActiveById(noteId, this.clock.nowMs());
    if (!note) {
      throw new AppError('NOTE_UNAVAILABLE', 'Note unavailable', 404);
    }
    const allowed = await this.notesRepo.canViewNote(callerId, note.userId, note.audience);
    if (!allowed) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }
    return {
      id: note.id,
      userId: note.userId,
      text: note.text,
      color: note.color,
      music: parseStoredNoteMusic(note.musicJson),
      createdAt: note.createdAt,
      expiresAt: note.expiresAt,
    };
  }

  async deleteNote(callerId: string, noteId: string) {
    const note = await this.notesRepo.findOwnerById(noteId);
    if (!note) {
      throw new AppError('NOTE_NOT_FOUND', 'Note not found', 404);
    }
    if (note.userId !== callerId) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }
    await this.notesRepo.deleteNoteWithLikes(noteId, callerId);
    return { deleted: true, id: noteId };
  }

  private async authorizeLike(noteId: string, callerId: string, selfError: string): Promise<number> {
    const now = this.clock.nowMs();
    const note = await this.notesRepo.findForLike(noteId);
    if (!note || note.expiresAt <= now) {
      throw new AppError('NOTE_UNAVAILABLE', 'Note unavailable', 404);
    }
    if (note.userId === callerId) {
      throw new AppError('SELF_LIKE', selfError, 400);
    }
    const allowed = await this.notesRepo.canViewNote(callerId, note.userId, note.audience);
    if (!allowed) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }
    return now;
  }

  async likeNote(callerId: string, noteId: string) {
    const now = await this.authorizeLike(noteId, callerId, 'Cannot like your own note');
    await this.notesRepo.addLike(noteId, callerId, now);
    if (this.notifier) {
      const note = await this.notesRepo.findOwnerById(noteId);
      if (note && note.userId !== callerId) {
        await this.notifier.notifyNoteLiked({
          actorProfileId: callerId,
          ownerProfileId: note.userId,
          noteId,
        });
      }
    }
    return { likedByMe: true };
  }

  async unlikeNote(callerId: string, noteId: string) {
    await this.authorizeLike(noteId, callerId, 'Cannot unlike your own note');
    await this.notesRepo.removeLike(noteId, callerId);
    return { likedByMe: false };
  }

  async listLikes(callerId: string, noteId: string, rawLimit: number, rawOffset: number) {
    const now = this.clock.nowMs();
    const note = await this.notesRepo.findForLike(noteId);
    if (!note || note.expiresAt <= now) {
      throw new AppError('NOTE_UNAVAILABLE', 'Note unavailable', 404);
    }
    if (note.userId !== callerId) {
      throw new AppError('FORBIDDEN', 'Forbidden', 403);
    }

    const limit = Math.min(Math.max(1, Number.isFinite(rawLimit) ? Math.floor(rawLimit) : 10), 10);
    const offset = Math.max(0, Number.isFinite(rawOffset) ? Math.floor(rawOffset) : 0);

    const results = await this.notesRepo.listNoteLikes(noteId, limit + 1, offset);
    const hasMore = results.length > limit;
    const pageRows = hasMore ? results.slice(0, limit) : results;

    return {
      likes: pageRows,
      hasMore,
      nextOffset: offset + pageRows.length,
    };
  }

  cleanExpired(): Promise<void> {
    return this.notesRepo.cleanExpired(this.clock.nowMs());
  }
}
