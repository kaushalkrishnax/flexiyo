import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';

class ProfileMediaCacheManager {
  ProfileMediaCacheManager._();

  static const String cacheKey = 'profile_media_cache';

  static final CacheManager instance = CacheManager(
    Config(
      cacheKey,
      stalePeriod: const Duration(days: 7),
      maxNrOfCacheObjects: 500,
    ),
  );

  static final LinkedHashMap<String, File> _memoryFiles = LinkedHashMap();
  static final Map<String, Future<File?>> _inFlight = {};

  static File? getCachedFileSync(String? url) {
    if (url == null || url.isEmpty) return null;
    final file = _memoryFiles[url];
    if (file != null && file.existsSync()) return file;
    _memoryFiles.remove(url);
    return null;
  }

  static Future<File?> resolveFile(String url) async {
    final syncFile = getCachedFileSync(url);
    if (syncFile != null) return syncFile;

    final existing = _inFlight[url];
    if (existing != null) return existing;

    final future = _fetchAndMemoize(url);
    _inFlight[url] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(url);
    }
  }

  static Future<File?> _fetchAndMemoize(String url) async {
    if (kIsWeb) return null;
    try {
      final cached = await instance.getFileFromCache(url);
      if (cached != null && cached.file.existsSync()) {
        _putMemory(url, cached.file);
        return cached.file;
      }
      final fetched = await instance.getSingleFile(url);
      if (fetched.existsSync()) {
        _putMemory(url, fetched);
        return fetched;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> isInDiskCache(String url) async {
    if (kIsWeb) return false;
    if (getCachedFileSync(url) != null) return true;
    try {
      final info = await instance.getFileFromCache(url);
      if (info != null && info.file.existsSync()) {
        _putMemory(url, info.file);
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static void _putMemory(String url, File file) {
    if (_memoryFiles.length >= 250) {
      _memoryFiles.remove(_memoryFiles.keys.first);
    }
    _memoryFiles[url] = file;
  }

  static Future<void> evictUrl(String? url) async {
    if (url == null || url.isEmpty) return;
    final cachedFile = _memoryFiles.remove(url);
    _inFlight.remove(url);
    try {
      final imageCache = PaintingBinding.instance.imageCache;
      if (cachedFile != null) {
        imageCache.evict(FileImage(cachedFile), includeLive: true);
      }
      imageCache.evict(NetworkImage(url), includeLive: true);
    } catch (_) {}
    if (kIsWeb) return;
    try {
      final info = await instance.getFileFromCache(url);
      if (info != null) {
        try {
          PaintingBinding.instance.imageCache.evict(
            FileImage(info.file),
            includeLive: true,
          );
        } catch (_) {}
      }
      await instance.removeFile(url);
    } catch (_) {}
  }

  static Future<void> evictUrls(Iterable<String?> urls) async {
    final unique = <String>{};
    for (final u in urls) {
      if (u != null && u.isNotEmpty) unique.add(u);
    }
    if (unique.isEmpty) return;
    await Future.wait(unique.map(evictUrl));
  }
}
