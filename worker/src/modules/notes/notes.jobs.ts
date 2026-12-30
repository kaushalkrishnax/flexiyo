import type { NotesService } from './notes.service.js';

export function runCleanExpiredNotesJob(notesService: NotesService): Promise<void> {
  return notesService.cleanExpired();
}
