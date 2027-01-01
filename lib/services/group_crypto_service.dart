import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/features/key_vault/key_vault_service.dart';
import 'package:flexiyo/storage/local_chat_key_store.dart';

/// Group E2EE helper mirroring `ChatCryptoService` with domain-separated AADs:
/// - Message AAD: `['flexiyo-group-message-v1', groupId, messageId, keyEpoch]`
/// - Vault wrap AAD: `'flexiyo:wk:v1:group_epoch:$groupId:$epoch'`
class GroupCryptoService {
  GroupCryptoService(this._store, this._vault);

  final LocalChatKeyStore _store;
  final KeyVaultService _vault;

  static final Xchacha20 _aead = Xchacha20.poly1305Aead();
  static final X25519 _x25519 = X25519();
  static final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final Map<String, Uint8List> _keyCache = {};

  String _cacheKey(String userId, String groupId, int epoch) =>
      'g:$userId:$groupId:$epoch';

  Uint8List generateGroupKey() {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(32, (_) => rng.nextInt(256)));
  }

  Future<Map<String, dynamic>> sealGroupKeyForUser({
    required String groupId,
    required int epoch,
    required String recipientUserId,
    required String vaultId,
    required String recipientPublicKey,
    required Uint8List groupKey,
  }) async {
    final recipientBytes = KeyVaultCrypto.decodeBase64Url(recipientPublicKey);
    if (recipientBytes.length != 32) {
      throw StateError('Invalid recipient X25519 public key');
    }
    final ephemeralPair = await _x25519.newKeyPair();
    final ephemeralPublic = await ephemeralPair.extractPublicKey();
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: ephemeralPair,
      remotePublicKey: SimplePublicKey(recipientBytes, type: KeyPairType.x25519),
    );
    final nonce = _aead.newNonce();
    final aad = utf8.encode(jsonEncode([
      'flexiyo-group-key-envelope-v2',
      groupId,
      epoch,
      recipientUserId,
    ]));
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: nonce,
      info: aad,
    );
    final box = await _aead.encrypt(
      groupKey,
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

  Future<Uint8List> unwrapGroupKeyEnvelope({
    required String userId,
    required String groupId,
    required int epoch,
    required Map<String, dynamic> envelope,
  }) async {
    final legacy = envelope['legacy'] == true;
    final recipientUserId = envelope['recipientUserId'] as String?;
    final vaultId = envelope['vaultId'] as String?;
    Uint8List? privateSeed;
    Uint8List? masterKey;
    if (legacy) {
      privateSeed = await _store.readIdentityPrivateSeed(userId);
    } else {
      if (recipientUserId != userId || vaultId == null || vaultId.isEmpty) {
        throw StateError('Group key envelope is addressed to another Key Vault');
      }
      masterKey = await _vault.readMasterKey(userId: userId, vaultId: vaultId);
      if (masterKey == null) {
        throw StateError('Unlock the matching Key Vault to read this group');
      }
      final identity = await _vault.getIdentityKey(vaultId);
      privateSeed = await KeyVaultCrypto.unwrapIdentityPrivateKey(
        userId: userId,
        masterKey: masterKey,
        privateKeyEnvelope: identity['privateKeyEnvelope'] as String,
      );
    }
    if (privateSeed == null || privateSeed.length != 32) {
      throw StateError('Key Vault identity key is unavailable');
    }
    final localPair = await _x25519.newKeyPairFromSeed(privateSeed);
    final ephemeral = base64Decode(envelope['ephemeralPublicKey'] as String);
    final nonce = base64Decode(envelope['nonce'] as String);
    final ciphertext = base64Decode(envelope['ciphertext'] as String);
    final mac = base64Decode(envelope['mac'] as String);
    if (ephemeral.length != 32 || nonce.length != 24 || mac.length != 16) {
      throw StateError('Invalid group key envelope');
    }
    final sharedSecret = await _x25519.sharedSecretKey(
      keyPair: localPair,
      remotePublicKey: SimplePublicKey(ephemeral, type: KeyPairType.x25519),
    );
    final aad = utf8.encode(jsonEncode(legacy
        ? [
            'flexiyo-group-key-envelope-v1',
            groupId,
            epoch,
            envelope['recipientDeviceId'],
          ]
        : [
            'flexiyo-group-key-envelope-v2',
            groupId,
            epoch,
            recipientUserId,
          ]));
    final wrappingKey = await _hkdf.deriveKey(
      secretKey: sharedSecret,
      nonce: nonce,
      info: aad,
    );
    final clear = await _aead.decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
      secretKey: wrappingKey,
      aad: aad,
    );
    if (clear.length != 32) {
      throw StateError('Invalid group key length');
    }
    final key = Uint8List.fromList(clear);
    _keyCache[_cacheKey(userId, groupId, epoch)] = key;
    if (privateSeed.isNotEmpty) KeyVaultCrypto.zeroBytes(privateSeed);
    if (masterKey != null) KeyVaultCrypto.zeroBytes(masterKey);
    return key;
  }

  Future<Map<String, dynamic>> encryptGroupMessage({
    required String groupId,
    required String messageId,
    required int keyEpoch,
    required Uint8List groupKey,
    required String plaintext,
  }) async {
    final nonce = _aead.newNonce();
    final aad = utf8.encode(jsonEncode([
      'flexiyo-group-message-v1',
      groupId,
      messageId,
      keyEpoch,
    ]));
    final box = await _aead.encrypt(
      utf8.encode(plaintext),
      secretKey: SecretKey(groupKey),
      nonce: nonce,
      aad: aad,
    );
    return {
      'encryptionVersion': 2,
      'ciphertext': base64Encode(box.cipherText),
      'nonce': base64Encode(nonce),
      'authTag': base64Encode(box.mac.bytes),
      'keyEpoch': keyEpoch,
    };
  }

  Future<String> decryptGroupMessage({
    required String groupId,
    required String messageId,
    required int keyEpoch,
    required Uint8List groupKey,
    required String ciphertext,
    required String nonce,
    required String authTag,
  }) async {
    final aad = utf8.encode(jsonEncode([
      'flexiyo-group-message-v1',
      groupId,
      messageId,
      keyEpoch,
    ]));
    final clear = await _aead.decrypt(
      SecretBox(
        base64Decode(ciphertext),
        nonce: base64Decode(nonce),
        mac: Mac(base64Decode(authTag)),
      ),
      secretKey: SecretKey(groupKey),
      aad: aad,
    );
    return utf8.decode(clear);
  }

  Future<String> wrapEpochForVault({
    required Uint8List masterKey,
    required String groupId,
    required int epoch,
    required Uint8List groupKey,
  }) =>
      KeyVaultCrypto.wrapScopedKey(
        masterKey: masterKey,
        scopeType: 'group_epoch',
        scopeId: groupId,
        epoch: epoch,
        keyBytes: groupKey,
      );

  Future<Uint8List> unwrapEpochFromVault({
    required Uint8List masterKey,
    required String groupId,
    required int epoch,
    required String wrappedKeyJson,
  }) =>
      KeyVaultCrypto.unwrapScopedKey(
        masterKey: masterKey,
        scopeType: 'group_epoch',
        scopeId: groupId,
        epoch: epoch,
        wrappedKeyJson: wrappedKeyJson,
      );
}
