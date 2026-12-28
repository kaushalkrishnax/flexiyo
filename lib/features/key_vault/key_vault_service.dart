import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/features/key_vault/key_vault_crypto.dart';
import 'package:flexiyo/storage/secure_keys.dart';

class KeyVaultService {
  KeyVaultService(this._secureKeys);

  static const String masterKeyStorageKey = 'flexiyo.vault.mk';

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

  Future<void> storeMasterKey(Uint8List masterKey) async {
    await _secureKeys.saveString(
      masterKeyStorageKey,
      KeyVaultCrypto.encodeBase64UrlNoPad(masterKey),
    );
  }

  Future<Uint8List?> readMasterKey() async {
    final raw = await _secureKeys.readString(masterKeyStorageKey);
    if (raw == null || raw.isEmpty) return null;
    return KeyVaultCrypto.decodeBase64Url(raw);
  }

  Future<void> clearLocalMasterKey() async {
    await _secureKeys.deleteString(masterKeyStorageKey);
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
    required EncryptedVaultBlob blob,
  }) async {
    final dio = await _dio();
    final res = await dio.put(
      '/api/v1/vault/passphrase',
      data: {
        'expectedVersion': expectedVersion,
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
