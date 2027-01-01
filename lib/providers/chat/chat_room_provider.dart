import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/providers/p2p_transfer/p2p_transfer_provider.dart';
import 'package:flexiyo/models/chat.dart';
import 'package:flexiyo/models/chat_update_caption.dart';
import 'package:flexiyo/models/message.dart';
import 'package:flutter/foundation.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat/chat_pagination.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/services/group_crypto_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/services/link_preview_service.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/services/push_service.dart';
import 'package:flexiyo/services/ws_service.dart';
import 'package:flexiyo/storage/local_db.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:uuid/uuid.dart';

class EditDraft {
  const EditDraft({required this.message, required this.text});
  final Message message;
  final String text;
}

class ChatState {
  const ChatState({
    this.chat,
    this.messages = const [],
    this.isLoading = false,
    this.isLoadingOlderMessages = false,
    this.isLoadingNewerMessages = false,
    this.hasMoreMessages = true,
    this.hasMoreNewerMessages = false,
    this.newIncomingMessages = 0,
    this.isSending = false,
    this.error,
    this.isTyping = false,
    this.replyTo,
    this.editDraft,
    this.pinnedMessage,
    this.selectedMessageIds = const {},
    this.isSelectionMode = false,
  });

  final Chat? chat;
  final List<Message> messages;
  final bool isLoading;
  final bool isLoadingOlderMessages;
  final bool isLoadingNewerMessages;
  final bool hasMoreMessages;
  final bool hasMoreNewerMessages;
  final int newIncomingMessages;
  final bool isSending;
  final String? error;
  final bool isTyping;
  final Message? replyTo;
  final EditDraft? editDraft;
  final Message? pinnedMessage;
  final Set<String> selectedMessageIds;
  final bool isSelectionMode;

  ChatState copyWith({
    Chat? chat,
    List<Message>? messages,
    bool? isLoading,
    bool? isLoadingOlderMessages,
    bool? isLoadingNewerMessages,
    bool? hasMoreMessages,
    bool? hasMoreNewerMessages,
    int? newIncomingMessages,
    bool? isSending,
    String? error,
    bool clearError = false,
    bool? isTyping,
    Message? replyTo,
    bool clearReplyTo = false,
    EditDraft? editDraft,
    bool clearEditDraft = false,
    Message? pinnedMessage,
    bool clearPinnedMessage = false,
    Set<String>? selectedMessageIds,
    bool? isSelectionMode,
  }) {
    return ChatState(
      chat: chat ?? this.chat,
      messages: messages ?? this.messages,
      isLoading: isLoading ?? this.isLoading,
      isLoadingOlderMessages:
          isLoadingOlderMessages ?? this.isLoadingOlderMessages,
      isLoadingNewerMessages:
          isLoadingNewerMessages ?? this.isLoadingNewerMessages,
      hasMoreMessages: hasMoreMessages ?? this.hasMoreMessages,
      hasMoreNewerMessages: hasMoreNewerMessages ?? this.hasMoreNewerMessages,
      newIncomingMessages: newIncomingMessages ?? this.newIncomingMessages,
      isSending: isSending ?? this.isSending,
      error: clearError ? null : (error ?? this.error),
      isTyping: isTyping ?? this.isTyping,
      replyTo: clearReplyTo ? null : (replyTo ?? this.replyTo),
      editDraft: clearEditDraft ? null : (editDraft ?? this.editDraft),
      pinnedMessage:
          clearPinnedMessage ? null : (pinnedMessage ?? this.pinnedMessage),
      selectedMessageIds: selectedMessageIds ?? this.selectedMessageIds,
      isSelectionMode: isSelectionMode ?? this.isSelectionMode,
    );
  }
}

class ChatNotifier extends StateNotifier<ChatState> {
  ChatNotifier({
    required this.chatId,
    required ApiService api,
    required String myUserId,
    required String myProfileId,
    required Ref ref,
  })  : _api = api,
        _myUserId = myUserId,
        _myProfileId = myProfileId,
        _ref = ref,
        super(const ChatState());

  final String chatId;
  final ApiService _api;
  final String _myUserId;
  final String _myProfileId;
  final Ref _ref;

  WsService? _ws;
  StreamSubscription<Map<String, dynamic>>? _wsSub;
  Timer? _typingTimer;
  Timer? _expiryTimer;
  bool _peerIsTyping = false;
  bool _initializing = false;
  bool _hasConnectedWs = false;
  bool _refreshingLatest = false;
  final Map<int, Uint8List> _groupEpochKeys = {};

  bool get _isGroup => state.chat?.isGroup == true;
  GroupApiService get _groupApi =>
      GroupApiService(_ref.read(secureKeysProvider));

  static const _uuid = Uuid();

  // Initialization

  Future<void> initialize() async {
    if (_initializing) return;
    _initializing = true;
    try {
      await _initializeInternal();
    } finally {
      _initializing = false;
    }
  }

  Future<void> _initializeInternal() async {
    state = state.copyWith(clearError: true);

    final chatsState = _ref.read(chatsProvider);
    Chat? cachedChat =
        chatsState.chats.where((chat) => chat.id == chatId).firstOrNull;
    cachedChat ??= chatsState.restrictedChats
        .where((chat) => chat.id == chatId)
        .firstOrNull;
    cachedChat ??=
        chatsState.blockedChats.where((chat) => chat.id == chatId).firstOrNull;
    if (cachedChat == null) {
      try {
        final row = await LocalDb.instance.getChat(chatId);
        if (row != null) cachedChat = Chat.fromDbJson(row);
      } catch (_) {}
    }

    if (cachedChat != null) {
      state = state.copyWith(chat: cachedChat);
      if (cachedChat.disappearingTimer == 0) {
        unawaited(LocalDb.instance.clearMessageExpiries(chatId));
      }
    }

    unawaited(LocalDb.instance.purgeExpiredMessages(chatId));

    var hasMoreMessages = false;
    var hasLocalMessages = false;

    if (state.messages.isEmpty) {
      final cachedById = <String, Message>{};
      try {
        final cachedRows =
            await LocalDb.instance.getMessages(chatId, limit: 200);
        for (final row in cachedRows) {
          final msg = Message.fromDbJson(row);
          if (msg.decryptedText != null || msg.isUnsent) {
            cachedById[msg.id] = msg;
          }
        }
        final cached = cachedRows.reversed
            .take(20)
            .toList()
            .reversed
            .map(Message.fromDbJson)
            .where((m) =>
                m.decryptedText != null ||
                m.isUnsent ||
                m.encryptedPayload == null)
            .toList();
        if (cached.isNotEmpty) {
          hasLocalMessages = true;
          hasMoreMessages = hasOlderPage(fetched: cachedRows.length);
          state = state.copyWith(
            messages: cached,
            isLoading: false,
            hasMoreMessages: hasMoreMessages,
          );
        }
      } catch (_) {}

      final memSeeded =
          _ref.read(chatsProvider.notifier).getSeededMessages(chatId);
      if (memSeeded != null && memSeeded.isNotEmpty) {
        final ordered = memSeeded.reversed.toList();
        hasLocalMessages = true;
        hasMoreMessages =
            hasMoreMessages || hasOlderPage(fetched: ordered.length);
        final crypto = _ref.read(chatCryptoProvider);
        final initialDecoded = cachedChat?.isGroup == true
            ? ordered.map((m) {
                final hit = cachedById[m.id]?.decryptedText;
                return hit != null ? m.copyWith(decryptedText: hit) : m;
              }).toList()
            : await Future.wait(
                ordered.map((m) => _hydrateFromServer(m, crypto, cachedById)),
              );
        for (final m in initialDecoded) {
          if (m.decryptedText != null &&
              cachedById[m.id]?.decryptedText == null) {
            unawaited(_cacheMessage(m));
          }
        }
        if (!mounted) return;
        state = state.copyWith(
          messages: _mergeMessages(state.messages, initialDecoded),
          isLoading: false,
          hasMoreMessages: hasMoreMessages,
        );
      }
    } else {
      hasLocalMessages = true;
    }

    if (!hasLocalMessages && state.messages.isEmpty) {
      state = state.copyWith(isLoading: true);
    }

    final auth = _ref.read(authProvider);
    if (!auth.isInitialized || !auth.isAuthenticated) {
      if (hasLocalMessages || cachedChat != null) {
        state = state.copyWith(isLoading: false);
      }
      return;
    }

    _ref.read(chatsProvider.notifier).setActiveChat(chatId);
    unawaited(PushService.dismissChatNotifications(chatId));
    unawaited(_connectWs());

    if (cachedChat?.isGroup == true) {
      unawaited(_initializeGroup(skipInitialFetch: false));
      return;
    }

    if (hasLocalMessages && cachedChat != null) {
      if (mounted) state = state.copyWith(isLoading: false);
      unawaited(_api.markChatRead(chatId));
      unawaited(refreshLatest());
      return;
    }

    try {
      final chatFuture = _api.getChat(chatId);
      final messagesFuture = _api.getMessages(chatId, limit: 20);

      Chat? conv;
      try {
        conv = await chatFuture;
      } catch (e) {
        if (e is ApiException && e.statusCode == 404) {
          // Direct link or uncached group: check /api/groups/:id before returning 404.
          try {
            final group = await _groupApi.getGroup(chatId);
            final asChat = Chat.fromGroupDetail(group);
            if (mounted) state = state.copyWith(chat: asChat);
            unawaited(_ref.read(chatsProvider.notifier).upsertChat(asChat));
            await _initializeGroup();
            return;
          } catch (ge) {
            debugPrint('Group fallback lookup failed for $chatId: $ge');
          }
          await LocalDb.instance.deleteChatData(chatId);
          if (mounted) {
            state = state.copyWith(
              isLoading: false,
              error: 'Chat not found',
            );
          }
          return;
        }
        conv = state.chat;
        if (conv == null) {
          final chats = await _api.getChats();
          conv = chats.where((c) => c.id == chatId).firstOrNull;
        }
      }
      if (conv == null) {
        throw Exception('Chat not found');
      }
      unawaited(_ref.read(chatsProvider.notifier).upsertChat(conv));

      final messages = await messagesFuture
        ..sort(_compareMessages);
      hasMoreMessages =
          hasMoreMessages || hasOlderPage(fetched: messages.length);
      final crypto = _ref.read(chatCryptoProvider);
      final cachedById = {
        for (final message in state.messages) message.id: message
      };
      final hydratedMessages = [...state.messages];

      final serverIds = {for (final m in messages) m.id};
      final oldestServerCreatedAt = messages.isEmpty
          ? null
          : messages
              .map((m) => m.createdAt)
              .reduce((a, b) => a.isBefore(b) ? a : b);
      final serverExhaustedHistory = messages.length < 10;

      // Purge locally cached messages deleted or unsent remotely.
      final staleMessages = <Message>[];
      hydratedMessages.removeWhere((cached) {
        if (cached.status == MessageStatus.sending ||
            cached.status == MessageStatus.failed) {
          return false;
        }
        if (serverIds.contains(cached.id)) return false;
        final withinSyncedWindow = serverExhaustedHistory ||
            (oldestServerCreatedAt != null &&
                !cached.createdAt.isBefore(oldestServerCreatedAt));
        if (withinSyncedWindow) {
          staleMessages.add(cached);
          return true;
        }
        return false;
      });
      for (final stale in staleMessages) {
        unawaited(LocalDb.instance.deleteMessage(stale.id));
        final mediaId = stale.mediaRef?.id;
        if (mediaId != null) {
          unawaited(_ref.read(mediaServiceProvider).purgeLocal(mediaId));
        }
      }

      for (final msg in messages) {
        Message hydrated;
        try {
          hydrated = await _hydrateFromServer(msg, crypto, cachedById);
        } catch (_) {
          // One bad row must never discard the rest of the batch.
          hydrated = msg;
        }

        final existingIndex =
            hydratedMessages.indexWhere((message) => message.id == msg.id);
        if (existingIndex == -1) {
          hydratedMessages.add(hydrated);
        } else {
          hydratedMessages[existingIndex] = hydrated;
        }
        await _cacheMessage(hydrated);
      }

      hydratedMessages.sort(_compareMessages);

      Message? hydratedPinned = conv.pinnedMessage;
      if (hydratedPinned != null) {
        try {
          hydratedPinned =
              await _hydrateFromServer(hydratedPinned, crypto, cachedById);
        } catch (_) {}
      } else {
        hydratedPinned = hydratedMessages.where((m) => m.isPinned).firstOrNull;
      }

      if (mounted) {
        state = state.copyWith(
          chat: conv,
          messages: hydratedMessages,
          pinnedMessage: hydratedPinned,
          clearPinnedMessage: hydratedPinned == null,
          isLoading: false,
          hasMoreMessages: hasMoreMessages,
        );

        // Mark as read only if accepted
        _ref.read(chatsProvider.notifier).markRead(chatId);
        _scheduleExpiryPurge();
        if (conv.requestStatus == 'accepted' && !(await _isRestricted())) {
          unawaited(_markChatRead());
        }
      }
    } catch (e) {
      if (mounted) {
        state = state.copyWith(isLoading: false, error: e.toString());
      }
    }
  }

  Future<void> loadOlderMessages() async {
    final currentMessages = state.messages;
    if (!mounted ||
        state.isLoadingOlderMessages ||
        !state.hasMoreMessages ||
        currentMessages.isEmpty) {
      return;
    }

    final cursorMessage = currentMessages.first;
    state = state.copyWith(isLoadingOlderMessages: true);

    var localRows = <Map<String, dynamic>>[];
    var remoteMessages = <Message>[];
    var remoteFetchSucceeded = false;

    try {
      localRows = await LocalDb.instance.getMessages(
        chatId,
        limit: 10,
        beforeMessageId: cursorMessage.id,
      );
    } catch (_) {}

    try {
      remoteMessages = await _api.getMessages(
        chatId,
        limit: 10,
        before: cursorMessage.id,
        beforeCreatedAt: cursorMessage.createdAt,
      )
        ..sort(_compareMessages);
      remoteFetchSucceeded = true;
    } catch (_) {}

    try {
      final olderById = <String, Message>{
        for (final row in localRows.reversed)
          (row['id'] as String): Message.fromDbJson(row),
      };
      final cachedById = <String, Message>{
        for (final message in state.messages) message.id: message,
        ...olderById,
      };

      final crypto = _ref.read(chatCryptoProvider);

      if (remoteFetchSucceeded) {
        final remoteIds = {for (final m in remoteMessages) m.id};
        final oldestRemoteAt = remoteMessages.isEmpty
            ? null
            : remoteMessages
                .map((m) => m.createdAt)
                .reduce((a, b) => a.isBefore(b) ? a : b);
        final exhausted = remoteMessages.length < 10;
        final staleIds = <String>[];
        olderById.removeWhere((id, msg) {
          if (msg.status == MessageStatus.sending ||
              msg.status == MessageStatus.failed) {
            return false;
          }
          if (remoteIds.contains(id)) return false;
          final inSyncedRange = exhausted ||
              (oldestRemoteAt != null &&
                  !msg.createdAt.isBefore(oldestRemoteAt));
          if (inSyncedRange) {
            staleIds.add(id);
            return true;
          }
          return false;
        });
        for (final id in staleIds) {
          unawaited(LocalDb.instance.deleteMessage(id));
        }
      }

      for (final message in remoteMessages) {
        final hydrated = await _hydrateFromServer(
          message,
          crypto,
          cachedById,
        );
        olderById[message.id] = hydrated;
        await _cacheMessage(hydrated);
      }

      final merged = mergeOlderPage(
        older: olderById.values,
        current: state.messages,
      );

      if (mounted) {
        state = state.copyWith(
          messages: merged,
          hasMoreMessages: remoteFetchSucceeded
              ? hasOlderPage(fetched: remoteMessages.length) ||
                  hasOlderPage(fetched: localRows.length)
              : hasOlderPage(fetched: localRows.length) ||
                  state.hasMoreMessages,
          isLoadingOlderMessages: false,
        );
      }
    } catch (error) {
      if (mounted) {
        state = state.copyWith(
          isLoadingOlderMessages: false,
          error: error.toString(),
        );
      }
    }
  }

  Future<bool> _isRestricted() async {
    final states = await LocalDb.instance.getChatStates();
    final row = states[chatId];
    return row != null && (row['is_restricted'] as int? ?? 0) == 1;
  }

  Future<void> _cacheMessage(Message message) async {
    try {
      await LocalDb.instance.upsertMessage(message.toJson());
    } catch (_) {}
  }

  // Resolves the renderable copy of a server row
  Future<Message> _hydrateFromServer(
    Message msg,
    ChatCryptoService crypto,
    Map<String, Message> cachedById,
  ) async {
    if (msg.isUnsent) return msg;

    final cachedText = cachedById[msg.id]?.decryptedText;
    if (cachedText != null) return msg.copyWith(decryptedText: cachedText);

    if (msg.encryptedPayload == null ||
        msg.nonce == null ||
        msg.authTag == null ||
        msg.keyEpoch == null) {
      return msg;
    }
    if (_isGroup) {
      return _decryptGroupMessage(msg);
    }
    try {
      final plaintext = await crypto.decryptMessage(
        userId: _myUserId,
        chatId: msg.chatId,
        messageId: msg.id,
        keyEpoch: msg.keyEpoch!,
        ciphertext: msg.encryptedPayload!,
        nonce: msg.nonce!,
        authTag: msg.authTag!,
      );
      return msg.copyWith(decryptedText: plaintext);
    } catch (error) {
      debugPrint('[Chat] Could not decrypt message ${msg.id}: $error');
      return msg;
    }
  }

  bool _sentCreatedCaption = false;

  Future<void> _initializeGroup({bool skipInitialFetch = false}) async {
    try {
      if (skipInitialFetch && state.messages.isNotEmpty) {
        final decoded = <Message>[];
        for (final msg in state.messages) {
          decoded.add(await _decryptGroupMessage(msg));
        }
        if (!mounted) return;
        state = state.copyWith(
          messages: decoded,
          isLoading: false,
        );
        unawaited(_groupApi.markRead(chatId));
        return;
      }
      final detail = await _groupApi.getGroup(chatId);
      final asChat = Chat.fromGroupDetail(detail);
      if (mounted) state = state.copyWith(chat: asChat);
      unawaited(_ref.read(chatsProvider.notifier).upsertChat(asChat));
      unawaited(_connectWs());

      final rawList = await _groupApi.listMessages(chatId, limit: 50);
      final decoded = <Message>[];
      for (final raw in rawList.reversed) {
        final msg = _parseGroupMessageRow(raw);
        if (msg == null) continue;
        decoded.add(await _decryptGroupMessage(msg));
      }
      if (!mounted) return;
      state = state.copyWith(
        messages: _mergeMessages(state.messages, decoded),
        isLoading: false,
        hasMoreMessages: false,
      );
      unawaited(_groupApi.markRead(chatId));
      final myProfile = _ref.read(authProvider).activeProfile;
      if (!_sentCreatedCaption &&
          decoded.isEmpty &&
          myProfile != null &&
          detail.ownerProfileId == myProfile.id) {
        _sentCreatedCaption = true;
        final actor =
            myProfile.username.isNotEmpty ? myProfile.username : 'You';
        final payload =
            ChatUpdateCaption(kind: 'created', actor: actor).toEnvelopeString();
        unawaited(sendMessage(payload));
      }
    } catch (e) {
      if (mounted) {
        state =
            state.copyWith(isLoading: false, error: 'Failed to load group: $e');
      }
    }
  }

  Message? _parseGroupMessageRow(Map<String, dynamic> raw) {
    final msgId = (raw['id'] as String?) ?? '';
    if (msgId.isEmpty) return null;
    final rawTs = (raw['createdAt'] as num?)?.toInt() ?? 0;
    final tsMs = rawTs > 1000000000000 ? rawTs : rawTs * 1000;
    return Message(
      id: msgId,
      chatId: chatId,
      senderId: (raw['senderId'] as String?) ?? '',
      senderDeviceId: (raw['senderDeviceId'] as num?)?.toInt(),
      messageType: MessageType.signal,
      version: 1,
      createdAt: DateTime.fromMillisecondsSinceEpoch(tsMs),
      status: MessageStatus.sent,
      encryptedPayload: raw['ciphertext'] as String?,
      encryptionVersion: 2,
      nonce: raw['nonce'] as String?,
      authTag: raw['authTag'] as String?,
      keyEpoch: (raw['keyEpoch'] as num?)?.toInt(),
      replyToId: raw['replyToId'] as String?,
      effectId: raw['effectId'] as String?,
      isForwarded: raw['isForwarded'] == true,
      isPinned: raw['isPinned'] == true,
    );
  }

  Future<({Uint8List key, int epoch, String installationId, int deviceId})>
      _ensureGroupKey() async {
    final store = _ref.read(localChatKeyStoreProvider);
    final chatCrypto = _ref.read(chatCryptoProvider);
    final groupCrypto = GroupCryptoService(
      store,
      KeyVaultService(_ref.read(secureKeysProvider)),
    );

    final deviceId = await chatCrypto.ensureDeviceRegistered(userId: _myUserId);
    final installationId = await store.getOrCreateInstallationId();
    final epochState = await _groupApi.getKeyEpochs(chatId);
    final currentEpoch = (epochState['currentEpoch'] as num?)?.toInt() ?? 0;
    final rotationRequired = epochState['keyRotationRequired'] == true;

    if (currentEpoch > 0 && !rotationRequired) {
      final cached = _groupEpochKeys[currentEpoch];
      if (cached != null) {
        return (
          key: cached,
          epoch: currentEpoch,
          installationId: installationId,
          deviceId: deviceId,
        );
      }
      final envs = await _groupApi.getEnvelopes(
        groupId: chatId,
        installationId: installationId,
        epoch: currentEpoch,
      );
      if (envs.isNotEmpty) {
        final key = await groupCrypto.unwrapGroupKeyEnvelope(
          userId: _myUserId,
          groupId: chatId,
          epoch: currentEpoch,
          envelope: envs.first,
        );
        _groupEpochKeys[currentEpoch] = key;
        return (
          key: key,
          epoch: currentEpoch,
          installationId: installationId,
          deviceId: deviceId,
        );
      }
    }

    final nextEpoch = currentEpoch + 1;
    final devices = await _groupApi.getDeviceKeys(chatId);
    if (devices.isEmpty) {
      throw StateError('No active devices available for this group');
    }
    final newKey = groupCrypto.generateGroupKey();
    final envelopes = <Map<String, dynamic>>[];
    final seenUsers = <String>{};
    for (final dev in devices) {
      final recipientUserId = dev['recipientUserId'] as String;
      if (!seenUsers.add(recipientUserId)) continue;
      final pub = dev['identityPublicKey'] as String;
      envelopes.add(await groupCrypto.sealGroupKeyForUser(
        groupId: chatId,
        epoch: nextEpoch,
        recipientUserId: recipientUserId,
        vaultId: dev['vaultId'] as String,
        recipientPublicKey: pub,
        groupKey: newKey,
      ));
    }
    await _groupApi.publishEpoch(
      groupId: chatId,
      installationId: installationId,
      epoch: nextEpoch,
      envelopes: envelopes,
    );
    _groupEpochKeys[nextEpoch] = newKey;
    return (
      key: newKey,
      epoch: nextEpoch,
      installationId: installationId,
      deviceId: deviceId,
    );
  }

  Future<Message> _decryptGroupMessage(Message msg) async {
    final epoch = msg.keyEpoch;
    final ciphertext = msg.encryptedPayload;
    final nonce = msg.nonce;
    final authTag = msg.authTag;
    if (epoch == null ||
        epoch < 1 ||
        ciphertext == null ||
        nonce == null ||
        authTag == null) {
      return msg;
    }
    try {
      final store = _ref.read(localChatKeyStoreProvider);
      final chatCrypto = _ref.read(chatCryptoProvider);
      final groupCrypto = GroupCryptoService(
        store,
        KeyVaultService(_ref.read(secureKeysProvider)),
      );
      var key = _groupEpochKeys[epoch];
      if (key == null) {
        await chatCrypto.ensureDeviceRegistered(userId: _myUserId);
        final installationId = await store.getOrCreateInstallationId();
        final envs = await _groupApi.getEnvelopes(
          groupId: chatId,
          installationId: installationId,
          epoch: epoch,
        );
        if (envs.isNotEmpty) {
          key = await groupCrypto.unwrapGroupKeyEnvelope(
            userId: _myUserId,
            groupId: chatId,
            epoch: epoch,
            envelope: envs.first,
          );
          _groupEpochKeys[epoch] = key;
        }
      }
      if (key == null) return msg;
      final plaintext = await groupCrypto.decryptGroupMessage(
        groupId: chatId,
        messageId: msg.id,
        keyEpoch: epoch,
        groupKey: key,
        ciphertext: ciphertext,
        nonce: nonce,
        authTag: authTag,
      );
      return msg.copyWith(decryptedText: plaintext);
    } catch (error) {
      debugPrint('[Chat] Could not decrypt group message ${msg.id}: $error');
      return msg;
    }
  }

  Future<void> _connectWs() async {
    if (_ws != null && _ws!.isConnected) return;
    try {
      final wsUrl = _isGroup
          ? await _api.buildGroupWsUrl(chatId, profileId: _myProfileId)
          : await _api.buildWsUrl(chatId, profileId: _myProfileId);
      String finalUrl = wsUrl;
      try {
        final crypto = _ref.read(chatCryptoProvider);
        final deviceId = await crypto.ensureDeviceRegistered(userId: _myUserId);
        finalUrl = '$wsUrl&deviceId=$deviceId';
      } catch (_) {}
      await _wsSub?.cancel();
      _ws?.dispose();
      _ws = WsService(chatId: chatId, wsUrl: finalUrl);
      _ws!.onConnectionChanged = (connected) {
        if (!connected) return;
        if (_hasConnectedWs) unawaited(refreshLatest());
        _hasConnectedWs = true;
      };
      _wsSub = _ws!.events.listen((event) => _handleWsEvent(event));
      _ref.read(p2pTransferProvider.notifier).registerWsSender(
            chatId,
            (frame) => _ws?.send(frame),
          );
      await _ws!.connect();
    } catch (_) {
      debugPrint('[WS] chat connection setup failed');
    }
  }

  void _handleWsEvent(Map<String, dynamic> event) {
    final type = event['type'] as String?;
    switch (type) {
      case 'new_message':
      case 'group_new_message':
        unawaited(_onRemoteNewMessage(event));
      case 'message_edited':
      case 'group_message_edited':
        unawaited(_onRemoteMessageEdited(event));
      case 'message_deleted':
      case 'group_message_deleted':
        _onRemoteMessageDeleted(event);
      case 'typing_start':
        _onPeerTypingStart();
      case 'typing_stop':
        _onPeerTypingStop();
      case 'request_accepted':
        unawaited(updateRequestStatus('accepted'));
      case 'request_rejected':
        unawaited(updateRequestStatus('rejected'));
      case 'message_delivered':
        _updateMessageStatus(
          event['messageId'] as String? ?? '',
          MessageStatus.delivered,
        );
      case 'messages_read':
        _onMessagesRead(event);
      case 'message_reaction':
        _onRemoteMessageReaction(event);
      case 'message_pinned':
        final pinnedId = event['messageId'] as String?;
        if (pinnedId != null && pinnedId.isNotEmpty) {
          final updatedList = state.messages
              .map((m) => m.copyWith(isPinned: m.id == pinnedId))
              .toList();
          final pinnedObj =
              updatedList.where((m) => m.id == pinnedId).firstOrNull;
          state = state.copyWith(
            messages: updatedList,
            pinnedMessage: pinnedObj,
          );
        }
      case 'message_unpinned':
        final unpinnedId = event['messageId'] as String?;
        if (unpinnedId != null && unpinnedId.isNotEmpty) {
          state = state.copyWith(
            messages: state.messages
                .map(
                  (m) => m.id == unpinnedId ? m.copyWith(isPinned: false) : m,
                )
                .toList(),
            clearPinnedMessage: state.pinnedMessage?.id == unpinnedId,
          );
        }
      case 'disappearing_timer_changed':
        _onDisappearingTimerChanged(event);
      case 'p2p_state':
        _ref.read(p2pTransferProvider.notifier).handleServerStateEvent(event);
      case 'p2p_signal':
        _ref.read(p2pTransferProvider.notifier).handleEphemeralSignal(event);
      default:
        break;
    }
  }

  Future<void> updateRequestStatus(String requestStatus) async {
    final current = state.chat;
    if (current == null || current.requestStatus == requestStatus) return;
    final updated = current.copyWith(requestStatus: requestStatus);
    state = state.copyWith(chat: updated);
    if (requestStatus == 'accepted') {
      await _ref.read(chatsProvider.notifier).upsertChat(updated);
    } else if (requestStatus == 'rejected') {
      await _ref.read(chatsProvider.notifier).removeChat(chatId);
    }
  }

  void updateChat(Chat chat) {
    state = state.copyWith(chat: chat);
  }

  Future<void> _onRemoteNewMessage(Map<String, dynamic> event) async {
    final msgId = event['messageId'] as String?;
    if (msgId == null) return;
    final existing = state.messages.where((m) => m.id == msgId).firstOrNull;
    if (existing?.decryptedText != null) return;

    final senderId = event['senderId'] as String? ?? '';
    final encryptionVersion =
        (event['encryptionVersion'] as num?)?.toInt() ?? 2;
    if (encryptionVersion != 2) return;
    final senderDeviceId = (event['senderDeviceId'] as num?)?.toInt();
    final replyToId = event['replyToId'] as String?;
    final createdAtRaw = event['createdAt'];
    final expiresAtRaw = event['expiresAt'];

    DateTime createdAt = DateTime.now();
    if (createdAtRaw is int) {
      final timestamp =
          createdAtRaw > 1e12 ? createdAtRaw : createdAtRaw * 1000;
      createdAt = DateTime.fromMillisecondsSinceEpoch(timestamp);
    }
    DateTime? expiresAt;
    if (expiresAtRaw is int) {
      final timestamp =
          expiresAtRaw > 1e12 ? expiresAtRaw : expiresAtRaw * 1000;
      expiresAt = DateTime.fromMillisecondsSinceEpoch(timestamp);
    }

    final encryptedPayload = event['ciphertext'] as String?;
    final nonce = event['nonce'] as String?;
    final authTag = event['authTag'] as String?;
    final keyEpoch = (event['keyEpoch'] as num?)?.toInt();
    final message = existing ??
        Message(
          id: msgId,
          chatId: chatId,
          senderId: senderId,
          senderDeviceId: senderDeviceId,
          encryptedPayload: encryptedPayload,
          encryptionVersion: 2,
          nonce: nonce,
          authTag: authTag,
          keyEpoch: keyEpoch,
          messageType: MessageType.signal,
          version: 1,
          createdAt: createdAt,
          expiresAt: expiresAt,
          status: MessageStatus.sent,
          replyToId: replyToId,
          effectId: event['effectId'] as String?,
        );
    final hydrated = await _hydrateFromServer(
      message,
      _ref.read(chatCryptoProvider),
      {
        for (final item in state.messages)
          if (item.decryptedText != null) item.id: item,
      },
    );

    _upsertMessage(hydrated);
    await _cacheMessage(hydrated);
    _scheduleExpiryPurge();

    if (hydrated.decryptedText != null) _ws?.sendDeliveryAck(msgId);

    final isIncoming = senderId != _myProfileId;

    if (isIncoming && existing == null) {
      state =
          state.copyWith(newIncomingMessages: state.newIncomingMessages + 1);
    }

    _ref.read(chatsProvider.notifier).onNewMessage(
          chatId: chatId,
          preview: Message.formatPreview(hydrated.decryptedText) ?? 'Message',
          lastMessageAt: createdAt,
          isIncoming: isIncoming,
        );
  }

  void _onDisappearingTimerChanged(Map<String, dynamic> event) {
    final timer = event['timer'];
    final current = state.chat;
    if (timer is! int || current == null) return;
    if (timer == 0) {
      final cleared = state.messages
          .map((message) => message.copyWith(clearExpiresAt: true))
          .toList();
      state = state.copyWith(
        chat: current.copyWith(disappearingTimer: timer),
        messages: cleared,
      );
      unawaited(LocalDb.instance.clearMessageExpiries(chatId));
      _scheduleExpiryPurge();
      return;
    }
    state = state.copyWith(
      chat: current.copyWith(disappearingTimer: timer),
    );
  }

  void _onMessagesRead(Map<String, dynamic> event) {
    if (event['readBy'] == _myProfileId) return;
    final readAtRaw = event['readAt'];
    if (readAtRaw is! int) return;
    final readAtMs = readAtRaw > 1e12 ? readAtRaw : readAtRaw * 1000;
    final readAt = DateTime.fromMillisecondsSinceEpoch(readAtMs);
    final timer = state.chat?.disappearingTimer ?? 0;
    final expiresAt = timer == -1
        ? readAt
        : timer > 0
            ? readAt.add(Duration(seconds: timer))
            : null;
    final updated = state.messages.map((message) {
      if (message.senderId == _myProfileId &&
          message.createdAt.millisecondsSinceEpoch <= readAtMs) {
        return message.copyWith(
          status: MessageStatus.read,
          readAt: readAt,
          expiresAt: expiresAt,
        );
      }
      return message;
    }).toList();
    state = state.copyWith(messages: updated);
    for (final message in updated) {
      if (message.senderId == _myProfileId &&
          message.readAt == readAt &&
          expiresAt != null) {
        unawaited(_cacheMessage(message));
      }
    }
    _purgeExpiredMessages();

    _ref.read(chatsProvider.notifier).markPeerSeen(chatId, readAt);
  }

  void resetNewIncomingMessages() {
    if (state.newIncomingMessages == 0) return;
    state = state.copyWith(newIncomingMessages: 0);
  }

  Future<void> markLatestMessagesRead() async {
    if (state.chat?.requestStatus != 'accepted' || await _isRestricted()) {
      return;
    }
    await _markChatRead();
  }

  Future<void> _markChatRead() async {
    if (_isGroup) {
      try {
        await _groupApi.markRead(chatId);
      } catch (_) {}
      return;
    }
    try {
      final result = await _api.markChatRead(chatId);
      final readAtRaw = result['readAt'];
      if (readAtRaw is! int) return;
      final timer = state.chat?.disappearingTimer ?? 0;
      if (timer == 0) return;

      final readAtSeconds = readAtRaw > 1e12 ? readAtRaw ~/ 1000 : readAtRaw;
      final readAt = DateTime.fromMillisecondsSinceEpoch(readAtSeconds * 1000);
      final expiresAt =
          timer == -1 ? readAt : readAt.add(Duration(seconds: timer));
      final updated = state.messages.map((message) {
        if (message.senderId != _myProfileId &&
            message.createdAt.millisecondsSinceEpoch <=
                readAt.millisecondsSinceEpoch &&
            message.expiresAt == null) {
          return message.copyWith(expiresAt: expiresAt);
        }
        return message;
      }).toList();
      state = state.copyWith(messages: updated);
      for (final message in updated) {
        if (message.senderId != _myProfileId &&
            message.expiresAt == expiresAt) {
          unawaited(_cacheMessage(message));
        }
      }
      _purgeExpiredMessages();
    } catch (_) {}
  }

  // Schedules a local purge for the next message expiry so the chat stays clean without waiting for the server's cron pass.
  void _scheduleExpiryPurge() {
    _expiryTimer?.cancel();
    final now = DateTime.now();
    DateTime? next;
    for (final message in state.messages) {
      final expiresAt = message.expiresAt;
      if (expiresAt != null &&
          expiresAt.isAfter(now) &&
          (next == null || expiresAt.isBefore(next))) {
        next = expiresAt;
      }
    }
    if (next == null) return;
    _expiryTimer = Timer(next.difference(now), _purgeExpiredMessages);
  }

  void _purgeExpiredMessages() {
    _expiryTimer?.cancel();
    final now = DateTime.now();
    final expired = state.messages
        .where((message) =>
            message.expiresAt != null && !message.expiresAt!.isAfter(now))
        .toList();
    if (expired.isNotEmpty) {
      final expiredIds = expired.map((message) => message.id).toSet();
      state = state.copyWith(
        messages: state.messages
            .where((message) => !expiredIds.contains(message.id))
            .toList(),
        clearReplyTo: expiredIds.contains(state.replyTo?.id),
      );
      for (final message in expired) {
        unawaited(LocalDb.instance.deleteMessage(message.id));
        final mediaId = message.mediaRef?.id;
        if (mediaId != null) {
          unawaited(_ref.read(mediaServiceProvider).purgeLocal(mediaId));
        }
      }
    }
    _scheduleExpiryPurge();
  }

  Future<void> _onRemoteMessageEdited(Map<String, dynamic> event) async {
    final messageId = event['messageId'] as String?;
    if (messageId == null) return;
    final original =
        state.messages.where((message) => message.id == messageId).firstOrNull;
    if (original == null) return;

    final encryptionVersion = (event['encryptionVersion'] as num?)?.toInt() ??
        original.encryptionVersion;
    if (encryptionVersion != 2) return;
    final version = (event['version'] as num?)?.toInt() ?? original.version;
    final editedAtRaw = event['editedAt'];
    final editedAt = editedAtRaw is int
        ? DateTime.fromMillisecondsSinceEpoch(
            editedAtRaw > 1e12 ? editedAtRaw : editedAtRaw * 1000,
          )
        : DateTime.now();

    final ciphertext = event['ciphertext'] as String?;
    final nonce = event['nonce'] as String?;
    final authTag = event['authTag'] as String?;
    final keyEpoch = (event['keyEpoch'] as num?)?.toInt();
    String? plaintext;

    if (ciphertext != null &&
        nonce != null &&
        authTag != null &&
        keyEpoch != null) {
      try {
        plaintext = await _ref.read(chatCryptoProvider).decryptMessage(
              userId: _myUserId,
              chatId: chatId,
              messageId: messageId,
              keyEpoch: keyEpoch,
              ciphertext: ciphertext,
              nonce: nonce,
              authTag: authTag,
            );
      } catch (_) {
        plaintext = null;
      }
    }

    final updated = original.copyWith(
      encryptedPayload: ciphertext,
      encryptionVersion: 2,
      nonce: nonce,
      authTag: authTag,
      keyEpoch: keyEpoch,
      messageType: MessageType.signal,
      decryptedText: plaintext,
      version: version,
      isEdited: true,
      editedAt: editedAt,
      status: MessageStatus.sent,
    );
    _upsertMessage(updated);
    await _cacheMessage(updated);
  }

  void _onRemoteMessageDeleted(Map<String, dynamic> event) {
    final msgId = event['messageId'] as String?;
    if (msgId == null) return;
    final mediaId = state.messages
        .where((message) => message.id == msgId)
        .firstOrNull
        ?.mediaRef
        ?.id;

    state = state.copyWith(
      messages: state.messages.where((message) => message.id != msgId).toList(),
      clearReplyTo: state.replyTo?.id == msgId,
    );
    unawaited(LocalDb.instance.deleteMessage(msgId));
    if (mediaId != null) {
      unawaited(_ref.read(mediaServiceProvider).purgeLocal(mediaId));
    }
  }

  void _onRemoteMessageReaction(Map<String, dynamic> event) {
    final msgId = event['messageId'] as String?;
    if (msgId == null) return;
    final reaction = event['reaction'] as String? ?? event['emoji'] as String?;

    final updated = state.messages.map((m) {
      if (m.id == msgId) {
        return m.copyWith(reaction: reaction, clearReaction: reaction == null);
      }
      return m;
    }).toList();

    state = state.copyWith(messages: updated);
    LocalDb.instance.updateMessageReaction(msgId, reaction);

    final target = updated.where((m) => m.id == msgId).firstOrNull;
    if (target != null && target.senderId == _myProfileId && reaction != null) {
      final peerId = state.chat?.otherProfileId;
      String? emoji;
      if (peerId != null && target.reactionMap.containsKey(peerId)) {
        emoji = target.reactionMap[peerId];
      } else if (!reaction.startsWith('{') && reaction.isNotEmpty) {
        emoji = reaction;
      }
      if (emoji != null && emoji.isNotEmpty) {
        _ref.read(chatsProvider.notifier).onNewMessage(
              chatId: chatId,
              preview: 'Reacted $emoji to your message',
              lastMessageAt: DateTime.now(),
              isIncoming: true,
            );
      }
    }
  }

  void _onPeerTypingStart() {
    _typingTimer?.cancel();
    if (!_peerIsTyping) {
      _peerIsTyping = true;
      if (mounted) state = state.copyWith(isTyping: true);
    }
    // Auto clear after 4 s in case typing_stop is missed
    _typingTimer = Timer(const Duration(seconds: 4), _onPeerTypingStop);
  }

  void _onPeerTypingStop() {
    _typingTimer?.cancel();
    _peerIsTyping = false;
    if (mounted) state = state.copyWith(isTyping: false);
  }

  // User actions
  Future<void> sendMediaGroupMessage({
    required List<Uint8List> items,
    ViewPolicy policy = ViewPolicy.unlimited,
  }) async {
    if (items.isEmpty) return;
    if (items.length == 1) {
      await sendMediaMessage(
        bytes: items.first,
        kind: MediaKind.image,
        policy: policy,
      );
      return;
    }

    var conv = state.chat;
    if (conv == null) {
      try {
        conv = await _api.getChat(chatId);
        if (mounted) state = state.copyWith(chat: conv);
      } catch (_) {}
    }
    if (conv == null) return;
    if (await _isRestricted()) {
      if (mounted) {
        state = state.copyWith(error: 'Unrestrict this chat to send messages');
      }
      return;
    }
    if (conv.requestStatus == 'pending' && conv.initiatedById != _myProfileId) {
      return;
    }

    final batch = items.length > 10 ? items.sublist(0, 10) : items;
    final msgId = _uuid.v4();
    final now = DateTime.now();
    final replyToId = state.replyTo?.id;
    final mediaService = _ref.read(mediaServiceProvider);

    final placeholders = <MediaRef>[];
    for (var i = 0; i < batch.length; i++) {
      final pendingId = 'pending:$msgId:$i';
      mediaService.rememberLocalBytes(pendingId, batch[i]);
      placeholders.add(
        MediaRef(
          id: pendingId,
          kind: MediaKind.image,
          policy: policy,
          key: Uint8List(32),
          nonce: Uint8List(12),
          mac: Uint8List(16),
          mimeType: MediaService.sniffMime(batch[i]),
          size: batch[i].length,
        ),
      );
    }

    final placeholderPayload =
        MediaGroupRef(items: placeholders).toEnvelopeString();
    final optimistic = Message(
      id: msgId,
      chatId: chatId,
      senderId: _myProfileId,
      decryptedText: placeholderPayload,
      messageType: MessageType.signal,
      version: 1,
      createdAt: now,
      status: MessageStatus.sending,
      replyToId: replyToId,
      encryptionVersion: 2,
    );

    _upsertMessage(optimistic);
    if (mounted) state = state.copyWith(clearReplyTo: true);
    _ref.read(chatsProvider.notifier).onNewMessage(
          chatId: chatId,
          preview: 'Sent ${batch.length} photos',
          lastMessageAt: now,
        );

    try {
      final uploaded = await Future.wait(
        batch.map(
          (bytes) => mediaService.encryptAndUpload(
            bytes: bytes,
            chatId: chatId,
            kind: MediaKind.image,
            policy: policy,
          ),
        ),
      );
      if (policy == ViewPolicy.unlimited) {
        for (var i = 0; i < uploaded.length; i++) {
          mediaService.rememberLocalBytes(uploaded[i].id, batch[i]);
        }
      }
      final groupPayload = MediaGroupRef(items: uploaded).toEnvelopeString();
      await sendMessage(groupPayload, messageId: msgId);
    } catch (_) {
      final failed = optimistic.copyWith(status: MessageStatus.failed);
      _upsertMessage(failed);
      if (mounted) {
        state = state.copyWith(error: 'Failed to send photos');
      }
    }
  }

  Future<void> sendMediaMessage({
    required Uint8List bytes,
    required MediaKind kind,
    ViewPolicy policy = ViewPolicy.unlimited,
    int? durationMs,
    String? mimeType,
  }) async {
    var conv = state.chat;
    if (conv == null) {
      try {
        conv = await _api.getChat(chatId);
        if (mounted) state = state.copyWith(chat: conv);
      } catch (_) {}
    }
    if (conv == null) return;
    if (await _isRestricted()) {
      if (mounted) {
        state = state.copyWith(error: 'Unrestrict this chat to send messages');
      }
      return;
    }
    if (conv.requestStatus == 'pending' && conv.initiatedById != _myProfileId) {
      return;
    }

    final msgId = _uuid.v4();
    final pendingId = 'pending:$msgId';
    final now = DateTime.now();
    final replyToId = state.replyTo?.id;
    final resolvedMime =
        mimeType ?? (kind == MediaKind.voice ? 'audio/mp4' : 'image/jpeg');
    final placeholder = MediaRef(
      id: pendingId,
      kind: kind,
      policy: policy,
      key: Uint8List(32),
      nonce: Uint8List(12),
      mac: Uint8List(16),
      mimeType: resolvedMime,
      durationMs: durationMs,
      size: bytes.length,
    );
    final mediaService = _ref.read(mediaServiceProvider);
    mediaService.rememberLocalBytes(pendingId, bytes);

    final placeholderPayload = placeholder.toEnvelopeString();
    final optimistic = Message(
      id: msgId,
      chatId: chatId,
      senderId: _myProfileId,
      decryptedText: placeholderPayload,
      messageType: MessageType.signal,
      version: 1,
      createdAt: now,
      status: MessageStatus.sending,
      replyToId: replyToId,
      encryptionVersion: 2,
    );

    _upsertMessage(optimistic);
    if (mounted) state = state.copyWith(clearReplyTo: true);
    _ref.read(chatsProvider.notifier).onNewMessage(
          chatId: chatId,
          preview: Message.formatPreview(placeholderPayload) ??
              (kind == MediaKind.voice ? 'Sent a voice note' : 'Sent a photo'),
          lastMessageAt: now,
        );

    try {
      final mediaRef = await mediaService.encryptAndUpload(
        bytes: bytes,
        chatId: chatId,
        kind: kind,
        policy: policy,
        durationMs: durationMs,
        mimeType: mimeType,
      );
      if (policy == ViewPolicy.unlimited) {
        mediaService.rememberLocalBytes(mediaRef.id, bytes);
      }
      await sendMessage(
        mediaRef.toEnvelopeString(),
        messageId: msgId,
        replyToId: replyToId,
      );
    } catch (_) {
      final failed = optimistic.copyWith(status: MessageStatus.failed);
      _upsertMessage(failed);
      if (mounted) {
        state = state.copyWith(error: 'Failed to send media');
      }
    }
  }

  Future<void> sendMessage(
    String text, {
    String? messageId,
    String? effectId,
    String? declaredType,
    String? replyToId,
  }) async {
    var conv = state.chat;
    if (conv == null) {
      try {
        conv = await _api.getChat(chatId);
        if (mounted) state = state.copyWith(chat: conv);
      } catch (_) {}
    }
    if (text.isEmpty || conv == null) return;
    if (await _isRestricted()) {
      if (mounted) {
        state = state.copyWith(error: 'Unrestrict this chat to send messages');
      }
      return;
    }
    if (conv.requestStatus == 'pending' && conv.initiatedById != _myProfileId) {
      return;
    }
    if (conv.requestStatus == 'pending' &&
        state.messages.any((message) =>
            !message.isUnsent && message.status != MessageStatus.failed)) {
      return;
    }

    var payloadText = text;
    if (!text.startsWith('FY')) {
      final links = LinkPreviewService.extractLinks(text);
      if (links.isNotEmpty) {
        final normalized = LinkPreviewService.normalizeUrl(links.first);
        final uri = Uri.tryParse(normalized);
        final inviteMatch = uri != null
            ? RegExp(r'^/j/([0-9A-Za-z]{6,64})/?$').firstMatch(uri.path)
            : null;
        if (inviteMatch != null) {
          final code = inviteMatch.group(1)!;
          try {
            final preview = await _groupApi.getInvitePreview(code);
            payloadText = preview.toEnvelopeString();
          } catch (_) {
            payloadText = text;
          }
        } else {
          LinkMetadata? meta;
          try {
            meta = await LinkPreviewService.instance
                .fetchMetadata(normalized)
                .timeout(const Duration(milliseconds: 2500));
          } catch (_) {}
          final domain = meta?.domain ??
              (uri?.host.replaceFirst(RegExp(r'^www\.'), '') ?? '');
          payloadText = LinkMessageRef(
            text: text,
            url: meta?.url ?? normalized,
            domain: domain,
            title: meta?.title,
            description: meta?.description,
            imageUrl: meta?.imageUrl,
            faviconUrl: meta?.faviconUrl,
          ).toMessagePayload();
        }
      }
    }
    final msgId = messageId ?? _uuid.v4();
    final now = DateTime.now();
    final effectiveReplyToId = replyToId ?? state.replyTo?.id;
    final optimistic = Message(
      id: msgId,
      chatId: chatId,
      senderId: _myProfileId,
      decryptedText: payloadText,
      messageType: MessageType.signal,
      version: 1,
      createdAt: now,
      status: MessageStatus.sending,
      replyToId: effectiveReplyToId,
      effectId: effectId,
      encryptionVersion: 2,
    );

    _upsertMessage(optimistic);
    unawaited(_cacheMessage(optimistic));
    state = state.copyWith(clearReplyTo: true);
    _ref.read(chatsProvider.notifier).onNewMessage(
          chatId: chatId,
          preview: Message.formatPreview(payloadText) ?? payloadText,
          lastMessageAt: now,
        );
    state = state.copyWith(isSending: true);

    try {
      if (_isGroup) {
        final chatCrypto = _ref.read(chatCryptoProvider);
        Future<void> sendGroupAttempt() async {
          final keyCtx = await _ensureGroupKey();
          final groupCrypto =
              GroupCryptoService(
                _ref.read(localChatKeyStoreProvider),
                KeyVaultService(_ref.read(secureKeysProvider)),
              );
          final encrypted = await groupCrypto.encryptGroupMessage(
            groupId: chatId,
            messageId: msgId,
            keyEpoch: keyCtx.epoch,
            groupKey: keyCtx.key,
            plaintext: payloadText,
          );
          await _groupApi.sendMessage(
            groupId: chatId,
            installationId: keyCtx.installationId,
            payload: {
              'id': msgId,
              ...encrypted,
              if (effectiveReplyToId != null) 'replyToId': effectiveReplyToId,
              if (effectId != null) 'effectId': effectId,
              if (declaredType != null) 'messageType': declaredType,
            },
          );
          final sent = optimistic.copyWith(
            senderDeviceId: keyCtx.deviceId,
            encryptedPayload: encrypted['ciphertext'] as String,
            encryptionVersion: 2,
            nonce: encrypted['nonce'] as String,
            authTag: encrypted['authTag'] as String,
            keyEpoch: keyCtx.epoch,
            status: MessageStatus.sent,
          );
          _upsertMessage(sent);
        }

        try {
          await sendGroupAttempt();
        } on DioException catch (e) {
          final code = e.response?.statusCode;
          if (code == 403) {
            chatCrypto.clearCachedDevice(_myUserId);
            await sendGroupAttempt();
          } else if (code == 409) {
            _groupEpochKeys.clear();
            await sendGroupAttempt();
          } else {
            rethrow;
          }
        }
        return;
      }

      final crypto = _ref.read(chatCryptoProvider);
      final encryptFuture = crypto.encryptMessage(
        chatId: chatId,
        messageId: msgId,
        myUserId: _myUserId,
        peerUserId: conv.otherProfileId,
        plaintext: payloadText,
      );
      final deviceFuture = crypto.ensureDeviceRegistered(userId: _myUserId);
      final wsFuture = () async {
        if (_ws == null) await _connectWs();
        final ws = _ws;
        if (ws == null) throw StateError('WebSocket unavailable');
        await ws.ensureConnected();
        return ws;
      }();
      await Future.wait<void>([encryptFuture, deviceFuture, wsFuture]);
      var encrypted = await encryptFuture;
      final deviceId = await deviceFuture;
      final ws = await wsFuture;

      final recipientProfileId = conv.otherProfileId;
      final singleMedia = MediaRef.parse(payloadText);
      final groupMedia = MediaGroupRef.parse(payloadText);
      final mediaIds = groupMedia?.items.map((e) => e.id).toList();
      Map<String, dynamic> sendFrame(Map<String, dynamic> payload) => {
            'type': 'send_message',
            'chatId': chatId,
            'id': msgId,
            'recipientId': recipientProfileId,
            ...payload,
            if (singleMedia != null) 'mediaId': singleMedia.id,
            if (mediaIds != null && mediaIds.isNotEmpty) 'mediaIds': mediaIds,
            'replyToId': effectiveReplyToId,
            if (effectId != null) 'effectId': effectId,
            if (declaredType != null) 'messageType': declaredType,
          };

      var ack = await ws.request(sendFrame(encrypted));
      if (ack['ok'] != true && ack['type'] != 'ack') {
        final firstCode = ack['code']?.toString() ?? '';
        if (firstCode == 'key_rotation_required' ||
            firstCode == 'key_epoch_conflict' ||
            firstCode == 'chat_keys_not_provisioned') {
          await crypto.rotateChatKey(
            chatId: chatId,
            myUserId: _myUserId,
            peerUserId: conv.otherProfileId,
          );
          encrypted = await crypto.encryptMessage(
            chatId: chatId,
            messageId: msgId,
            myUserId: _myUserId,
            peerUserId: conv.otherProfileId,
            plaintext: payloadText,
          );
          ack = await ws.request(sendFrame(encrypted));
        }
      }
      if (ack['ok'] != true && ack['type'] != 'ack') {
        final code = ack['code']?.toString() ?? 'send_rejected';
        if (code == 'RATE_LIMITED' || code == 'rate_limited') {
          final retryAfterMs = (ack['retryAfterMs'] as num?)?.toInt() ?? 5000;
          final secs = (retryAfterMs / 1000).ceil().clamp(1, 60);
          throw RateLimitException(
            'Slow down — please wait ${secs}s before sending again.',
            retryAfterMs: retryAfterMs,
          );
        }
        if (code == 'EMAIL_VERIFICATION_REQUIRED') {
          throw EmailVerificationRequiredException(
            ack['message']?.toString() ??
                'Verify your email to use media, GIFs, or message effects.',
          );
        }
        if (code == 'key_rotation_required' ||
            code == 'key_epoch_conflict' ||
            code == 'chat_keys_not_provisioned') {
          throw StateError(
              '$code: reopen the chat to synchronize encryption keys');
        }
        throw StateError(ack['message']?.toString() ?? code);
      }

      final sent = optimistic.copyWith(
        senderDeviceId: deviceId,
        encryptedPayload: encrypted['ciphertext'] as String,
        encryptionVersion: 2,
        nonce: encrypted['nonce'] as String,
        authTag: encrypted['authTag'] as String,
        keyEpoch: encrypted['keyEpoch'] as int,
        status: MessageStatus.sent,
      );
      _upsertMessage(sent);
      await _cacheMessage(sent);
    } catch (error, stackTrace) {
      debugPrint('[SEND] failed: $error\n$stackTrace');
      _updateMessageStatus(msgId, MessageStatus.failed);
      if (mounted) {
        final msg =
            error is FlexiyoException ? error.message : 'Send failed: $error';
        state = state.copyWith(error: msg);
      }
    } finally {
      if (mounted) state = state.copyWith(isSending: false);
    }
  }

  Future<void> retryFailedMessage(String messageId) async {
    final msg = state.messages.firstWhere(
      (m) => m.id == messageId,
      orElse: () => throw StateError('Message not found'),
    );
    if (msg.senderId != _myProfileId || msg.status != MessageStatus.failed) {
      return;
    }
    final text = msg.decryptedText;
    if (text == null || text.isEmpty) return;

    // Remove the failed optimistic message and re send
    state = state.copyWith(
      messages: state.messages.where((m) => m.id != messageId).toList(),
      clearError: true,
    );
    // Retry with the same message UUID so the server treats it as an idempotent retry rather than a new message.
    await sendMessage(text, messageId: messageId);
  }

  Future<void> editMessage(String messageId, String newText) async {
    final original = state.messages.firstWhere(
      (message) => message.id == messageId,
      orElse: () => throw StateError('Message not found'),
    );
    if (original.senderId != _myProfileId || !original.isEditEligible) return;
    if (newText == original.decryptedText) {
      if (mounted) {
        state = state.copyWith(
          error: 'Edited message must differ from the original text.',
        );
      }
      return;
    }

    final chat = state.chat;
    if (chat == null) return;
    final now = DateTime.now();

    try {
      final crypto = _ref.read(chatCryptoProvider);
      final encrypted = await crypto.encryptMessage(
        chatId: chatId,
        messageId: messageId,
        myUserId: _myUserId,
        peerUserId: chat.otherProfileId,
        plaintext: newText,
      );
      final deviceId = await crypto.ensureDeviceRegistered(userId: _myUserId);
      final updated = original.copyWith(
        decryptedText: newText,
        senderDeviceId: deviceId,
        encryptedPayload: encrypted['ciphertext'] as String,
        encryptionVersion: 2,
        nonce: encrypted['nonce'] as String,
        authTag: encrypted['authTag'] as String,
        keyEpoch: encrypted['keyEpoch'] as int,
        isEdited: true,
        editedAt: now,
        version: original.version + 1,
      );
      _upsertMessage(updated);
      await _cacheMessage(updated);
      state = state.copyWith(clearEditDraft: true);

      await _api.editMessageV2(
        chatId,
        messageId,
        ciphertext: encrypted['ciphertext'] as String,
        nonce: encrypted['nonce'] as String,
        authTag: encrypted['authTag'] as String,
        keyEpoch: encrypted['keyEpoch'] as int,
        version: original.version,
      );
    } catch (error) {
      _upsertMessage(original);
      await _cacheMessage(original);
      if (mounted) state = state.copyWith(error: 'Edit failed: $error');
    }
  }

  Future<void> unsendMessage(String messageId) async {
    final msg = state.messages.firstWhere(
      (m) => m.id == messageId,
      orElse: () => throw StateError('Message not found'),
    );

    if (msg.senderId != _myProfileId) return;

    // Capture all media ids before removal so local and R2 cleanup can run.
    final mediaIds = <String>[
      if (msg.mediaRef?.id != null) msg.mediaRef!.id,
      if (msg.mediaGroupRef != null)
        ...msg.mediaGroupRef!.items.map((item) => item.id),
    ];

    try {
      await _api.unsendMessage(chatId, messageId);
      state = state.copyWith(
        messages:
            state.messages.where((message) => message.id != messageId).toList(),
        clearReplyTo: state.replyTo?.id == messageId,
      );
      await LocalDb.instance.deleteMessage(messageId);
      if (mediaIds.isNotEmpty) {
        final mediaService = _ref.read(mediaServiceProvider);
        for (final mediaId in mediaIds) {
          await mediaService.purgeLocal(mediaId);
          unawaited(mediaService.deleteRemote(mediaId));
        }
      }
    } catch (e) {
      if (mounted) state = state.copyWith(error: 'Unsend failed: $e');
    }
  }

  Future<void> deleteForMe(String messageId) async {
    await _deleteMessagesForMe([messageId]);
  }

  Future<void> deleteSelectedForMe() async {
    final ids = {...state.selectedMessageIds};
    exitSelectionMode();
    await _deleteMessagesForMe(ids.toList());
  }

  Future<void> togglePinMessage(String messageId) async {
    final target = state.messages.where((m) => m.id == messageId).firstOrNull ??
        (state.pinnedMessage?.id == messageId ? state.pinnedMessage : null);
    if (target == null) return;
    final nextPinned = !target.isPinned;
    state = state.copyWith(
      messages: state.messages
          .map(
            (m) => m.copyWith(
              isPinned: nextPinned
                  ? m.id == messageId
                  : (m.id == messageId ? false : m.isPinned),
            ),
          )
          .toList(),
      pinnedMessage: nextPinned ? target.copyWith(isPinned: true) : null,
      clearPinnedMessage: !nextPinned,
    );
    try {
      if (nextPinned) {
        await _api.pinMessage(chatId, messageId);
      } else {
        await _api.unpinMessage(chatId, messageId);
      }
    } catch (_) {
      state = state.copyWith(
        messages: state.messages
            .map(
              (m) =>
                  m.id == messageId ? m.copyWith(isPinned: target.isPinned) : m,
            )
            .toList(),
        pinnedMessage: target.isPinned ? target : null,
        clearPinnedMessage: !target.isPinned,
      );
    }
  }

  Future<bool> loadAroundMessage(String messageId) async {
    try {
      final data = await _api.getMessagesAround(chatId, messageId);
      final rawList = data['messages'] as List<dynamic>? ?? const [];
      final hasMoreBefore = data['hasMoreBefore'] == true;
      final hasMoreAfter = data['hasMoreAfter'] == true;
      final parsed = rawList
          .whereType<Map<String, dynamic>>()
          .map(Message.fromJson)
          .toList();
      final crypto = _ref.read(chatCryptoProvider);
      final cachedById = {for (final m in state.messages) m.id: m};
      final decrypted = await Future.wait(
        parsed.map((m) => _hydrateFromServer(m, crypto, cachedById)),
      );
      state = state.copyWith(
        messages: decrypted,
        hasMoreMessages: hasMoreBefore,
        hasMoreNewerMessages: hasMoreAfter,
      );
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> loadNewerMessages({int limit = 20}) async {
    if (state.isLoadingNewerMessages ||
        !state.hasMoreNewerMessages ||
        state.messages.isEmpty) {
      return;
    }
    state = state.copyWith(isLoadingNewerMessages: true);
    try {
      final newest = state.messages.last;
      final fetched = await _api.getMessages(
        chatId,
        limit: limit,
        afterId: newest.id,
      );
      if (fetched.isEmpty) {
        state = state.copyWith(
          hasMoreNewerMessages: false,
          isLoadingNewerMessages: false,
        );
        return;
      }
      final crypto = _ref.read(chatCryptoProvider);
      final cachedById = {for (final m in state.messages) m.id: m};
      final decrypted = await Future.wait(
        fetched.map((m) => _hydrateFromServer(m, crypto, cachedById)),
      );
      final existingIds = state.messages.map((m) => m.id).toSet();
      final additions = decrypted.where((m) => !existingIds.contains(m.id));
      state = state.copyWith(
        messages: [...state.messages, ...additions],
        hasMoreNewerMessages: fetched.length >= limit,
        isLoadingNewerMessages: false,
      );
    } catch (_) {
      state = state.copyWith(isLoadingNewerMessages: false);
    }
  }

  Future<void> forwardMessageTo({
    required String targetChatId,
    required String recipientId,
    required String text,
  }) async {
    String payloadToSend = text;
    final mediaService = _ref.read(mediaServiceProvider);

    final mediaGroup = MediaGroupRef.parse(text);
    if (mediaGroup != null) {
      final reuploaded = <MediaRef>[];
      for (final item in mediaGroup.items) {
        final bytes = await mediaService.fetchAndDecrypt(item);
        final uploaded = await mediaService.encryptAndUpload(
          bytes: bytes,
          chatId: targetChatId,
          kind: item.kind,
          policy: ViewPolicy.unlimited,
          durationMs: item.durationMs,
          mimeType: item.mimeType,
        );
        reuploaded.add(uploaded);
      }
      payloadToSend = MediaGroupRef(items: reuploaded).toEnvelopeString();
    } else {
      final media = MediaRef.parse(text);
      if (media != null) {
        final bytes = await mediaService.fetchAndDecrypt(media);
        final uploaded = await mediaService.encryptAndUpload(
          bytes: bytes,
          chatId: targetChatId,
          kind: media.kind,
          policy: ViewPolicy.unlimited,
          durationMs: media.durationMs,
          mimeType: media.mimeType,
        );
        payloadToSend = uploaded.toEnvelopeString();
      }
    }

    final crypto = _ref.read(chatCryptoProvider);
    final messageId = const Uuid().v4();
    final envelope = await crypto.encryptMessage(
      chatId: targetChatId,
      messageId: messageId,
      myUserId: _myUserId,
      peerUserId: recipientId,
      plaintext: payloadToSend,
    );
    await _api.forwardMessageV2(
      targetChatId,
      id: messageId,
      recipientId: recipientId,
      ciphertext: envelope['ciphertext'] as String,
      nonce: envelope['nonce'] as String,
      authTag: envelope['authTag'] as String,
      keyEpoch: (envelope['keyEpoch'] as num).toInt(),
    );
  }

  Future<void> reactToMessage(String messageId, String emoji) async {
    final existing = state.messages.where((m) => m.id == messageId).firstOrNull;
    if (existing == null) return;

    final map = Map<String, String>.from(existing.reactionMap);
    if (map[_myProfileId] == emoji) {
      map.remove(_myProfileId);
    } else {
      map[_myProfileId] = emoji;
    }
    final newReaction = map.isEmpty ? null : jsonEncode(map);

    // Optimistic update
    final updated = state.messages.map((m) {
      if (m.id == messageId) {
        return m.copyWith(
          reaction: newReaction,
          clearReaction: newReaction == null,
        );
      }
      return m;
    }).toList();
    state = state.copyWith(messages: updated);
    await LocalDb.instance.updateMessageReaction(messageId, newReaction);

    try {
      await _api.sendReaction(chatId, messageId, emoji);
    } catch (_) {
      // Revert if API fails
      final reverted = state.messages.map((m) {
        if (m.id == messageId) {
          return m.copyWith(
            reaction: existing.reaction,
            clearReaction: existing.reaction == null,
          );
        }
        return m;
      }).toList();
      state = state.copyWith(messages: reverted);
      await LocalDb.instance
          .updateMessageReaction(messageId, existing.reaction);
    }
  }

  Future<void> _deleteMessagesForMe(List<String> messageIds) async {
    if (messageIds.isEmpty) return;
    final originals = state.messages
        .where((message) => messageIds.contains(message.id))
        .toList();
    final ids = originals.map((message) => message.id).toSet();
    if (ids.isEmpty) return;

    state = state.copyWith(
      messages: state.messages
          .map((message) => ids.contains(message.id)
              ? message.copyWith(
                  isLocallyDeleted: true, clearDecryptedText: true)
              : message)
          .toList(),
    );
    for (final id in ids) {
      await LocalDb.instance.markLocallyDeleted(id);
    }
  }

  // Typing indicator (outgoing)
  Timer? _outgoingTypingTimer;
  bool _outgoingTyping = false;

  void onUserTyping() {
    if (!_outgoingTyping) {
      _outgoingTyping = true;
      _ws?.sendTypingStart();
    }
    _outgoingTypingTimer?.cancel();
    _outgoingTypingTimer = Timer(const Duration(seconds: 3), () {
      _outgoingTyping = false;
      _ws?.sendTypingStop();
    });
  }

  void onUserStoppedTyping() {
    _outgoingTypingTimer?.cancel();
    if (_outgoingTyping) {
      _outgoingTyping = false;
      _ws?.sendTypingStop();
    }
  }

  void setReplyTo(Message message) {
    state = state.copyWith(replyTo: message, clearEditDraft: true);
  }

  void clearReplyTo() {
    state = state.copyWith(clearReplyTo: true);
  }

  void startEdit(Message message) {
    if (message.senderId != _myProfileId || !message.isEditEligible) return;
    state = state.copyWith(
      editDraft: EditDraft(
        message: message,
        text: message.decryptedText ?? '',
      ),
      clearReplyTo: true,
    );
  }

  void clearEditDraft() {
    state = state.copyWith(clearEditDraft: true);
  }

  // Multi select mode

  void enterSelectionMode(String firstMessageId) {
    state = state.copyWith(
      isSelectionMode: true,
      selectedMessageIds: {firstMessageId},
    );
  }

  void toggleSelection(String messageId) {
    final current = {...state.selectedMessageIds};
    if (current.contains(messageId)) {
      current.remove(messageId);
    } else {
      current.add(messageId);
    }
    state = state.copyWith(selectedMessageIds: current);
  }

  void exitSelectionMode() {
    state = state.copyWith(
      isSelectionMode: false,
      selectedMessageIds: {},
    );
  }

  int _compareMessages(Message a, Message b) => compareMessages(a, b);

  List<Message> _mergeMessages(List<Message> current, List<Message> incoming) {
    final byId = <String, Message>{};
    for (final m in current) {
      byId[m.id] = m;
    }
    for (final m in incoming) {
      final existing = byId[m.id];
      if (existing != null &&
          existing.decryptedText != null &&
          m.decryptedText == null) {
        byId[m.id] = m.copyWith(decryptedText: existing.decryptedText);
      } else {
        byId[m.id] = m;
      }
    }
    final merged = byId.values.toList()..sort(_compareMessages);
    return merged;
  }

  Future<void> refreshLatest() async {
    if (_refreshingLatest) return;
    _refreshingLatest = true;
    try {
      final auth = _ref.read(authProvider);
      if (!auth.isInitialized || !auth.isAuthenticated || !mounted) return;
      if (_isGroup) {
        await _initializeGroup(skipInitialFetch: false);
        return;
      }

      final cachedById = <String, Message>{};
      for (final m in state.messages) {
        if (m.decryptedText != null || m.isUnsent) {
          cachedById[m.id] = m;
        }
      }

      final retryMessages = state.messages
          .where((m) =>
              !m.isUnsent &&
              m.decryptedText == null &&
              m.encryptedPayload != null)
          .toList();

      final newestServerMessage = state.messages
          .where((m) =>
              !m.isUnsent &&
              m.status != MessageStatus.sending &&
              m.status != MessageStatus.failed)
          .lastOrNull;
      final serverMessages = <Message>[];
      try {
        if (newestServerMessage == null) {
          serverMessages.addAll(await _api.getMessages(chatId, limit: 100));
        } else {
          var afterId = newestServerMessage.id;
          while (true) {
            final page = await _api.getMessages(
              chatId,
              limit: 100,
              afterId: afterId,
            );
            serverMessages.addAll(page);
            if (page.length < 100) break;
            afterId = page.last.id;
          }
        }
      } catch (error) {
        if (serverMessages.isEmpty) {
          debugPrint('[Chat] Message catch-up failed after cursor: $error');
          serverMessages.addAll(await _api.getMessages(chatId, limit: 100));
        } else {
          rethrow;
        }
      }

      final candidates = <String, Message>{
        for (final message in retryMessages) message.id: message,
        for (final message in serverMessages) message.id: message,
      }.values.toList();
      final crypto = _ref.read(chatCryptoProvider);
      final hydrated = await Future.wait(
        candidates.map((m) => _hydrateFromServer(m, crypto, cachedById)),
      );
      for (final m in hydrated) {
        if (m.decryptedText != null &&
            cachedById[m.id]?.decryptedText == null) {
          unawaited(_cacheMessage(m));
        }
      }
      if (!mounted) return;
      state = state.copyWith(
        messages: _mergeMessages(state.messages, hydrated),
        isLoading: false,
      );
      unawaited(_api.markChatRead(chatId));
    } catch (error) {
      debugPrint('[Chat] Message refresh failed for $chatId: $error');
    } finally {
      _refreshingLatest = false;
    }
  }

  void _upsertMessage(Message msg) {
    final list = [...state.messages];
    final idx = list.indexWhere((m) => m.id == msg.id);
    if (idx != -1) {
      list[idx] = msg;
    } else {
      // Insert in chronological order
      final insertAt = list.indexWhere(
        (message) => _compareMessages(message, msg) > 0,
      );
      if (insertAt == -1) {
        list.add(msg);
      } else {
        list.insert(insertAt, msg);
      }
    }
    state = state.copyWith(messages: list);
  }

  void _updateMessageStatus(String messageId, MessageStatus status) {
    final updated = state.messages.map((m) {
      if (m.id == messageId) return m.copyWith(status: status);
      return m;
    }).toList();
    state = state.copyWith(messages: updated);
  }

  // Dispose
  @override
  void dispose() {
    _ws?.onConnectionChanged = null;
    _outgoingTypingTimer?.cancel();
    _typingTimer?.cancel();
    _expiryTimer?.cancel();
    _ref.read(p2pTransferProvider.notifier).unregisterWsSender(chatId);
    _wsSub?.cancel();
    _ws?.dispose();
    super.dispose();
  }
}

final chatProvider =
    StateNotifierProvider.autoDispose.family<ChatNotifier, ChatState, String>(
  (ref, chatId) {
    final api = ref.watch(apiServiceProvider);
    final identity = ref.watch(
      authProvider.select(
        (auth) => (auth.user?.id ?? '', auth.activeProfileId ?? ''),
      ),
    );
    final myUserId = identity.$1;
    final myProfileId = identity.$2;

    return ChatNotifier(
      chatId: chatId,
      api: api,
      myUserId: myUserId,
      myProfileId: myProfileId,
      ref: ref,
    );
  },
);
