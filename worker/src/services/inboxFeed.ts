import type { SqlDatabase } from '../database/turso.js';
import type { Env } from '../types.js';
import { fetchActiveNotesPage, type NotesPageResult } from '../routes/notes.js';
import { listAllChats, listChats, mapChatRow } from './chatList.js';

const FLICK_TTL_SECONDS = 24 * 60 * 60;

export interface ProfileSummary {
  id: string;
  username: string;
  name: string | null;
  avatarUrl: string | null;
}

export interface InboxQuery {
  includeChats: boolean;
  includeRequests: boolean;
  includeBlocked: boolean;
  includeMessages: boolean;
  includeNotes: boolean;
  includeFlicks: boolean;
  chatsLimit: number;
  chatsOffset: number;
  notesLimit: number;
  notesOffset: number;
  flicksLimit: number;
}

export interface InboxSnapshot {
  profiles: Record<string, ProfileSummary>;
  chats?: { items: Array<Record<string, unknown>>; hasMore: boolean; nextOffset: number };
  requests?: { items: Array<Record<string, unknown>>; count: number };
  blocked?: { items: Array<Record<string, unknown>> };
  messages?: Record<string, unknown[]>;
  notes?: { items: NotesPageResult['notes']; hasMore: boolean; nextOffset: number };
  flicks?: {
    items: Array<Record<string, unknown>>;
    unviewedCount: number;
    hasMore: boolean;
    latestReactionAt: number;
  };
}

interface ProfileMiniRow {
  id: string;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

interface InboxFlickRow {
  id: string;
  profile_id: string;
  scope: 'friends' | 'close_friends';
  camera_view: 'front' | 'rear';
  caption: string | null;
  flick_url: string;
  created_at: number;
  encryption_version: number;
  key_epoch: number;
  media_nonce: string | null;
  media_auth_tag: string | null;
  caption_ciphertext: string | null;
  caption_nonce: string | null;
  caption_auth_tag: string | null;
  username: string;
  name: string | null;
  avatar_url: string | null;
}

export async function fetchProfilesMap(
  db: SqlDatabase,
  profileIds: Iterable<string>,
): Promise<Record<string, ProfileSummary>> {
  const unique = Array.from(new Set(Array.from(profileIds).filter((id) => id.length > 0)));
  const out: Record<string, ProfileSummary> = {};
  if (unique.length === 0) return out;
  const placeholders = unique.map(() => '?').join(', ');
  const { results } = await db
    .prepare(
      `SELECT id, username, name, avatar_url FROM user_profiles WHERE id IN (${placeholders})`,
    )
    .bind(...unique)
    .all<ProfileMiniRow>();
  for (const row of results ?? []) {
    out[row.id] = {
      id: row.id,
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
    };
  }
  return out;
}

export async function fetchInboxSnapshot(
  env: Env,
  db: SqlDatabase,
  profileId: string,
  userId: string,
  query: InboxQuery,
): Promise<InboxSnapshot> {
  const flickCutoff = Math.floor(Date.now() / 1000) - FLICK_TTL_SECONDS;

  const [chatsResult, blockedRows, notesPage, flickRows, latestRxnRow] = await Promise.all([
    query.includeChats || query.includeRequests || query.includeMessages
      ? listAllChats(env, profileId, userId, {
          limit: query.chatsLimit,
          offset: query.chatsOffset,
          includeMessages: query.includeMessages,
        })
      : Promise.resolve(null),
    query.includeBlocked
      ? listChats(env, profileId, userId, 'blocked')
      : Promise.resolve(null),
    query.includeNotes
      ? fetchActiveNotesPage(db, profileId, {
          limit: query.notesLimit,
          offset: query.notesOffset,
        })
      : Promise.resolve(null),
    query.includeFlicks
      ? db
          .prepare(
            `SELECT
               fl.id,
               fl.profile_id,
               fl.scope,
               fl.camera_view,
               fl.caption,
               fl.flick_url,
               fl.created_at,
               fl.encryption_version,
               fl.key_epoch,
               fl.media_nonce,
               fl.media_auth_tag,
               fl.caption_ciphertext,
               fl.caption_nonce,
               fl.caption_auth_tag,
               up.username,
               up.name,
               up.avatar_url
             FROM flicks fl
             INNER JOIN user_profiles up
               ON up.id = fl.profile_id
             INNER JOIN followers f1
               ON f1.follower_profile_id = ?
              AND f1.following_profile_id = fl.profile_id
             INNER JOIN followers f2
               ON f2.follower_profile_id = fl.profile_id
              AND f2.following_profile_id = ?
             LEFT JOIN close_friends cf
               ON cf.profile_id = fl.profile_id
              AND cf.friend_profile_id = ?
             LEFT JOIN flick_views fv
               ON fv.flick_id = fl.id
              AND fv.viewer_id = ?
             WHERE fv.id IS NULL
               AND fl.created_at >= ?
               AND (fl.scope = 'friends' OR cf.friend_profile_id IS NOT NULL)
             ORDER BY fl.created_at DESC
             LIMIT ?`,
          )
          .bind(
            profileId,
            profileId,
            profileId,
            profileId,
            flickCutoff,
            query.flicksLimit + 1,
          )
          .all<InboxFlickRow>()
      : Promise.resolve(null),
    query.includeFlicks
      ? db
          .prepare(
            `SELECT COALESCE(MAX(fv.viewed_at), 0) AS latest_reaction_at
             FROM flick_views fv
             INNER JOIN flicks fl
               ON fl.id = fv.flick_id
             WHERE fl.profile_id = ?
               AND fv.viewer_reaction IS NOT NULL
               AND fv.viewer_reaction != ''`,
          )
          .bind(profileId)
          .first<{ latest_reaction_at: number }>()
      : Promise.resolve(null),
  ]);

  const mappedChats = chatsResult ? chatsResult.chats.map((r) => mapChatRow(r)) : [];
  const mappedRequests = chatsResult ? chatsResult.requests.map((r) => mapChatRow(r)) : [];
  const mappedBlocked = blockedRows ? blockedRows.map((r) => mapChatRow(r)) : [];
  const rawFlickList = flickRows?.results ?? [];
  const flicksHasMore = rawFlickList.length > query.flicksLimit;
  const flickItems = (flicksHasMore ? rawFlickList.slice(0, query.flicksLimit) : rawFlickList).map(
    (row) => ({
      id: row.id,
      profileId: row.profile_id,
      scope: row.scope,
      username: row.username,
      name: row.name,
      avatarUrl: row.avatar_url,
      cameraView: row.camera_view,
      caption: row.caption,
      flickUrl: row.flick_url,
      createdAt: row.created_at,
      encryptionVersion: row.encryption_version,
      keyEpoch: row.key_epoch,
      mediaNonce: row.media_nonce,
      mediaAuthTag: row.media_auth_tag,
      captionCiphertext: row.caption_ciphertext,
      captionNonce: row.caption_nonce,
      captionAuthTag: row.caption_auth_tag,
    }),
  );

  const profileIds = new Set<string>([profileId]);
  for (const row of [...mappedChats, ...mappedRequests, ...mappedBlocked]) {
    const conv = (row as Record<string, unknown>)['conversant'] as
      | { id?: string }
      | undefined;
    if (typeof conv?.id === 'string' && conv.id.length > 0) profileIds.add(conv.id);
  }
  if (notesPage) {
    for (const note of notesPage.notes) {
      const uid = note['userId'];
      if (typeof uid === 'string' && uid.length > 0) profileIds.add(uid);
      const likers = note['recentLikers'];
      if (Array.isArray(likers)) {
        for (const liker of likers) {
          const lid = (liker as Record<string, unknown>)?.['userId'];
          if (typeof lid === 'string' && lid.length > 0) profileIds.add(lid);
        }
      }
    }
  }
  for (const fl of flickItems) {
    if (fl.profileId.length > 0) profileIds.add(fl.profileId);
  }

  const profiles = await fetchProfilesMap(db, profileIds);
  const snapshot: InboxSnapshot = { profiles };

  if (query.includeChats && chatsResult) {
    snapshot.chats = {
      items: mappedChats,
      hasMore: chatsResult.hasMore,
      nextOffset: query.chatsOffset + mappedChats.length,
    };
  }
  if (query.includeRequests && chatsResult) {
    snapshot.requests = {
      items: mappedRequests,
      count: mappedRequests.length,
    };
  }
  if (query.includeBlocked) {
    snapshot.blocked = { items: mappedBlocked };
  }
  if (query.includeMessages && chatsResult) {
    snapshot.messages = (chatsResult.initialMessages ?? {}) as Record<string, unknown[]>;
  }
  if (query.includeNotes && notesPage) {
    snapshot.notes = {
      items: notesPage.notes,
      hasMore: notesPage.hasMore,
      nextOffset: notesPage.nextOffset,
    };
  }
  if (query.includeFlicks) {
    snapshot.flicks = {
      items: flickItems,
      unviewedCount: flickItems.length,
      hasMore: flicksHasMore,
      latestReactionAt: Number(latestRxnRow?.latest_reaction_at ?? 0),
    };
  }

  return snapshot;
}
