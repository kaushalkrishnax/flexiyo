import 'dart:typed_data';

import 'package:flexiyo/features/p2p_transfer/services/p2p_file_sink.dart';

P2pFileSink createP2pFileSink() => _StubP2pFileSink();

class _StubP2pFileSink extends P2pFileSink {
  @override
  Future<void> open({
    required String transferId,
    required String fileName,
    required String mimeType,
  }) async {}

  @override
  void addChunk(Uint8List chunk) {}

  @override
  Future<String?> finalize() async => null;

  @override
  Future<void> abort() async {}
}
