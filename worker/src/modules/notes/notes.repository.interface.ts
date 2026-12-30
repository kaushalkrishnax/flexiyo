import type {
  ActiveNoteRecord,
  NoteAudience,
  NoteLikerRecord,
  NoteRecord,
} from './notes.types.js';

export interface NotesRepository {
  replaceNoteForUser(note: NoteRecord): Promise<void>;
  listActivePage(
    callerId: string,
    nowMs: number,
    limit: number,
    offset: number,
  ): Promise<ActiveNoteRecord[]>;
  listNoteLikes(
    noteId: string,
    limit: number,
    offset: number,
  ): Promise<NoteLikerRecord[]>;
  findActiveById(noteId: string, nowMs: number): Promise<NoteRecord | null>;
  findOwnerById(noteId: string): Promise<{ id: string; userId: string } | null>;
  findForLike(
    noteId: string,
  ): Promise<{ id: string; userId: string; audience: NoteAudience; expiresAt: number } | null>;
  canViewNote(viewerId: string, ownerId: string, audience: NoteAudience): Promise<boolean>;
  deleteNoteWithLikes(noteId: string, ownerId: string): Promise<void>;
  addLike(noteId: string, userId: string, nowMs: number): Promise<void>;
  removeLike(noteId: string, userId: string): Promise<void>;
  cleanExpired(nowMs: number): Promise<void>;
}
