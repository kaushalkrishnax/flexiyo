import 'dart:async';

import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/providers/flicks_badge_provider.dart';
import 'package:flexiyo/providers/notes_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/push_service.dart';
import 'package:flexiyo/services/ws_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';

class ChatsState {
  const ChatsState({
    this.chats = const [],
    this.restrictedChats = const [],
    this.blockedChats = const [],
    this.requestCount = 0,
    this.hasNotifications = false,
    this.isLoading = false,
    this.isLoadingMore = false,
    this.hasMore = false,
    this.error,
    this.hasLoaded = false,
  });

  final List<Chat> chats;
  final List<Chat> restrictedChats;
  final List<Chat> blockedChats;
  final int requestCount;
  final bool hasNotifications;
  final bool isLoading;
  final bool isLoadingMore;
  final bool hasMore;
  final String? error;
  final bool hasLoaded;

  ChatsState copyWith({
    List<Chat>? chats,
    List<Chat>? restrictedChats,
    List<Chat>? blockedChats,
    int? requestCount,
    bool? hasNotifications,
    bool? isLoading,
    bool? isLoadingMore,
    bool? hasMore,
    String? error,
    bool clearError = false,
    bool? hasLoaded,
  }) {
    return ChatsState(
      chats: chats ?? this.chats,
      restrictedChats: restrictedChats ?? this.restrictedChats,
      blockedChats: blockedChats ?? this.blockedChats,
      requestCount: requestCount ?? this.requestCount,
      hasNotifications: hasNotifications ?? this.hasNotifications,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      hasMore: hasMore ?? this.hasMore,
      error: clearError ? null : (error ?? this.error),
      hasLoaded: hasLoaded ?? this.hasLoaded,
    );
  }
}

class ChatsNotifier extends StateNotifier<ChatsState> {
  static void Function(Map<String, dynamic> event)? onCallSignal;
  ChatsNotifier(this._api, this._ref) : super(const ChatsState());

  final ApiService _api;
  final Ref _ref;
  bool _initialized = false;
  DateTime? _lastLoadedAt;
  static const Duration _loadCooldown = Duration(seconds: 30);
  Future<void>? _loadInFlight;
  DateTime? _lastSyncAt;
  WsService? _inboxWs;
  StreamSubscription<Map<String, dynamic>>? _inboxWsSub;
  String? _activeChatId;
  String? get activeChatId => _activeChatId;

  static DateTime? _laterOf(DateTime? a, DateTime? b) {
    if (a == null) return b;
    if (b == null) return a;
    return a.isAfter(b) ? a : b;
  }

  static List<Chat> _sort(List<Chat> items) {
    final list = [...items];
    list.sort((a, b) {
      if (a.isPinned != b.isPinned) {
        return a.isPinned ? -1 : 1;
      }
      final aTime =
          a.lastMessageAt ?? a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      final bTime =
          b.lastMessageAt ?? b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0);
      return bTime.compareTo(aTime);
    });
    return list;
  }

  Future<List<Chat>> _hydrate(List<Chat> source) async {
    final states = await LocalDb.instance.getChatStates();
    final result = <Chat>[];
    for (final conv in source) {
      final row = states[conv.id];
      if (row != null && (row['is_deleted'] as int? ?? 0) == 1) continue;
      result.add(conv.copyWith(
        isPinned: row != null
            ? (row['is_pinned'] as int? ?? 0) == 1
            : conv.isPinned,
        isMuted: row != null
            ? (row['is_muted'] as int? ?? 0) == 1
            : conv.isMuted,
        isRestricted: row != null
            ? (row['is_restricted'] as int? ?? 0) == 1
            : conv.isRestricted,
      ));
    }
    return result;
  }

  Future<void> _cachePreloadedMessages(
      Map<String, List<Message>> initialMessages) async {
    final allMessages = [
      for (final list in initialMessages.values) ...list,
    ];
    if (allMessages.isEmpty) return;

    final alreadyDecrypted = await LocalDb.instance.getDecryptedMessageIds(
      allMessages.map((m) => m.id).toList(),
    );
    final userId = _ref.read(authProvider).user?.id;
    final crypto = _ref.read(chatCryptoProvider);

    if (userId != null) {
      final pairs = <({String chatId, int epoch})>[];
      for (final m in allMessages) {
        if (alreadyDecrypted.contains(m.id)) continue;
        if (m.decryptedText == null &&
            !m.isUnsent &&
            m.encryptedPayload != null &&
            m.nonce != null &&
            m.authTag != null &&
            m.keyEpoch != null) {
          pairs.add((chatId: m.chatId, epoch: m.keyEpoch!));
        }
      }
      if (pairs.isNotEmpty) {
        try {
          await crypto.prefetchChatKeys(userId: userId, pairs: pairs);
        } catch (_) {}
      }
    }

    for (final m in allMessages) {
      if (alreadyDecrypted.contains(m.id)) continue;

      String? plaintext = m.decryptedText;
      if (plaintext == null &&
          !m.isUnsent &&
          userId != null &&
          m.encryptedPayload != null &&
          m.nonce != null &&
          m.authTag != null &&
          m.keyEpoch != null) {
        try {
          plaintext = await crypto.decryptMessage(
            userId: userId,
            chatId: m.chatId,
            messageId: m.id,
            keyEpoch: m.keyEpoch!,
            ciphertext: m.encryptedPayload!,
            nonce: m.nonce!,
            authTag: m.authTag!,
          );
        } catch (_) {}
      }

      if (plaintext == null && !m.isUnsent && m.encryptedPayload != null) {
        continue;
      }

      await LocalDb.instance.upsertMessage({
        'id': m.id,
        'chat_id': m.chatId,
        'sender_id': m.senderId,
        'sender_device_id': m.senderDeviceId,
        'encrypted_payload': m.encryptedPayload ?? '',
        'encryption_version': 2,
        'nonce': m.nonce,
        'auth_tag': m.authTag,
        'key_epoch': m.keyEpoch,
        'decrypted_text': plaintext,
        'message_type': m.messageType.name,
        'version': 1,
        'is_unsent': m.isUnsent ? 1 : 0,
        'is_locally_deleted': m.isLocallyDeleted ? 1 : 0,
        'is_edited': m.isEdited ? 1 : 0,
        'created_at': m.createdAt.millisecondsSinceEpoch,
        'expires_at': m.expiresAt?.millisecondsSinceEpoch,
        'edited_at': m.editedAt?.millisecondsSinceEpoch,
        'status': m.status.name,
        'reply_to_id': m.replyToId,
        'reaction': m.reaction,
        'read_at': m.readAt?.millisecondsSinceEpoch,
        'effect_id': m.effectId,
      });
    }
  }

  final Map<String, List<Message>> _seededMessages = {};

  List<Message>? getSeededMessages(String chatId) => _seededMessages[chatId];

  Future<void> _applySeed(
    List<Chat> inbox,
    List<Chat> requests,
    List<Chat> blockedServer, {
    bool hasMore = false,
    bool append = false,
    Map<String, List<Message>> initialMessages = const {},
    bool? hasNotifications,
  }) async {
    final cached = [
      ...state.chats,
      ...state.restrictedChats,
      ...state.blockedChats,
    ];
    final cachedById = {for (final conv in cached) conv.id: conv};

    Chat merge(Chat chat) {
      final c = cachedById[chat.id];
      if (c == null) return chat;
      final peerSeenAt = _laterOf(c.peerSeenAt, chat.peerSeenAt);
      return chat.copyWith(
        peerSeenAt: peerSeenAt,
        lastMessageIsMine: chat.lastMessageIsMine || c.lastMessageIsMine,
      );
    }

    final incomingHydrated = await _hydrate(
      [...inbox, ...requests, ...blockedServer].map(merge).toList(),
    );
    final mergedSource =
        (append || hasMore)
            ? [...cached, ...incomingHydrated]
            : incomingHydrated;

    final byKey = <String, Chat>{};
    for (final conv in mergedSource) {
      final key = (!conv.isGroup && conv.otherProfileId.isNotEmpty)
          ? 'dm:${conv.otherProfileId}'
          : 'id:${conv.id}';
      byKey[key] = conv;
    }
    final deduped = byKey.values.toList();

    final active = <Chat>[];
    final restricted = <Chat>[];
    final blocked = <Chat>[];
    final blockedIds = {for (final conv in blockedServer) conv.id};
    for (final conv in deduped) {
      final isIncomingRequest = conv.requestStatus == 'pending' &&
          conv.initiatedById != null &&
          conv.initiatedById == conv.otherProfileId;
      if (isIncomingRequest) {
        continue;
      } else if (conv.isRestricted) {
        restricted.add(conv);
      } else if (blockedIds.contains(conv.id)) {
        blocked.add(conv);
      } else {
        active.add(conv);
      }
    }

    final pendingCount = deduped
        .where((c) =>
            !c.isRestricted &&
            !blockedIds.contains(c.id) &&
            c.requestStatus == 'pending' &&
            c.initiatedById != null &&
            c.initiatedById == c.otherProfileId)
        .length;

    final sortedActive = _sort(active);
    final sortedRestricted = _sort(restricted);
    final sortedBlocked = _sort(blocked);

    state = state.copyWith(
      chats: sortedActive,
      restrictedChats: sortedRestricted,
      blockedChats: sortedBlocked,
      requestCount: pendingCount,
      hasNotifications: hasNotifications ?? state.hasNotifications,
      isLoading: false,
      isLoadingMore: false,
      hasMore: hasMore,
      hasLoaded: true,
      clearError: true,
    );
    _seededMessages.addAll(initialMessages);
    _lastSyncAt = DateTime.now();

    unawaited(_persistSeed(
      deduped: deduped,
      append: append,
      hasMore: hasMore,
      initialMessages: initialMessages,
    ));
  }

  Future<void> _persistSeed({
    required List<Chat> deduped,
    required bool append,
    required bool hasMore,
    required Map<String, List<Message>> initialMessages,
  }) async {
    try {
      if (!append && !hasMore) {
        await LocalDb.instance
            .deleteStaleChats({for (final conv in deduped) conv.id});
      }
      if (initialMessages.isNotEmpty) {
        await _cachePreloadedMessages(initialMessages);
      }
      final profileRows = <Map<String, dynamic>>[];
      for (final conv in deduped) {
        if (conv.isGroup) continue;
        AvatarUrlResolver.seed(conv.otherUsername, conv.otherAvatarUrl);
        await LocalDb.instance.upsertChat(_chatToDbRow(conv));
        await LocalDb.instance.applyChatState(
          conv.id,
          isPinned: conv.isPinned,
          isMuted: conv.isMuted,
          isRestricted: conv.isRestricted,
        );
        if (conv.otherProfileId.isNotEmpty) {
          profileRows.add({
            'id': conv.otherProfileId,
            'username': conv.otherUsername,
            'name': conv.otherName,
            'avatar_url': conv.otherAvatarUrl,
          });
        }
      }
      if (profileRows.isNotEmpty) {
        await LocalDb.instance.upsertUserProfiles(profileRows);
      }
    } catch (_) {}
  }

  void clearNotificationsBadge() {
    if (mounted && state.hasNotifications) {
      state = state.copyWith(hasNotifications: false);
    }
  }

  Future<void> refreshIfStale({
    Duration maxAge = const Duration(seconds: 60),
  }) {
    final last = _lastSyncAt;
    if (!_initialized) return load();
    if (last != null && DateTime.now().difference(last) < maxAge) {
      unawaited(_connectInboxWs());
      return Future.value();
    }
    return load(forceRefresh: true, includeMessages: false);
  }

  Future<void> load({bool forceRefresh = false, bool includeMessages = true}) {
    final existing = _loadInFlight;
    if (existing != null) return existing;
    if (_initialized && !forceRefresh) {
      unawaited(_connectInboxWs());
      return Future.value();
    }
    final now = DateTime.now();
    if (!forceRefresh &&
        _initialized &&
        _lastLoadedAt != null &&
        now.difference(_lastLoadedAt!) < _loadCooldown) {
      return Future.value();
    }
    final future =
        _runLoad(includeMessages: includeMessages)
            .whenComplete(() {
      _loadInFlight = null;
    });
    _loadInFlight = future;
    return future;
  }

  Future<void> _runLoad({required bool includeMessages}) async {
    unawaited(_connectInboxWs());
    unawaited(PushService.dismissAllNotifications());

    if (!_initialized) {
      try {
        final rows = await LocalDb.instance.getAllChats();
        final cached = rows.map(Chat.fromDbJson).toList();
        if (cached.isNotEmpty) {
          state = state.copyWith(chats: _sort(cached));
        }
        final restrictedRows = await LocalDb.instance.getRestrictedChats();
        final blockedRows = await LocalDb.instance.getBlockedChats();
        state = state.copyWith(
          restrictedChats:
              _sort(restrictedRows.map(Chat.fromDbJson).toList()),
          blockedChats: _sort(blockedRows.map(Chat.fromDbJson).toList()),
        );
      } catch (_) {}
      _initialized = true;
      if (state.chats.isEmpty) {
        state = state.copyWith(isLoading: true, clearError: true);
      }
    }

    try {
      final inbox = await _api
          .getInbox(
            chatsLimit: 10,
            chatsOffset: 0,
            notesLimit: 5,
            notesOffset: 0,
            flicksLimit: 5,
            include:
                includeMessages ? null : 'chats,requests,blocked,notes,flicks',
          )
          .timeout(const Duration(seconds: 20));
      _ref.read(notesProvider.notifier).hydrateFromBatch(
            notes: inbox.notes,
            hasMore: inbox.notesHasMore,
            nextOffset: inbox.notesNextOffset,
          );
      unawaited(
        _ref.read(flicksBadgeProvider.notifier).hydrateFromInbox(
              unviewedCount: inbox.flicksUnviewedCount,
              latestReactionAt: inbox.flicksLatestReactionAt,
              flicks: inbox.flicks,
            ),
      );
      _lastLoadedAt = DateTime.now();
      await _applySeed(
        inbox.chats,
        inbox.requests,
        inbox.blocked,
        hasMore: inbox.chatsHasMore,
        initialMessages: inbox.messages,
        hasNotifications: inbox.notifications,
      );
    } catch (e) {
      if (mounted) {
        state = state.copyWith(
          isLoading: false,
          error: e.toString(),
          hasLoaded: true,
        );
      }
    }
  }

  Future<void> loadMoreChats() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;
    state = state.copyWith(isLoadingMore: true);
    try {
      final offset = state.chats.length;
      final page = await _api.getInbox(
        include: 'chats,messages',
        chatsLimit: 10,
        chatsOffset: offset,
      );
      _lastLoadedAt = DateTime.now();
      await _applySeed(
        page.chats,
        const [],
        state.blockedChats,
        hasMore: page.chatsHasMore,
        append: true,
        initialMessages: page.messages,
      );
    } catch (_) {
      if (mounted) {
        state = state.copyWith(isLoadingMore: false);
      }
    }
  }

  Future<void> _connectInboxWs() async {
    if (_inboxWs != null) return;
    try {
      final url = await _api.buildInboxWsUrl();
      final ws = WsService(wsUrl: url);
      _inboxWs = ws;
      _inboxWsSub = ws.events.listen(_handleInboxEvent);
      await ws.connect();
    } catch (_) {
      await disconnect();
    }
  }

  bool _resyncing = false;

  Future<void> _resync() async {
    if (_resyncing) return;
    if (_lastSyncAt != null &&
        DateTime.now().difference(_lastSyncAt!) < const Duration(seconds: 30)) {
      return;
    }
    _resyncing = true;
    try {
      final seed = await _api.getChatSeed();
      _lastLoadedAt = DateTime.now();
      await _applySeed(seed.chats, seed.requests, state.blockedChats);
    } catch (_) {
    } finally {
      _resyncing = false;
    }
  }

  void _handleInboxEvent(Map<String, dynamic> event) {
    switch (event['type'] as String?) {
      case 'inbox_message':
        if (event['isIncoming'] != true) return;
        final chatId = event['chatId'] as String?;
        if (chatId == null) return;

        final exists = state.chats.any((c) => c.id == chatId) ||
            state.restrictedChats.any((c) => c.id == chatId) ||
            state.blockedChats.any((c) => c.id == chatId);
        if (!exists) {
          unawaited(_resync());
          return;
        }

        final seconds =
            event['lastMessageAt'] is int ? event['lastMessageAt'] as int : 0;
        final preview = event['preview'] as String? ?? 'New message';
        if (_activeChatId != chatId) {
          final match = state.chats.where((c) => c.id == chatId).firstOrNull;
          PushService.onForegroundMessage?.call(
            chatId,
            match?.otherUsername ?? 'New message',
            preview,
          );
        }
        onNewMessage(
          chatId: chatId,
          preview: preview,
          lastMessageAt: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
          isIncoming: true,
        );
        break;
      case 'call_signal':
        ChatsNotifier.onCallSignal?.call(event);
        break;
      case 'call_state_changed':
        final chatId = event['chatId']?.toString() ?? '';
        if (chatId.isNotEmpty) {
          final activeCallId = event['activeCallId']?.toString();
          final activeCallMode = event['activeCallMode']?.toString();
          final activeCallIsGroup = event['activeCallIsGroup'] == true;
          final participantCount =
              (event['activeCallParticipantCount'] as num?)?.toInt() ?? 0;
          final startedAt = (event['activeCallStartedAt'] as num?)?.toInt();
          final updated = state.chats.map((c) {
            if (c.id != chatId) return c;
            return c.copyWith(
              activeCallId: activeCallId,
              activeCallMode: activeCallMode,
              activeCallIsGroup: activeCallIsGroup,
              activeCallParticipantCount: participantCount,
              activeCallStartedAt: startedAt,
            );
          }).toList();
          state = state.copyWith(chats: updated);
        }
        break;
      case 'vault_version_updated':
        final reason = event['reason'] as String?;
        final userId = _ref.read(authProvider).user?.id;
        if (userId != null && userId.isNotEmpty) {
          final vaultService = KeyVaultService(_ref.read(secureKeysProvider));
          if (reason == 'passphrase_changed') {
            unawaited(vaultService.markPassphraseCacheStale(userId));
          } else if (reason == 'vault_reset') {
            unawaited(vaultService.clearLocalMasterKey(userId: userId));
            unawaited(_ref.read(authProvider.notifier).invalidateSession());
          }
        }
        break;
      case 'vault_recovery_updated':
        break;
      case 'chat_upsert':
        final payload = event['chat'];
        if (payload is Map<String, dynamic>) {
          final chat = Chat.fromJson(payload);
          unawaited(_hydrateUpsert(chat));
        }
        break;
      case 'chat_removed':
        final chatId = event['chatId'] as String?;
        if (chatId != null) {
          unawaited(removeChat(chatId));
        }
        break;
      case 'unread_reset':
        final chatId = event['chatId'] as String?;
        if (chatId != null) {
          markRead(chatId);
        }
        break;
      case 'chat_refresh':
        unawaited(_resync());
        break;
      default:
        break;
    }
  }

  Future<void> _hydrateUpsert(Chat chat) async {
    final states = await LocalDb.instance.getChatStates();
    final row = states[chat.id];
    if (row != null && (row['is_deleted'] as int? ?? 0) == 1) return;

    final hydrated = chat.copyWith(
      isPinned: row != null && (row['is_pinned'] as int? ?? 0) == 1,
      isMuted: row != null && (row['is_muted'] as int? ?? 0) == 1,
      isRestricted: row != null && (row['is_restricted'] as int? ?? 0) == 1,
    );

    // Preserve local preview and receipt state while latest message is unchanged.
    final local = _findChat(chat.id);
    final sameLatestMessage = local != null &&
        local.lastMessageAt != null &&
        hydrated.lastMessageAt != null &&
        local.lastMessageAt!.millisecondsSinceEpoch ~/ 1000 ==
            hydrated.lastMessageAt!.millisecondsSinceEpoch ~/ 1000;
    final merged = sameLatestMessage
        ? hydrated.copyWith(
            lastMessagePreview:
                hydrated.lastMessagePreview ?? local.lastMessagePreview,
            peerSeenAt: _laterOf(local.peerSeenAt, hydrated.peerSeenAt),
            lastMessageIsMine:
                local.lastMessageIsMine || hydrated.lastMessageIsMine,
          )
        : hydrated;

    final isBlocked = state.blockedChats.any((c) => c.id == chat.id);

    if (hydrated.requestStatus == 'pending' &&
        hydrated.initiatedById != null &&
        hydrated.initiatedById == hydrated.otherProfileId &&
        !hydrated.isRestricted) {
      final remaining = state.chats.where((c) => c.id != chat.id).toList();
      state = state.copyWith(
        chats: remaining,
        requestCount: state.requestCount + 1,
        clearError: true,
      );
      await LocalDb.instance.upsertChat(_chatToDbRow(chat));
      await LocalDb.instance.applyChatState(
        chat.id,
        isPinned: hydrated.isPinned,
        isMuted: hydrated.isMuted,
        isRestricted: hydrated.isRestricted,
      );
      return;
    }

    final wasInRequests = state.requestCount > 0 &&
        !state.chats.any((c) => c.id == chat.id) &&
        !state.restrictedChats.any((c) => c.id == chat.id) &&
        !state.blockedChats.any((c) => c.id == chat.id);

    if (hydrated.isRestricted) {
      final list = [...state.restrictedChats]
        ..removeWhere((c) => c.id == chat.id);
      list.insert(0, merged);
      state = state.copyWith(restrictedChats: _sort(list));
    } else if (isBlocked) {
      final list = [...state.blockedChats]..removeWhere((c) => c.id == chat.id);
      list.insert(0, merged);
      state = state.copyWith(blockedChats: _sort(list));
    } else {
      final list = [...state.chats]..removeWhere((c) => c.id == chat.id);
      list.insert(0, merged);
      state = state.copyWith(chats: _sort(list));
    }
    await LocalDb.instance.upsertChat(_chatToDbRow(chat));
    await LocalDb.instance.applyChatState(
      chat.id,
      isPinned: hydrated.isPinned,
      isMuted: hydrated.isMuted,
      isRestricted: hydrated.isRestricted,
    );
    if (wasInRequests &&
        (chat.requestStatus == 'accepted' ||
            chat.requestStatus == 'rejected')) {
      state = state.copyWith(
        requestCount: (state.requestCount - 1).clamp(0, 1 << 30),
      );
    }
  }

  Future<void> disconnect() async {
    await _inboxWsSub?.cancel();
    _inboxWsSub = null;
    await _inboxWs?.dispose();
    _inboxWs = null;
  }

  Future<void> reset() async {
    await disconnect();
    _initialized = false;
    state = const ChatsState();
  }

  @override
  void dispose() {
    unawaited(disconnect());
    super.dispose();
  }

  Future<void> upsertChat(Chat chat) async {
    final chats = [...state.chats]..removeWhere((item) => item.id == chat.id);
    chats.insert(0, chat);
    state = state.copyWith(chats: _sort(chats), clearError: true);
    if (chat.isGroup) return;
    await LocalDb.instance.upsertChat(_chatToDbRow(chat));
  }

  Future<void> removeChat(String chatId) async {
    final messageIds = await LocalDb.instance.deleteChatData(chatId);
    await LocalDb.instance.applyChatState(chatId, isDeleted: true);
    state = state.copyWith(
      chats: state.chats.where((c) => c.id != chatId).toList(),
      restrictedChats:
          state.restrictedChats.where((c) => c.id != chatId).toList(),
      blockedChats: state.blockedChats.where((c) => c.id != chatId).toList(),
    );
    void _ = messageIds;
  }

  Future<void> togglePin(String chatId) async {
    final list = [...state.chats];
    final idx = list.indexWhere((c) => c.id == chatId);
    if (idx == -1) return;
    final updated = list[idx].copyWith(isPinned: !list[idx].isPinned);
    list[idx] = updated;
    state = state.copyWith(chats: _sort(list));
    await LocalDb.instance.applyChatState(
      chatId,
      isPinned: updated.isPinned,
    );
  }

  Future<void> toggleMute(String chatId) async {
    final list = [...state.chats];
    final idx = list.indexWhere((c) => c.id == chatId);
    if (idx == -1) return;
    final updated = list[idx].copyWith(isMuted: !list[idx].isMuted);
    list[idx] = updated;
    state = state.copyWith(chats: list);
    await LocalDb.instance.applyChatState(
      chatId,
      isMuted: updated.isMuted,
    );
  }

  Future<void> updateDisappearingTimer(
    String chatId,
    int timerSeconds,
  ) async {
    final chat = _findChat(chatId);
    if (chat == null) return;

    await _api.updateDisappearingTimer(chatId, timerSeconds);
    final updated = chat.copyWith(disappearingTimer: timerSeconds);
    List<Chat> update(List<Chat> list) => [
          for (final item in list)
            if (item.id == chatId) updated else item,
        ];

    state = state.copyWith(
      chats: update(state.chats),
      restrictedChats: update(state.restrictedChats),
      blockedChats: update(state.blockedChats),
    );
    await LocalDb.instance.upsertChat(_chatToDbRow(updated));
  }

  Chat? _findAnyChat(String chatId) {
    for (final list in [state.chats, state.restrictedChats, state.blockedChats]) {
      for (final c in list) {
        if (c.id == chatId) return c;
      }
    }
    return null;
  }

  Future<void> setRestricted(String chatId, bool restricted, {Chat? fallback}) async {
    final conv = _findAnyChat(chatId) ?? fallback;
    final prevState = state;
    if (conv != null) {
      final updated = conv.copyWith(isRestricted: restricted);
      final chats = state.chats.where((c) => c.id != chatId).toList();
      final restrictedList =
          state.restrictedChats.where((c) => c.id != chatId).toList();
      final blocked = state.blockedChats.where((c) => c.id != chatId).toList();
      if (restricted) {
        restrictedList.insert(0, updated);
      } else if (state.blockedChats.any((c) => c.id == chatId)) {
        blocked.insert(0, updated);
      } else {
        chats.add(updated);
      }
      state = state.copyWith(
        chats: _sort(chats),
        restrictedChats: _sort(restrictedList),
        blockedChats: _sort(blocked),
      );
    }
    await LocalDb.instance.applyChatState(chatId, isRestricted: restricted);
    try {
      if (restricted) {
        await _api.restrictChat(chatId);
      } else {
        await _api.unrestrictChat(chatId);
      }
      if (conv == null) {
        unawaited(load(forceRefresh: true, includeMessages: false));
      }
    } catch (_) {
      state = prevState;
      await LocalDb.instance.applyChatState(chatId, isRestricted: !restricted);
      rethrow;
    }
  }

  Future<void> setBlocked(String chatId, bool blocked, {Chat? fallback}) async {
    final conv = _findAnyChat(chatId) ?? fallback;
    final prevState = state;
    if (conv != null) {
      final chats = state.chats.where((c) => c.id != chatId).toList();
      final restricted =
          state.restrictedChats.where((c) => c.id != chatId).toList();
      final blockedList =
          state.blockedChats.where((c) => c.id != chatId).toList();
      if (blocked) {
        blockedList.insert(0, conv);
      } else if (conv.isRestricted) {
        restricted.insert(0, conv);
      } else {
        chats.add(conv);
      }
      state = state.copyWith(
        chats: _sort(chats),
        restrictedChats: _sort(restricted),
        blockedChats: _sort(blockedList),
      );
    }
    try {
      if (blocked) {
        await _api.blockChat(chatId);
      } else {
        await _api.unblockChat(chatId);
      }
      if (conv == null) {
        unawaited(load(forceRefresh: true, includeMessages: false));
      }
    } catch (_) {
      state = prevState;
      rethrow;
    }
  }

  Future<void> toggleRestrict(String chatId) async {
    final conv = _findAnyChat(chatId);
    final isCurrentlyRestricted =
        state.restrictedChats.any((c) => c.id == chatId) ||
            (conv?.isRestricted ?? false);
    await setRestricted(chatId, !isCurrentlyRestricted, fallback: conv);
  }

  Future<void> toggleBlock(String chatId) async {
    final conv = _findAnyChat(chatId);
    final isCurrentlyBlocked = state.blockedChats.any((c) => c.id == chatId);
    await setBlocked(chatId, !isCurrentlyBlocked, fallback: conv);
  }

  Future<void> unblock(String chatId) async {
    await setBlocked(chatId, false);
  }

  Future<void> unrestrict(String chatId) async {
    await setRestricted(chatId, false);
  }

  void onNewMessage({
    required String chatId,
    required String preview,
    required DateTime lastMessageAt,
    bool isIncoming = false,
  }) {
    final readWhileOpen = isIncoming && _activeChatId == chatId;
    void update(List<Chat> list) {
      final idx = list.indexWhere((c) => c.id == chatId);
      if (idx == -1) return;
      final current = list[idx];
      if (isIncoming &&
          current.lastMessageAt != null &&
          !current.lastMessageAt!.isBefore(lastMessageAt)) {
        return;
      }
      list[idx] = current.copyWith(
        lastMessagePreview: preview,
        lastMessageAt: lastMessageAt,
        unreadCount: isIncoming && !readWhileOpen
            ? current.unreadCount + 1
            : current.unreadCount,
        lastMessageIsMine: !isIncoming,
      );
    }

    final chats = [...state.chats];
    update(chats);
    state = state.copyWith(chats: _sort(chats));

    final restricted = [...state.restrictedChats];
    update(restricted);
    state = state.copyWith(restrictedChats: _sort(restricted));

    final blocked = [...state.blockedChats];
    update(blocked);
    state = state.copyWith(blockedChats: _sort(blocked));

    LocalDb.instance.updateChatPreview(
      chatId,
      preview: preview,
      lastMessageAt: lastMessageAt.millisecondsSinceEpoch,
      unreadDelta: isIncoming && !readWhileOpen ? 1 : 0,
    );
  }

  Chat? _findChat(String chatId) {
    for (final list in [
      state.chats,
      state.restrictedChats,
      state.blockedChats,
    ]) {
      for (final chat in list) {
        if (chat.id == chatId) return chat;
      }
    }
    return null;
  }

  void setActiveChat(String chatId) {
    _activeChatId = chatId;
    markRead(chatId);
  }

  void clearActiveChat(String chatId) {
    if (_activeChatId == chatId) {
      _activeChatId = null;
    }
  }

  void markRead(String chatId) {
    bool cleared = false;
    List<Chat> zeroed(List<Chat> list) {
      final idx = list.indexWhere((c) => c.id == chatId);
      if (idx == -1 || list[idx].unreadCount == 0) return list;
      final next = [...list];
      next[idx] = next[idx].copyWith(unreadCount: 0);
      cleared = true;
      return next;
    }

    final chats = zeroed(state.chats);
    final restricted = zeroed(state.restrictedChats);
    final blocked = zeroed(state.blockedChats);
    if (!cleared) return;
    state = state.copyWith(
      chats: chats,
      restrictedChats: restricted,
      blockedChats: blocked,
    );
    LocalDb.instance.clearUnreadCount(chatId);
  }

  void markPeerSeen(String chatId, DateTime seenAt) {
    bool touched = false;
    List<Chat> update(List<Chat> list) {
      final idx = list.indexWhere((c) => c.id == chatId);
      if (idx == -1) return list;
      if (_laterOf(list[idx].peerSeenAt, seenAt) == list[idx].peerSeenAt) {
        return list;
      }
      final next = [...list];
      next[idx] = next[idx].copyWith(peerSeenAt: seenAt);
      touched = true;
      return next;
    }

    final chats = update(state.chats);
    final restricted = update(state.restrictedChats);
    final blocked = update(state.blockedChats);
    if (!touched) return;
    state = state.copyWith(
      chats: chats,
      restrictedChats: restricted,
      blockedChats: blocked,
    );
  }

  void updateRequestCount(int count) {
    state = state.copyWith(requestCount: count);
  }

  static Map<String, dynamic> _chatToDbRow(Chat conv) {
    AvatarUrlResolver.seed(conv.otherUsername, conv.otherAvatarUrl);
    return {
      'id': conv.id,
      'other_profile_id': conv.otherProfileId,
      'other_username': conv.otherUsername,
      if (conv.otherName != null) 'other_name': conv.otherName,
      if (conv.otherAvatarUrl != null) 'other_avatar_url': conv.otherAvatarUrl,
      'disappearing_timer': conv.disappearingTimer,
      if (conv.lastMessageAt != null)
        'last_message_at': conv.lastMessageAt!.millisecondsSinceEpoch,
      if (conv.lastMessagePreview != null)
        'last_message_preview': conv.lastMessagePreview,
      'unread_count': conv.unreadCount,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    };
  }
}

final chatsProvider = StateNotifierProvider<ChatsNotifier, ChatsState>((ref) {
  final api = ref.watch(apiServiceProvider);
  final notifier = ChatsNotifier(api, ref);
  ref.onDispose(notifier.dispose);
  return notifier;
});
