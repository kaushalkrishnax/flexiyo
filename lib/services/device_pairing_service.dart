import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flexiyo/models/user.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/chat_crypto_service.dart';
import 'package:flexiyo/services/device_fingerprint_service.dart';
import 'package:flexiyo/services/pairing_qr_code.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';

class PairingTokenInitResult {
  const PairingTokenInitResult({
    required this.pairingId,
    required this.manualCode,
    required this.pairingSecret,
    required this.expiresAt,
  });

  final String pairingId;
  final String manualCode;
  final String pairingSecret;
  final int expiresAt;

  String get qrUri => PairingTokenUri(
        pairingId: pairingId,
        pairingSecret: pairingSecret,
      ).toUriString();
}

class CompanionPairingInitResult {
  const CompanionPairingInitResult({
    required this.sessionId,
    required this.manualCode,
    required this.pairingSecret,
    required this.ephemeralPrivateSeed,
    required this.ephemeralPublicKey,
    required this.expiresAt,
  });

  final String sessionId;
  final String manualCode;
  final String pairingSecret;
  final Uint8List ephemeralPrivateSeed;
  final String ephemeralPublicKey;
  final int expiresAt;

  String get qrUri => PairingTokenUri(
        pairingId: sessionId,
        pairingSecret: pairingSecret,
      ).toUriString();
}

class ClaimedPairingResult {
  const ClaimedPairingResult({
    required this.token,
    required this.user,
    required this.deviceId,
  });

  final String token;
  final User user;
  final int deviceId;
}

class DevicePairingService {
  DevicePairingService({
    required ApiService api,
    required LocalChatKeyStore store,
    required ChatCryptoService crypto,
  })  : _api = api,
        _store = store,
        _crypto = crypto;

  final ApiService _api;
  final LocalChatKeyStore _store;
  final ChatCryptoService _crypto;

  static final X25519 _x25519 = X25519();
  static final Xchacha20 _aead = Xchacha20.poly1305Aead();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  Uint8List _randomBytes(int length) {
    final random = Random.secure();
    return Uint8List.fromList(
      List<int>.generate(length, (_) => random.nextInt(256)),
    );
  }

  List<int> _proofAad(
    String sessionId,
    String installationId,
    String identityPublicKey,
  ) =>
      utf8.encode(jsonEncode([
        'flexiyo-pairing-proof-v2',
        sessionId,
        installationId,
        identityPublicKey,
      ]));

  Future<({KeyPair pair, String publicKey})> _identity(String userId) async {
    final seed = await _store.readIdentityPrivateSeed(userId);
    if (seed != null && seed.length == 32) {
      final pair = await _x25519.newKeyPairFromSeed(seed);
      final publicKey = await pair.extractPublicKey();
      return (pair: pair, publicKey: base64Encode(publicKey.bytes));
    }

    final pair = await _x25519.newKeyPair();
    final privateBytes = await pair.extractPrivateKeyBytes();
    final publicKey = await pair.extractPublicKey();
    await _store.saveIdentityKeyPair(
      userId: userId,
      privateSeed: Uint8List.fromList(privateBytes),
      publicKey: Uint8List.fromList(publicKey.bytes),
    );
    return (pair: pair, publicKey: base64Encode(publicKey.bytes));
  }

  Future<PairingTokenInitResult> initTokenPairing(String userId) async {
    await _crypto.ensureDeviceRegistered(userId: userId);
    final seed = await _crypto.exportAccountIdentitySeed(userId);
    final secretBytes = _randomBytes(32);
    final pairingSecret = base64UrlEncode(secretBytes).replaceAll('=', '');

    final key = SecretKey(secretBytes);
    final nonce = _randomBytes(24);
    final box = await _aead.encrypt(
      seed,
      secretKey: key,
      nonce: nonce,
      aad: utf8.encode('flexiyo-key-bundle-v1'),
    );

    final encryptedBundle = jsonEncode({
      'v': 1,
      'n': base64Encode(box.nonce),
      'c': base64Encode(box.cipherText),
      'm': base64Encode(box.mac.bytes),
    });

    final resp = await _api.initDevicePairingToken(encryptedBundle);
    return PairingTokenInitResult(
      pairingId: resp['pairingId'] as String,
      manualCode: resp['manualCode'] as String,
      pairingSecret: pairingSecret,
      expiresAt: (resp['expiresAt'] as num).toInt(),
    );
  }

  Future<ClaimedPairingResult> claimTokenPairing({
    String? pairingId,
    String? manualCode,
    required String pairingSecret,
  }) async {
    final normalizedSecret = pairingSecret.trim();
    final padded = normalizedSecret.padRight(
      (normalizedSecret.length + 3) ~/ 4 * 4,
      '=',
    );
    final secretBytes = base64Url.decode(padded);
    if (secretBytes.length != 32) {
      throw const FormatException('Invalid pairing secret');
    }

    final installationId = await _store.getOrCreateInstallationId();
    final tempPair = await _x25519.newKeyPair();
    final tempPub = base64Encode((await tempPair.extractPublicKey()).bytes);
    final deviceHash = await DeviceFingerprintService.getDeviceRateLimitHash();

    final resp = await _api.claimDevicePairingToken(
      pairingId: pairingId,
      manualCode: manualCode,
      installationId: installationId,
      identityPublicKey: tempPub,
      sessionDeviceHash: deviceHash,
    );

    final token = resp['token'] as String?;
    final userMap = resp['user'] as Map<String, dynamic>?;
    final deviceId = (resp['deviceId'] as num?)?.toInt();
    final bundleRaw = resp['encryptedKeyBundle'] as String?;
    if (token == null ||
        userMap == null ||
        deviceId == null ||
        bundleRaw == null) {
      throw StateError('Incomplete pairing handoff response from server');
    }

    final bundle = jsonDecode(bundleRaw) as Map<String, dynamic>;
    final box = SecretBox(
      base64Decode(bundle['c'] as String),
      nonce: base64Decode(bundle['n'] as String),
      mac: Mac(base64Decode(bundle['m'] as String)),
    );
    final decryptedSeed = await _aead.decrypt(
      box,
      secretKey: SecretKey(secretBytes),
      aad: utf8.encode('flexiyo-key-bundle-v1'),
    );

    final user = User.fromJson(userMap);
    await _crypto.importAccountIdentityKeyPair(
      userId: user.id,
      privateSeed: Uint8List.fromList(decryptedSeed),
      deviceId: deviceId,
    );

    return ClaimedPairingResult(token: token, user: user, deviceId: deviceId);
  }

  List<int> _companionAad(String sessionId) =>
      utf8.encode('flexiyo-companion-transfer-v1:$sessionId');

  Future<SecretKey> _deriveCompanionKey({
    required KeyPair localEphemeral,
    required Uint8List remoteEphemeralPublic,
    required Uint8List pairingSecret,
    required String sessionId,
  }) async {
    final shared = await _x25519.sharedSecretKey(
      keyPair: localEphemeral,
      remotePublicKey: SimplePublicKey(
        remoteEphemeralPublic,
        type: KeyPairType.x25519,
      ),
    );
    return _hkdf.deriveKey(
      secretKey: shared,
      nonce: pairingSecret,
      info: _companionAad(sessionId),
    );
  }

  Uint8List _decodeBase64Url(String raw) {
    final normalized = raw.trim();
    final padded = normalized.padRight(
      (normalized.length + 3) ~/ 4 * 4,
      '=',
    );
    return Uint8List.fromList(base64Url.decode(padded));
  }

  Future<CompanionPairingInitResult> initCompanionPairing({
    String? deviceName,
    String? platform,
  }) async {
    final installationId = await _store.getOrCreateInstallationId();
    final identityPair = await _x25519.newKeyPair();
    final identityPub =
        base64Encode((await identityPair.extractPublicKey()).bytes);
    final ephemeralPair = await _x25519.newKeyPair();
    final ephemeralSeed =
        Uint8List.fromList(await ephemeralPair.extractPrivateKeyBytes());
    final ephemeralPub =
        base64Encode((await ephemeralPair.extractPublicKey()).bytes);
    final secretBytes = _randomBytes(32);
    final pairingSecret = base64UrlEncode(secretBytes).replaceAll('=', '');

    final resp = await _api.initCompanionPairing(
      installationId: installationId,
      identityPublicKey: identityPub,
      ephemeralPublicKey: ephemeralPub,
      deviceName: deviceName,
      platform: platform,
    );

    final sessionId = resp['sessionId'] as String;
    final manualCode = resp['manualCode'] as String;
    final expiresAt = (resp['expiresAt'] as num).toInt();

    return CompanionPairingInitResult(
      sessionId: sessionId,
      manualCode: manualCode,
      pairingSecret: pairingSecret,
      ephemeralPrivateSeed: ephemeralSeed,
      ephemeralPublicKey: ephemeralPub,
      expiresAt: expiresAt,
    );
  }

  Future<int> approveCompanionPairingAndTransferKeys({
    String? sessionId,
    String? manualCode,
    required String pairingSecret,
    required User currentUser,
  }) async {
    final secretBytes = _decodeBase64Url(pairingSecret);
    if (secretBytes.length != 32) {
      throw const FormatException('Invalid pairing secret');
    }

    await _crypto.ensureDeviceRegistered(userId: currentUser.id);
    final identitySeed =
        await _crypto.exportAccountIdentitySeed(currentUser.id);

    final preview = await _api.previewCompanionPairing(
      sessionId: sessionId,
      manualCode: manualCode,
    );
    final resolvedId = preview['sessionId'] as String;
    final companionEphemeralPub =
        base64Decode(preview['ephemeralPublicKey'] as String);
    final accountIdentityPub =
        await _crypto.getIdentityPublicKey(currentUser.id);

    final approverEphemeral = await _x25519.newKeyPair();
    final approverEphemeralPub =
        base64Encode((await approverEphemeral.extractPublicKey()).bytes);

    final wrappingKey = await _deriveCompanionKey(
      localEphemeral: approverEphemeral,
      remoteEphemeralPublic: companionEphemeralPub,
      pairingSecret: secretBytes,
      sessionId: resolvedId,
    );

    final aad = _companionAad(resolvedId);
    final ackNonce = _randomBytes(24);
    final ackBox = await _aead.encrypt(
      identitySeed,
      secretKey: wrappingKey,
      nonce: ackNonce,
      aad: aad,
    );

    final approved = await _api.approveCompanionPairing(
      sessionId: resolvedId,
      approverEphemeralPublic: approverEphemeralPub,
      encryptedSessionNonce: base64Encode(ackBox.nonce),
      encryptedSessionCiphertext: base64Encode(ackBox.cipherText),
      encryptedSessionMac: base64Encode(ackBox.mac.bytes),
      companionIdentityPublicKey: accountIdentityPub,
    );

    final deviceId = (approved['deviceId'] as num?)?.toInt();
    final companionToken = approved['companionToken'] as String?;
    if (deviceId == null || deviceId <= 0 || companionToken == null) {
      throw StateError('Incomplete approval response from server');
    }

    // Provision envelopes to the transferred account identity key before marking history ready.
    final chats = await _api.getChats(scope: 'all');
    for (final chat in chats) {
      try {
        await _crypto.provisionCurrentEpochForDevice(
          chatId: chat.id,
          myUserId: currentUser.id,
          peerUserId: chat.otherProfileId,
          newDeviceId: deviceId,
          newIdentityPublicKey: accountIdentityPub,
        );
      } catch (error) {
        debugPrint(
          'Companion key provisioning failed for chat ${chat.id}: $error',
        );
      }
    }

    final bundleJson = utf8.encode(jsonEncode({
      'v': 1,
      'token': companionToken,
      'deviceId': deviceId,
      'user': currentUser.toJson(),
      'identitySeed': base64Encode(identitySeed),
    }));
    final bundleNonce = _randomBytes(24);
    final bundleBox = await _aead.encrypt(
      bundleJson,
      secretKey: wrappingKey,
      nonce: bundleNonce,
      aad: aad,
    );
    final serializedBundle = utf8.encode(jsonEncode({
      'n': base64Encode(bundleBox.nonce),
      'c': base64Encode(bundleBox.cipherText),
      'm': base64Encode(bundleBox.mac.bytes),
    }));
    await _api.uploadCompanionHistory(resolvedId, serializedBundle);

    return deviceId;
  }

  Future<ClaimedPairingResult?> tryCompleteCompanionPairing(
    CompanionPairingInitResult init,
  ) async {
    final statusResp = await _api.getCompanionPairingStatus(init.sessionId);
    final status = statusResp['status'] as String?;
    if (status == 'pending') return null;
    if (status == 'expired') {
      throw StateError('This pairing session has expired.');
    }
    if (status != 'approved') {
      return null;
    }

    final approverPubRaw = statusResp['approverEphemeralPublic'] as String?;
    final hasHistory = statusResp['hasHistory'] == true;
    if (approverPubRaw == null || approverPubRaw.isEmpty || !hasHistory) {
      return null;
    }

    final secretBytes = _decodeBase64Url(init.pairingSecret);
    final localPair =
        await _x25519.newKeyPairFromSeed(init.ephemeralPrivateSeed);
    final wrappingKey = await _deriveCompanionKey(
      localEphemeral: localPair,
      remoteEphemeralPublic: base64Decode(approverPubRaw),
      pairingSecret: secretBytes,
      sessionId: init.sessionId,
    );
    final aad = _companionAad(init.sessionId);

    final encryptedBytes = await _api.downloadCompanionHistory(init.sessionId);
    final envelope =
        jsonDecode(utf8.decode(encryptedBytes)) as Map<String, dynamic>;
    final box = SecretBox(
      base64Decode(envelope['c'] as String),
      nonce: base64Decode(envelope['n'] as String),
      mac: Mac(base64Decode(envelope['m'] as String)),
    );
    final decrypted = await _aead.decrypt(
      box,
      secretKey: wrappingKey,
      aad: aad,
    );
    final payload = jsonDecode(utf8.decode(decrypted)) as Map<String, dynamic>;
    final token = payload['token'] as String;
    final deviceId = (payload['deviceId'] as num).toInt();
    final user = User.fromJson(payload['user'] as Map<String, dynamic>);
    final seed = base64Decode(payload['identitySeed'] as String);

    await _api.claimCompanionPairing(init.sessionId);
    await _crypto.importAccountIdentityKeyPair(
      userId: user.id,
      privateSeed: Uint8List.fromList(seed),
      deviceId: deviceId,
    );

    return ClaimedPairingResult(token: token, user: user, deviceId: deviceId);
  }

  Future<Map<String, dynamic>> createQrSession({
    required String userId,
  }) async {
    await _crypto.ensureDeviceRegistered(userId: userId);

    final ephemeral = await _x25519.newKeyPair();
    final privateSeed = await ephemeral.extractPrivateKeyBytes();
    final publicKey = await ephemeral.extractPublicKey();
    final pairingSecret = Uint8List.fromList(List<int>.generate(
      32,
      (_) => Random.secure().nextInt(256),
    ));

    final response = await _api.createPairingSession(
      base64Encode(publicKey.bytes),
    );
    final sessionId = response['sessionId'] as String?;
    if (sessionId == null || sessionId.isEmpty) {
      throw StateError('Server did not create a pairing session');
    }

    await _store.savePairingPrivateSeed(
      sessionId,
      Uint8List.fromList(privateSeed),
    );
    await _store.savePairingSecret(sessionId, pairingSecret);
    await _store.savePairingPayload(
      sessionId,
      {
        'sessionId': sessionId,
        'initiatorEphemeralPublic': base64Encode(publicKey.bytes),
        'pairingSecret': base64Encode(pairingSecret),
        'expiresAt': response['expiresAt'],
      },
    );
    await _store.savePendingPairingSession(userId, sessionId);

    return {
      'type': 'flexiyo-pairing-v2',
      'sessionId': sessionId,
      'initiatorEphemeralPublic': base64Encode(publicKey.bytes),
      'pairingSecret': base64Encode(pairingSecret),
      'expiresAt': response['expiresAt'],
    };
  }

  Future<void> joinQrSession(
    Map<String, dynamic> qrPayload, {
    required String userId,
  }) async {
    if (qrPayload['type'] != 'flexiyo-pairing-v2') {
      throw StateError('Unsupported pairing QR code');
    }
    final sessionId = qrPayload['sessionId'] as String?;
    final initiatorPublic = qrPayload['initiatorEphemeralPublic'] as String?;
    final pairingSecretValue = qrPayload['pairingSecret'] as String?;
    if (sessionId == null ||
        initiatorPublic == null ||
        pairingSecretValue == null) {
      throw StateError('Pairing QR code is incomplete');
    }

    final initiatorBytes = base64Decode(initiatorPublic);
    final pairingSecret = base64Decode(pairingSecretValue);
    if (initiatorBytes.length != 32 || pairingSecret.length != 32) {
      throw StateError('Invalid pairing QR cryptographic material');
    }

    final identity = await _identity(userId);
    final ephemeral = await _x25519.newKeyPair();
    final ephemeralPublic = await ephemeral.extractPublicKey();
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ephemeral,
      remotePublicKey: SimplePublicKey(
        initiatorBytes,
        type: KeyPairType.x25519,
      ),
    );

    final installationId = await _store.getOrCreateInstallationId();
    final aad = _proofAad(sessionId, installationId, identity.publicKey);
    final nonce = _aead.newNonce();
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: pairingSecret,
      info: aad,
    );
    final challenge = List<int>.generate(
      32,
      (_) => Random.secure().nextInt(256),
    );
    final proof = await _aead.encrypt(
      challenge,
      secretKey: wrappingKey,
      nonce: nonce,
      aad: aad,
    );

    await _api.joinPairingSession(
      sessionId: sessionId,
      installationId: installationId,
      identityPublicKey: identity.publicKey,
      joinedEphemeralPublic: base64Encode(ephemeralPublic.bytes),
      nonce: base64Encode(nonce),
      ciphertext: base64Encode(proof.cipherText),
      mac: base64Encode(proof.mac.bytes),
    );
  }

  Future<Map<String, dynamic>> inspectPairingSession(String sessionId) =>
      _api.getPairingSession(sessionId);

  Future<bool> verifyJoinedDevice(String sessionId) async {
    final session = await _api.getPairingSession(sessionId);
    if (session['status'] != 'joined') return false;

    final privateSeed = await _store.readPairingPrivateSeed(sessionId);
    final pairingSecret = await _store.readPairingSecret(sessionId);
    if (privateSeed == null ||
        privateSeed.length != 32 ||
        pairingSecret == null ||
        pairingSecret.length != 32) {
      throw StateError(
          'Pairing secret is unavailable on the initiating device');
    }

    final installationId = session['joinedInstallationId'] as String?;
    final identityPublicKey = session['joinedIdentityPublic'] as String?;
    if (installationId == null || identityPublicKey == null) {
      throw StateError('Joined device identity is incomplete');
    }
    final joinedPublic =
        base64Decode(session['joinedEphemeralPublic'] as String);
    final nonce = base64Decode(session['joinedNonce'] as String);
    final ciphertext = base64Decode(session['joinedCiphertext'] as String);
    final mac = base64Decode(session['joinedMac'] as String);
    if (joinedPublic.length != 32 ||
        nonce.length != 24 ||
        mac.length != 16 ||
        ciphertext.length != 32) {
      throw StateError('Invalid pairing proof envelope');
    }

    final pair = await _x25519.newKeyPairFromSeed(privateSeed);
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: pair,
      remotePublicKey: SimplePublicKey(
        joinedPublic,
        type: KeyPairType.x25519,
      ),
    );
    final aad = _proofAad(sessionId, installationId, identityPublicKey);
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: pairingSecret,
      info: aad,
    );
    final challenge = await _aead.decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
      secretKey: wrappingKey,
      aad: aad,
    );
    return challenge.length == 32;
  }

  Future<int> approveJoinedDevice(
    String sessionId, {
    required String myUserId,
  }) async {
    final session = await _api.getPairingSession(sessionId);
    int? deviceId;
    if (session['status'] == 'approved') {
      deviceId = (session['deviceId'] as num?)?.toInt();
    } else {
      if (!await verifyJoinedDevice(sessionId)) {
        throw StateError('Pairing proof verification failed');
      }
      final approved = await _api.approvePairingSession(sessionId);
      deviceId = (approved['deviceId'] as num?)?.toInt();
    }

    if (deviceId == null || deviceId <= 0) {
      throw StateError('Server did not approve the paired device');
    }
    final identityPublic = session['joinedIdentityPublic'] as String?;
    if (identityPublic == null || identityPublic.isEmpty) {
      throw StateError('Joining device identity is missing');
    }

    // Provision every currently available chat. On retry this is idempotent and repairs a partial pass after the server approved pairing.
    final chats = await _api.getChats(scope: 'all');
    for (final chat in chats) {
      await _crypto.provisionCurrentEpochForDevice(
        chatId: chat.id,
        myUserId: myUserId,
        peerUserId: chat.otherProfileId,
        newDeviceId: deviceId,
        newIdentityPublicKey: identityPublic,
      );
    }

    await _store.deletePairingPrivateSeed(sessionId);
    await _store.deletePairingSecret(sessionId);
    return deviceId;
  }

  Future<void> acceptApproval(
    String sessionId, {
    required String userId,
  }) async {
    final session = await _api.getPairingSession(sessionId);
    if (session['status'] != 'approved') {
      throw StateError('Device pairing has not been approved');
    }
    final deviceId = (session['deviceId'] as num?)?.toInt();
    if (deviceId == null || deviceId <= 0) {
      throw StateError('Approved device ID is missing');
    }
    await _store.saveDeviceId(userId, deviceId);
    await _crypto.ensureDeviceRegistered(userId: userId);
  }

  Future<void> cancelPairing(String sessionId) async {
    await _api.cancelPairingSession(sessionId);
    await _store.deletePairingPrivateSeed(sessionId);
    await _store.deletePairingSecret(sessionId);
    await _store.deletePairingPayload(sessionId);
  }

  Future<void> deletePairingPayload(String sessionId) =>
      _store.deletePairingPayload(sessionId);

  Future<void> savePendingPairingSession(String userId, String sessionId) =>
      _store.savePendingPairingSession(userId, sessionId);

  Future<String?> readPendingPairingSession(String userId) =>
      _store.readPendingPairingSession(userId);

  Future<void> clearPendingPairingSession(String userId) =>
      _store.clearPendingPairingSession(userId);

  // Reuses an existing unexpired pending session instead of reissuing
  Future<PairingQrCode?> reusableSession({required String userId}) async {
    final sessionId = await readPendingPairingSession(userId);
    if (sessionId == null) return null;
    final payload = await _store.readPairingPayload(sessionId);
    if (payload == null) return null;
    try {
      final qr = PairingQrCode.fromPayload(payload);
      if (qr.isExpiredAt(DateTime.now())) {
        await clearPendingPairingSession(userId);
        await deletePairingPayload(sessionId);
        return null;
      }
      return qr;
    } on FormatException {
      return null;
    }
  }
}
