import 'dart:convert';

import 'package:flexiyo/services/cutout/sticker_cutout_service.dart';
import 'package:flexiyo/services/klipy_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

sealed class RecentStickerItem {
  const RecentStickerItem();
}

class RecentKlipySticker extends RecentStickerItem {
  const RecentKlipySticker({required this.sticker});
  final KlipyGif sticker;
}

class RecentCutoutSticker extends RecentStickerItem {
  const RecentCutoutSticker({required this.cutout});
  final StickerCutoutRef cutout;
}

/// Stores only recent sticker IDs/refs in SharedPreferences (no PNG byte caching).
class LocalStickerStore {
  LocalStickerStore._();

  static final LocalStickerStore instance = LocalStickerStore._();

  static const String _legacyLocalKey = 'flexiyo.local_stickers.v1';
  static const String _recentsKey = 'flexiyo.recent_stickers.v1';
  static const int _maxRecents = 18;

  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  Future<List<RecentStickerItem>> loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      // Drop any legacy base64-cached stickers from older builds.
      if (prefs.containsKey(_legacyLocalKey)) {
        await prefs.remove(_legacyLocalKey);
      }
      final raw = prefs.getString(_recentsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      final entries = decoded.whereType<Map<String, dynamic>>().toList();

      final cutoutIds = <String>[];
      for (final item in entries) {
        if (item['kind'] == 'cutout') {
          final id = item['id']?.toString();
          if (id != null && id.isNotEmpty) cutoutIds.add(id);
        }
      }

      final fetchedCutouts = cutoutIds.isEmpty
          ? const <StickerCutoutRef>[]
          : await StickerCutoutService.instance.fetchCutoutsByIds(cutoutIds);
      final cutoutById = {for (final c in fetchedCutouts) c.id: c};

      final out = <RecentStickerItem>[];
      for (final item in entries) {
        final kind = item['kind'] as String?;
        if (kind == 'cutout') {
          final id = item['id']?.toString();
          final match = id != null ? cutoutById[id] : null;
          if (match != null) {
            out.add(RecentCutoutSticker(cutout: match));
          }
        } else if (kind == 'klipy') {
          final url = item['url'] as String?;
          if (url == null || url.isEmpty) continue;
          out.add(RecentKlipySticker(
            sticker: KlipyGif(
              slug: item['slug'] as String? ?? '',
              url: url,
              previewUrl: (item['previewUrl'] as String?) ?? url,
              width: (item['width'] as num?)?.toDouble(),
              height: (item['height'] as num?)?.toDouble(),
              title: item['title'] as String?,
              isSticker: true,
            ),
          ));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> recordKlipySticker(KlipyGif sticker) async {
    await _prependRecent({
      'kind': 'klipy',
      'slug': sticker.slug,
      'url': sticker.url,
      'previewUrl': sticker.previewUrl,
      if (sticker.width != null) 'width': sticker.width,
      if (sticker.height != null) 'height': sticker.height,
      if (sticker.title != null) 'title': sticker.title,
    }, matchKey: 'url', matchValue: sticker.url);
  }

  Future<void> recordCutoutRecent(String cutoutId) async {
    if (cutoutId.isEmpty) return;
    await _prependRecent({
      'kind': 'cutout',
      'id': cutoutId,
    }, matchKey: 'id', matchValue: cutoutId);
  }

  Future<void> _prependRecent(
    Map<String, dynamic> entry, {
    required String matchKey,
    required String matchValue,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentsKey);
      final list = raw != null && raw.isNotEmpty
          ? (jsonDecode(raw) as List<dynamic>)
              .whereType<Map<String, dynamic>>()
              .toList()
          : <Map<String, dynamic>>[];
      list.removeWhere(
          (m) => m['kind'] == entry['kind'] && m[matchKey] == matchValue);
      list.insert(0, entry);
      if (list.length > _maxRecents) {
        list.removeRange(_maxRecents, list.length);
      }
      await prefs.setString(_recentsKey, jsonEncode(list));
      revision.value++;
    } catch (_) {}
  }
}
