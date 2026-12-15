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

  final Map<String, Future<StickerCutoutUploadResult>> _inFlightUploads = {};

  Future<StickerCutoutUploadResult> uploadCutout(
    Uint8List pngBytes, {
    String? dedupeKey,
  }) {
    final key = dedupeKey ??
        '${pngBytes.length}:${pngBytes.take(64).fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff)}';
    final existing = _inFlightUploads[key];
    if (existing != null) return existing;

    final future = _performUpload(pngBytes).whenComplete(() {
      _inFlightUploads.remove(key);
    });
    _inFlightUploads[key] = future;
    return future;
  }

  Future<StickerCutoutUploadResult> _performUpload(Uint8List pngBytes) async {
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

  Future<List<StickerCutoutRef>> fetchOwnCutouts() async {
    final jwt = await SecureKeys.instance.getJwt();
    if (jwt == null || jwt.isEmpty) return const [];
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '/api/stickers/cutouts',
        options: Options(headers: {'Authorization': 'Bearer $jwt'}),
      );
      return _parseCutoutList(resp.data);
    } catch (_) {
      return const [];
    }
  }

  Future<List<StickerCutoutRef>> fetchCutoutsByIds(List<String> ids) async {
    final unique = ids.map((s) => s.trim()).where((s) => s.isNotEmpty).toSet();
    if (unique.isEmpty) return const [];
    final jwt = await SecureKeys.instance.getJwt();
    if (jwt == null || jwt.isEmpty) return const [];
    try {
      final resp = await _dio.get<Map<String, dynamic>>(
        '/api/stickers/cutouts',
        queryParameters: {'ids': unique.take(30).join(',')},
        options: Options(headers: {'Authorization': 'Bearer $jwt'}),
      );
      return _parseCutoutList(resp.data);
    } catch (_) {
      return const [];
    }
  }

  List<StickerCutoutRef> _parseCutoutList(Map<String, dynamic>? data) {
    final raw = data?['cutouts'];
    if (raw is! List) return const [];
    final out = <StickerCutoutRef>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item);
      final id = map['id']?.toString() ?? '';
      final url = (map['cutout_url'] ?? map['url'])?.toString() ?? '';
      final title = map['title']?.toString() ?? 'Custom sticker';
      if (id.isEmpty || url.isEmpty) continue;
      out.add(StickerCutoutRef(id: id, title: title, url: url));
    }
    return out;
  }
}
