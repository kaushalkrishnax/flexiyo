import {
  MAX_NOTE_COLOR_LENGTH,
  MAX_NOTE_MUSIC_JSON_LENGTH,
  MAX_NOTE_TEXT_LENGTH,
  type NoteAudience,
  type NoteMusic,
} from './notes.types.js';

export function parseNoteAudience(raw: unknown): NoteAudience | null {
  if (raw === undefined || raw === null || raw === '') return 'friends';
  if (raw === 'friends' || raw === 'close_friends') return raw;
  return null;
}

export function parseNoteText(
  raw: unknown,
): { ok: true; value: string | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_NOTE_TEXT_LENGTH) return { ok: false };
  return { ok: true, value: trimmed };
}

export function parseNoteColor(
  raw: unknown,
): { ok: true; value: string | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null };
  if (typeof raw !== 'string') return { ok: false };
  const trimmed = raw.trim();
  if (trimmed.length === 0) return { ok: true, value: null };
  if (trimmed.length > MAX_NOTE_COLOR_LENGTH) return { ok: false };
  if (!/^#[0-9a-fA-F]{6,8}$/.test(trimmed) && !/^[a-zA-Z0-9_]+$/.test(trimmed)) {
    return { ok: false };
  }
  return { ok: true, value: trimmed };
}

export function parseNoteMusicInput(
  raw: unknown,
): { ok: true; value: NoteMusic | null; json: string | null } | { ok: false } {
  if (raw === undefined || raw === null) return { ok: true, value: null, json: null };
  if (typeof raw !== 'object' || Array.isArray(raw)) return { ok: false };
  const obj = raw as Record<string, unknown>;
  const trackId = String(obj['trackId'] ?? obj['track_id'] ?? '').trim();
  const title = String(obj['title'] ?? '').trim();
  const artist = String(obj['artist'] ?? '').trim();
  const artworkUrl = String(obj['artworkUrl'] ?? obj['coverUrl'] ?? obj['cover_url'] ?? '').trim();
  const previewUrl = String(obj['previewUrl'] ?? obj['preview_url'] ?? '').trim();
  const rawDuration = obj['durationMs'] ?? obj['duration_ms'];
  const durationMs =
    typeof rawDuration === 'number' && Number.isFinite(rawDuration)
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
  if (json.length > MAX_NOTE_MUSIC_JSON_LENGTH) return { ok: false };
  return { ok: true, value: music, json };
}

export function parseStoredNoteMusic(raw: string | null): NoteMusic | null {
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
