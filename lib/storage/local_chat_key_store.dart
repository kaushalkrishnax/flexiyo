import 'dart:convert';
import 'dart:typed_data';

import 'package:flexiyo/storage/secure_keys.dart';
import 'package:uuid/uuid.dart';

class LocalChatKeyStore {
  LocalChatKeyStore(this._storage);

  final SecureKeyValueStore _storage;
  static const _uuid = Uuid();
  static const _installationKey = 'flexiyo.installation_id';
  static const _sessionIdKey = 'flexiyo.session_id';

  String _accountPrefix(String userId) =>
      'flexiyo.v2.account.${base64UrlEncode(utf8.encode(userId))}';

  String _identityPrivateKey(String userId) =>
      '${_accountPrefix(userId)}.identity.private';
  String _identityPublicKey(String userId) =>
      '${_accountPrefix(userId)}.identity.public';
  String _deviceIdKey(String userId) => '${_accountPrefix(userId)}.device_id';
  String _chatKeyName(String userId, String chatId, int epoch) =>
      '${_accountPrefix(userId)}.ck.$chatId.$epoch';
  String _feedKeyName(
    String userId,
    String profileId,
    String scope,
    int epoch,
  ) =>
      '${_accountPrefix(userId)}.feed_fk.$profileId.$scope.$epoch';
  String _feedEpochName(String userId, String profileId, String scope) =>
      '${_accountPrefix(userId)}.feed_fk_epoch.$profileId.$scope';

  Future<String> getOrCreateInstallationId() async {
    final existing = await _storage.readString(_installationKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final created = _uuid.v4();
    await _storage.saveString(_installationKey, created);
    return created;
  }

  Future<void> saveIdentityKeyPair({
    required String userId,
    required Uint8List privateSeed,
    required Uint8List publicKey,
  }) async {
    if (privateSeed.length != 32 || publicKey.length != 32) {
      throw ArgumentError('X25519 identity keys must be 32 bytes');
    }
    await _storage.saveString(
        _identityPrivateKey(userId), base64Encode(privateSeed));
    await _storage.saveString(
        _identityPublicKey(userId), base64Encode(publicKey));
  }

  Future<Uint8List?> readIdentityPrivateSeed(String userId) async {
    final value = await _storage.readString(_identityPrivateKey(userId));
    if (value == null) return null;
    try {
      final key = Uint8List.fromList(base64Decode(value));
      return key.length == 32 ? key : null;
    } on FormatException {
      return null;
    }
  }

  Future<String?> readIdentityPublicKey(String userId) =>
      _storage.readString(_identityPublicKey(userId));

  Future<void> saveDeviceId(String userId, int deviceId) async {
    await _storage.saveString(_deviceIdKey(userId), deviceId.toString());
    await _storage.saveString(_sessionIdKey, deviceId.toString());
  }

  Future<void> clearDeviceId(String userId) async {
    await _storage.deleteString(_deviceIdKey(userId));
    await _storage.deleteString(_sessionIdKey);
  }

  Future<int?> readDeviceId(String userId) async {
    final value = await _storage.readString(_sessionIdKey) ??
        await _storage.readString(_deviceIdKey(userId));
    return value == null ? null : int.tryParse(value);
  }

  Future<void> saveChatKey({
    required String userId,
    required String chatId,
    required int epoch,
    required Uint8List key,
  }) async {
    if (key.length != 32) throw ArgumentError('Chat keys must be 32 bytes');
    await _storage.saveString(
      _chatKeyName(userId, chatId, epoch),
      base64Encode(key),
    );
  }

  Future<Uint8List?> readChatKey({
    required String userId,
    required String chatId,
    required int epoch,
  }) async {
    final value = await _storage.readString(
      _chatKeyName(userId, chatId, epoch),
    );
    if (value == null) return null;
    try {
      final key = Uint8List.fromList(base64Decode(value));
      return key.length == 32 ? key : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> saveFeedKey({
    required String userId,
    required String profileId,
    required String scope,
    required int epoch,
    required Uint8List key,
  }) async {
    if (key.length != 32) {
      throw ArgumentError('Feed keys must be 32 bytes');
    }
    await _storage.saveString(
      _feedKeyName(userId, profileId, scope, epoch),
      base64Encode(key),
    );
    await _storage.saveString(
      _feedEpochName(userId, profileId, scope),
      epoch.toString(),
    );
  }

  Future<Uint8List?> readFeedKey({
    required String userId,
    required String profileId,
    required String scope,
    required int epoch,
  }) async {
    final value = await _storage.readString(
      _feedKeyName(userId, profileId, scope, epoch),
    );
    if (value == null) return null;
    try {
      final key = Uint8List.fromList(base64Decode(value));
      return key.length == 32 ? key : null;
    } on FormatException {
      return null;
    }
  }

  Future<int> readLatestFeedEpoch({
    required String userId,
    required String profileId,
    required String scope,
  }) async {
    final raw = await _storage.readString(
      _feedEpochName(userId, profileId, scope),
    );
    return raw == null ? 0 : (int.tryParse(raw) ?? 0);
  }
}
