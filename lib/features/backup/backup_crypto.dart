import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';

class EncryptedBackupBlob {
  const EncryptedBackupBlob({
    required this.nonce,
    required this.ciphertext,
    required this.tag,
  });

  final String nonce;
  final String ciphertext;
  final String tag;

  Map<String, dynamic> toJson() => {
        'n': nonce,
        'c': ciphertext,
        't': tag,
      };

  static EncryptedBackupBlob fromJson(Map<String, dynamic> json) =>
      EncryptedBackupBlob(
        nonce: json['n'] as String,
        ciphertext: json['c'] as String,
        tag: json['t'] as String,
      );
}

class BackupCrypto {
  BackupCrypto._();

  static final AesGcm _aesGcm = AesGcm.with256bits();
  static final Hkdf _hkdf = Hkdf(
    hmac: Hmac.sha256(),
    outputLength: 32,
  );
  static const List<int> _hkdfInfo = [
    102,
    108,
    101,
    120,
    105,
    121,
    111,
    45,
    103,
    100,
    114,
    105,
    118,
    101,
    45,
    98,
    97,
    99,
    107,
    117,
    112,
    45,
    118,
    49,
  ];

  // Derives a domain-separated 256-bit backup key from the Key Vault master key.
  static Future<Uint8List> deriveBackupKey(Uint8List masterKey) async {
    final derived = await _hkdf.deriveKey(
      secretKey: SecretKey(masterKey),
      nonce: Uint8List(32),
      info: _hkdfInfo,
    );
    return Uint8List.fromList(await derived.extractBytes());
  }

  static String computeKeyFingerprint(Uint8List backupKey) {
    final digest = crypto.sha256.convert(backupKey);
    return digest.toString().substring(0, 16);
  }

  static String computeSha256Hex(Uint8List bytes) {
    return crypto.sha256.convert(bytes).toString();
  }

  static Future<EncryptedBackupBlob> encryptBytes({
    required Uint8List backupKey,
    required Uint8List plaintext,
    required String aad,
  }) async {
    final nonce = KeyVaultCrypto.randomBytes(12);
    final box = await _aesGcm.encrypt(
      plaintext,
      secretKey: SecretKey(backupKey),
      nonce: nonce,
      aad: utf8.encode(aad),
    );
    return EncryptedBackupBlob(
      nonce: KeyVaultCrypto.encodeBase64UrlNoPad(Uint8List.fromList(box.nonce)),
      ciphertext: KeyVaultCrypto.encodeBase64UrlNoPad(
        Uint8List.fromList(box.cipherText),
      ),
      tag: KeyVaultCrypto.encodeBase64UrlNoPad(
        Uint8List.fromList(box.mac.bytes),
      ),
    );
  }

  static Future<Uint8List> decryptBytes({
    required Uint8List backupKey,
    required String nonce,
    required String ciphertext,
    required String tag,
    required String aad,
  }) async {
    final clear = await _aesGcm.decrypt(
      SecretBox(
        KeyVaultCrypto.decodeBase64Url(ciphertext),
        nonce: KeyVaultCrypto.decodeBase64Url(nonce),
        mac: Mac(KeyVaultCrypto.decodeBase64Url(tag)),
      ),
      secretKey: SecretKey(backupKey),
      aad: utf8.encode(aad),
    );
    return Uint8List.fromList(clear);
  }
}
