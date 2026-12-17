import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';
import 'package:uuid/uuid.dart';

class EncryptedFlickPayload {
  const EncryptedFlickPayload({
    required this.flickId,
    required this.keyEpoch,
    required this.mediaCiphertext,
    required this.mediaNonce,
    required this.mediaAuthTag,
    this.captionCiphertext,
    this.captionNonce,
    this.captionAuthTag,
  });

  final String flickId;
  final int keyEpoch;
  final Uint8List mediaCiphertext;
  final String mediaNonce;
  final String mediaAuthTag;
  final String? captionCiphertext;
  final String? captionNonce;
  final String? captionAuthTag;
}

class EncryptedFlickCaption {
  const EncryptedFlickCaption({
    required this.keyEpoch,
    required this.ciphertext,
    required this.nonce,
    required this.authTag,
  });

  final int keyEpoch;
  final String ciphertext;
  final String nonce;
  final String authTag;
}

class FlickCryptoService {
  FlickCryptoService({
    required ApiService api,
    required LocalChatKeyStore store,
    required ChatCryptoService chatCrypto,
  })  : _api = api,
        _store = store,
        _chatCrypto = chatCrypto;

  final ApiService _api;
  final LocalChatKeyStore _store;
  final ChatCryptoService _chatCrypto;

  static final Xchacha20 _aead = Xchacha20.poly1305Aead();
  static final X25519 _x25519 = X25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  static const Uuid _uuid = Uuid();

  final Map<String, Uint8List> _feedKeyCache = {};

  String _cacheKey(String userId, String profileId, String scope, int epoch) =>
      '$userId:$profileId:$scope:$epoch';

  Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  Future<({Uint8List key, int epoch, int deviceId})> ensureOwnFeedKey({
    required String userId,
    required String profileId,
    FlickAudienceScope scope = FlickAudienceScope.friends,
    bool forceRotate = false,
  }) async {
    final scopeVal = scope.apiValue;
    final myDeviceId = await _chatCrypto.ensureDeviceRegistered(userId: userId);
    final targets = await _api.getFeedKeyTargets(
      scope: scopeVal,
      deviceId: myDeviceId,
    );
    final currentEpoch = (targets['currentEpoch'] as num?)?.toInt() ?? 0;
    final rawDevices = targets['devices'];
    final devices = rawDevices is List
        ? rawDevices.whereType<Map<String, dynamic>>().toList()
        : const <Map<String, dynamic>>[];

    if (currentEpoch > 0 && !forceRotate) {
      final existingKey = await _readCachedOrStoredKey(
        userId: userId,
        profileId: profileId,
        scope: scopeVal,
        epoch: currentEpoch,
      );
      if (existingKey != null) {
        final missingEnvelopes = <Map<String, dynamic>>[];
        for (final dev in devices) {
          if (dev['hasEnvelope'] == true) continue;
          final devId = (dev['deviceId'] as num?)?.toInt();
          final pubKey = dev['identityPublicKey']?.toString();
          if (devId == null || pubKey == null || pubKey.isEmpty) continue;
          missingEnvelopes.add(
            await _sealFeedKey(
              ownerProfileId: profileId,
              scope: scopeVal,
              epoch: currentEpoch,
              recipientDeviceId: devId,
              recipientPublicKey: pubKey,
              feedKey: existingKey,
            ),
          );
        }
        if (missingEnvelopes.isNotEmpty) {
          await _api.publishFeedKey(
            scope: scopeVal,
            epoch: currentEpoch,
            envelopes: missingEnvelopes,
            deviceId: myDeviceId,
          );
        }
        return (key: existingKey, epoch: currentEpoch, deviceId: myDeviceId);
      }
    }

    final nextEpoch = currentEpoch + 1;
    final newKey = _randomBytes(32);
    final envelopes = <Map<String, dynamic>>[];
    final seen = <int>{};
    for (final dev in devices) {
      final devId = (dev['deviceId'] as num?)?.toInt();
      final pubKey = dev['identityPublicKey']?.toString();
      if (devId == null ||
          pubKey == null ||
          pubKey.isEmpty ||
          !seen.add(devId)) {
        continue;
      }
      envelopes.add(
        await _sealFeedKey(
          ownerProfileId: profileId,
          scope: scopeVal,
          epoch: nextEpoch,
          recipientDeviceId: devId,
          recipientPublicKey: pubKey,
          feedKey: newKey,
        ),
      );
    }

    if (envelopes.isEmpty) {
      final ownPubKey = await _chatCrypto.getIdentityPublicKey(userId);
      envelopes.add(
        await _sealFeedKey(
          ownerProfileId: profileId,
          scope: scopeVal,
          epoch: nextEpoch,
          recipientDeviceId: myDeviceId,
          recipientPublicKey: ownPubKey,
          feedKey: newKey,
        ),
      );
    }

    await _api.publishFeedKey(
      scope: scopeVal,
      epoch: nextEpoch,
      envelopes: envelopes,
      deviceId: myDeviceId,
    );
    await _saveKey(
      userId: userId,
      profileId: profileId,
      scope: scopeVal,
      epoch: nextEpoch,
      key: newKey,
    );
    return (key: newKey, epoch: nextEpoch, deviceId: myDeviceId);
  }

  Future<EncryptedFlickPayload> encryptFlick({
    required String userId,
    required String profileId,
    required Uint8List mediaBytes,
    FlickAudienceScope scope = FlickAudienceScope.friends,
    String? caption,
  }) async {
    final ensured = await ensureOwnFeedKey(
      userId: userId,
      profileId: profileId,
      scope: scope,
    );
    final flickId = _uuid.v4();
    final flickKey = await _deriveFlickKey(ensured.key, flickId);

    final mediaNonce = _aead.newNonce();
    final mediaAad = utf8.encode(
      jsonEncode(['flexiyo-flick-media-v2', profileId, flickId, ensured.epoch]),
    );
    final mediaBox = await _aead.encrypt(
      mediaBytes,
      secretKey: flickKey,
      nonce: mediaNonce,
      aad: mediaAad,
    );

    String? captionCiphertext;
    String? captionNonceB64;
    String? captionTagB64;
    final trimmedCaption = caption?.trim() ?? '';
    if (trimmedCaption.isNotEmpty) {
      final capEnc = await _encryptCaptionWithFlickKey(
        flickKey: flickKey,
        profileId: profileId,
        flickId: flickId,
        epoch: ensured.epoch,
        plaintext: trimmedCaption,
      );
      captionCiphertext = capEnc.ciphertext;
      captionNonceB64 = capEnc.nonce;
      captionTagB64 = capEnc.authTag;
    }

    return EncryptedFlickPayload(
      flickId: flickId,
      keyEpoch: ensured.epoch,
      mediaCiphertext: Uint8List.fromList(mediaBox.cipherText),
      mediaNonce: base64Encode(mediaNonce),
      mediaAuthTag: base64Encode(mediaBox.mac.bytes),
      captionCiphertext: captionCiphertext,
      captionNonce: captionNonceB64,
      captionAuthTag: captionTagB64,
    );
  }

  Future<EncryptedFlickCaption> encryptCaptionUpdate({
    required String userId,
    required FlickItem item,
    required String caption,
  }) async {
    var epoch = item.keyEpoch;
    Uint8List? feedKey;
    if (epoch > 0) {
      feedKey = await _resolveFeedKey(userId: userId, item: item);
    }
    if (feedKey == null) {
      final ensured = await ensureOwnFeedKey(
        userId: userId,
        profileId: item.profileId,
        scope: item.scope,
      );
      feedKey = ensured.key;
      epoch = ensured.epoch;
    }
    final flickKey = await _deriveFlickKey(feedKey, item.id);
    return _encryptCaptionWithFlickKey(
      flickKey: flickKey,
      profileId: item.profileId,
      flickId: item.id,
      epoch: epoch,
      plaintext: caption.trim(),
    );
  }

  Future<Uint8List> decryptMedia({
    required String userId,
    required FlickItem item,
    required Uint8List encryptedBytes,
  }) async {
    if (!item.isEncrypted) return encryptedBytes;
    final nonceStr = item.mediaNonce;
    final tagStr = item.mediaAuthTag;
    if (nonceStr == null || tagStr == null) {
      throw StateError('Missing E2EE media metadata');
    }
    final feedKey = await _resolveFeedKey(userId: userId, item: item);
    if (feedKey == null) {
      throw StateError('Missing E2EE feed key for flick');
    }
    final flickKey = await _deriveFlickKey(feedKey, item.id);
    final aad = utf8.encode(
      jsonEncode([
        'flexiyo-flick-media-v2',
        item.profileId,
        item.id,
        item.keyEpoch,
      ]),
    );
    final clear = await _aead.decrypt(
      SecretBox(
        encryptedBytes,
        nonce: base64Decode(nonceStr),
        mac: Mac(base64Decode(tagStr)),
      ),
      secretKey: flickKey,
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }

  Future<FlickItem> decryptCaptionIfNeeded({
    required String userId,
    required FlickItem item,
  }) async {
    if (!item.isEncrypted ||
        item.captionCiphertext == null ||
        item.captionNonce == null ||
        item.captionAuthTag == null) {
      return item;
    }
    try {
      final feedKey = await _resolveFeedKey(userId: userId, item: item);
      if (feedKey == null) return item;
      final flickKey = await _deriveFlickKey(feedKey, item.id);
      final aad = utf8.encode(
        jsonEncode([
          'flexiyo-flick-caption-v2',
          item.profileId,
          item.id,
          item.keyEpoch,
        ]),
      );
      final clearBytes = await _aead.decrypt(
        SecretBox(
          base64Decode(item.captionCiphertext!),
          nonce: base64Decode(item.captionNonce!),
          mac: Mac(base64Decode(item.captionAuthTag!)),
        ),
        secretKey: flickKey,
        aad: aad,
      );
      final decoded = utf8.decode(clearBytes).trim();
      return item.copyWith(
        caption: decoded.isEmpty ? null : decoded,
        clearCaption: decoded.isEmpty,
      );
    } catch (_) {
      return item;
    }
  }

  Future<EncryptedFlickCaption> _encryptCaptionWithFlickKey({
    required SecretKey flickKey,
    required String profileId,
    required String flickId,
    required int epoch,
    required String plaintext,
  }) async {
    final nonce = _aead.newNonce();
    final aad = utf8.encode(
      jsonEncode(['flexiyo-flick-caption-v2', profileId, flickId, epoch]),
    );
    final box = await _aead.encrypt(
      utf8.encode(plaintext),
      secretKey: flickKey,
      nonce: nonce,
      aad: aad,
    );
    return EncryptedFlickCaption(
      keyEpoch: epoch,
      ciphertext: base64Encode(box.cipherText),
      nonce: base64Encode(nonce),
      authTag: base64Encode(box.mac.bytes),
    );
  }

  Future<SecretKey> _deriveFlickKey(Uint8List feedKey, String flickId) {
    return _hkdf.deriveKey(
      secretKey: SecretKey(feedKey),
      nonce: utf8.encode('flick:$flickId'),
      info: utf8.encode('flexiyo-feed-item-v2'),
    );
  }

  Future<Uint8List?> _resolveFeedKey({
    required String userId,
    required FlickItem item,
  }) async {
    if (item.keyEpoch <= 0) return null;
    final scopeVal = item.scope.apiValue;
    final cached = await _readCachedOrStoredKey(
      userId: userId,
      profileId: item.profileId,
      scope: scopeVal,
      epoch: item.keyEpoch,
    );
    if (cached != null) return cached;

    final env = item.keyEnvelope;
    if (env == null) return null;
    final myDeviceId = await _store.readDeviceId(userId);
    if (myDeviceId == null) return null;

    final unwrapped = await _unwrapFeedKey(
      userId: userId,
      ownerProfileId: item.profileId,
      scope: scopeVal,
      epoch: item.keyEpoch,
      recipientDeviceId: myDeviceId,
      envelope: env,
    );
    await _saveKey(
      userId: userId,
      profileId: item.profileId,
      scope: scopeVal,
      epoch: item.keyEpoch,
      key: unwrapped,
    );
    return unwrapped;
  }

  Future<Uint8List?> _readCachedOrStoredKey({
    required String userId,
    required String profileId,
    required String scope,
    required int epoch,
  }) async {
    final cacheId = _cacheKey(userId, profileId, scope, epoch);
    final cached = _feedKeyCache[cacheId];
    if (cached != null) return cached;
    final stored = await _store.readFeedKey(
      userId: userId,
      profileId: profileId,
      scope: scope,
      epoch: epoch,
    );
    if (stored != null) {
      _feedKeyCache[cacheId] = stored;
    }
    return stored;
  }

  Future<void> _saveKey({
    required String userId,
    required String profileId,
    required String scope,
    required int epoch,
    required Uint8List key,
  }) async {
    _feedKeyCache[_cacheKey(userId, profileId, scope, epoch)] = key;
    await _store.saveFeedKey(
      userId: userId,
      profileId: profileId,
      scope: scope,
      epoch: epoch,
      key: key,
    );
  }

  Future<Map<String, dynamic>> _sealFeedKey({
    required String ownerProfileId,
    required String scope,
    required int epoch,
    required int recipientDeviceId,
    required String recipientPublicKey,
    required Uint8List feedKey,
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

    final nonce = _aead.newNonce();
    final aad = utf8.encode(
      jsonEncode([
        'flexiyo-feed-envelope-v1',
        ownerProfileId,
        scope,
        epoch,
        recipientDeviceId,
      ]),
    );
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: nonce,
      info: aad,
    );
    final box = await _aead.encrypt(
      feedKey,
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

  Future<Uint8List> _unwrapFeedKey({
    required String userId,
    required String ownerProfileId,
    required String scope,
    required int epoch,
    required int recipientDeviceId,
    required FlickKeyEnvelope envelope,
  }) async {
    final privateSeed = await _store.readIdentityPrivateSeed(userId);
    if (privateSeed == null || privateSeed.length != 32) {
      throw StateError('Device identity key is unavailable');
    }
    final localPair = await _x25519.newKeyPairFromSeed(privateSeed);
    final ephemeral = base64Decode(envelope.ephemeralPublicKey);
    final nonce = base64Decode(envelope.nonce);
    final ciphertext = base64Decode(envelope.ciphertext);
    final mac = base64Decode(envelope.mac);
    if (ephemeral.length != 32 || nonce.length != 24 || mac.length != 16) {
      throw StateError('Invalid flick key envelope');
    }
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: localPair,
      remotePublicKey: SimplePublicKey(ephemeral, type: KeyPairType.x25519),
    );
    final aad = utf8.encode(
      jsonEncode([
        'flexiyo-feed-envelope-v1',
        ownerProfileId,
        scope,
        epoch,
        recipientDeviceId,
      ]),
    );
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: nonce,
      info: aad,
    );
    final keyBytes = await _aead.decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
      secretKey: wrappingKey,
      aad: aad,
    );
    return Uint8List.fromList(keyBytes);
  }
}
