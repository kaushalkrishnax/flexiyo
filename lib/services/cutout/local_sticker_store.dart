import 'dart:convert';
import 'dart:typed_data';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class LocalSticker {
  const LocalSticker({
    required this.id,
    required this.pngBytes,
    required this.createdAtMs,
  });

  final String id;
  final Uint8List pngBytes;
  final int createdAtMs;
}

class LocalStickerStore {
  LocalStickerStore._();

  static final LocalStickerStore instance = LocalStickerStore._();
  static const String _prefsKey = 'flexiyo.local_stickers.v1';
  static const int _maxStickers = 30;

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
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<LocalSticker> saveSticker(Uint8List pngBytes) async {
    final existing = await loadAll();
    final created = LocalSticker(
      id: const Uuid().v4(),
      pngBytes: pngBytes,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    final updated = [created, ...existing].take(_maxStickers).toList();
    await _persist(updated);
    return created;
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
              })
          .toList();
      await prefs.setString(_prefsKey, jsonEncode(payload));
    } catch (_) {}
  }
}
