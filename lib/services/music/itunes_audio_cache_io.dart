import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _lruKey = 'flexiyo.music_preview_lru.v1';
const int _maxCachedTracks = 20;

Future<Directory> _cacheDir() async {
  final support = await getApplicationSupportDirectory();
  final dir = Directory(p.join(support.path, 'music_preview_cache'));
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  return dir;
}

String _safeFileName(String trackId) =>
    '${trackId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_')}.m4a';

Future<List<String>> _readLru() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lruKey);
    if (raw == null || raw.isEmpty) return [];
    return (jsonDecode(raw) as List<dynamic>).map((e) => e.toString()).toList();
  } catch (_) {
    return [];
  }
}

Future<void> _writeLru(List<String> ids) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lruKey, jsonEncode(ids));
  } catch (_) {}
}

Future<String?> getCachedPreviewFilePath(String trackId) async {
  try {
    final dir = await _cacheDir();
    final file = File(p.join(dir.path, _safeFileName(trackId)));
    if (!await file.exists() || await file.length() <= 0) return null;

    // Bump to front of LRU
    final lru = await _readLru();
    lru.remove(trackId);
    lru.insert(0, trackId);
    await _writeLru(lru);
    return file.path;
  } catch (_) {
    return null;
  }
}

Future<String?> cachePreviewAudio(String trackId, String previewUrl) async {
  final existing = await getCachedPreviewFilePath(trackId);
  if (existing != null) return existing;

  final dir = await _cacheDir();
  final target = File(p.join(dir.path, _safeFileName(trackId)));
  final part = File('${target.path}.part');

  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 12),
    receiveTimeout: const Duration(seconds: 25),
    followRedirects: true,
  ));

  try {
    await dio.download(previewUrl, part.path);
    await part.rename(target.path);

    final lru = await _readLru();
    lru.remove(trackId);
    lru.insert(0, trackId);
    while (lru.length > _maxCachedTracks) {
      final evicted = lru.removeLast();
      final evictedFile = File(p.join(dir.path, _safeFileName(evicted)));
      if (await evictedFile.exists()) {
        await evictedFile.delete();
      }
    }
    await _writeLru(lru);
    return target.path;
  } catch (_) {
    if (await part.exists()) {
      await part.delete();
    }
    return null;
  } finally {
    dio.close();
  }
}
