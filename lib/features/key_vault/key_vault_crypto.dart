import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flexiyo/features/key_vault/bip39_service.dart';
import 'package:flutter/foundation.dart' show compute, kIsWeb;

class _KdfRequest {
  const _KdfRequest({
    required this.secretBytes,
    required this.salt,
    required this.kdfAlgo,
    required this.kdfParams,
  });

  final Uint8List secretBytes;
  final Uint8List salt;
  final String kdfAlgo;
  final Map<String, dynamic> kdfParams;
}

Future<Uint8List> _deriveKeyBytesIsolate(_KdfRequest req) async {
  if (req.kdfAlgo == KeyVaultCrypto.kdfArgon2id) {
    final params = VaultKdfParams.fromJson(req.kdfParams);
    final kdf = Argon2id(
      parallelism: params.parallelism,
      memory: params.memoryKib,
      iterations: params.iterations,
      hashLength: params.hashLength,
    );
    final derived = await kdf.deriveKey(
      secretKey: SecretKey(req.secretBytes),
      nonce: req.salt,
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  if (req.kdfAlgo == KeyVaultCrypto.kdfPbkdf2) {
    final iterations = (req.kdfParams['iterations'] as num?)?.toInt() ?? 200000;
    final hashLength = (req.kdfParams['hashLength'] as num?)?.toInt() ?? 32;
    final kdf = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: hashLength * 8,
    );
    final derived = await kdf.deriveKey(
      secretKey: SecretKey(req.secretBytes),
      nonce: req.salt,
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  throw UnsupportedError('Unsupported KDF algorithm: ${req.kdfAlgo}');
}

class VaultKdfParams {
  const VaultKdfParams({
    required this.memoryKib,
    required this.iterations,
    required this.parallelism,
    required this.hashLength,
  });

  final int memoryKib;
  final int iterations;
  final int parallelism;
  final int hashLength;

  static const VaultKdfParams defaultArgon2id = VaultKdfParams(
    memoryKib: 16384,
    iterations: 2,
    parallelism: 1,
    hashLength: 32,
  );

  Map<String, dynamic> toJson() => {
        'memoryKib': memoryKib,
        'iterations': iterations,
        'parallelism': parallelism,
        'hashLength': hashLength,
      };

  static VaultKdfParams fromJson(Map<String, dynamic> json) => VaultKdfParams(
        memoryKib: (json['memoryKib'] as num?)?.toInt() ?? 16384,
        iterations: (json['iterations'] as num?)?.toInt() ?? 2,
        parallelism: (json['parallelism'] as num?)?.toInt() ?? 1,
        hashLength: (json['hashLength'] as num?)?.toInt() ?? 32,
      );
}

class EncryptedVaultBlob {
  const EncryptedVaultBlob({
    required this.encryptedMk,
    required this.salt,
    required this.kdfAlgo,
    required this.kdfParams,
    required this.cipherAlgo,
  });

  final String encryptedMk;
  final String salt;
  final String kdfAlgo;
  final Map<String, dynamic> kdfParams;
  final String cipherAlgo;

  Map<String, dynamic> toJson() => {
        'encryptedMk': encryptedMk,
        'salt': salt,
        'kdfAlgo': kdfAlgo,
        'kdfParams': kdfParams,
        'cipherAlgo': cipherAlgo,
      };

  static EncryptedVaultBlob fromJson(Map<String, dynamic> json) =>
      EncryptedVaultBlob(
        encryptedMk: (json['encryptedMk'] ?? json['encrypted_mk']) as String,
        salt: json['salt'] as String,
        kdfAlgo: (json['kdfAlgo'] ?? json['kdf_algo']) as String,
        kdfParams: ((json['kdfParams'] ?? json['kdf_params'])
                as Map<String, dynamic>?) ??
            const {},
        cipherAlgo: (json['cipherAlgo'] ?? json['cipher_algo']) as String,
      );
}

class EncryptedRecoveryBlob {
  const EncryptedRecoveryBlob({
    required this.recoveryBlob,
    required this.recoverySalt,
    required this.recoveryKdfAlgo,
    required this.recoveryKdfParams,
    required this.recoveryCipherAlgo,
  });

  final String recoveryBlob;
  final String recoverySalt;
  final String recoveryKdfAlgo;
  final Map<String, dynamic> recoveryKdfParams;
  final String recoveryCipherAlgo;

  Map<String, dynamic> toJson() => {
        'recoveryBlob': recoveryBlob,
        'recoverySalt': recoverySalt,
        'recoveryKdfAlgo': recoveryKdfAlgo,
        'recoveryKdfParams': recoveryKdfParams,
        'recoveryCipherAlgo': recoveryCipherAlgo,
      };
}

class VaultIdentityKeyMaterial {
  const VaultIdentityKeyMaterial({
    required this.identityPublicKey,
    required this.privateKeyEnvelope,
  });

  final String identityPublicKey;
  final String privateKeyEnvelope;
}

// Offline deterministic vault crypto using Argon2id, HKDF SHA 256, and AES 256 GCM.
class KeyVaultCrypto {
  static const String kdfArgon2id = 'argon2id';
  static const String kdfPbkdf2 = 'pbkdf2-sha256';
  static const String cipherAes256Gcm = 'aes-256-gcm';

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Hkdf _hkdfSha256 = Hkdf(hmac: Hmac.sha256(), outputLength: 32);

  static Uint8List generateMasterKey() => randomBytes(32);

  static Future<VaultIdentityKeyMaterial> generateIdentityKey({
    required String userId,
    required Uint8List masterKey,
  }) async {
    final pair = await X25519().newKeyPair();
    final publicKey = await pair.extractPublicKey();
    final privateKey = Uint8List.fromList(await pair.extractPrivateKeyBytes());
    try {
      return VaultIdentityKeyMaterial(
        identityPublicKey: encodeBase64UrlNoPad(
          Uint8List.fromList(publicKey.bytes),
        ),
        privateKeyEnvelope: await wrapIdentityPrivateKey(
          userId: userId,
          masterKey: masterKey,
          privateKey: privateKey,
        ),
      );
    } finally {
      zeroBytes(privateKey);
    }
  }

  static Future<String> wrapIdentityPrivateKey({
    required String userId,
    required Uint8List masterKey,
    required Uint8List privateKey,
  }) async {
    final nonce = randomBytes(12);
    final aad = utf8.encode('flexiyo:identity:v1:$userId');
    final box = await _aesGcm.encrypt(
      privateKey,
      secretKey: SecretKey(masterKey),
      nonce: nonce,
      aad: aad,
    );
    return jsonEncode({
      'n': encodeBase64UrlNoPad(Uint8List.fromList(box.nonce)),
      'c': encodeBase64UrlNoPad(Uint8List.fromList(box.cipherText)),
      't': encodeBase64UrlNoPad(Uint8List.fromList(box.mac.bytes)),
    });
  }

  static Future<Uint8List> unwrapIdentityPrivateKey({
    required String userId,
    required Uint8List masterKey,
    required String privateKeyEnvelope,
  }) async {
    final envelope = jsonDecode(privateKeyEnvelope) as Map<String, dynamic>;
    final nonce = decodeBase64Url(envelope['n'] as String);
    final ciphertext = decodeBase64Url(envelope['c'] as String);
    final tag = decodeBase64Url(envelope['t'] as String);
    final aad = utf8.encode('flexiyo:identity:v1:$userId');
    final clear = await _aesGcm.decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(tag)),
      secretKey: SecretKey(masterKey),
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }

  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(
        List<int>.generate(length, (_) => rng.nextInt(256)));
  }

  static void zeroBytes(Uint8List buffer) {
    for (var i = 0; i < buffer.length; i += 1) {
      buffer[i] = 0;
    }
  }

  static String encodeBase64UrlNoPad(Uint8List bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');

  static Uint8List decodeBase64Url(String input) {
    final padded = input.padRight((input.length + 3) & ~3, '=');
    return Uint8List.fromList(base64Url.decode(padded));
  }

  static Future<Uint8List> _runKdf(_KdfRequest req) async {
    if (kIsWeb) return _deriveKeyBytesIsolate(req);
    return compute(_deriveKeyBytesIsolate, req);
  }

  static Future<SecretKey> deriveVaultKey({
    required String mnemonic,
    required Uint8List salt,
    required String kdfAlgo,
    required Map<String, dynamic> kdfParams,
  }) async {
    final normalized = Bip39Service.normalizeMnemonic(mnemonic);
    final passphraseBytes = Uint8List.fromList(utf8.encode(normalized));
    final keyBytes = await _runKdf(
      _KdfRequest(
        secretBytes: passphraseBytes,
        salt: salt,
        kdfAlgo: kdfAlgo,
        kdfParams: kdfParams,
      ),
    );
    return SecretKey(keyBytes);
  }

  static Future<SecretKey> deriveRecoveryKey({
    required String userId,
    required String password,
    required Uint8List recoverySalt,
    required Uint8List perUserPepper,
    required String kdfAlgo,
    required Map<String, dynamic> kdfParams,
  }) async {
    final passwordBytes = Uint8List.fromList(utf8.encode(password));
    final derivedBytes = await _runKdf(
      _KdfRequest(
        secretBytes: passwordBytes,
        salt: recoverySalt,
        kdfAlgo: kdfAlgo,
        kdfParams: kdfParams,
      ),
    );
    final ikm = Uint8List(derivedBytes.length + perUserPepper.length);
    ikm.setAll(0, derivedBytes);
    ikm.setAll(derivedBytes.length, perUserPepper);
    try {
      return await _hkdfSha256.deriveKey(
        secretKey: SecretKey(ikm),
        info: utf8.encode('flexiyo:recovery:v1:$userId'),
      );
    } finally {
      zeroBytes(derivedBytes);
      zeroBytes(ikm);
    }
  }

  static Future<EncryptedVaultBlob> wrapMasterKey({
    required String userId,
    required Uint8List masterKey,
    required String mnemonic,
    VaultKdfParams kdfParams = VaultKdfParams.defaultArgon2id,
    Uint8List? salt,
  }) async {
    final usedSalt = salt ?? randomBytes(16);
    final vaultKey = await deriveVaultKey(
      mnemonic: mnemonic,
      salt: usedSalt,
      kdfAlgo: kdfArgon2id,
      kdfParams: kdfParams.toJson(),
    );
    final nonce = randomBytes(12);
    final aad = utf8.encode('flexiyo:mk:v1:$userId');
    final box = await _aesGcm.encrypt(
      masterKey,
      secretKey: vaultKey,
      nonce: nonce,
      aad: aad,
    );
    final packed = jsonEncode({
      'n': encodeBase64UrlNoPad(Uint8List.fromList(box.nonce)),
      'c': encodeBase64UrlNoPad(Uint8List.fromList(box.cipherText)),
      't': encodeBase64UrlNoPad(Uint8List.fromList(box.mac.bytes)),
    });
    return EncryptedVaultBlob(
      encryptedMk: packed,
      salt: encodeBase64UrlNoPad(usedSalt),
      kdfAlgo: kdfArgon2id,
      kdfParams: kdfParams.toJson(),
      cipherAlgo: cipherAes256Gcm,
    );
  }

  static Future<Uint8List> unwrapMasterKey({
    required String userId,
    required String mnemonic,
    required EncryptedVaultBlob blob,
  }) async {
    final salt = decodeBase64Url(blob.salt);
    final vaultKey = await deriveVaultKey(
      mnemonic: mnemonic,
      salt: salt,
      kdfAlgo: blob.kdfAlgo,
      kdfParams: blob.kdfParams,
    );
    final envelope = jsonDecode(blob.encryptedMk) as Map<String, dynamic>;
    final nonce = decodeBase64Url(envelope['n'] as String);
    final cipherText = decodeBase64Url(envelope['c'] as String);
    final tag = decodeBase64Url(envelope['t'] as String);
    final aad = utf8.encode('flexiyo:mk:v1:$userId');
    final clear = await _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
      secretKey: vaultKey,
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }

  static Future<EncryptedRecoveryBlob> wrapMasterKeyForRecovery({
    required String userId,
    required Uint8List masterKey,
    required String password,
    required Uint8List perUserPepper,
    VaultKdfParams kdfParams = VaultKdfParams.defaultArgon2id,
    Uint8List? salt,
  }) async {
    final usedSalt = salt ?? randomBytes(16);
    final recoveryKey = await deriveRecoveryKey(
      userId: userId,
      password: password,
      recoverySalt: usedSalt,
      perUserPepper: perUserPepper,
      kdfAlgo: kdfArgon2id,
      kdfParams: kdfParams.toJson(),
    );
    final nonce = randomBytes(12);
    final aad = utf8.encode('flexiyo:recovery-mk:v1:$userId');
    final box = await _aesGcm.encrypt(
      masterKey,
      secretKey: recoveryKey,
      nonce: nonce,
      aad: aad,
    );
    final packed = jsonEncode({
      'n': encodeBase64UrlNoPad(Uint8List.fromList(box.nonce)),
      'c': encodeBase64UrlNoPad(Uint8List.fromList(box.cipherText)),
      't': encodeBase64UrlNoPad(Uint8List.fromList(box.mac.bytes)),
    });
    return EncryptedRecoveryBlob(
      recoveryBlob: packed,
      recoverySalt: encodeBase64UrlNoPad(usedSalt),
      recoveryKdfAlgo: kdfArgon2id,
      recoveryKdfParams: kdfParams.toJson(),
      recoveryCipherAlgo: cipherAes256Gcm,
    );
  }

  static Future<Uint8List> unwrapMasterKeyFromRecovery({
    required String userId,
    required String password,
    required Uint8List perUserPepper,
    required String recoveryBlob,
    required String recoverySalt,
    required String recoveryKdfAlgo,
    required Map<String, dynamic> recoveryKdfParams,
  }) async {
    final saltBytes = decodeBase64Url(recoverySalt);
    final recoveryKey = await deriveRecoveryKey(
      userId: userId,
      password: password,
      recoverySalt: saltBytes,
      perUserPepper: perUserPepper,
      kdfAlgo: recoveryKdfAlgo,
      kdfParams: recoveryKdfParams,
    );
    final envelope = jsonDecode(recoveryBlob) as Map<String, dynamic>;
    final nonce = decodeBase64Url(envelope['n'] as String);
    final cipherText = decodeBase64Url(envelope['c'] as String);
    final tag = decodeBase64Url(envelope['t'] as String);
    final aad = utf8.encode('flexiyo:recovery-mk:v1:$userId');
    final clear = await _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
      secretKey: recoveryKey,
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }

  static Future<String> wrapScopedKey({
    required Uint8List masterKey,
    required String scopeType,
    required String scopeId,
    required int epoch,
    required Uint8List keyBytes,
  }) async {
    final nonce = randomBytes(12);
    final aad = utf8.encode('flexiyo:wk:v1:$scopeType:$scopeId:$epoch');
    final box = await _aesGcm.encrypt(
      keyBytes,
      secretKey: SecretKey(masterKey),
      nonce: nonce,
      aad: aad,
    );
    return jsonEncode({
      'n': encodeBase64UrlNoPad(Uint8List.fromList(box.nonce)),
      'c': encodeBase64UrlNoPad(Uint8List.fromList(box.cipherText)),
      't': encodeBase64UrlNoPad(Uint8List.fromList(box.mac.bytes)),
    });
  }

  static Future<Uint8List> unwrapScopedKey({
    required Uint8List masterKey,
    required String scopeType,
    required String scopeId,
    required int epoch,
    required String wrappedKeyJson,
  }) async {
    final envelope = jsonDecode(wrappedKeyJson) as Map<String, dynamic>;
    final nonce = decodeBase64Url(envelope['n'] as String);
    final cipherText = decodeBase64Url(envelope['c'] as String);
    final tag = decodeBase64Url(envelope['t'] as String);
    final aad = utf8.encode('flexiyo:wk:v1:$scopeType:$scopeId:$epoch');
    final clear = await _aesGcm.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(tag)),
      secretKey: SecretKey(masterKey),
      aad: aad,
    );
    return Uint8List.fromList(clear);
  }
}
