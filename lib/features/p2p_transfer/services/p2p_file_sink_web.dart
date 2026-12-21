import 'dart:js_interop';
import 'dart:typed_data';

import 'package:flexiyo/features/p2p_transfer/services/p2p_file_sink.dart';
import 'package:web/web.dart' as web;

P2pFileSink createP2pFileSink() => _WebP2pFileSink();

class _WebP2pFileSink extends P2pFileSink {
  final List<JSAny> _parts = <JSAny>[];
  String _fileName = 'transfer.bin';
  String _mimeType = 'application/octet-stream';

  @override
  Future<void> open({
    required String transferId,
    required String fileName,
    required String mimeType,
  }) async {
    _parts.clear();
    _fileName = sanitizeP2pFileName(fileName);
    _mimeType = mimeType.isEmpty ? 'application/octet-stream' : mimeType;
  }

  @override
  void addChunk(Uint8List chunk) {
    if (chunk.isEmpty) return;
    _parts.add(Uint8List.fromList(chunk).toJS);
  }

  @override
  Future<String?> finalize() async {
    final blob = web.Blob(
      _parts.toJS,
      web.BlobPropertyBag(type: _mimeType),
    );
    _parts.clear();
    final url = web.URL.createObjectURL(blob);
    final anchor = web.document.createElement('a') as web.HTMLAnchorElement
      ..href = url
      ..download = _fileName
      ..style.display = 'none';
    web.document.body?.appendChild(anchor);
    anchor.click();
    anchor.remove();
    Future<void>.delayed(
      const Duration(seconds: 10),
      () => web.URL.revokeObjectURL(url),
    );
    return _fileName;
  }

  @override
  Future<void> abort() async {
    _parts.clear();
  }
}
