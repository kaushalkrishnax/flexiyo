import 'dart:convert';
import 'dart:typed_data';

import 'package:flexiyo/services/klipy_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class LocalSticker {
  const LocalSticker({
    required this.id,
    required this.pngBytes,
    required this.createdAtMs,
    this.remoteId,
    this.title,
    this.cutoutUrl,
  });

  final String id;
  final Uint8List pngBytes;
  final int createdAtMs;
  final String? remoteId;
  final String? title;
  final String? cutoutUrl;
}

sealed class RecentStickerItem {
  const RecentStickerItem();
}

class RecentKlipySticker extends RecentStickerItem {
  const RecentKlipySticker({required this.sticker});
  final KlipyGif sticker;
}

class RecentLocalCutout extends RecentStickerItem {
  const RecentLocalCutout({required this.sticker});
  final LocalSticker sticker;
}

class LocalStickerStore {
  LocalStickerStore._();

  static final LocalStickerStore instance = LocalStickerStore._();
  static const String _prefsKey = 'flexiyo.local_stickers.v1';
  static const String _recentsKey = 'flexiyo.recent_stickers.v1';
  static const int _maxStickers = 30;
  static const int _maxRecents = 18;

  Future<List<LocalSticker>> loadAll() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      final out = <LocalSticker>[];
      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final id = item['id'] as String?;
        final b64 = item['b64'] as String?;
        final ts = (item['ts'] as num?)?.toInt() ?? 0;
        if (id == null || b64 == null) continue;
        out.add(LocalSticker(
          id: id,
          pngBytes: base64Decode(b64),
          createdAtMs: ts,
          remoteId: item['remoteId'] as String?,
          title: item['title'] as String?,
          cutoutUrl: item['cutoutUrl'] as String?,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<LocalSticker> saveSticker(
    Uint8List pngBytes, {
    String? remoteId,
    String? title,
    String? cutoutUrl,
  }) async {
    final existing = await loadAll();
    if (remoteId != null && remoteId.isNotEmpty) {
      final existingRemote =
          existing.where((s) => s.remoteId == remoteId).firstOrNull;
      if (existingRemote != null) return existingRemote;
    }
    final created = LocalSticker(
      id: const Uuid().v4(),
      pngBytes: pngBytes,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
      remoteId: remoteId,
      title: title,
      cutoutUrl: cutoutUrl,
    );
    final updated = [created, ...existing].take(_maxStickers).toList();
    await _persist(updated);
    return created;
  }

  Future<void> updateRemoteMetadata(
    String localId, {
    required String remoteId,
    required String title,
    required String cutoutUrl,
  }) async {
    final existing = await loadAll();
    final updated = existing
        .map((s) => s.id == localId
            ? LocalSticker(
                id: s.id,
                pngBytes: s.pngBytes,
                createdAtMs: s.createdAtMs,
                remoteId: remoteId,
                title: title,
                cutoutUrl: cutoutUrl,
              )
            : s)
        .toList();
    await _persist(updated);
  }

  Future<void> deleteSticker(String id) async {
    final existing = await loadAll();
    final updated = existing.where((s) => s.id != id).toList();
    await _persist(updated);
  }

  Future<void> _persist(List<LocalSticker> stickers) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = stickers
          .map((s) => {
                'id': s.id,
                'ts': s.createdAtMs,
                'b64': base64Encode(s.pngBytes),
                if (s.remoteId != null) 'remoteId': s.remoteId,
                if (s.title != null) 'title': s.title,
                if (s.cutoutUrl != null) 'cutoutUrl': s.cutoutUrl,
              })
          .toList();
      await prefs.setString(_prefsKey, jsonEncode(payload));
    } catch (_) {}
  }

  Future<List<RecentStickerItem>> loadRecents() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentsKey);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw) as List<dynamic>;
      final locals = await loadAll();
      final localById = {for (final l in locals) l.id: l};
      final out = <RecentStickerItem>[];

      for (final item in decoded) {
        if (item is! Map<String, dynamic>) continue;
        final kind = item['kind'] as String?;
        if (kind == 'cutout') {
          final id = item['id'] as String?;
          final match = id != null ? localById[id] : null;
          if (match != null) {
            out.add(RecentLocalCutout(sticker: match));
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

  Future<void> recordLocalCutout(LocalSticker sticker) async {
    await _prependRecent({
      'kind': 'cutout',
      'id': sticker.id,
    }, matchKey: 'id', matchValue: sticker.id);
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
      list.removeWhere((m) =>
          m['kind'] == entry['kind'] && m[matchKey] == matchValue);
      list.insert(0, entry);
      if (list.length > _maxRecents) {
        list.removeRange(_maxRecents, list.length);
      }
      await prefs.setString(_recentsKey, jsonEncode(list));
    } catch (_) {}
  }
}
