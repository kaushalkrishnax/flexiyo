import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/storage/secure_keys.dart';

class P2pStateApi {
  P2pStateApi({Dio? dio})
      : _dio = dio ??
            Dio(
              BaseOptions(
                baseUrl: AppConstants.apiBaseUrl,
                connectTimeout: const Duration(seconds: 10),
                receiveTimeout: const Duration(seconds: 10),
              ),
            );

  final Dio _dio;

  Future<bool> updateMilestone({
    required String messageId,
    required String transferId,
    required String status,
    int? bytesTransferred,
    String? sha256,
    String? reason,
  }) async {
    final token = await SecureKeys.instance.getJwt();
    if (token == null || token.isEmpty) return false;
    final meta = <String, dynamic>{};
    if (bytesTransferred != null) meta['bytesTransferred'] = bytesTransferred;
    if (sha256 != null && sha256.isNotEmpty) meta['sha256'] = sha256;
    if (reason != null && reason.isNotEmpty) meta['reason'] = reason;

    try {
      final response = await _dio.post<Map<String, dynamic>>(
        '/api/p2p/transfers/$messageId/state',
        data: <String, dynamic>{
          'transferId': transferId,
          'status': status,
          if (meta.isNotEmpty) 'meta': meta,
        },
        options: Options(
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            'Content-Type': 'application/json',
          },
        ),
      );
      return (response.statusCode ?? 0) >= 200 &&
          (response.statusCode ?? 0) < 300;
    } catch (_) {
      return false;
    }
  }
}
