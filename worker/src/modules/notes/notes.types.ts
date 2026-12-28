export const NOTE_TTL_MS = 86_400_000;
export const MAX_NOTE_TEXT_LENGTH = 100;
export const MAX_NOTE_COLOR_LENGTH = 32;
export const MAX_NOTE_MUSIC_JSON_LENGTH = 2048;

export type NoteAudience = 'friends' | 'close_friends';

export interface NoteMusic {
  trackId: string;
  title: string;
  artist: string;
  artworkUrl: string;
  previewUrl: string;
  durationMs: number;
}

export interface NoteRecord {
  id: string;
  userId: string;
  audience: NoteAudience;
  text: string | null;
  color: string | null;
  musicJson: string | null;
  createdAt: number;
  expiresAt: number;
}

export interface ActiveNoteRecord extends NoteRecord {
  username: string;
  name: string | null;
  avatarUrl: string | null;
  likeCount: number;
  likedByMe: boolean;
}

export interface NoteLikerRecord {
  userId: string;
  username: string;
  name: string | null;
  avatarUrl: string | null;
  likedAt: number;
}

export interface NotesPageResult {
  notes: Array<Record<string, unknown>>;
  hasMore: boolean;
  nextOffset: number;
}
