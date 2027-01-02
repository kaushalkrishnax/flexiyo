import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/services/media/media_cache.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum ViewPolicy { once, twice, unlimited }

extension ViewPolicyExt on ViewPolicy {
  String get value => const ['once', 'twice', 'unlimited'][index];

  String get label {
    switch (this) {
      case ViewPolicy.once:
        return 'View once';
      case ViewPolicy.twice:
        return 'View twice';
      case ViewPolicy.unlimited:
        return 'Unlimited views';
    }
  }

  static ViewPolicy fromString(String? v) {
    switch (v) {
      case 'once':
        return ViewPolicy.once;
      case 'twice':
        return ViewPolicy.twice;
      default:
        return ViewPolicy.unlimited;
    }
  }
}

enum MediaKind { image, voice }

extension MediaKindExt on MediaKind {
  String get value => this == MediaKind.image ? 'image' : 'voice';

  static MediaKind fromString(String? v) =>
      v == 'voice' ? MediaKind.voice : MediaKind.image;
}

// E2EE envelope embedded in the message text: `FYMEDIA:{"v":1,"k":..,"n":..,"mac":..,"id":..}`. Carries only AES 256 GCM key material and metadata , the ciphertext lives in R2.
class MediaRef {
  MediaRef({
    required this.id,
    required this.kind,
    required this.policy,
    required this.key,
    required this.nonce,
    required this.mac,
    required this.mimeType,
    this.durationMs,
    this.size,
  });

  static const mediaPrefix = 'FYMEDIA:';
  static const currentVersion = 1;

  final String id;
  final MediaKind kind;
  final ViewPolicy policy;
  final Uint8List key;
  final Uint8List nonce;
  final Uint8List mac;
  final int? durationMs;
  final int? size;

  // Container mime of the plaintext (e.g. `audio/webm` for web recordings), so the player always gets the right hint regardless of platform.
  final String mimeType;

  String get label => kind == MediaKind.voice ? '🎤 Voice note' : '📷 Photo';

  Map<String, dynamic> toJson() => {
        'v': currentVersion,
        'k': base64Url.encode(key),
        'n': base64Url.encode(nonce),
        'mac': base64Url.encode(mac),
        'id': id,
        'kind': kind.value,
        'p': policy.value,
        if (durationMs != null) 'd': durationMs,
        if (size != null) 's': size,
        'm': mimeType,
      };

  String toEnvelopeString() => '$mediaPrefix${jsonEncode(toJson())}';

  static MediaRef? fromJson(Map<String, dynamic> json) {
    try {
      final key = base64Url.decode(json['k'] as String);
      final nonce = base64Url.decode(json['n'] as String);
      final mac = base64Url.decode(json['mac'] as String);
      if (key.length != 32 || nonce.length != 12 || mac.length != 16) {
        return null;
      }
      return MediaRef(
        id: json['id'] as String,
        kind: MediaKindExt.fromString(json['kind'] as String?),
        policy: ViewPolicyExt.fromString(json['p'] as String?),
        key: Uint8List.fromList(key),
        nonce: Uint8List.fromList(nonce),
        mac: Uint8List.fromList(mac),
        durationMs: json['d'] as int?,
        size: json['s'] as int?,
        mimeType: json['m'] as String,
      );
    } catch (_) {
      return null;
    }
  }

  static MediaRef? parse(String text) {
    if (!text.startsWith(mediaPrefix)) return null;
    try {
      final json = jsonDecode(text.substring(mediaPrefix.length))
          as Map<String, dynamic>;
      return fromJson(json);
    } catch (_) {
      return null;
    }
  }
}

class MediaGroupRef {
  const MediaGroupRef({required this.items});

  static const groupPrefix = 'FYMEDIA_GROUP:';
  static const currentVersion = 1;

  final List<MediaRef> items;

  String get label =>
      items.length == 1 ? items.first.label : 'Sent ${items.length} photos';

  String toEnvelopeString() => '$groupPrefix${jsonEncode({
            'v': currentVersion,
            'items': items.map((item) => item.toJson()).toList(),
          })}';

  static MediaGroupRef? parse(String? text) {
    if (text == null || !text.startsWith(groupPrefix)) return null;
    try {
      final decoded = jsonDecode(text.substring(groupPrefix.length));
      if (decoded is! Map<String, dynamic>) return null;
      final rawItems = decoded['items'];
      if (rawItems is! List) return null;
      final parsed = <MediaRef>[];
      for (final entry in rawItems) {
        if (entry is Map<String, dynamic>) {
          final item = MediaRef.fromJson(entry);
          if (item != null) parsed.add(item);
        }
      }
      if (parsed.isEmpty) return null;
      return MediaGroupRef(items: parsed);
    } catch (_) {
      return null;
    }
  }
}

// AES 256 GCM media encryption + upload/download through the Worker; the server stores and serves only ciphertext.
class MediaService {
  MediaService(this._secureKeys);

  // Matches the Worker side cap in functions/src/routes/media.ts.
  static const int maxUploadBytes = 25 * 1024 * 1024;

  final SecureKeys _secureKeys;

  // Detects the plaintext container from magic bytes. Voice notes pass an explicit mime from the recorder; images fall back to this.
  static String sniffMime(Uint8List b) {
    if (b.length >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (b.length >= 8 &&
        b[0] == 0x89 &&
        b[1] == 0x50 &&
        b[2] == 0x4E &&
        b[3] == 0x47) {
      return 'image/png';
    }
    if (b.length >= 12 &&
        b[8] == 0x57 &&
        b[9] == 0x45 &&
        b[10] == 0x42 &&
        b[11] == 0x50) {
      return 'image/webp';
    }
    if (b.length >= 3 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
      return 'image/gif';
    }
    if (b.length >= 12 &&
        b[4] == 0x66 &&
        b[5] == 0x74 &&
        b[6] == 0x79 &&
        b[7] == 0x70) {
      return 'audio/mp4';
    }
    if (b.length >= 4 &&
        b[0] == 0x1A &&
        b[1] == 0x45 &&
        b[2] == 0xDF &&
        b[3] == 0xA3) {
      return 'audio/webm';
    }
    if (b.length >= 4 &&
        b[0] == 0x4F &&
        b[1] == 0x67 &&
        b[2] == 0x67 &&
        b[3] == 0x53) {
      return 'audio/ogg';
    }
    return 'application/octet-stream';
  }

  // Encrypts [plaintext] with a fresh random AES 256 key; returns the key, nonce and the ciphertext‖tag blob (nonce travels in the envelope).
  static Future<({Uint8List key, Uint8List nonce, Uint8List ctMac})>
      encryptBytes(Uint8List plaintext) async {
    final algorithm = AesGcm.with256bits();
    final secretKey = await algorithm.newSecretKey();
    final nonce = algorithm.newNonce();
    final box = await algorithm.encrypt(
      plaintext,
      secretKey: secretKey,
      nonce: nonce,
    );
    final keyBytes = Uint8List.fromList(await secretKey.extractBytes());
    final ctMac = Uint8List.fromList(
      box.concatenation(nonce: false, mac: true),
    );
    return (key: keyBytes, nonce: Uint8List.fromList(nonce), ctMac: ctMac);
  }

  static Future<Uint8List> decryptBytes(
    Uint8List ctMac, {
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List mac,
  }) async {
    final algorithm = AesGcm.with256bits();
    final secretKey = SecretKey(key);
    final ciphertext = ctMac.sublist(0, ctMac.length - mac.length);
    final box = SecretBox(ciphertext, nonce: nonce, mac: Mac(mac));
    final clear = await algorithm.decrypt(box, secretKey: secretKey);
    return Uint8List.fromList(clear);
  }

  Future<MediaRef> encryptAndUpload({
    required Uint8List bytes,
    required String chatId,
    required MediaKind kind,
    required ViewPolicy policy,
    int? durationMs,
    String? mimeType,
  }) async {
    if (bytes.isEmpty) throw Exception('Nothing to send');
    if (bytes.length > maxUploadBytes) {
      throw Exception('Media exceeds the 25 MB limit');
    }
    final token = await _secureKeys.getJwt();
    if (token == null) throw Exception('Not authenticated');

    final enc = await encryptBytes(bytes);

    final url = Uri.parse('${AppConstants.apiBaseUrl}/api/media').replace(
      queryParameters: {
        'chatId': chatId,
        'kind': kind.value,
        'viewPolicy': policy.value,
        'mimeType': mimeType ?? sniffMime(bytes),
        if (durationMs != null) 'durationMs': '$durationMs',
      },
    );

    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 2),
      sendTimeout: const Duration(minutes: 2),
      headers: {'Authorization': 'Bearer $token'},
    ));
    String mediaId;
    try {
      final response = await dio.post<dynamic>(
        url.toString(),
        data: enc.ctMac,
        options: Options(
          contentType: 'application/octet-stream',
          headers: {'Content-Type': 'application/octet-stream'},
        ),
      );
      final data = response.data;
      final serverId = data is Map ? data['id'] : null;
      if (serverId is! String || serverId.isEmpty) {
        throw Exception('Media upload failed');
      }
      // Worker allocates the media id used for subsequent fetches and unsends.
      mediaId = serverId;
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      final message = e.response?.data is Map
          ? (e.response!.data as Map)['error']?.toString()
          : null;
      if (status == 413) throw Exception(message ?? 'File too large');
      if (status == 429) {
        throw Exception(message ?? 'Daily upload limit reached');
      }
      throw Exception(message ?? 'Media upload failed');
    }

    final ref = MediaRef(
      id: mediaId,
      kind: kind,
      policy: policy,
      key: enc.key,
      nonce: enc.nonce,
      mac: enc.ctMac.sublist(enc.ctMac.length - 16),
      durationMs: durationMs,
      size: bytes.length,
      mimeType: mimeType ?? sniffMime(bytes),
    );

    // Seed sender cache for instant render; skip disk persistence for view limited media.
    if (policy == ViewPolicy.unlimited) {
      try {
        final cache = await getCacheFile(
            mediaId, kind == MediaKind.voice ? 'm4a' : 'img');
        await cache.writeAsBytes(bytes, flush: true);
      } catch (_) {}
    }
    return ref;
  }

  // Fetches, decrypts and (optionally) caches media. View limited media is never persisted: a stored plaintext would let the recipient reopen it beyond the allowed count.
  Future<Uint8List> fetchAndDecrypt(
    MediaRef ref, {
    bool useCache = true,
    bool storeCache = true,
  }) async {
    final persist = ref.policy == ViewPolicy.unlimited;
    final suffix = ref.kind == MediaKind.voice ? 'm4a' : 'img';
    final cache = await getCacheFile(ref.id, suffix);
    const cacheTtlMs = 14 * 24 * 60 * 60 * 1000;
    final ttlKey = 'flexiyo.e2ee_ttl.${ref.id}';
    if (persist && useCache && await cache.exists()) {
      var expired = false;
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedAt = prefs.getInt(ttlKey);
        if (savedAt != null &&
            DateTime.now().millisecondsSinceEpoch - savedAt >= cacheTtlMs) {
          expired = true;
          await cache.delete();
        }
      } catch (_) {}
      if (!expired) {
        final cached = await cache.readAsBytes();
        if (cached.isNotEmpty) return cached;
      }
    }

    final token = await _secureKeys.getJwt();
    if (token == null) throw Exception('Not authenticated');

    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(minutes: 2),
      headers: {'Authorization': 'Bearer $token'},
      responseType: ResponseType.bytes,
    ));

    List<int> raw;
    try {
      final resp = await dio.get<dynamic>(
        '${AppConstants.apiBaseUrl}/api/media/${ref.id}',
      );
      final data = resp.data;
      if (data is Uint8List) {
        raw = data;
      } else if (data is ByteBuffer) {
        raw = Uint8List.view(data);
      } else if (data is List<int>) {
        raw = Uint8List.fromList(data);
      } else {
        throw Exception('Unexpected response data type: ${data.runtimeType}');
      }
    } on DioException catch (e) {
      final status = e.response?.statusCode;
      if (status == 410) throw MediaExpiredException();
      if (status == 429) throw Exception('Daily download limit reached');
      rethrow;
    } catch (e) {
      debugPrint('media fetch failed (${e.runtimeType})');
      rethrow;
    }

    final plaintext = await decryptBytes(
      Uint8List.fromList(raw),
      key: ref.key,
      nonce: ref.nonce,
      mac: ref.mac,
    );

    try {
      if (persist && storeCache) {
        _rememberBytes(ref.id, plaintext);
        await cache.writeAsBytes(plaintext, flush: true);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setInt(ttlKey, DateTime.now().millisecondsSinceEpoch);
      } else if (await cache.exists()) {
        await cache.delete();
      }
    } catch (_) {}
    return plaintext;
  }

  // Registers that the recipient opened and focused a view limited media item.
  Future<void> markViewed(String mediaId) async {
    final token = await _secureKeys.getJwt();
    if (token == null || token.isEmpty) return;
    try {
      await Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {'Authorization': 'Bearer $token'},
      )).post<void>('${AppConstants.apiBaseUrl}/api/media/$mediaId/viewed');
    } catch (_) {}
  }

  Future<void> deleteRemote(String mediaId) async {
    if (mediaId.isEmpty || mediaId.startsWith('pending:')) return;
    final token = await _secureKeys.getJwt();
    if (token == null || token.isEmpty) return;
    try {
      await Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
        headers: {'Authorization': 'Bearer $token'},
      )).delete<void>('${AppConstants.apiBaseUrl}/api/media/$mediaId');
    } catch (_) {}
  }

  static const int _maxMemoryCache = 80;
  final Map<String, Uint8List> _memCache = {};

  Uint8List? getMemoryCachedBytes(MediaRef ref) {
    if (ref.id.startsWith('pending:')) return _memCache[ref.id];
    if (ref.policy != ViewPolicy.unlimited) return null;
    return _memCache[ref.id];
  }

  void rememberLocalBytes(String mediaId, Uint8List bytes) {
    _rememberBytes(mediaId, bytes);
  }

  void _rememberBytes(String mediaId, Uint8List bytes) {
    if (_memCache.length >= _maxMemoryCache &&
        !_memCache.containsKey(mediaId)) {
      _memCache.remove(_memCache.keys.first);
    }
    _memCache[mediaId] = bytes;
  }

  // Cached plaintext bytes, if any; never touches the network. Always null for view limited media, which must not be replayed from disk.
  Future<Uint8List?> cachedBytes(MediaRef ref) async {
    if (ref.policy != ViewPolicy.unlimited) return null;
    final mem = _memCache[ref.id];
    if (mem != null && mem.isNotEmpty) return mem;
    final suffix = ref.kind == MediaKind.voice ? 'm4a' : 'img';
    final cache = await getCacheFile(ref.id, suffix);
    if (!await cache.exists()) return null;
    final bytes = await cache.readAsBytes();
    if (bytes.isEmpty) return null;
    _rememberBytes(ref.id, bytes);
    return bytes;
  }

  // Drops any local plaintext for [mediaId]; used when a message is unsent.
  Future<void> purgeLocal(String mediaId) async {
    _memCache.remove(mediaId);
    for (final suffix in const ['img', 'm4a']) {
      try {
        final cache = await getCacheFile(mediaId, suffix);
        if (await cache.exists()) await cache.delete();
      } catch (_) {}
    }
  }

  // Decrypted media for players that consume a path; fetches if missing. View limited media is written to a throwaway file so the player can read it, then purged by the caller after playback.
  Future<MediaCacheFile> ensureCachedFile(MediaRef ref) async {
    final suffix = ref.kind == MediaKind.voice ? 'm4a' : 'img';
    final cache = await getCacheFile(ref.id, suffix);
    if (await cache.exists() && await cache.length() > 0) return cache;
    final mem = _memCache[ref.id];
    if (mem != null && mem.isNotEmpty) {
      await cache.writeAsBytes(mem, flush: true);
      return cache;
    }
    final bytes = await fetchAndDecrypt(ref, useCache: false);
    await cache.writeAsBytes(bytes, flush: true);
    return cache;
  }
}

// Thrown when the server reports the view quota is exhausted (HTTP 410).
class MediaExpiredException implements Exception {
  @override
  String toString() => 'This media is no longer available';
}

final mediaServiceProvider = Provider<MediaService>((ref) {
  return MediaService(ref.watch(secureKeysProvider));
});
