import 'dart:js_interop';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:web/web.dart' as web;

const String _cacheName = 'flexiyo-cutout-models-v1';
final Map<String, String> _blobUrls = {};

String _cacheKey(String filename) => '/__cutout_models__/edge_sam_3x/$filename';

Future<bool> hasCachedModels(List<String> filenames) async {
  try {
    final cache = await web.window.caches.open(_cacheName).toDart;
    for (final name in filenames) {
      final match = await cache.match(_cacheKey(name).toJS).toDart;
      if (match == null) return false;
    }
    return true;
  } catch (_) {
    return false;
  }
}

Future<String> getModelSessionPath(String filename) async {
  final existing = _blobUrls[filename];
  if (existing != null) return existing;

  final cache = await web.window.caches.open(_cacheName).toDart;
  final resp = await cache.match(_cacheKey(filename).toJS).toDart;
  if (resp == null) {
    throw StateError('Cached model $filename not found in CacheStorage');
  }
  final blob = await resp.blob().toDart;
  final url = web.URL.createObjectURL(blob);
  _blobUrls[filename] = url;
  return url;
}

Future<void> downloadAndCacheModel(
  String url,
  String filename,
  void Function(int received, int total) onProgress,
) async {
  final cache = await web.window.caches.open(_cacheName).toDart;
  final existing = await cache.match(_cacheKey(filename).toJS).toDart;
  if (existing != null) {
    onProgress(1, 1);
    return;
  }

  final dio = Dio(BaseOptions(
    responseType: ResponseType.bytes,
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(minutes: 5),
  ));

  try {
    final resp = await dio.get<List<int>>(
      url,
      onReceiveProgress: onProgress,
    );
    final bytes = Uint8List.fromList(resp.data ?? const []);
    final jsBlob = web.Blob(
      [bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/octet-stream'),
    );
    final webResp = web.Response(jsBlob);
    await cache.put(_cacheKey(filename).toJS, webResp).toDart;
  } finally {
    dio.close();
  }
}

Future<void> deleteCachedModels() async {
  for (final url in _blobUrls.values) {
    web.URL.revokeObjectURL(url);
  }
  _blobUrls.clear();
  try {
    await web.window.caches.delete(_cacheName).toDart;
  } catch (_) {}
}
