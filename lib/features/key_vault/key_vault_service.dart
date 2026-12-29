import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/storage/secure_keys.dart';

class KeyVaultService {
  KeyVaultService(this._secureKeys);

  static const String masterKeyStorageKey = 'flexiyo.vault.mk';

  static String _mkKey(String? userId) =>
      (userId != null && userId.isNotEmpty) ? 'flexiyo.vault.mk.$userId' : masterKeyStorageKey;
  static String _passphraseKey(String userId) => 'flexiyo.vault.passphrase.$userId';
  static String _versionKey(String userId) => 'flexiyo.vault.version.$userId';
  static String _staleKey(String userId) => 'flexiyo.vault.stale.$userId';

  final SecureKeys _secureKeys;

  Future<Dio> _dio() async {
    final token = await _secureKeys.getJwt();
    final profileId = await _secureKeys.getActiveProfileId();
    return Dio(
      BaseOptions(
        baseUrl: AppConstants.apiBaseUrl,
        headers: {
          if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
          if (profileId != null && profileId.isNotEmpty) 'X-Profile-Id': profileId,
          'Content-Type': 'application/json',
        },
      ),
    );
  }

  Future<void> storeMasterKey(Uint8List masterKey, {String? userId}) async {
    final encoded = KeyVaultCrypto.encodeBase64UrlNoPad(masterKey);
    await _secureKeys.saveString(_mkKey(userId), encoded);
    await _secureKeys.saveString(masterKeyStorageKey, encoded);
  }

  Future<Uint8List?> readMasterKey({String? userId}) async {
    final raw = await _secureKeys.readString(_mkKey(userId)) ??
        await _secureKeys.readString(masterKeyStorageKey);
    if (raw == null || raw.isEmpty) return null;
    return KeyVaultCrypto.decodeBase64Url(raw);
  }

  Future<void> storePassphraseCache({
    required String userId,
    required String mnemonic,
    required int vaultVersion,
  }) async {
    await _secureKeys.saveString(_passphraseKey(userId), mnemonic);
    await _secureKeys.saveString(_versionKey(userId), vaultVersion.toString());
    await _secureKeys.saveString(_staleKey(userId), '0');
  }

  Future<String?> readCachedPassphrase(String userId) async {
    return _secureKeys.readString(_passphraseKey(userId));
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

  Future<void> clearLocalMasterKey({String? userId}) async {
    await _secureKeys.deleteString(masterKeyStorageKey);
    if (userId != null && userId.isNotEmpty) {
      await _secureKeys.deleteString(_mkKey(userId));
      await _secureKeys.deleteString(_passphraseKey(userId));
      await _secureKeys.deleteString(_versionKey(userId));
      await _secureKeys.deleteString(_staleKey(userId));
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

  Future<Map<String, dynamic>> initializeVault({
    required EncryptedVaultBlob blob,
    List<Map<String, dynamic>> wrappedKeys = const [],
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/initialize',
      data: {
        ...blob.toJson(),
        'wrappedKeys': wrappedKeys,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> sendVaultOtp(String purpose) async {
    final dio = await _dio();
    final res = await dio.post('/api/v1/vault/otp/send', data: {'purpose': purpose});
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
        if (vaultOtpToken != null) 'vaultOtpToken': vaultOtpToken,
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

  Future<Map<String, dynamic>> disableRecovery({
    required String vaultOtpToken,
  }) async {
    final dio = await _dio();
    final res = await dio.delete(
      '/api/v1/vault/recovery',
      data: {
        'vaultOtpToken': vaultOtpToken,
        'acknowledgedStrictE2ee': true,
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<void> upsertWrappedKeys(List<Map<String, dynamic>> keys) async {
    final dio = await _dio();
    await dio.put('/api/v1/vault/wrapped-keys', data: {'keys': keys});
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
    required int expectedVersion,
    required String vaultOtpToken,
    required EncryptedVaultBlob blob,
  }) async {
    final dio = await _dio();
    final res = await dio.put(
      '/api/v1/vault/passphrase',
      data: {
        'expectedVersion': expectedVersion,
        'vaultOtpToken': vaultOtpToken,
        ...blob.toJson(),
      },
    );
    return res.data as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> resetVault({
    required String vaultOtpToken,
    required EncryptedVaultBlob blob,
  }) async {
    final dio = await _dio();
    final res = await dio.post(
      '/api/v1/vault/reset',
      data: {
        'vaultOtpToken': vaultOtpToken,
        'acknowledgedDataLoss': true,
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
