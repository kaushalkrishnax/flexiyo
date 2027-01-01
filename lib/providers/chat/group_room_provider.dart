import 'dart:async';
import 'dart:typed_data';

import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/services/group_api_service.dart';
import 'package:flexiyo/services/group_crypto_service.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:uuid/uuid.dart';

const int kMaxInMemoryChatMessages = 10;

class GroupRoomMessage {
  const GroupRoomMessage({
    required this.id,
    required this.senderId,
    required this.text,
    required this.createdAt,
    required this.isMine,
  });

  final String id;
  final String senderId;
  final String text;
  final int createdAt;
  final bool isMine;
}

class GroupRoomState {
  const GroupRoomState({
    this.messages = const [],
    this.loading = true,
    this.sending = false,
    this.hasMore = false,
    this.error,
  });

  final List<GroupRoomMessage> messages;
  final bool loading;
  final bool sending;
  final bool hasMore;
  final String? error;

  GroupRoomState copyWith({
    List<GroupRoomMessage>? messages,
    bool? loading,
    bool? sending,
    bool? hasMore,
    String? error,
  }) =>
      GroupRoomState(
        messages: messages ?? this.messages,
        loading: loading ?? this.loading,
        sending: sending ?? this.sending,
        hasMore: hasMore ?? this.hasMore,
        error: error,
      );
}

class GroupRoomNotifier extends StateNotifier<GroupRoomState> {
  GroupRoomNotifier({
    required this.groupId,
    required this.api,
    required this.store,
    required this.chatCrypto,
    required this.vaultService,
    required this.userId,
    required this.myProfileId,
  }) : super(const GroupRoomState()) {
    unawaited(loadLatest());
  }

  static const _uuid = Uuid();
  final String groupId;
  final GroupApiService api;
  final LocalChatKeyStore store;
  final ChatCryptoService chatCrypto;
  final KeyVaultService vaultService;
  final String userId;
  final String myProfileId;
  final Map<int, Uint8List> _epochKeys = {};

  List<GroupRoomMessage> _cap(List<GroupRoomMessage> list) {
    if (list.length <= kMaxInMemoryChatMessages) return list;
    return list.sublist(list.length - kMaxInMemoryChatMessages);
  }

  Future<({Uint8List key, int epoch, String installationId, int deviceId})>
      _ensureGroupKey() async {
    final groupCrypto = GroupCryptoService(store, vaultService);
    final deviceId = await chatCrypto.ensureDeviceRegistered(userId: userId);
    final installationId = await store.getOrCreateInstallationId();
    final epochState = await api.getKeyEpochs(groupId);
    final currentEpoch = (epochState['currentEpoch'] as num?)?.toInt() ?? 0;
    final rotationRequired = epochState['keyRotationRequired'] == true;

    if (currentEpoch > 0 && !rotationRequired) {
      final cached = _epochKeys[currentEpoch];
      if (cached != null) {
        return (
          key: cached,
          epoch: currentEpoch,
          installationId: installationId,
          deviceId: deviceId,
        );
      }
      final envs = await api.getEnvelopes(
        groupId: groupId,
        installationId: installationId,
        epoch: currentEpoch,
      );
      if (envs.isNotEmpty) {
        final key = await groupCrypto.unwrapGroupKeyEnvelope(
          userId: userId,
          groupId: groupId,
          epoch: currentEpoch,
          envelope: envs.first,
        );
        _epochKeys[currentEpoch] = key;
        return (
          key: key,
          epoch: currentEpoch,
          installationId: installationId,
          deviceId: deviceId,
        );
      }
    }

    final nextEpoch = currentEpoch + 1;
    final devices = await api.getDeviceKeys(groupId);
    if (devices.isEmpty) {
      throw StateError('No active devices available for this group');
    }
    final newKey = groupCrypto.generateGroupKey();
    final envelopes = <Map<String, dynamic>>[];
    for (final dev in devices) {
      envelopes.add(await groupCrypto.sealGroupKeyForUser(
        groupId: groupId,
        epoch: nextEpoch,
        recipientUserId: dev['recipientUserId'] as String,
        vaultId: dev['vaultId'] as String,
        recipientPublicKey: dev['identityPublicKey'] as String,
        groupKey: newKey,
      ));
    }
    await api.publishEpoch(
      groupId: groupId,
      installationId: installationId,
      epoch: nextEpoch,
      envelopes: envelopes,
    );
    _epochKeys[nextEpoch] = newKey;
    return (
      key: newKey,
      epoch: nextEpoch,
      installationId: installationId,
      deviceId: deviceId,
    );
  }

  Future<void> loadLatest() async {
    state = state.copyWith(loading: true, error: null);
    try {
      final groupCrypto = GroupCryptoService(store, vaultService);
      final rawList = await api.listMessages(
        groupId,
        limit: kMaxInMemoryChatMessages,
      );
      await chatCrypto.ensureDeviceRegistered(userId: userId);
      final installationId = await store.getOrCreateInstallationId();
      final decoded = <GroupRoomMessage>[];
      for (final raw in rawList.reversed) {
        final msgId = (raw['id'] as String?) ?? '';
        final epoch = (raw['keyEpoch'] as num?)?.toInt() ?? 0;
        final ciphertext = raw['ciphertext'] as String?;
        final nonce = raw['nonce'] as String?;
        final authTag = raw['authTag'] as String?;
        if (ciphertext == null || nonce == null || authTag == null || epoch < 1) {
          continue;
        }
        var key = _epochKeys[epoch];
        if (key == null) {
          final envs = await api.getEnvelopes(
            groupId: groupId,
            installationId: installationId,
            epoch: epoch,
          );
          if (envs.isNotEmpty) {
            key = await groupCrypto.unwrapGroupKeyEnvelope(
              userId: userId,
              groupId: groupId,
              epoch: epoch,
              envelope: envs.first,
            );
            _epochKeys[epoch] = key;
          }
        }
        if (key == null) continue;
        try {
          final text = await groupCrypto.decryptGroupMessage(
            groupId: groupId,
            messageId: msgId,
            keyEpoch: epoch,
            groupKey: key,
            ciphertext: ciphertext,
            nonce: nonce,
            authTag: authTag,
          );
          decoded.add(GroupRoomMessage(
            id: msgId,
            senderId: (raw['senderId'] as String?) ?? '',
            text: text,
            createdAt: (raw['createdAt'] as num?)?.toInt() ?? 0,
            isMine: raw['isSentByMe'] == true,
          ));
        } catch (_) {}
      }
      if (!mounted) return;
      state = state.copyWith(
        messages: _cap(decoded),
        loading: false,
        hasMore: rawList.length >= kMaxInMemoryChatMessages,
      );
      unawaited(api.markRead(groupId));
    } catch (e) {
      if (mounted) state = state.copyWith(loading: false, error: '$e');
    }
  }

  Future<void> sendText(String text) async {
    final clean = text.trim();
    if (clean.isEmpty || state.sending) return;
    state = state.copyWith(sending: true, error: null);
    try {
      final ctx = await _ensureGroupKey();
      final groupCrypto = GroupCryptoService(store, vaultService);
      final msgId = _uuid.v4();
      final enc = await groupCrypto.encryptGroupMessage(
        groupId: groupId,
        messageId: msgId,
        keyEpoch: ctx.epoch,
        groupKey: ctx.key,
        plaintext: clean,
      );
      final saved = await api.sendMessage(
        groupId: groupId,
        installationId: ctx.installationId,
        payload: {'id': msgId, ...enc},
      );
      if (!mounted) return;
      final next = [
        ...state.messages,
        GroupRoomMessage(
          id: msgId,
          senderId: myProfileId,
          text: clean,
          createdAt: (saved['createdAt'] as num?)?.toInt() ??
              (DateTime.now().millisecondsSinceEpoch ~/ 1000),
          isMine: true,
        ),
      ];
      state = state.copyWith(messages: _cap(next), sending: false);
    } catch (e) {
      if (mounted) state = state.copyWith(sending: false, error: '$e');
      rethrow;
    }
  }
}

final groupRoomProvider = StateNotifierProvider.autoDispose
    .family<GroupRoomNotifier, GroupRoomState, String>((ref, groupId) {
  final auth = ref.watch(authProvider);
  return GroupRoomNotifier(
    groupId: groupId,
    api: GroupApiService(ref.watch(secureKeysProvider)),
    store: ref.watch(localChatKeyStoreProvider),
    chatCrypto: ref.watch(chatCryptoProvider),
    vaultService: KeyVaultService(ref.watch(secureKeysProvider)),
    userId: auth.user?.id ?? '',
    myProfileId: auth.activeProfile?.id ?? '',
  );
});
