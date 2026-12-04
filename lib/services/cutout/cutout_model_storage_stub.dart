Future<bool> hasCachedModels(List<String> filenames) async => false;

Future<String> getModelSessionPath(String filename) async =>
    throw UnsupportedError('Model storage unsupported on this platform');

Future<void> downloadAndCacheModel(
  String url,
  String filename,
  void Function(int received, int total) onProgress,
) async =>
    throw UnsupportedError('Model storage unsupported on this platform');

Future<void> deleteCachedModels() async {}
