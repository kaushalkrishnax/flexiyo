import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flexiyo/core/base62_uuid.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_key_repository.dart';
import 'package:flexiyo/services/device_fingerprint_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';

class ChatCryptoService {
  ChatCryptoService({
    required ApiService api,
    required LocalChatKeyStore store,
  })  : _api = api,
        _store = store,
        _keys = ChatKeyRepository(api);

  final ApiService _api;
  final LocalChatKeyStore _store;
  final ChatKeyRepository _keys;

  static final Xchacha20 _aead = Xchacha20.poly1305Aead();
  static final X25519 _x25519 = X25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final Map<String, Uint8List> _keyCache = {};
  final Map<String, int> _registeredDeviceIds = {};
  final Map<String, Future<int>> _ensureDeviceInFlight = {};

  String _cacheId(String userId, String chatId, int epoch) =>
      '$userId:$chatId:$epoch';

  String? _alternateChatId(String chatId) {
    final uuid = Base62Uuid.resolve(chatId);
    if (uuid == null) return null;
    final shortId = Base62Uuid.encode(uuid);
    return chatId == shortId ? uuid : shortId;
  }

  Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  Future<SimpleKeyPair> _identityKeyPair(String userId) async {
    final privateSeed = await _store.readIdentityPrivateSeed(userId);
    if (privateSeed != null && privateSeed.length == 32) {
      return _x25519.newKeyPairFromSeed(privateSeed);
    }

    final pair = await _x25519.newKeyPair();
    final privateBytes = await pair.extractPrivateKeyBytes();
    final publicKey = await pair.extractPublicKey();
    await _store.saveIdentityKeyPair(
      userId: userId,
      privateSeed: Uint8List.fromList(privateBytes),
      publicKey: Uint8List.fromList(publicKey.bytes),
    );
    return pair;
  }

  Future<Uint8List> exportAccountIdentitySeed(String userId) async {
    final pair = await _identityKeyPair(userId);
    final privateBytes = await pair.extractPrivateKeyBytes();
    return Uint8List.fromList(privateBytes);
  }

  Future<void> importAccountIdentityKeyPair({
    required String userId,
    required Uint8List privateSeed,
    required int deviceId,
  }) async {
    final pair = await _x25519.newKeyPairFromSeed(privateSeed);
    final publicKey = await pair.extractPublicKey();
    await _store.saveIdentityKeyPair(
      userId: userId,
      privateSeed: privateSeed,
      publicKey: Uint8List.fromList(publicKey.bytes),
    );
    await _store.saveDeviceId(userId, deviceId);
    _registeredDeviceIds[userId] = deviceId;
  }

  Future<String> getIdentityPublicKey(String userId) async {
    final pair = await _identityKeyPair(userId);
    final publicKey = await pair.extractPublicKey();
    final encoded = base64Encode(publicKey.bytes);
    if (await _store.readIdentityPublicKey(userId) != encoded) {
      final privateSeed = await pair.extractPrivateKeyBytes();
      await _store.saveIdentityKeyPair(
        userId: userId,
        privateSeed: Uint8List.fromList(privateSeed),
        publicKey: Uint8List.fromList(publicKey.bytes),
      );
    }
    return encoded;
  }

  void clearCachedDevice(String userId) {
    _registeredDeviceIds.remove(userId);
  }

  Future<int> ensureDeviceRegistered({required String userId}) {
    final cached = _registeredDeviceIds[userId];
    if (cached != null) return Future.value(cached);
    final inFlight = _ensureDeviceInFlight[userId];
    if (inFlight != null) return inFlight;
    final future = _ensureDeviceRegisteredInternal(userId: userId)
        .whenComplete(() => _ensureDeviceInFlight.remove(userId));
    _ensureDeviceInFlight[userId] = future;
    return future;
  }

  Future<int> _ensureDeviceRegisteredInternal({required String userId}) async {
    final existingDeviceId = await _store.readDeviceId(userId);
    final installationId = await _store.getOrCreateInstallationId();
    final identityPublicKey = await getIdentityPublicKey(userId);
    final sessionDeviceHash =
        await DeviceFingerprintService.getSessionDeviceHash(userId);

    if (existingDeviceId != null) {
      try {
        final response = await _api.registerChatKeyDevice(
          installationId: installationId,
          identityPublicKey: identityPublicKey,
          sessionDeviceHash: sessionDeviceHash,
        );
        final verifiedId = (response['deviceId'] as num?)?.toInt();
        if (verifiedId == null || verifiedId != existingDeviceId) {
          await _store.clearDeviceId(userId);
          _registeredDeviceIds.remove(userId);
          throw StateError(
            'Stored device ID does not match the registered device. Pair it again from Linked devices.',
          );
        }
        _registeredDeviceIds[userId] = existingDeviceId;
        return existingDeviceId;
      } on UnauthorizedException {
        await _store.clearDeviceId(userId);
        _registeredDeviceIds.remove(userId);
        throw StateError(
          'This installation is no longer linked. Pair it again from Linked devices.',
        );
      } on ApiException catch (error) {
        if (error.message == 'pairing_required' ||
            error.message == 'installation_already_registered') {
          await _store.clearDeviceId(userId);
          _registeredDeviceIds.remove(userId);
          throw StateError(
            'This installation is no longer linked. Pair it again from Linked devices.',
          );
        }
        throw StateError('Registered device could not be verified: $error');
      }
    }

    try {
      final response = await _api.registerChatKeyDevice(
        installationId: installationId,
        identityPublicKey: identityPublicKey,
        sessionDeviceHash: sessionDeviceHash,
      );
      final deviceId = (response['deviceId'] as num?)?.toInt();
      if (deviceId == null || deviceId <= 0) {
        throw StateError('Server returned an invalid device ID');
      }
      await _store.saveDeviceId(userId, deviceId);
      _registeredDeviceIds[userId] = deviceId;
      return deviceId;
    } on ApiException catch (registrationError) {
      if (registrationError.message == 'pairing_required' ||
          registrationError.message == 'installation_already_registered') {
        throw StateError(
          'This installation needs approval from an existing linked device.',
        );
      }
      rethrow;
    }
  }

  Future<int?> getDeviceId(String userId) => _store.readDeviceId(userId);

  Future<({Uint8List key, int epoch})> ensureChatKey({
    required String chatId,
    required String myUserId,
    required String peerUserId,
  }) async {
    await ensureDeviceRegistered(userId: myUserId);
    var state = await _keys.getEpochs(chatId);
    var currentEpoch = (state['currentEpoch'] as num?)?.toInt() ?? 0;
    var rotationRequired = state['keyRotationRequired'] == true;

    if (currentEpoch > 0 && !rotationRequired) {
      try {
        final cached = await _readKey(myUserId, chatId, currentEpoch);
        final key =
            cached ?? await _fetchAndUnwrapKey(myUserId, chatId, currentEpoch);
        return (key: key, epoch: currentEpoch);
      } on StateError {
        // Current device lacks an envelope for currentEpoch (e.g. fresh login or reinstall); rotate to currentEpoch + 1 below.
      }
    }

    return _rotateFromEpoch(
      chatId: chatId,
      myUserId: myUserId,
      peerUserId: peerUserId,
      currentEpoch: currentEpoch,
    );
  }

  Future<({Uint8List key, int epoch})> rotateChatKey({
    required String chatId,
    required String myUserId,
    required String peerUserId,
  }) async {
    await ensureDeviceRegistered(userId: myUserId);
    final state = await _keys.getEpochs(chatId);
    final currentEpoch = (state['currentEpoch'] as num?)?.toInt() ?? 0;
    return _rotateFromEpoch(
      chatId: chatId,
      myUserId: myUserId,
      peerUserId: peerUserId,
      currentEpoch: currentEpoch,
    );
  }

  Future<({Uint8List key, int epoch})> _rotateFromEpoch({
    required String chatId,
    required String myUserId,
    required String peerUserId,
    required int currentEpoch,
  }) async {
    final nextEpoch = currentEpoch + 1;
    try {
      final key = await _createAndPublishKey(
        chatId: chatId,
        myUserId: myUserId,
        peerUserId: peerUserId,
        epoch: nextEpoch,
      );
      return (key: key, epoch: nextEpoch);
    } catch (_) {
      final state = await _keys.getEpochs(chatId);
      final latestEpoch = (state['currentEpoch'] as num?)?.toInt() ?? 0;
      final rotationRequired = state['keyRotationRequired'] == true;
      if (latestEpoch > 0 && !rotationRequired) {
        final cached = await _readKey(myUserId, chatId, latestEpoch);
        final key =
            cached ?? await _fetchAndUnwrapKey(myUserId, chatId, latestEpoch);
        return (key: key, epoch: latestEpoch);
      }
      rethrow;
    }
  }

  Future<Uint8List> _createAndPublishKey({
    required String chatId,
    required String myUserId,
    required String peerUserId,
    required int epoch,
  }) async {
    final myDevices = await _keys.getDeviceKeys(myUserId);
    final peerDevices = await _keys.getDeviceKeys(peerUserId);
    if (myDevices.isEmpty || peerDevices.isEmpty) {
      throw StateError('Both participants need an active chat-key device');
    }

    final key = _randomBytes(32);
    final envelopes = <Map<String, dynamic>>[];
    final seen = <int>{};
    for (final device in [...myDevices, ...peerDevices]) {
      final deviceId = (device['deviceId'] as num?)?.toInt();
      final publicKey = device['identityPublicKey'] as String?;
      if (deviceId == null || publicKey == null || !seen.add(deviceId)) {
        throw StateError('Invalid or duplicate active device identity');
      }
      envelopes.add(await _sealChatKey(
        chatId: chatId,
        epoch: epoch,
        recipientDeviceId: deviceId,
        recipientPublicKey: publicKey,
        chatKey: key,
      ));
    }

    await _keys.publishEpoch(
      chatId: chatId,
      epoch: epoch,
      envelopes: envelopes,
    );
    await _saveKey(myUserId, chatId, epoch, key);
    return key;
  }

  Future<Map<String, dynamic>> _sealChatKey({
    required String chatId,
    required int epoch,
    required int recipientDeviceId,
    required String recipientPublicKey,
    required Uint8List chatKey,
  }) async {
    final recipientBytes = base64Decode(recipientPublicKey);
    if (recipientBytes.length != 32) {
      throw StateError('Invalid recipient X25519 public key');
    }

    final ephemeralPair = await _x25519.newKeyPair();
    final ephemeralPublic = await ephemeralPair.extractPublicKey();
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ephemeralPair,
      remotePublicKey: SimplePublicKey(
        recipientBytes,
        type: KeyPairType.x25519,
      ),
    );

    // A fresh AEAD nonce is used once as the HKDF salt and once as the XChaCha20 Poly1305 nonce. These are separate algorithm domains.
    final nonce = _aead.newNonce();
    final aad = utf8.encode(jsonEncode([
      'flexiyo-key-envelope-v2',
      chatId,
      epoch,
      recipientDeviceId,
    ]));
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: nonce,
      info: aad,
    );
    final box = await _aead.encrypt(
      chatKey,
      secretKey: wrappingKey,
      nonce: nonce,
      aad: aad,
    );

    return {
      'recipientDeviceId': recipientDeviceId,
      'ephemeralPublicKey': base64Encode(ephemeralPublic.bytes),
      'nonce': base64Encode(nonce),
      'ciphertext': base64Encode(box.cipherText),
      'mac': base64Encode(box.mac.bytes),
    };
  }

  Future<Uint8List> _unwrapChatKey({
    required String userId,
    required String chatId,
    required int epoch,
    required int recipientDeviceId,
    required Map<String, dynamic> envelope,
  }) async {
    final privateSeed = await _store.readIdentityPrivateSeed(userId);
    if (privateSeed == null || privateSeed.length != 32) {
      throw StateError('This device identity key is unavailable');
    }
    final localPair = await _x25519.newKeyPairFromSeed(privateSeed);
    final ephemeral = base64Decode(envelope['ephemeralPublicKey'] as String);
    final nonce = base64Decode(envelope['nonce'] as String);
    final ciphertext = base64Decode(envelope['ciphertext'] as String);
    final mac = base64Decode(envelope['mac'] as String);
    if (ephemeral.length != 32 || nonce.length != 24 || mac.length != 16) {
      throw StateError('Invalid chat key envelope');
    }
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: localPair,
      remotePublicKey: SimplePublicKey(
        ephemeral,
        type: KeyPairType.x25519,
      ),
    );
    Future<List<int>> decryptWithChatId(String associatedChatId) async {
      final aad = utf8.encode(jsonEncode([
        'flexiyo-key-envelope-v2',
        associatedChatId,
        epoch,
        recipientDeviceId,
      ]));
      final wrappingKey = await _hkdf.deriveKey(
        secretKey: sharedSecret,
        nonce: nonce,
        info: aad,
      );
      return _aead.decrypt(
        SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
        secretKey: wrappingKey,
        aad: aad,
      );
    }

    List<int> clear;
    try {
      clear = await decryptWithChatId(chatId);
    } on SecretBoxAuthenticationError {
      final alternateChatId = _alternateChatId(chatId);
      if (alternateChatId == null) rethrow;
      clear = await decryptWithChatId(alternateChatId);
    }
    if (clear.length != 32) throw StateError('Invalid chat key length');
    return Uint8List.fromList(clear);
  }

  Future<Uint8List?> _readKey(
    String userId,
    String chatId,
    int epoch,
  ) async {
    final cacheKey = _cacheId(userId, chatId, epoch);
    final cached = _keyCache[cacheKey];
    if (cached != null) return Uint8List.fromList(cached);
    final stored = await _store.readChatKey(
      userId: userId,
      chatId: chatId,
      epoch: epoch,
    );
    if (stored != null) {
      _keyCache[cacheKey] = stored;
      return stored;
    }

    final alternateChatId = _alternateChatId(chatId);
    if (alternateChatId == null) return null;
    final alternateStored = await _store.readChatKey(
      userId: userId,
      chatId: alternateChatId,
      epoch: epoch,
    );
    if (alternateStored == null) return null;
    await _saveKey(userId, chatId, epoch, alternateStored);
    return alternateStored;
  }

  Future<void> _saveKey(
    String userId,
    String chatId,
    int epoch,
    Uint8List key,
  ) async {
    _keyCache[_cacheId(userId, chatId, epoch)] = Uint8List.fromList(key);
    await _store.saveChatKey(
      userId: userId,
      chatId: chatId,
      epoch: epoch,
      key: key,
    );
  }

  Future<Uint8List> _fetchAndUnwrapKey(
    String userId,
    String chatId,
    int epoch,
  ) async {
    final deviceId = await ensureDeviceRegistered(userId: userId);
    final response = await _keys.getEnvelopes(chatId, epoch: epoch);
    final envelopes = (response['envelopes'] as List<dynamic>?) ?? const [];
    final envelope = envelopes.cast<Map<String, dynamic>>().firstWhere(
          (item) => (item['epoch'] as num?)?.toInt() == epoch,
          orElse: () => throw StateError(
            'Chat key for epoch $epoch has not been provisioned to this device',
          ),
        );
    final key = await _unwrapChatKey(
      userId: userId,
      chatId: chatId,
      epoch: epoch,
      recipientDeviceId: deviceId,
      envelope: envelope,
    );
    await _saveKey(userId, chatId, epoch, key);
    return key;
  }

  Future<void> prefetchChatKeys({
    required String userId,
    required List<({String chatId, int epoch})> pairs,
  }) async {
    final missing = <({String chatId, int epoch})>[];
    final seen = <String>{};
    for (final pair in pairs) {
      final cacheKey = _cacheId(userId, pair.chatId, pair.epoch);
      if (!seen.add(cacheKey)) continue;
      final cached = await _readKey(userId, pair.chatId, pair.epoch);
      if (cached == null) missing.add(pair);
    }
    if (missing.isEmpty) return;

    final deviceId = await ensureDeviceRegistered(userId: userId);
    final response = await _keys.getEnvelopesBatch(
      missing.map((p) => (chatId: p.chatId, epoch: p.epoch as int?)).toList(),
    );
    final envelopes = (response['envelopes'] as List<dynamic>?) ?? const [];
    for (final raw in envelopes) {
      if (raw is! Map) continue;
      final env = raw.cast<String, dynamic>();
      final envelopeChatId = env['chatId'] as String?;
      final epoch = (env['epoch'] as num?)?.toInt();
      if (envelopeChatId == null || epoch == null) continue;
      final chatId = _toPublicChatId(envelopeChatId);
      if (chatId == null) continue;
      try {
        final key = await _unwrapChatKey(
          userId: userId,
          chatId: chatId,
          epoch: epoch,
          recipientDeviceId: deviceId,
          envelope: env,
        );
        await _saveKey(userId, chatId, epoch, key);
      } catch (_) {}
    }
  }

  Future<Map<String, dynamic>> encryptMessage({
    required String chatId,
    required String messageId,
    required String myUserId,
    required String peerUserId,
    required String plaintext,
  }) async {
    final current = await ensureChatKey(
      chatId: chatId,
      myUserId: myUserId,
      peerUserId: peerUserId,
    );
    final nonce = _aead.newNonce();
    final aad = utf8.encode(jsonEncode([
      'flexiyo-message-v2',
      chatId,
      messageId,
      current.epoch,
    ]));
    final box = await _aead.encrypt(
      utf8.encode(plaintext),
      secretKey: SecretKey(current.key),
      nonce: nonce,
      aad: aad,
    );
    return {
      'encryptionVersion': 2,
      'ciphertext': base64Encode(box.cipherText),
      'nonce': base64Encode(nonce),
      'authTag': base64Encode(box.mac.bytes),
      'keyEpoch': current.epoch,
    };
  }

  Future<String> decryptMessage({
    required String userId,
    required String chatId,
    required String messageId,
    required int keyEpoch,
    required String ciphertext,
    required String nonce,
    required String authTag,
  }) async {
    final key = await _readKey(userId, chatId, keyEpoch) ??
        await _fetchAndUnwrapKey(userId, chatId, keyEpoch);
    final box = SecretBox(
      base64Decode(ciphertext),
      nonce: base64Decode(nonce),
      mac: Mac(base64Decode(authTag)),
    );

    Future<List<int>> decryptWithChatId(String associatedChatId) {
      final aad = utf8.encode(jsonEncode([
        'flexiyo-message-v2',
        associatedChatId,
        messageId,
        keyEpoch,
      ]));
      return _aead.decrypt(
        box,
        secretKey: SecretKey(key),
        aad: aad,
      );
    }

    List<int> clear;
    try {
      clear = await decryptWithChatId(chatId);
    } on SecretBoxAuthenticationError {
      final alternateChatId = _alternateChatId(chatId);
      if (alternateChatId == null) rethrow;
      clear = await decryptWithChatId(alternateChatId);
    }
    return utf8.decode(clear);
  }

  String? _toPublicChatId(String chatId) {
    final uuid = Base62Uuid.resolve(chatId);
    return uuid == null ? null : Base62Uuid.encode(uuid);
  }

  Future<void> provisionCurrentEpochForDevice({
    required String chatId,
    required String myUserId,
    required String peerUserId,
    required int newDeviceId,
    required String newIdentityPublicKey,
  }) async {
    final epochs = await _keys.getEpochs(chatId);
    final currentEpoch = (epochs['currentEpoch'] as num?)?.toInt() ?? 0;
    if (currentEpoch < 1) return;
    if (epochs['keyRotationRequired'] == true) {
      await ensureChatKey(
        chatId: chatId,
        myUserId: myUserId,
        peerUserId: peerUserId,
      );
      return;
    }
    final key = await _readKey(myUserId, chatId, currentEpoch) ??
        await _fetchAndUnwrapKey(myUserId, chatId, currentEpoch);
    final envelope = await _sealChatKey(
      chatId: chatId,
      epoch: currentEpoch,
      recipientDeviceId: newDeviceId,
      recipientPublicKey: newIdentityPublicKey,
      chatKey: key,
    );
    await _keys.addEnvelopes(
      chatId: chatId,
      epoch: currentEpoch,
      envelopes: [envelope],
    );
  }
}
