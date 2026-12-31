import { uuidToBase62 } from '../../core/base62.js';
import type { Clock } from '../../core/clock.js';
import type { ChatsService } from '../chats/chats.service.js';
import type { GroupsService } from '../groups/groups.service.js';
import {
  filterByVaultVisibility,
  type HiddenReason,
  type SessionVaultVisibility,
} from '../key-vault/session-vault-visibility.js';
import type { NotesService } from '../notes/notes.service.js';
import type { InboxRepository } from './inbox.repository.interface.js';
import type { InboxQuery, InboxSnapshot } from './inbox.types.js';

const FLICK_TTL_SECONDS = 24 * 60 * 60;

type GroupSummaryItem = Awaited<ReturnType<GroupsService['listGroups']>>[number];

function mapGroupToInboxItem(g: GroupSummaryItem, profileId: string): Record<string, unknown> {
  return {
    id: g.shortId,
    shortId: g.shortId,
    isGroup: true,
    type: 'group',
    group: { ...g, id: g.shortId },
    conversant: {
      id: g.shortId,
      profile_id: g.shortId,
      username: g.name,
      name: g.name,
      avatar_url: g.avatarUrl,
      is_available: true,
    },
    isBlockedByMe: g.isBlocked,
    disappearingTimer: g.disappearingTimer,
    initiatedById: g.ownerProfileId,
    lastMessageAt: g.lastMessageAt,
    lastMessageSenderProfileId: g.lastMessageSenderProfileId ?? null,
    lastMessagePreview: null,
    unreadCount: g.isRestricted ? 0 : g.unreadCount,
    lastReadAt: null,
    peerSeenAt: null,
    lastMessageIsMine: g.lastMessageSenderProfileId === profileId,
    keyEpoch: g.keyEpoch ?? 0,
    keyRotationRequired: g.keyRotationRequired === true,
    isMuted: g.isMuted,
    isRestricted: g.isRestricted,
    isAvailable: true,
    memberCount: g.memberCount,
    activeCallId: g.activeCallId ?? null,
    activeCallUuid: g.activeCallUuid ?? null,
    activeCallMode: g.activeCallMode ?? null,
    activeCallIsGroup: g.activeCallIsGroup === true,
    activeCallParticipantCount: g.activeCallParticipantCount ?? 0,
    activeCallStartedAt: g.activeCallStartedAt ?? null,
    createdAt: g.createdAt,
  };
}

function inboxItemSortTime(row: Record<string, unknown>): number {
  const last = Number(row['lastMessageAt']);
  if (Number.isFinite(last) && last > 0) return last;
  const created = Number(row['createdAt']);
  if (Number.isFinite(created) && created > 0) return created;
  return 0;
}

export class InboxService {
  constructor(
    private readonly inboxRepo: InboxRepository,
    private readonly chatsService: ChatsService,
    private readonly groupsService: GroupsService,
    private readonly notesService: NotesService,
    private readonly clock: Clock,
  ) {}

  async getSnapshot(
    profileId: string,
    userId: string,
    query: InboxQuery,
    vaultVisibility?: SessionVaultVisibility,
  ): Promise<InboxSnapshot> {
    const flickCutoff = this.clock.nowSeconds() - FLICK_TTL_SECONDS;
    const includeGroups =
      (query.includeChats || query.includeRequests || query.includeBlocked || query.includeMessages) &&
      query.chatsOffset === 0;

    const [
      chatsResult,
      groupsResult,
      blockedRows,
      notesPage,
      rawFlickList,
      latestReactionAt,
      hasActivity,
      primaryVaultId,
    ] = await Promise.all([
        query.includeChats || query.includeRequests || query.includeMessages
          ? this.chatsService.listAllChats(profileId, userId, {
              limit: query.chatsLimit,
              offset: query.chatsOffset,
              includeMessages: query.includeMessages,
            })
          : Promise.resolve(null),
        includeGroups
          ? this.groupsService.listGroups(profileId).catch(() => [])
          : Promise.resolve<GroupSummaryItem[]>([]),
        query.includeBlocked
          ? this.chatsService.listChats(profileId, userId, 'blocked')
          : Promise.resolve(null),
        query.includeNotes
          ? this.notesService.fetchActiveNotesPage(profileId, {
              limit: query.notesLimit,
              offset: query.notesOffset,
            })
          : Promise.resolve(null),
        query.includeFlicks
          ? this.inboxRepo.listUnviewedFlicks(profileId, flickCutoff, query.flicksLimit + 1)
          : Promise.resolve(null),
        query.includeFlicks
          ? this.inboxRepo.findLatestFlickReactionAt(profileId)
          : Promise.resolve(0),
        this.inboxRepo.hasPendingNotifications(profileId),
        this.inboxRepo.findPrimaryVaultId(userId),
      ]);

    const groupChats = groupsResult
      .filter((g) => !g.isRestricted && !g.isBlocked)
      .map((g) => mapGroupToInboxItem(g, profileId));
    const groupRequests = groupsResult
      .filter((g) => g.isRestricted && !g.isBlocked)
      .map((g) => mapGroupToInboxItem(g, profileId));
    const groupBlocked = groupsResult
      .filter((g) => g.isBlocked)
      .map((g) => mapGroupToInboxItem(g, profileId));

    const mappedChats = chatsResult
      ? [
          ...chatsResult.chats.map((r) => this.chatsService.formatChatRow(r)),
          ...groupChats,
        ].sort((a, b) => inboxItemSortTime(b) - inboxItemSortTime(a))
      : groupChats;
    const mappedRequests = chatsResult
      ? [
          ...chatsResult.requests.map((r) => this.chatsService.formatChatRow(r)),
          ...groupRequests,
        ].sort((a, b) => inboxItemSortTime(b) - inboxItemSortTime(a))
      : groupRequests;
    const mappedBlocked = blockedRows
      ? [
          ...blockedRows.map((r) => this.chatsService.formatChatRow(r)),
          ...groupBlocked,
        ].sort((a, b) => inboxItemSortTime(b) - inboxItemSortTime(a))
      : groupBlocked;

    const flickList = rawFlickList ?? [];
    const flicksHasMore = flickList.length > query.flicksLimit;
    const flickItems = (flicksHasMore ? flickList.slice(0, query.flicksLimit) : flickList).map(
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
      if (row['isGroup'] === true) continue;
      const conv = row['conversant'] as { id?: string } | undefined;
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

    const profiles = await this.inboxRepo.fetchProfilesMap(profileIds);
    const hasUnreadRequests = mappedRequests.length > 0;
    const snapshot: InboxSnapshot = {
      profiles,
      notifications: hasUnreadRequests || hasActivity,
      primary_vault_id: primaryVaultId,
    };

    if (query.includeChats && chatsResult) {
      snapshot.chats = {
        items: mappedChats,
        hasMore: chatsResult.hasMore,
        nextOffset: query.chatsOffset + chatsResult.chats.length,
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
    if (query.includeMessages && (chatsResult || groupsResult.length > 0)) {
      const groupMessages =
        groupsResult.length > 0
          ? await this.groupsService
              .listInitialMessages(
                groupsResult.map((g) => g.id),
                profileId,
              )
              .catch(() => ({} as Record<string, unknown[]>))
          : ({} as Record<string, unknown[]>);
      const rawMessages: Record<string, unknown[]> = {
        ...((chatsResult?.initialMessages ?? {}) as Record<string, unknown[]>),
        ...groupMessages,
      };
      const visibleSinceAt = vaultVisibility?.visibleSinceAt ?? null;
      const filteredMessages: Record<string, unknown[]> = {};
      const hiddenReasonByThread: Record<string, HiddenReason> = {};
      for (const [threadId, msgs] of Object.entries(rawMessages)) {
        const shortThreadId = uuidToBase62(threadId);
        const filtered = filterByVaultVisibility(
          msgs as Array<Record<string, unknown>>,
          visibleSinceAt,
        );
        filteredMessages[shortThreadId] = filtered.items;
        hiddenReasonByThread[shortThreadId] = filtered.hiddenReason;
      }
      snapshot.messages = filteredMessages;
      snapshot.hiddenReasonByThread = hiddenReasonByThread;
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
        latestReactionAt,
      };
    }

    return snapshot;
  }
}
