import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flutter/foundation.dart';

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

  String toMessagePayload() => '$messagePrefix${jsonEncode({
            'slug': slug,
            'url': url,
            'previewUrl': previewUrl,
            if (width != null) 'width': width,
            if (height != null) 'height': height,
            if (title != null) 'title': title,
            if (isSticker) 'isSticker': true,
          })}';

  String get previewLabel => isSticker ? 'Sent a sticker' : 'Sent a GIF';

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
      // Distinguish Klipy payloads from unrelated JSON objects
      final looksLikeKlipy = decoded.containsKey('slug') ||
          decoded.containsKey('previewUrl') ||
          decoded.containsKey('isSticker') ||
          trimmed.startsWith(messagePrefix);
      if (!looksLikeKlipy) return null;
      final type = decoded['type']?.toString().toLowerCase();
      return KlipyGif(
        slug: decoded['slug'] as String? ?? '',
        url: url,
        previewUrl: (decoded['previewUrl'] as String?) ?? url,
        width: (decoded['width'] as num?)?.toDouble(),
        height: (decoded['height'] as num?)?.toDouble(),
        title: decoded['title'] as String?,
        isSticker: decoded['isSticker'] == true || type == 'sticker',
      );
    } catch (_) {
      return null;
    }
  }
}

class KlipyAd extends KlipyGridItem {
  const KlipyAd({
    required this.html,
    this.width,
    this.height,
  });

  final String html;
  final double? width;
  final double? height;
}

class KlipyService {
  KlipyService({Dio? dio, String? apiKey})
      : _dio = dio ??
            Dio(BaseOptions(
              baseUrl: 'https://api.klipy.com/api/v1',
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 15),
              headers: _defaultHeaders(),
            )),
        _apiKey = apiKey ?? AppConstants.klipyApiKey;

  static Map<String, dynamic>? _defaultHeaders() {
    if (kIsWeb) return null;
    final ua = switch (defaultTargetPlatform) {
      TargetPlatform.android =>
        'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
      TargetPlatform.iOS =>
        'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1',
      _ =>
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36',
    };
    return {'User-Agent': ua};
  }

  final Dio _dio;
  final String _apiKey;

  bool get isConfigured => _apiKey.trim().isNotEmpty;

  static String customerIdForUser(String userId) =>
      sha256.convert(utf8.encode(userId)).toString();

  Map<String, dynamic> _adParams({
    int adMinWidth = 140,
    int adMaxWidth = 260,
    int adMinHeight = 100,
    int adMaxHeight = 200,
  }) {
    final lang = PlatformDispatcher.instance.locale.languageCode;
    final deviceType = !kIsWeb &&
            (defaultTargetPlatform == TargetPlatform.android ||
                defaultTargetPlatform == TargetPlatform.iOS)
        ? 'mobile'
        : 'desktop';
    return {
      'ad-min-width': adMinWidth,
      'ad-max-width': adMaxWidth,
      'ad-min-height': adMinHeight,
      'ad-max-height': adMaxHeight,
      if (lang.isNotEmpty) 'ad-language': lang,
      'ad-device-type': deviceType,
    };
  }

  Future<List<KlipyGridItem>> fetchTrending({
    required String userId,
    int perPage = 24,
    int adMinWidth = 140,
    int adMaxWidth = 260,
    int adMinHeight = 100,
    int adMaxHeight = 200,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/gifs/trending',
      queryParameters: {
        'customer_id': customerIdForUser(userId),
        'per_page': perPage,
        ..._adParams(
          adMinWidth: adMinWidth,
          adMaxWidth: adMaxWidth,
          adMinHeight: adMinHeight,
          adMaxHeight: adMaxHeight,
        ),
      },
    );
    return parseItems(resp.data);
  }

  Future<List<KlipyGridItem>> search({
    required String userId,
    required String query,
    int perPage = 24,
    int adMinWidth = 140,
    int adMaxWidth = 260,
    int adMinHeight = 100,
    int adMaxHeight = 200,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/gifs/search',
      queryParameters: {
        'q': query,
        'customer_id': customerIdForUser(userId),
        'per_page': perPage,
        ..._adParams(
          adMinWidth: adMinWidth,
          adMaxWidth: adMaxWidth,
          adMinHeight: adMinHeight,
          adMaxHeight: adMaxHeight,
        ),
      },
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

  Future<List<KlipyGridItem>> fetchTrendingStickers({
    required String userId,
    int perPage = 24,
    int adMinWidth = 140,
    int adMaxWidth = 260,
    int adMinHeight = 100,
    int adMaxHeight = 200,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/stickers/trending',
      queryParameters: {
        'customer_id': customerIdForUser(userId),
        'per_page': perPage,
        ..._adParams(
          adMinWidth: adMinWidth,
          adMaxWidth: adMaxWidth,
          adMinHeight: adMinHeight,
          adMaxHeight: adMaxHeight,
        ),
      },
    );
    return parseItems(resp.data, isSticker: true);
  }

  Future<List<KlipyGridItem>> searchStickers({
    required String userId,
    required String query,
    int perPage = 24,
    int adMinWidth = 140,
    int adMaxWidth = 260,
    int adMinHeight = 100,
    int adMaxHeight = 200,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final resp = await _dio.get<Map<String, dynamic>>(
      '/$_apiKey/stickers/search',
      queryParameters: {
        'q': query,
        'customer_id': customerIdForUser(userId),
        'per_page': perPage,
        ..._adParams(
          adMinWidth: adMinWidth,
          adMaxWidth: adMaxWidth,
          adMinHeight: adMinHeight,
          adMaxHeight: adMaxHeight,
        ),
      },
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
  static List<KlipyGridItem> parseItems(
    Map<String, dynamic>? root, {
    bool isSticker = false,
    bool allowAds = true,
  }) {
    if (root == null) return const [];
    final dataObj = root['data'];
    final rawList = dataObj is Map<String, dynamic>
        ? (dataObj['data'] as List<dynamic>? ?? const [])
        : (dataObj is List<dynamic> ? dataObj : const []);

    final out = <KlipyGridItem>[];
    for (final item in rawList) {
      if (item is! Map<String, dynamic>) continue;
      final type = item['type']?.toString().toLowerCase();
      if (type == 'ad') {
        if (!allowAds) continue;
        final adObj = item['ad'] is Map ? item['ad'] as Map : null;
        final html = (item['content'] ??
                item['html'] ??
                item['html_snippet'] ??
                item['ad_html'] ??
                adObj?['content'] ??
                adObj?['html'] ??
                adObj?['html_snippet'])
            ?.toString();
        if (html != null && html.trim().isNotEmpty) {
          out.add(KlipyAd(
            html: html,
            width: (item['width'] as num?)?.toDouble(),
            height: (item['height'] as num?)?.toDouble(),
          ));
        }
        continue;
      }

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
