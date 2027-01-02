import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/storage/secure_keys.dart';

class KeyVaultService {
  KeyVaultService(this._secureKeys);

  static const String masterKeyStorageKey = 'flexiyo.vault.mk';

  static String _mkKey(String? userId, {String? vaultId}) {
    if (userId != null && userId.isNotEmpty) {
      if (vaultId != null && vaultId.isNotEmpty) {
        return 'flexiyo.vault.mk.$userId.$vaultId';
      }
      return 'flexiyo.vault.mk.$userId';
    }
    return masterKeyStorageKey;
  }

  static String _passphraseKey(String userId, {String? vaultId}) =>
      (vaultId != null && vaultId.isNotEmpty)
          ? 'flexiyo.vault.passphrase.$userId.$vaultId'
          : 'flexiyo.vault.passphrase.$userId';

  static String _primaryVaultIdKey(String userId) =>
      'flexiyo.vault.primary_id.$userId';
  static String _versionKey(String userId) => 'flexiyo.vault.version.$userId';
  static String _staleKey(String userId) => 'flexiyo.vault.stale.$userId';
  static String _passphraseSavedByUserKey(String userId) =>
      'flexiyo.vault.passphrase_saved_by_user.$userId';

  final SecureKeys _secureKeys;

  Future<Dio> _dio() async {
    final token = await _secureKeys.getJwt();
    final profileId = await _secureKeys.getActiveProfileId();
    return Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        headers: {
          if (token != null && token.isNotEmpty)
            'Authorization': 'Bearer $token',
          if (profileId != null && profileId.isNotEmpty)
            'X-Profile-Id': profileId,
          'Content-Type': 'application/json',
        },
      ),
    );
  }

  Future<void> storePrimaryVaultId(String userId, String vaultId) async {
    await _secureKeys.saveString(_primaryVaultIdKey(userId), vaultId);
  }

  Future<String?> readPrimaryVaultId(String userId) async {
    return _secureKeys.readString(_primaryVaultIdKey(userId));
  }

  Future<void> storeMasterKey(
    Uint8List masterKey, {
    String? userId,
    String? vaultId,
    bool isPrimary = true,
  }) async {
    final encoded = KeyVaultCrypto.encodeBase64UrlNoPad(masterKey);
    if (vaultId != null &&
        vaultId.isNotEmpty &&
        userId != null &&
        userId.isNotEmpty) {
      await _secureKeys.saveString(_mkKey(userId, vaultId: vaultId), encoded);
    }
    if (isPrimary) {
      await _secureKeys.saveString(_mkKey(userId), encoded);
      await _secureKeys.saveString(masterKeyStorageKey, encoded);
      if (vaultId != null &&
          vaultId.isNotEmpty &&
          userId != null &&
          userId.isNotEmpty) {
        await storePrimaryVaultId(userId, vaultId);
      }
    }
  }

  Future<Uint8List?> readMasterKey({String? userId, String? vaultId}) async {
    String? raw;
    if (vaultId != null &&
        vaultId.isNotEmpty &&
        userId != null &&
        userId.isNotEmpty) {
      raw = await _secureKeys.readString(_mkKey(userId, vaultId: vaultId));
      if (raw != null && raw.isNotEmpty) {
        return KeyVaultCrypto.decodeBase64Url(raw);
      }
      final savedPrimary = await readPrimaryVaultId(userId);
      if (savedPrimary != null && savedPrimary != vaultId) {
        return null;
      }
    }
    raw = await _secureKeys.readString(_mkKey(userId)) ??
        await _secureKeys.readString(masterKeyStorageKey);
    if (raw == null || raw.isEmpty) return null;
    return KeyVaultCrypto.decodeBase64Url(raw);
  }

  Future<void> storePassphraseCache({
    required String userId,
    required String mnemonic,
    required int vaultVersion,
    String? vaultId,
    bool isPrimary = true,
  }) async {
    if (vaultId != null && vaultId.isNotEmpty) {
      await _secureKeys.saveString(
          _passphraseKey(userId, vaultId: vaultId), mnemonic);
    }
    if (isPrimary) {
      await _secureKeys.saveString(_passphraseKey(userId), mnemonic);
      await _secureKeys.saveString(
          _versionKey(userId), vaultVersion.toString());
      await _secureKeys.saveString(_staleKey(userId), '0');
      if (vaultId != null && vaultId.isNotEmpty) {
        await storePrimaryVaultId(userId, vaultId);
      }
    }
  }

  Future<String?> readCachedPassphrase(String userId, {String? vaultId}) async {
    if (vaultId != null && vaultId.isNotEmpty) {
      final byId = await _secureKeys
          .readString(_passphraseKey(userId, vaultId: vaultId));
      if (byId != null && byId.isNotEmpty) return byId;
      final savedPrimary = await readPrimaryVaultId(userId);
      if (savedPrimary != null && savedPrimary != vaultId) {
        return null;
      }
    }
    return _secureKeys.readString(_passphraseKey(userId));
  }

  Future<void> deleteVaultCache(
      {required String userId, required String vaultId}) async {
    await _secureKeys.deleteString(_mkKey(userId, vaultId: vaultId));
    await _secureKeys.deleteString(_passphraseKey(userId, vaultId: vaultId));
  }

  Future<int?> readLocalVaultVersion(String userId) async {
    final raw = await _secureKeys.readString(_versionKey(userId));
    return raw == null ? null : int.tryParse(raw);
  }

  Future<bool> isPassphraseCacheStale(String userId) async {
    final raw = await _secureKeys.readString(_staleKey(userId));
    return raw == '1';
  }

  Future<void> markPassphraseCacheStale(String userId) async {
    await _secureKeys.deleteString(_passphraseKey(userId));
    await _secureKeys.saveString(_staleKey(userId), '1');
  }

  Future<bool?> readPassphraseSavedByUser(String userId) async {
    final raw = await _secureKeys.readString(_passphraseSavedByUserKey(userId));
    if (raw == '1') return true;
    if (raw == '0') return false;
    return null;
  }

  Future<void> setPassphraseSavedByUser(String userId, bool saved) async {
    await _secureKeys.saveString(
      _passphraseSavedByUserKey(userId),
      saved ? '1' : '0',
    );
  }

  Future<void> clearLocalMasterKey({String? userId}) =>
      clearLocalMasterKeyIn(_secureKeys, userId: userId);

  static Future<void> clearLocalMasterKeyIn(
    SecureKeyValueStore store, {
    String? userId,
  }) async {
    await store.deleteString(masterKeyStorageKey);
    if (userId != null && userId.isNotEmpty) {
      await store.deleteString(_mkKey(userId));
      await store.deleteString(_passphraseKey(userId));
      await store.deleteString(_primaryVaultIdKey(userId));
      await store.deleteString(_versionKey(userId));
      await store.deleteString(_staleKey(userId));
      await store.deleteString(_passphraseSavedByUserKey(userId));
      await store.deleteByPrefix('flexiyo.vault.mk.$userId.');
      await store.deleteByPrefix('flexiyo.vault.passphrase.$userId.');
      await store.deleteByPrefix('flexiyo.vault.$userId.');
    }
  }

  Future<bool> verifyAccountPassword(String password) async {
    final dio = await _dio();
    try {
      final res = await dio.post(
        '/api/v1/auth/verify-password',
        data: {'password': password},
      );
      final map = res.data as Map<String, dynamic>;
      return map['verified'] == true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) return false;
      rethrow;
    }
  }

  Future<Map<String, dynamic>?> getVault() async {
    final dio = await _dio();
    try {
      final res = await dio.get('/api/v1/vault');
      return res.data as Map<String, dynamic>;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> listVaults() async {
    final dio = await _dio();
    final res = await dio.get('/api/v1/vault/list');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> deleteOlderVault({
    required String vaultId,
  }) async {
    final dio = await _dio();
    final res = await dio.delete('/api/v1/vault/$vaultId');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> initializeVault({
    required EncryptedVaultBlob blob,
    List<Map<String, dynamic>> wrappedKeys = const [],
    String? identityPublicKey,
    String? privateKeyEnvelope,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/initialize',
      data: {
        ...blob.toJson(),
        'wrappedKeys': wrappedKeys,
        if (identityPublicKey != null) 'identityPublicKey': identityPublicKey,
        if (privateKeyEnvelope != null)
          'privateKeyEnvelope': privateKeyEnvelope,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<List<String>> unlockVaultForSession(String vaultId) async {
    final dio = await _dio();
    final res = await dio.post('/api/v1/vault/$vaultId/unlock');
    final map = res.data as Map<String, dynamic>;
    final list = (map['unlockedVaultIds'] as List<dynamic>? ?? const []);
    return list.map((e) => e.toString()).toList();
  }

  Future<Map<String, dynamic>> sendVaultOtp(
    String purpose, {
    String? emailTarget,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/otp/send',
      data: {
        'purpose': purpose,
        if (emailTarget != null && emailTarget.isNotEmpty)
          'emailTarget': emailTarget,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<String> verifyVaultOtp({
    required String purpose,
    required String code,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/otp/verify',
      data: {'purpose': purpose, 'code': code.trim()},
    );
    final map = res.data as Map<String, dynamic>;
    return map['vaultOtpToken'] as String;
  }

  Future<List<Map<String, dynamic>>> listOtherDevices() async {
    final dio = await _dio();
    final res = await dio.get('/api/v1/vault/other-devices');
    final map = res.data as Map<String, dynamic>;
    final list = (map['devices'] as List<dynamic>? ?? const []);
    return list.cast<Map<String, dynamic>>();
  }

  Future<Map<String, dynamic>> prepareRecovery({
    String? vaultOtpToken,
    String? password,
    bool isFreshInit = false,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/recovery/prepare',
      data: {
        'vaultOtpToken': vaultOtpToken,
        if (password != null) 'password': password,
        if (isFreshInit) 'isFreshInit': true,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> commitRecovery({
    required String pepperTicket,
    required EncryptedRecoveryBlob recoveryBlob,
    String? vaultOtpToken,
    String? password,
    bool isFreshInit = false,
  }) async {
    final dio = await _dio();
    final res = await dio.put(
      '/api/v1/vault/recovery',
      data: {
        'pepperTicket': pepperTicket,
        if (vaultOtpToken != null) 'vaultOtpToken': vaultOtpToken,
        if (password != null) 'password': password,
        if (isFreshInit) 'isFreshInit': true,
        ...recoveryBlob.toJson(),
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> unlockRecovery({
    required String vaultOtpToken,
    required String password,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/recovery/unlock',
      data: {
        'vaultOtpToken': vaultOtpToken,
        'password': password,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> recoverPassphrase({
    required String recoveryTicket,
    required int expectedVersion,
    required EncryptedVaultBlob blob,
  }) async {
    final dio = await _dio();
    final res = await dio.put(
      '/api/v1/vault/recovery/passphrase',
      data: {
        'recoveryTicket': recoveryTicket,
        'expectedVersion': expectedVersion,
        ...blob.toJson(),
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<void> upsertWrappedKeys(List<Map<String, dynamic>> keys) async {
    final dio = await _dio();
    await dio.put('/api/v1/vault/wrapped-keys', data: {'keys': keys});
  }

  Future<Map<String, dynamic>> getIdentityKey(String vaultId) async {
    final dio = await _dio();
    final res = await dio.get('/api/v1/vault/identity/$vaultId');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> createIdentityKey({
    required String vaultId,
    required String identityPublicKey,
    required String privateKeyEnvelope,
  }) async {
    final dio = await _dio();
    final res = await dio.put(
      '/api/v1/vault/identity',
      data: {
        'vaultId': vaultId,
        'identityPublicKey': identityPublicKey,
        'privateKeyEnvelope': privateKeyEnvelope,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> listWrappedKeys({
    String? cursor,
    int limit = 100,
    String? scopeType,
  }) async {
    final dio = await _dio();
    final res = await dio.get(
      '/api/v1/vault/wrapped-keys',
      queryParameters: {
        if (cursor != null) 'cursor': cursor,
        'limit': limit,
        if (scopeType != null) 'scopeType': scopeType,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> changePassphrase({
    String? vaultId,
    required int expectedVersion,
    String? vaultOtpToken,
    required EncryptedVaultBlob blob,
  }) async {
    final dio = await _dio();
    final res = await dio.put(
      '/api/v1/vault/passphrase',
      data: {
        if (vaultId != null && vaultId.isNotEmpty) 'vaultId': vaultId,
        'expectedVersion': expectedVersion,
        'vaultOtpToken': vaultOtpToken,
        ...blob.toJson(),
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> resetVault({
    String? vaultOtpToken,
    required EncryptedVaultBlob blob,
    required String identityPublicKey,
    required String privateKeyEnvelope,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/reset',
      data: {
        if (vaultOtpToken != null) 'vaultOtpToken': vaultOtpToken,
        'acknowledgedDataLoss': true,
        'identityPublicKey': identityPublicKey,
        'privateKeyEnvelope': privateKeyEnvelope,
        ...blob.toJson(),
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> requestExport() async {
    final dio = await _dio();
    final res = await dio.post('/api/v1/exports');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> getCurrentExport() async {
    final dio = await _dio();
    final res = await dio.get('/api/v1/exports/current');
    final map = res.data as Map<String, dynamic>;
    return map['export'] as Map<String, dynamic>?;
  }

  Future<Map<String, dynamic>> scheduleAccountReset({
    required bool includeExport,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/account/reset',
      data: {'includeExport': includeExport},
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> cancelAccountReset() async {
    final dio = await _dio();
    final res = await dio.post('/api/v1/account/reset/cancel');
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>?> getAccountResetStatus() async {
    final dio = await _dio();
    final res = await dio.get('/api/v1/account/reset/status');
    final map = res.data as Map<String, dynamic>;
    return map['reset'] as Map<String, dynamic>?;
  }
}
