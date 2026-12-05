import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/storage/secure_keys.dart';

class StickerCutoutRef {
  const StickerCutoutRef({
    required this.id,
    required this.title,
    required this.url,
  });

  static const String messagePrefix = 'FYSTK:';

  final String id;
  final String title;
  final String url;

  String toMessagePayload() => '$messagePrefix${jsonEncode({
        'id': id,
        'title': title,
        'url': url,
      })}';

  static StickerCutoutRef? tryParsePayload(String? text) {
    if (text == null) return null;
    final trimmed = text.trim();
    final String jsonPart;
    if (trimmed.startsWith(messagePrefix)) {
      jsonPart = trimmed.substring(messagePrefix.length);
    } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      jsonPart = trimmed;
    } else {
      return null;
    }
    try {
      final decoded = jsonDecode(jsonPart);
      if (decoded is! Map<String, dynamic>) return null;
      final url = (decoded['url'] ?? decoded['cutout_url']) as String?;
      if (url == null || url.isEmpty) return null;
      final looksLikeCutout = trimmed.startsWith(messagePrefix) ||
          decoded.containsKey('cutout_url') ||
          (decoded.containsKey('id') &&
              decoded.containsKey('title') &&
              !decoded.containsKey('slug'));
      if (!looksLikeCutout) return null;
      return StickerCutoutRef(
        id: decoded['id']?.toString() ?? '',
        title: decoded['title']?.toString() ?? 'Custom sticker',
        url: url,
      );
    } catch (_) {
      return null;
    }
  }
}

class StickerCutoutUploadResult {
  const StickerCutoutUploadResult({
    required this.ref,
    required this.remainingToday,
  });

  final StickerCutoutRef ref;
  final int remainingToday;
}

class StickerCutoutService {
  StickerCutoutService._();

  static final StickerCutoutService instance = StickerCutoutService._();

  final Dio _dio = Dio(
    BaseOptions(
      baseUrl: AppConstants.apiBaseUrl,
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 30),
    ),
  );

  Future<StickerCutoutUploadResult> uploadCutout(Uint8List pngBytes) async {
    final jwt = await SecureKeys.instance.getJwt();
    if (jwt == null || jwt.isEmpty) {
      throw StateError('Authentication required');
    }
    try {
      final resp = await _dio.post<Map<String, dynamic>>(
        '/api/stickers/cutouts',
        data: Stream.fromIterable([pngBytes]),
        options: Options(
          headers: {
            'Authorization': 'Bearer $jwt',
            'Content-Type': 'image/png',
            'Content-Length': pngBytes.length,
          },
        ),
      );
      final data = resp.data ?? const <String, dynamic>{};
      final id = data['id']?.toString() ?? '';
      final title = data['title']?.toString() ?? 'Custom sticker';
      final url = data['cutout_url']?.toString() ?? '';
      if (url.isEmpty) {
        throw StateError('Missing cutout_url from server');
      }
      final remaining = (data['remaining_today'] as num?)?.toInt() ?? 0;
      return StickerCutoutUploadResult(
        ref: StickerCutoutRef(id: id, title: title, url: url),
        remainingToday: remaining,
      );
    } on DioException catch (e) {
      final serverMsg = (e.response?.data is Map)
          ? (e.response!.data as Map)['error']?.toString()
          : null;
      throw StateError(serverMsg ?? e.message ?? 'Cutout upload failed');
    }
  }

  Future<Uint8List> downloadStickerPng(String url) async {
    final resp = await _dio.get<List<int>>(
      url,
      options: Options(responseType: ResponseType.bytes),
    );
    return Uint8List.fromList(resp.data ?? const []);
  }
}
