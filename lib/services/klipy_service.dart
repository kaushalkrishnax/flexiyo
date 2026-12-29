import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flutter/foundation.dart';

// KLIPY GIF and sticker client with zero ad units or OpenRTB device metadata.
sealed class KlipyGridItem {
  const KlipyGridItem();
}

class KlipyGif extends KlipyGridItem {
  const KlipyGif({
    required this.slug,
    required this.url,
    required this.previewUrl,
    this.width,
    this.height,
    this.title,
    this.isSticker = false,
  });

  static const String messagePrefix = 'FYGIF:';

  final String slug;
  final String url;
  final String previewUrl;
  final double? width;
  final double? height;
  final String? title;
  final bool isSticker;

  String get previewLabel => isSticker ? 'Sent a sticker' : 'Sent a GIF';

  String toMessagePayload() => '$messagePrefix${jsonEncode({
            'slug': slug,
            'url': url,
            'previewUrl': previewUrl,
            if (width != null) 'width': width,
            if (height != null) 'height': height,
            if (title != null && title!.isNotEmpty) 'title': title,
            if (isSticker) 'isSticker': true,
          })}';

  static KlipyGif? tryParsePayload(String? text) {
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
      final url = decoded['url'] as String?;
      if (url == null || url.isEmpty) return null;
      final looksLikeKlipy = decoded.containsKey('slug') ||
          decoded.containsKey('previewUrl') ||
          decoded.containsKey('isSticker') ||
          trimmed.startsWith(messagePrefix);
      if (!looksLikeKlipy) return null;
      final type = decoded['type']?.toString().toLowerCase();
      return KlipyGif(
        slug: decoded['slug']?.toString() ?? '',
        url: url,
        previewUrl: decoded['previewUrl']?.toString() ?? url,
        width: (decoded['width'] as num?)?.toDouble(),
        height: (decoded['height'] as num?)?.toDouble(),
        title: decoded['title']?.toString(),
        isSticker: decoded['isSticker'] == true || type == 'sticker',
      );
    } catch (_) {
      return null;
    }
  }
}

class KlipyService {
  KlipyService({Dio? dio, String? apiKey})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://api.klipy.com/api/v1',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
            )),
        _apiKey = apiKey ?? AppConstants.klipyApiKey;

  final Dio _dio;
  final String _apiKey;

  bool get isConfigured => _apiKey.trim().isNotEmpty;

  static String customerIdForUser(String userId) =>
      sha256.convert(utf8.encode(userId)).toString();

  static String? _resolvedLocale() {
    final platformLocale = PlatformDispatcher.instance.locale;
    final country = platformLocale.countryCode?.toLowerCase();
    final value = (country != null && country.isNotEmpty)
        ? country
        : platformLocale.languageCode.toLowerCase();
    final trimmed = value.trim();
    return trimmed.isNotEmpty ? trimmed : null;
  }

  @visibleForTesting
  static Map<String, dynamic> buildQueryParameters({
    required String userId,
    int page = 1,
    int perPage = 50,
    String? query,
    String? locale,
  }) {
    final params = <String, dynamic>{
      'page': page,
      'per_page': perPage,
      'customer_id': customerIdForUser(userId),
      'content_filter': 'high',
    };
    if (query != null) {
      params['q'] = query;
    }
    final resolvedLocale = (locale ?? _resolvedLocale())?.trim();
    if (resolvedLocale != null && resolvedLocale.isNotEmpty) {
      params['locale'] = resolvedLocale;
    }
    return params;
  }

  Future<List<KlipyGif>> fetchTrending({
    required String userId,
    int page = 1,
    int perPage = 50,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/gifs/trending',
      queryParameters: buildQueryParameters(
        userId: userId,
        page: page,
        perPage: perPage,
      ),
    );
    return parseItems(resp.data);
  }

  Future<List<KlipyGif>> search({
    required String userId,
    required String query,
    int page = 1,
    int perPage = 50,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/gifs/search',
      queryParameters: buildQueryParameters(
        userId: userId,
        page: page,
        perPage: perPage,
        query: query,
      ),
    );
    return parseItems(resp.data);
  }

  Future<List<KlipyGif>> fetchRecent({
    required String userId,
    int page = 1,
    int perPage = 50,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final cid = customerIdForUser(userId);
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/gifs/recent/$cid',
      queryParameters: buildQueryParameters(
        userId: userId,
        page: page,
        perPage: perPage,
      ),
    );
    return parseItems(resp.data);
  }

  Future<void> trackShare({
    required String userId,
    required String slug,
    String? query,
    bool isSticker = false,
  }) async {
    if (!isConfigured || slug.isEmpty) return;
    final segment = isSticker ? 'stickers' : 'gifs';
    try {
      await _dio.post<dynamic>(
        '/$_apiKey/$segment/share/$slug',
        data: {
          'customer_id': customerIdForUser(userId),
          if (query != null && query.trim().isNotEmpty) 'q': query.trim(),
        },
      );
    } catch (_) {
      // Share trigger is best effort telemetry; never block sending.
    }
  }

  Future<List<KlipyGif>> fetchTrendingStickers({
    required String userId,
    int page = 1,
    int perPage = 50,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/stickers/trending',
      queryParameters: buildQueryParameters(
        userId: userId,
        page: page,
        perPage: perPage,
      ),
    );
    return parseItems(resp.data, isSticker: true);
  }

  Future<List<KlipyGif>> searchStickers({
    required String userId,
    required String query,
    int page = 1,
    int perPage = 50,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/stickers/search',
      queryParameters: buildQueryParameters(
        userId: userId,
        page: page,
        perPage: perPage,
        query: query,
      ),
    );
    return parseItems(resp.data, isSticker: true);
  }

  Future<List<KlipyGif>> fetchRecentStickers({
    required String userId,
    int page = 1,
    int perPage = 50,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final cid = customerIdForUser(userId);
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/stickers/recent/$cid',
      queryParameters: buildQueryParameters(
        userId: userId,
        page: page,
        perPage: perPage,
      ),
    );
    return parseItems(resp.data, isSticker: true);
  }

  static Map<String, dynamic>? _pickMediaVariant(Map<String, dynamic>? tier) {
    if (tier == null) return null;
    for (final fmt in const ['webp', 'gif', 'png']) {
      final entry = tier[fmt];
      if (entry is Map<String, dynamic>) return entry;
    }
    return null;
  }

  @visibleForTesting
  static List<KlipyGif> parseItems(
    Map<String, dynamic>? root, {
    bool isSticker = false,
  }) {
    if (root == null) return const [];
    final dataObj = root['data'];
    final rawList = dataObj is Map<String, dynamic>
        ? (dataObj['data'] as List<dynamic>? ?? const [])
        : (dataObj is List<dynamic> ? dataObj : const []);

    final out = <KlipyGif>[];
    for (final item in rawList) {
      if (item is! Map) continue;
      final type = item['type']?.toString().toLowerCase();
      if (type == 'ad') continue;

      final slug = item['slug']?.toString() ?? item['id']?.toString() ?? '';
      final files = item['file'] as Map<String, dynamic>?;
      final hd = files?['hd'] as Map<String, dynamic>?;
      final md = files?['md'] as Map<String, dynamic>?;
      final sm = files?['sm'] as Map<String, dynamic>?;
      final gifInfo = _pickMediaVariant(md) ??
          _pickMediaVariant(hd) ??
          _pickMediaVariant(sm);
      final previewInfo = _pickMediaVariant(sm) ?? gifInfo;
      final url = gifInfo?['url']?.toString() ?? item['url']?.toString();
      if (url == null || url.isEmpty) continue;
      final previewUrl = previewInfo?['url']?.toString() ?? url;
      out.add(KlipyGif(
        slug: slug,
        url: url,
        previewUrl: previewUrl,
        width: (gifInfo?['width'] as num?)?.toDouble(),
        height: (gifInfo?['height'] as num?)?.toDouble(),
        title: item['title']?.toString(),
        isSticker: isSticker || type == 'sticker',
      ));
    }
    return out;
  }
}
