import type { BioLink, PublicProfileDto, SelfProfileDto } from '../../types.js';

export const PROFILE_USERNAME_REGEX = /^[a-z0-9._]{3,24}$/;
export const MAX_PROFILE_IMAGE_BYTES = 5 * 1024 * 1024;

export interface RawProfileRow {
  id: string;
  user_id?: string;
  username: string;
  name: string | null;
  pronouns: string | null;
  bio_work: string | null;
  bio_text: string | null;
  bio_links: string | null;
  avatar_url: string | null;
  banner_url: string | null;
  posts_count: number;
  followers_count: number;
  following_count: number;
  based_in: string | null;
  profile_number: number;
  profile_type?: string | null;
  is_private?: number | null;
  deactivated_at?: number | null;
  created_at: number;
  updated_at: number;
}

export interface MiniProfileItem {
  id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
  is_following: boolean;
}

export interface SuggestedProfileItem {
  id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
  mutual_count: number;
}

function parseJsonArray<T>(raw: string | null): T[] | null {
  if (!raw) return null;
  try {
    const parsed = JSON.parse(raw);
    return Array.isArray(parsed) ? (parsed as T[]) : null;
  } catch {
    return null;
  }
}

export function mapPublicProfile(
  row: RawProfileRow,
  extras: {
    is_following?: boolean;
    is_followed_by?: boolean;
    is_requested?: boolean;
    mates_count?: number;
  } = {},
): PublicProfileDto {
  const rawType = row.profile_type;
  const profileType: 'user' | 'creator' | 'business' =
    rawType === 'creator' || rawType === 'business' ? rawType : 'user';
  return {
    id: row.id,
    username: row.username,
    name: row.name ?? null,
    pronouns: parseJsonArray<string>(row.pronouns),
    bio_work: row.bio_work ?? null,
    bio_text: row.bio_text ?? null,
    bio_links: parseJsonArray<BioLink>(row.bio_links),
    avatar_url: row.avatar_url ?? null,
    banner_url: row.banner_url ?? null,
    posts_count: Number(row.posts_count ?? 0),
    followers_count: Number(row.followers_count ?? 0),
    following_count: Number(row.following_count ?? 0),
    based_in: row.based_in ?? null,
    profile_number: Number(row.profile_number),
    profile_type: profileType,
    is_private: row.is_private === 1,
    created_at: Number(row.created_at),
    updated_at: Number(row.updated_at),
    ...(extras.is_following !== undefined ? { is_following: extras.is_following } : {}),
    ...(extras.is_followed_by !== undefined ? { is_followed_by: extras.is_followed_by } : {}),
    ...(extras.is_requested !== undefined ? { is_requested: extras.is_requested } : {}),
    ...(extras.mates_count !== undefined ? { mates_count: extras.mates_count } : {}),
  };
}

export function mapSelfProfile(row: RawProfileRow, matesCount?: number): SelfProfileDto {
  return {
    ...mapPublicProfile(row, matesCount !== undefined ? { mates_count: matesCount } : {}),
    user_id: row.user_id ?? '',
  };
}

export function isWebPBytes(bytes: Uint8Array): boolean {
  if (bytes.length < 12) return false;
  return (
    bytes[0] === 0x52 &&
    bytes[1] === 0x49 &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x46 &&
    bytes[8] === 0x57 &&
    bytes[9] === 0x45 &&
    bytes[10] === 0x42 &&
    bytes[11] === 0x50
  );
}

export function extractProfileR2KeyFromUrl(
  urlStr: string | null,
  expectedPrefix: string,
): string | null {
  if (!urlStr) return null;
  const marker = `/api/profiles/media/${expectedPrefix}`;
  const idx = urlStr.indexOf(marker);
  if (idx === -1) return null;
  const raw = urlStr.slice(idx + marker.length).split('?')[0];
  const key = `${expectedPrefix}${raw}`;
  if (key.includes('..')) return null;
  return key;
}
