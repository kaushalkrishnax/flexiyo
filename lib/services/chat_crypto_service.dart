import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_key_repository.dart';
import 'package:flexiyo/services/device_fingerprint_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';

class ChatCryptoService {
  ChatCryptoService({
    required ApiService api,
    required LocalChatKeyStore store,
    KeyVaultService? vault,
  })  : _api = api,
        _store = store,
        _keys = ChatKeyRepository(api),
        _vault = vault;

  final ApiService _api;
  final LocalChatKeyStore _store;
  final KeyVaultService? _vault;
  final ChatKeyRepository _keys;

  static final Xchacha20 _aead = Xchacha20.poly1305Aead();
  static final X25519 _x25519 = X25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final Map<String, Uint8List> _keyCache = {};
  final Map<String, int> _registeredDeviceIds = {};
  final Map<String, Future<int>> _ensureDeviceInFlight = {};

  String _cacheId(String userId, String chatId, int epoch) =>
      '$userId:$chatId:$epoch';

  /// Resolves the primary vault id for the user, if a vault exists.
  Future<({Uint8List masterKey, String vaultId})?> _primaryVaultCredentials(
    String userId,
  ) async {
    if (_vault == null) return null;
    final vaultId = await _vault.readPrimaryVaultId(userId);
    if (vaultId == null || vaultId.isEmpty) return null;
    final masterKey =
        await _vault.readMasterKey(userId: userId, vaultId: vaultId);
    if (masterKey == null) return null;
    return (masterKey: masterKey, vaultId: vaultId);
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
    var state = await _keys.getEpochs(chatId);
    var currentEpoch = (state['currentEpoch'] as num?)?.toInt() ?? 0;
    var rotationRequired = state['keyRotationRequired'] == true;

    if (currentEpoch > 0 && !rotationRequired) {
      final cached = await _readKey(myUserId, chatId, currentEpoch);
      final key =
          cached ?? await _fetchAndUnwrapKey(myUserId, chatId, currentEpoch);
      return (key: key, epoch: currentEpoch);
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
      throw StateError('Both participants need a Key Vault identity');
    }

    final key = _randomBytes(32);
    final envelopes = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final identity in [...myDevices, ...peerDevices]) {
      final recipientUserId = identity['recipientUserId'] as String?;
      final vaultId = identity['vaultId'] as String?;
      final publicKey = identity['identityPublicKey'] as String?;
      if (recipientUserId == null ||
          vaultId == null ||
          publicKey == null ||
          !seen.add(recipientUserId)) {
        throw StateError('Invalid or duplicate user Key Vault identity');
      }
      envelopes.add(await _sealChatKey(
        chatId: chatId,
        epoch: epoch,
        recipientUserId: recipientUserId,
        vaultId: vaultId,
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
    await _wrapKeyForVault(
      userId: myUserId,
      chatId: chatId,
      epoch: epoch,
      key: key,
    );
    return key;
  }

  Future<void> _wrapKeyForVault({
    required String userId,
    required String chatId,
    required int epoch,
    required Uint8List key,
  }) async {
    final creds = await _primaryVaultCredentials(userId);
    if (creds == null) return;
    try {
      final wrapped = await KeyVaultCrypto.wrapScopedKey(
        masterKey: creds.masterKey,
        scopeType: 'chat_epoch',
        scopeId: chatId,
        epoch: epoch,
        keyBytes: key,
      );
      await _vault?.upsertWrappedKeys([
        {
          'scopeType': 'chat_epoch',
          'scopeId': chatId,
          'epoch': epoch,
          'wrappedKey': wrapped,
          'vaultId': creds.vaultId,
        }
      ]);
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _sealChatKey({
    required String chatId,
    required int epoch,
    required String recipientUserId,
    required String vaultId,
    required String recipientPublicKey,
    required Uint8List chatKey,
  }) async {
    final recipientBytes = KeyVaultCrypto.decodeBase64Url(recipientPublicKey);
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
      'flexiyo-key-envelope-v3',
      chatId,
      epoch,
      recipientUserId,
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
      'recipientUserId': recipientUserId,
      'vaultId': vaultId,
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
    required Map<String, dynamic> envelope,
  }) async {
    final legacy = envelope['legacy'] == true;
    final recipientUserId = envelope['recipientUserId'] as String?;
    final vaultId = envelope['vaultId'] as String?;
    Uint8List? privateSeed;
    Uint8List? masterKey;
    if (!legacy && recipientUserId != null) {
      if (recipientUserId != userId || _vault == null) {
        throw StateError('Key envelope is addressed to another account');
      }
      if (vaultId == null) {
        throw StateError('Unlock the matching Key Vault to read this chat');
      }
      masterKey = await _vault.readMasterKey(userId: userId, vaultId: vaultId);
      if (masterKey == null) {
        throw StateError('Unlock the matching Key Vault to read this chat');
      }
      final identity = await _vault.getIdentityKey(vaultId);
      privateSeed = await KeyVaultCrypto.unwrapIdentityPrivateKey(
        userId: userId,
        masterKey: masterKey,
        privateKeyEnvelope: identity['privateKeyEnvelope'] as String,
      );
    } else {
      privateSeed = await _store.readIdentityPrivateSeed(userId);
    }
    if (privateSeed == null || privateSeed.length != 32) {
      throw StateError('This Key Vault identity is unavailable');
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
        legacy
            ? 'flexiyo-key-envelope-v2'
            : 'flexiyo-key-envelope-v3',
        associatedChatId,
        epoch,
        legacy ? envelope['recipientDeviceId'] : recipientUserId,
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

    final clear = await decryptWithChatId(chatId);
    if (clear.length != 32) throw StateError('Invalid chat key length');
    if (privateSeed.isNotEmpty) KeyVaultCrypto.zeroBytes(privateSeed);
    if (masterKey != null) KeyVaultCrypto.zeroBytes(masterKey);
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

    return null;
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
    final response = await _keys.getEnvelopes(chatId, epoch: epoch);
    final envelopes = (response['envelopes'] as List<dynamic>?) ?? const [];
    final envelope = envelopes.cast<Map<String, dynamic>>().firstWhere(
          (item) =>
              (item['epoch'] as num?)?.toInt() == epoch &&
              (item['recipientUserId'] == userId || item['legacy'] == true),
          orElse: () => throw StateError(
            'Chat key for epoch $epoch has not been provisioned to this device',
          ),
        );
    final key = await _unwrapChatKey(
      userId: userId,
      chatId: chatId,
      epoch: epoch,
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
      final chatId = envelopeChatId;
      try {
        final key = await _unwrapChatKey(
          userId: userId,
          chatId: chatId,
          epoch: epoch,
          envelope: env,
        );
        await _saveKey(userId, chatId, epoch, key);
      } catch (_) {}
    }
  }

  /// Recovers a conversation key from the primary Key Vault using the account
  /// master key. Returns null when the vault is locked or the key was never
  /// wrapped into the vault. Used as a fallback when no device envelope exists
  /// for the current device (second device login with the same passphrase).
  Future<Uint8List?> _unwrapKeyFromVault({
    required String userId,
    required String chatId,
    required int epoch,
  }) async {
    final creds = await _primaryVaultCredentials(userId);
    if (creds == null || _vault == null) return null;
    try {
      final list = await _vault.listWrappedKeys(
        scopeType: 'chat_epoch',
        limit: 200,
      );
      final keys = (list['keys'] as List<dynamic>?) ?? const [];
      String? wrappedKeyJson;
      for (final raw in keys) {
        if (raw is! Map<String, dynamic>) continue;
        if (raw['scopeType'] != 'chat_epoch') continue;
        if (raw['scopeId'] != chatId) continue;
        if ((raw['epoch'] as num?)?.toInt() != epoch) continue;
        wrappedKeyJson = raw['wrappedKey'] as String?;
        break;
      }
      if (wrappedKeyJson == null || wrappedKeyJson.isEmpty) return null;
      return await KeyVaultCrypto.unwrapScopedKey(
        masterKey: creds.masterKey,
        scopeType: 'chat_epoch',
        scopeId: chatId,
        epoch: epoch,
        wrappedKeyJson: wrappedKeyJson,
      );
    } catch (_) {
      return null;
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
    Uint8List? key;
    try {
      key = await _readKey(userId, chatId, keyEpoch) ??
          await _fetchAndUnwrapKey(userId, chatId, keyEpoch);
    } on StateError {
      key = await _unwrapKeyFromVault(
          userId: userId, chatId: chatId, epoch: keyEpoch);
    }
    if (key == null) {
      throw StateError(
        'Chat key for epoch $keyEpoch has not been provisioned to this device',
      );
    }
    final Uint8List resolvedKey = key;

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
        secretKey: SecretKey(resolvedKey),
        aad: aad,
      );
    }

    final clear = await decryptWithChatId(chatId);
    return utf8.decode(clear);
  }

}
