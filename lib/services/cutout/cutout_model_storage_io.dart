import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const String _overrideModelDir =
    String.fromEnvironment('CUTOUT_LOCAL_MODEL_DIR');

Future<Directory> _modelsDir() async {
  if (_overrideModelDir.isNotEmpty) {
    return Directory(_overrideModelDir);
  }
  final support = await getApplicationSupportDirectory();
  return Directory(p.join(support.path, 'models', 'edge_sam_3x'));
}

Future<bool> hasCachedModels(List<String> filenames) async {
  final dir = await _modelsDir();
  if (!await dir.exists()) return false;
  for (final name in filenames) {
    final f = File(p.join(dir.path, name));
    if (!await f.exists() || await f.length() <= 0) {
      return false;
    }
  }
  return true;
}

Future<String> getModelSessionPath(String filename) async {
  final dir = await _modelsDir();
  return p.join(dir.path, filename);
}

Future<void> downloadAndCacheModel(
  String url,
  String filename,
  void Function(int received, int total) onProgress,
) async {
  final dir = await _modelsDir();
  if (!await dir.exists()) {
    await dir.create(recursive: true);
  }
  final target = File(p.join(dir.path, filename));
  if (await target.exists() && await target.length() > 0) {
    final len = await target.length();
    onProgress(len, len);
    return;
  }

  final part = File('${target.path}.part');
  if (await part.exists()) {
    await part.delete();
  }

  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 20),
    receiveTimeout: const Duration(minutes: 5),
    followRedirects: true,
  ));

  try {
    await dio.download(
      url,
      part.path,
      onReceiveProgress: onProgress,
    );
    await part.rename(target.path);
  } catch (e) {
    if (await part.exists()) {
      await part.delete();
    }
    rethrow;
  } finally {
    dio.close();
  }
}

Future<void> deleteCachedModels() async {
  final dir = await _modelsDir();
  if (await dir.exists()) {
    await dir.delete(recursive: true);
  }
}
