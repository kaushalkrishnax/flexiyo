import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

@immutable
class LinkMetadata {
  const LinkMetadata({
    required this.url,
    required this.domain,
    this.title,
    this.description,
    this.imageUrl,
    this.faviconUrl,
  });

  final String url;
  final String domain;
  final String? title;
  final String? description;
  final String? imageUrl;
  final String? faviconUrl;

  bool get hasPreview =>
      (title != null && title!.isNotEmpty) ||
      (imageUrl != null && imageUrl!.isNotEmpty);
}

class LinkPreviewService {
  LinkPreviewService._();

  static final LinkPreviewService instance = LinkPreviewService._();

  static final RegExp linkRegex = RegExp(
    r'(?:https?:\/\/|www\.)[^\s<>()]+|\b(?:[a-zA-Z0-9-]+\.)+(?:com|org|net|io|dev|app|co|me|ai|edu|gov|in|uk|be|gg|ly|tv|fm|xyz|info|biz|pages\.dev)(?:\/[^\s<>()]*)?',
    caseSensitive: false,
  );

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 6),
      followRedirects: true,
      maxRedirects: 4,
      responseType: ResponseType.plain,
      headers: {
        'Accept': 'text/html,application/xhtml+xml',
      },
    ),
  );

  final Map<String, LinkMetadata?> _cache = {};
  final Map<String, Future<LinkMetadata?>> _inFlight = {};

  static List<String> extractLinks(String text) {
    return linkRegex
        .allMatches(text)
        .map((m) => _trimTrailingPunctuation(m.group(0)!))
        .where((s) => s.isNotEmpty)
        .toList();
  }

  static String _trimTrailingPunctuation(String raw) {
    var s = raw;
    while (s.isNotEmpty && '.,;:!?)]}\'"'.contains(s[s.length - 1])) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String normalizeUrl(String raw) {
    final trimmed = raw.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    return 'https://$trimmed';
  }

  LinkMetadata? getCached(String rawUrl) {
    return _cache[normalizeUrl(rawUrl)];
  }

  Future<LinkMetadata?> fetchMetadata(String rawUrl) {
    final normalized = normalizeUrl(rawUrl);
    if (_cache.containsKey(normalized)) {
      return Future.value(_cache[normalized]);
    }
    final existing = _inFlight[normalized];
    if (existing != null) return existing;

    final future = _doFetch(normalized).whenComplete(() {
      _inFlight.remove(normalized);
    });
    _inFlight[normalized] = future;
    return future;
  }

  Future<LinkMetadata?> _doFetch(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host.isEmpty) {
      _cache[url] = null;
      return null;
    }
    final domain = uri.host.replaceFirst(RegExp(r'^www\.'), '');
    final fallbackFavicon =
        'https://www.google.com/s2/favicons?domain=${Uri.encodeComponent(uri.host)}&sz=64';

    try {
      final resp = await _dio.get<String>(url);
      final html = resp.data;
      if (html == null || html.isEmpty) {
        final meta = LinkMetadata(
          url: url,
          domain: domain,
          faviconUrl: fallbackFavicon,
        );
        _cache[url] = meta;
        return meta;
      }

      final title = _extractMeta(html, 'og:title') ??
          _extractMeta(html, 'twitter:title') ??
          _extractTitleTag(html);
      final description = _extractMeta(html, 'og:description') ??
          _extractMeta(html, 'twitter:description') ??
          _extractMeta(html, 'description');
      final rawImage = _extractMeta(html, 'og:image') ??
          _extractMeta(html, 'twitter:image');
      final imageUrl = _resolveRelative(uri, rawImage);
      final rawIcon = _extractFavicon(html);
      final faviconUrl = _resolveRelative(uri, rawIcon) ?? fallbackFavicon;

      final meta = LinkMetadata(
        url: url,
        domain: domain,
        title: _decodeHtmlEntities(title),
        description: _decodeHtmlEntities(description),
        imageUrl: imageUrl,
        faviconUrl: faviconUrl,
      );
      _cache[url] = meta;
      return meta;
    } catch (_) {
      final meta = LinkMetadata(
        url: url,
        domain: domain,
        faviconUrl: fallbackFavicon,
      );
      _cache[url] = meta;
      return meta;
    }
  }

  String? _resolveRelative(Uri base, String? candidate) {
    if (candidate == null || candidate.trim().isEmpty) return null;
    final trimmed = candidate.trim();
    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      return trimmed;
    }
    if (trimmed.startsWith('//')) {
      return '${base.scheme}:$trimmed';
    }
    return base.resolve(trimmed).toString();
  }

  String? _extractMeta(String html, String name) {
    final escaped = RegExp.escape(name);
    final p1 = RegExp(
      '<meta[^>]+(?:property|name)=["\']$escaped["\'][^>]+content=["\']([^"\']+)["\']',
      caseSensitive: false,
    ).firstMatch(html);
    if (p1 != null) return p1.group(1)?.trim();

    final p2 = RegExp(
      '<meta[^>]+content=["\']([^"\']+)["\'][^>]+(?:property|name)=["\']$escaped["\']',
      caseSensitive: false,
    ).firstMatch(html);
    return p2?.group(1)?.trim();
  }

  String? _extractTitleTag(String html) {
    final m = RegExp(
      r'<title[^>]*>([^<]+)</title>',
      caseSensitive: false,
    ).firstMatch(html);
    return m?.group(1)?.trim();
  }

  String? _extractFavicon(String html) {
    final m = RegExp(
      '<link[^>]+rel=["\'][^"\']*icon[^"\']*["\'][^>]+href=["\']([^"\']+)["\']',
      caseSensitive: false,
    ).firstMatch(html);
    return m?.group(1)?.trim();
  }

  String? _decodeHtmlEntities(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return raw
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ')
        .trim();
  }
}
