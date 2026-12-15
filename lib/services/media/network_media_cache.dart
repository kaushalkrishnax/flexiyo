import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/services/media/media_cache.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class NetworkMediaCache {
  NetworkMediaCache._();

  static final NetworkMediaCache instance = NetworkMediaCache._();

  static const Duration defaultTtl = Duration(days: 7);
  static const Duration profileTtl = Duration(days: 2);
  static const String _ttlPrefix = 'flexiyo.media_ttl.';
  static const int _maxMemoryEntries = 200;

  final Dio _dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 15),
      responseType: ResponseType.bytes,
      followRedirects: true,
      maxRedirects: 4,
    ),
  );

  final Map<String, Uint8List> _mem = {};
  final Map<String, int> _memExpiryMs = {};
  final Map<String, Future<Uint8List?>> _inFlight = {};

  // Bumped on manual reload so cached views re query the server.
  final ValueNotifier<int> refreshEpoch = ValueNotifier<int>(0);

  String _keyFor(String url) =>
      sha256.convert(utf8.encode(url)).toString().substring(0, 32);

  Uint8List? getMemoryCached(String url) {
    final bytes = _mem[url];
    if (bytes == null) return null;
    final exp = _memExpiryMs[url];
    if (exp != null && DateTime.now().millisecondsSinceEpoch > exp) {
      _mem.remove(url);
      _memExpiryMs.remove(url);
      return null;
    }
    return bytes;
  }

  void _putMemory(String url, Uint8List bytes, Duration ttl) {
    if (_mem.length >= _maxMemoryEntries && !_mem.containsKey(url)) {
      final oldestKey = _mem.keys.first;
      _mem.remove(oldestKey);
      _memExpiryMs.remove(oldestKey);
    }
    _mem[url] = bytes;
    _memExpiryMs[url] =
        DateTime.now().millisecondsSinceEpoch + ttl.inMilliseconds;
  }

  Future<void> invalidate(String url) async {
    _mem.remove(url);
    _memExpiryMs.remove(url);
    final key = _keyFor(url);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_ttlPrefix$key');
    } catch (_) {}
    try {
      final file = await getCacheFile('net_$key', 'bin');
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  void triggerManualReload() {
    _mem.clear();
    _memExpiryMs.clear();
    refreshEpoch.value++;
  }

  Future<Uint8List?> getOrFetch(
    String url, {
    Duration ttl = defaultTtl,
    bool forceRefresh = false,
  }) {
    if (url.isEmpty) return Future.value(null);
    if (!forceRefresh) {
      final mem = getMemoryCached(url);
      if (mem != null) return Future.value(mem);
    }
    final existing = _inFlight[url];
    if (existing != null && !forceRefresh) return existing;

    final future = _load(url, ttl: ttl, forceRefresh: forceRefresh)
        .whenComplete(() => _inFlight.remove(url));
    _inFlight[url] = future;
    return future;
  }

  Future<Uint8List?> _load(
    String url, {
    required Duration ttl,
    required bool forceRefresh,
  }) async {
    final key = _keyFor(url);
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    if (!forceRefresh) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedAt = prefs.getInt('$_ttlPrefix$key');
        final file = await getCacheFile('net_$key', 'bin');
        if (savedAt != null &&
            (nowMs - savedAt) < ttl.inMilliseconds &&
            await file.exists()) {
          final bytes = await file.readAsBytes();
          if (bytes.isNotEmpty) {
            _putMemory(url, bytes, ttl);
            return bytes;
          }
        }
      } catch (_) {}
    }

    try {
      final resp = await _dio.get<List<int>>(url);
      final data = resp.data;
      if (data == null || data.isEmpty) return null;
      final bytes = Uint8List.fromList(data);
      _putMemory(url, bytes, ttl);
      try {
        final file = await getCacheFile('net_$key', 'bin');
        await file.writeAsBytes(bytes, flush: true);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt('$_ttlPrefix$key', nowMs);
      } catch (_) {}
      return bytes;
    } catch (_) {
      return null;
    }
  }
}
