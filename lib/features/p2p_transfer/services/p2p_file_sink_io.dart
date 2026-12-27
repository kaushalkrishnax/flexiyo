import 'dart:io';

import 'package:flexiyo/features/p2p_transfer/services/p2p_file_sink.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

const MethodChannel _p2pChannel =
    MethodChannel('com.flexiyo.flexiyo/p2p_transfer');

P2pFileSink createP2pFileSink() => _IoP2pFileSink();

class _IoP2pFileSink extends P2pFileSink {
  IOSink? _sink;
  File? _tempFile;
  String _fileName = 'transfer.bin';
  String _mimeType = 'application/octet-stream';

  @override
  Future<void> open({
    required String transferId,
    required String fileName,
    required String mimeType,
  }) async {
    _fileName = sanitizeP2pFileName(fileName);
    _mimeType = mimeType.isNotEmpty ? mimeType : 'application/octet-stream';
    final tempDir = await getTemporaryDirectory();
    final tempFile =
        File(p.join(tempDir.path, 'p2p_${transferId}_$_fileName.part'));
    await tempFile.parent.create(recursive: true);
    if (await tempFile.exists()) await tempFile.delete();
    _tempFile = tempFile;
    _sink = tempFile.openWrite();
  }

  @override
  void addChunk(Uint8List chunk) {
    _sink?.add(chunk);
  }

  @override
  Future<String?> finalize() async {
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    final tempFile = _tempFile;
    if (tempFile == null || !await tempFile.exists()) return null;

    if (Platform.isAndroid) {
      try {
        final saved = await _p2pChannel.invokeMethod<String>(
          'saveToDownloads',
          <String, dynamic>{
            'sourcePath': tempFile.path,
            'fileName': _fileName,
            'mimeType': _mimeType,
          },
        );
        if (saved != null && saved.isNotEmpty) {
          _tempFile = null;
          return saved;
        }
      } catch (_) {}
    }

    final targetDir = await _resolveDownloadDirectory();
    final destFile = _uniqueFile(targetDir, _fileName);
    await tempFile.copy(destFile.path);
    await tempFile.delete();
    _tempFile = null;
    return destFile.path;
  }

  @override
  Future<void> abort() async {
    try {
      await _sink?.close();
    } catch (_) {}
    _sink = null;
    try {
      if (_tempFile != null && await _tempFile!.exists()) {
        await _tempFile!.delete();
      }
    } catch (_) {}
    _tempFile = null;
  }

  Future<Directory> _resolveDownloadDirectory() async {
    if (Platform.isAndroid) {
      const candidates = <String>[
        '/storage/emulated/0/Download/Flexiyo/Transfers',
        '/storage/emulated/0/Android/media/com.flexiyo.flexiyo/Transfers',
      ];
      for (final path in candidates) {
        final dir = Directory(path);
        try {
          await dir.create(recursive: true);
          return dir;
        } catch (_) {}
      }

      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final dir = Directory(p.join(ext.path, 'Transfers'));
        await dir.create(recursive: true);
        return dir;
      }
    }

    final downloads = await getDownloadsDirectory();
    if (downloads != null) {
      final dir = Directory(p.join(downloads.path, 'Flexiyo', 'Transfers'));
      await dir.create(recursive: true);
      return dir;
    }

    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'Flexiyo', 'Transfers'));
    await dir.create(recursive: true);
    return dir;
  }

  File _uniqueFile(Directory dir, String fileName) {
    var candidate = File(p.join(dir.path, fileName));
    if (!candidate.existsSync()) return candidate;
    final base = p.basenameWithoutExtension(fileName);
    final ext = p.extension(fileName);
    var counter = 1;
    while (candidate.existsSync()) {
      candidate = File(p.join(dir.path, '${base}_$counter$ext'));
      counter++;
    }
    return candidate;
  }
}
