import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:device_info_plus/device_info_plus.dart';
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
  KlipyAd({
    required this.htmlContent,
    int? width,
    int? height,
    String? cacheKey,
  })  : width = (width != null && width > 0) ? width : 300,
        height = (height != null && height > 0) ? height : 250,
        cacheKey = (cacheKey != null && cacheKey.isNotEmpty)
            ? cacheKey
            : deriveCacheKey(htmlContent);

  final int width;
  final int height;
  final String htmlContent;
  final String cacheKey;

  String get html => htmlContent;

  static final RegExp _pubApiIdAfterClass = RegExp(
    r'''class\s*=\s*["'][^"']*PubAPIAd[^"']*["'][^>]*\bid\s*=\s*["']([^"']+)["']''',
    caseSensitive: false,
  );
  static final RegExp _pubApiIdBeforeClass = RegExp(
    r'''\bid\s*=\s*["']([^"']+)["'][^>]*class\s*=\s*["'][^"']*PubAPIAd[^"']*["']''',
    caseSensitive: false,
  );
  static final RegExp _callbackUuid = RegExp(
    r'/advertisements/callback/used/([0-9a-fA-F-]+)',
    caseSensitive: false,
  );

  static String deriveCacheKey(String html) {
    final afterMatch = _pubApiIdAfterClass.firstMatch(html);
    if (afterMatch != null) {
      final id = afterMatch.group(1)?.trim();
      if (id != null && id.isNotEmpty) return 'pub_$id';
    }
    final beforeMatch = _pubApiIdBeforeClass.firstMatch(html);
    if (beforeMatch != null) {
      final id = beforeMatch.group(1)?.trim();
      if (id != null && id.isNotEmpty) return 'pub_$id';
    }
    final cbMatch = _callbackUuid.firstMatch(html);
    if (cbMatch != null) {
      final uuid = cbMatch.group(1)?.trim();
      if (uuid != null && uuid.isNotEmpty) return 'cb_$uuid';
    }
    return 'html_${html.hashCode}';
  }
}

class KlipyDeviceMetrics {
  const KlipyDeviceMetrics({
    this.locale,
    this.language,
    this.deviceWidth,
    this.deviceHeight,
    this.pixelRatio,
    this.adOs,
    this.adOsVersion,
    this.adMake,
    this.adModel,
    this.adHwv,
    this.connectionType,
    this.userAgent,
  });

  final String? locale;
  final String? language;
  final int? deviceWidth;
  final int? deviceHeight;
  final double? pixelRatio;
  final String? adOs;
  final String? adOsVersion;
  final String? adMake;
  final String? adModel;
  final String? adHwv;
  final int? connectionType;
  final String? userAgent;

  KlipyDeviceMetrics mergeWith({
    String? locale,
    String? language,
    int? deviceWidth,
    int? deviceHeight,
    double? pixelRatio,
    int? connectionType,
  }) {
    return KlipyDeviceMetrics(
      locale: locale ?? this.locale,
      language: language ?? this.language,
      deviceWidth: deviceWidth ?? this.deviceWidth,
      deviceHeight: deviceHeight ?? this.deviceHeight,
      pixelRatio: pixelRatio ?? this.pixelRatio,
      adOs: adOs,
      adOsVersion: adOsVersion,
      adMake: adMake,
      adModel: adModel,
      adHwv: adHwv,
      connectionType: connectionType ?? this.connectionType,
      userAgent: userAgent,
    );
  }
}

class _CachedDeviceHardwareInfo {
  const _CachedDeviceHardwareInfo({
    this.adOs,
    this.adOsVersion,
    this.adMake,
    this.adModel,
    this.adHwv,
    this.userAgent,
  });

  final String? adOs;
  final String? adOsVersion;
  final String? adMake;
  final String? adModel;
  final String? adHwv;
  final String? userAgent;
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
  static _CachedDeviceHardwareInfo? _cachedHardware;

  bool get isConfigured => _apiKey.trim().isNotEmpty;

  static String customerIdForUser(String userId) =>
      sha256.convert(utf8.encode(userId)).toString();

  static String? _nonEmptyOrNull(String? value) {
    final trimmed = value?.trim();
    return (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static Future<_CachedDeviceHardwareInfo> _loadHardwareInfo() async {
    final cached = _cachedHardware;
    if (cached != null) return cached;
    if (kIsWeb) {
      const info = _CachedDeviceHardwareInfo();
      _cachedHardware = info;
      return info;
    }
    try {
      final plugin = DeviceInfoPlugin();
      if (defaultTargetPlatform == TargetPlatform.android) {
        final android = await plugin.androidInfo;
        final release = _nonEmptyOrNull(android.version.release);
        final model = _nonEmptyOrNull(android.model);
        final info = _CachedDeviceHardwareInfo(
          adOs: 'android',
          adOsVersion: release,
          adMake: _nonEmptyOrNull(android.manufacturer),
          adModel: model,
          adHwv: _nonEmptyOrNull(android.hardware),
          userAgent:
              'Mozilla/5.0 (Linux; Android ${release ?? '14'}; ${model ?? 'Mobile'}) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Mobile Safari/537.36',
        );
        _cachedHardware = info;
        return info;
      }
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        final ios = await plugin.iosInfo;
        final version = _nonEmptyOrNull(ios.systemVersion);
        final machine = _nonEmptyOrNull(ios.utsname.machine);
        final uaVersion = (version ?? '18.0').replaceAll('.', '_');
        final info = _CachedDeviceHardwareInfo(
          adOs: 'ios',
          adOsVersion: version,
          adMake: 'Apple',
          adModel: machine,
          adHwv: machine,
          userAgent:
              'Mozilla/5.0 (iPhone; CPU iPhone OS $uaVersion like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/${version ?? '18.0'} Mobile/15E148 Safari/604.1',
        );
        _cachedHardware = info;
        return info;
      }
    } catch (_) {
      // Omit hardware metadata when platform plugin is unavailable.
    }
    final fallbackOs = defaultTargetPlatform == TargetPlatform.android
        ? 'android'
        : defaultTargetPlatform == TargetPlatform.iOS
            ? 'ios'
            : null;
    final info = _CachedDeviceHardwareInfo(adOs: fallbackOs);
    _cachedHardware = info;
    return info;
  }

  // KLIPY expects OpenRTB numeric connection type codes.
  static Future<int?> _readConnectionType() async {
    try {
      final results = await Connectivity().checkConnectivity();
      for (final result in results) {
        switch (result) {
          case ConnectivityResult.ethernet:
            return 1;
          case ConnectivityResult.wifi:
            return 2;
          case ConnectivityResult.mobile:
            return 3;
          case ConnectivityResult.vpn:
          case ConnectivityResult.bluetooth:
          case ConnectivityResult.other:
          case ConnectivityResult.satellite:
            return 0;
          case ConnectivityResult.none:
            continue;
        }
      }
    } catch (_) {
      // Omit connection type when connectivity plugin is unavailable.
    }
    return null;
  }

  Future<KlipyDeviceMetrics> resolveDeviceMetrics({
    KlipyDeviceMetrics? overrides,
  }) async {
    final hw = await _loadHardwareInfo();
    final connection = overrides?.connectionType ?? await _readConnectionType();
    final platformLocale = PlatformDispatcher.instance.locale;
    final country = platformLocale.countryCode?.toLowerCase();
    final fallbackLocale = (country != null && country.isNotEmpty)
        ? country
        : platformLocale.languageCode.toLowerCase();
    return KlipyDeviceMetrics(
      locale:
          _nonEmptyOrNull(overrides?.locale) ?? _nonEmptyOrNull(fallbackLocale),
      language: _nonEmptyOrNull(overrides?.language) ??
          _nonEmptyOrNull(platformLocale.languageCode),
      deviceWidth: overrides?.deviceWidth,
      deviceHeight: overrides?.deviceHeight,
      pixelRatio: overrides?.pixelRatio,
      adOs: _nonEmptyOrNull(overrides?.adOs) ?? hw.adOs,
      adOsVersion: _nonEmptyOrNull(overrides?.adOsVersion) ?? hw.adOsVersion,
      adMake: _nonEmptyOrNull(overrides?.adMake) ?? hw.adMake,
      adModel: _nonEmptyOrNull(overrides?.adModel) ?? hw.adModel,
      adHwv: _nonEmptyOrNull(overrides?.adHwv) ?? hw.adHwv,
      connectionType: connection,
      userAgent: _nonEmptyOrNull(overrides?.userAgent) ?? hw.userAgent,
    );
  }

  @visibleForTesting
  static Map<String, dynamic> buildQueryParameters({
    required String userId,
    int page = 1,
    int perPage = 50,
    String? query,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? metrics,
  }) {
    final params = <String, dynamic>{
      'page': page,
      'per_page': perPage,
      'customer_id': customerIdForUser(userId),
      'content_filter': 'high',
      'ad-min-width': adMinWidth,
      'ad-max-width': adMaxWidth,
      'ad-min-height': adMinHeight,
      'ad-max-height': adMaxHeight,
    };
    if (query != null) {
      params['q'] = query;
    }
    final locale = _nonEmptyOrNull(metrics?.locale);
    if (locale != null) params['locale'] = locale;
    final adOs = _nonEmptyOrNull(metrics?.adOs);
    if (adOs != null) params['ad-os'] = adOs;
    final adOsv = _nonEmptyOrNull(metrics?.adOsVersion);
    if (adOsv != null) params['ad-osv'] = adOsv;
    final adMake = _nonEmptyOrNull(metrics?.adMake);
    if (adMake != null) params['ad-make'] = adMake;
    final adModel = _nonEmptyOrNull(metrics?.adModel);
    if (adModel != null) params['ad-model'] = adModel;
    final adHwv = _nonEmptyOrNull(metrics?.adHwv);
    if (adHwv != null) params['ad-hwv'] = adHwv;
    if (metrics?.deviceWidth != null && metrics!.deviceWidth! > 0) {
      params['ad-device-w'] = metrics.deviceWidth;
    }
    if (metrics?.deviceHeight != null && metrics!.deviceHeight! > 0) {
      params['ad-device-h'] = metrics.deviceHeight;
    }
    if (metrics?.pixelRatio != null && metrics!.pixelRatio! > 0) {
      params['ad-pxratio'] = metrics.pixelRatio;
    }
    final language = _nonEmptyOrNull(metrics?.language);
    if (language != null) params['ad-language'] = language;
    final conn = metrics?.connectionType;
    if (conn != null) params['ad-connection-type'] = conn;
    return params;
  }

  Options? _requestOptions(KlipyDeviceMetrics metrics) {
    if (kIsWeb) return null;
    final ua = _nonEmptyOrNull(metrics.userAgent);
    if (ua == null) return null;
    return Options(headers: {'User-Agent': ua});
  }

  void _debugLogResponse(
    String path,
    Map<String, dynamic> params,
    List<KlipyGridItem> items,
  ) {
    if (!kDebugMode) return;
    final redactedPath = path.replaceFirst('/$_apiKey/', '/***/');
    final uri = Uri(
      scheme: 'https',
      host: 'api.klipy.com',
      path: '/api/v1$redactedPath',
      queryParameters: params.map((k, v) => MapEntry(k, v.toString())),
    );
    final adIndices = <int>[];
    for (var i = 0; i < items.length; i++) {
      if (items[i] is KlipyAd) adIndices.add(i);
    }
    debugPrint(
      '[KLIPY] $uri | items=${items.length} ads=${adIndices.length} adIndices=$adIndices',
    );
  }

  Future<List<KlipyGridItem>> fetchTrending({
    required String userId,
    int page = 1,
    int perPage = 50,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? deviceMetrics,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final metrics = await resolveDeviceMetrics(overrides: deviceMetrics);
    final path = '/$_apiKey/gifs/trending';
    final params = buildQueryParameters(
      userId: userId,
      page: page,
      perPage: perPage,
      adMinWidth: adMinWidth,
      adMaxWidth: adMaxWidth,
      adMinHeight: adMinHeight,
      adMaxHeight: adMaxHeight,
      metrics: metrics,
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: params,
      options: _requestOptions(metrics),
    );
    final items = parseItems(resp.data);
    _debugLogResponse(path, params, items);
    return items;
  }

  Future<List<KlipyGridItem>> search({
    required String userId,
    required String query,
    int page = 1,
    int perPage = 50,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? deviceMetrics,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final metrics = await resolveDeviceMetrics(overrides: deviceMetrics);
    final path = '/$_apiKey/gifs/search';
    final params = buildQueryParameters(
      userId: userId,
      page: page,
      perPage: perPage,
      query: query,
      adMinWidth: adMinWidth,
      adMaxWidth: adMaxWidth,
      adMinHeight: adMinHeight,
      adMaxHeight: adMaxHeight,
      metrics: metrics,
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: params,
      options: _requestOptions(metrics),
    );
    final items = parseItems(resp.data);
    _debugLogResponse(path, params, items);
    return items;
  }

  Future<List<KlipyGridItem>> fetchRecent({
    required String userId,
    int page = 1,
    int perPage = 50,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? deviceMetrics,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final metrics = await resolveDeviceMetrics(overrides: deviceMetrics);
    final cid = customerIdForUser(userId);
    final path = '/$_apiKey/gifs/recent/$cid';
    final params = buildQueryParameters(
      userId: userId,
      page: page,
      perPage: perPage,
      adMinWidth: adMinWidth,
      adMaxWidth: adMaxWidth,
      adMinHeight: adMinHeight,
      adMaxHeight: adMaxHeight,
      metrics: metrics,
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: params,
      options: _requestOptions(metrics),
    );
    final items = parseItems(resp.data);
    _debugLogResponse(path, params, items);
    return items;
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
    int page = 1,
    int perPage = 50,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? deviceMetrics,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final metrics = await resolveDeviceMetrics(overrides: deviceMetrics);
    final path = '/$_apiKey/stickers/trending';
    final params = buildQueryParameters(
      userId: userId,
      page: page,
      perPage: perPage,
      adMinWidth: adMinWidth,
      adMaxWidth: adMaxWidth,
      adMinHeight: adMinHeight,
      adMaxHeight: adMaxHeight,
      metrics: metrics,
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: params,
      options: _requestOptions(metrics),
    );
    final items = parseItems(resp.data, isSticker: true);
    _debugLogResponse(path, params, items);
    return items;
  }

  Future<List<KlipyGridItem>> searchStickers({
    required String userId,
    required String query,
    int page = 1,
    int perPage = 50,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? deviceMetrics,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final metrics = await resolveDeviceMetrics(overrides: deviceMetrics);
    final path = '/$_apiKey/stickers/search';
    final params = buildQueryParameters(
      userId: userId,
      page: page,
      perPage: perPage,
      query: query,
      adMinWidth: adMinWidth,
      adMaxWidth: adMaxWidth,
      adMinHeight: adMinHeight,
      adMaxHeight: adMaxHeight,
      metrics: metrics,
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: params,
      options: _requestOptions(metrics),
    );
    final items = parseItems(resp.data, isSticker: true);
    _debugLogResponse(path, params, items);
    return items;
  }

  Future<List<KlipyGridItem>> fetchRecentStickers({
    required String userId,
    int page = 1,
    int perPage = 50,
    int adMinWidth = 50,
    int adMaxWidth = 260,
    int adMinHeight = 50,
    int adMaxHeight = 200,
    KlipyDeviceMetrics? deviceMetrics,
  }) async {
    if (!isConfigured) {
      throw StateError('KLIPY_API_KEY is not configured');
    }
    final metrics = await resolveDeviceMetrics(overrides: deviceMetrics);
    final cid = customerIdForUser(userId);
    final path = '/$_apiKey/stickers/recent/$cid';
    final params = buildQueryParameters(
      userId: userId,
      page: page,
      perPage: perPage,
      adMinWidth: adMinWidth,
      adMaxWidth: adMaxWidth,
      adMinHeight: adMinHeight,
      adMaxHeight: adMaxHeight,
      metrics: metrics,
    );
    final resp = await _dio.get<Map<String, dynamic>>(
      path,
      queryParameters: params,
      options: _requestOptions(metrics),
    );
    final items = parseItems(resp.data, isSticker: true);
    _debugLogResponse(path, params, items);
    return items;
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
      if (item is! Map) continue;
      final type = item['type']?.toString().toLowerCase();
      if (type == 'ad') {
        if (!allowAds) continue;
        final content = item['content'];
        if (content is! String || content.trim().isEmpty) continue;
        out.add(KlipyAd(
          htmlContent: content,
          width: (item['width'] as num?)?.toInt(),
          height: (item['height'] as num?)?.toInt(),
        ));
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
