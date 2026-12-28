import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flexiyo/features/key_vault/bip39_service.dart';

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
        kdfParams: ((json['kdfParams'] ?? json['kdf_params']) as Map<String, dynamic>?) ??
            const {},
        cipherAlgo: (json['cipherAlgo'] ?? json['cipher_algo']) as String,
      );
}

// Offline deterministic vault crypto using Argon2id and AES 256 GCM with AAD binding.
class KeyVaultCrypto {
  static const String kdfArgon2id = 'argon2id';
  static const String kdfPbkdf2 = 'pbkdf2-sha256';
  static const String cipherAes256Gcm = 'aes-256-gcm';

  static final AesGcm _aesGcm = AesGcm.with256bits();

  static Uint8List generateMasterKey() => randomBytes(32);

  static Uint8List randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => rng.nextInt(256)));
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

  static Future<SecretKey> deriveVaultKey({
    required String mnemonic,
    required Uint8List salt,
    required String kdfAlgo,
    required Map<String, dynamic> kdfParams,
  }) async {
    final normalized = Bip39Service.normalizeMnemonic(mnemonic);
    final passphraseBytes = utf8.encode(normalized);

    if (kdfAlgo == kdfArgon2id) {
      final params = VaultKdfParams.fromJson(kdfParams);
      final kdf = Argon2id(
        parallelism: params.parallelism,
        memory: params.memoryKib,
        iterations: params.iterations,
        hashLength: params.hashLength,
      );
      return kdf.deriveKey(secretKey: SecretKey(passphraseBytes), nonce: salt);
    }

    if (kdfAlgo == kdfPbkdf2) {
      final iterations = (kdfParams['iterations'] as num?)?.toInt() ?? 200000;
      final hashLength = (kdfParams['hashLength'] as num?)?.toInt() ?? 32;
      final kdf = Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: iterations,
        bits: hashLength * 8,
      );
      return kdf.deriveKey(secretKey: SecretKey(passphraseBytes), nonce: salt);
    }

    throw UnsupportedError('Unsupported vault KDF algorithm: $kdfAlgo');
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
