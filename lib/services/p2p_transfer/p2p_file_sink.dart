import 'dart:typed_data';

export 'p2p_file_sink_stub.dart'
    if (dart.library.io) 'p2p_file_sink_io.dart'
    if (dart.library.js_interop) 'p2p_file_sink_web.dart';

abstract class P2pFileSink {
  Future<void> open({
    required String transferId,
    required String fileName,
    required String mimeType,
  });

  void addChunk(Uint8List chunk);

  Future<String?> finalize();

  Future<void> abort();
}

String sanitizeP2pFileName(String raw) {
  final trimmed = raw.trim();
  final lastSlash = trimmed.lastIndexOf('/');
  final lastBackslash = trimmed.lastIndexOf('\\');
  final cut = lastSlash > lastBackslash ? lastSlash : lastBackslash;
  final base = cut >= 0 ? trimmed.substring(cut + 1) : trimmed;
  if (base.isEmpty) return 'transfer.bin';
  return base.replaceAll(RegExp(r'[^a-zA-Z0-9._\- ]'), '_');
}
