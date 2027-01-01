import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class ZipEntryMeta {
  const ZipEntryMeta({
    required this.name,
    required this.method,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  final String name;
  final int method;
  final int crc32;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

class ZipSlipException implements Exception {
  ZipSlipException(this.path);
  final String path;

  @override
  String toString() => 'Unsafe archive path rejected: $path';
}

// Pure Dart STORE ZIP reader reading directly from Central Directory with Zip Slip checks.
class ZipArchiveReader {
  ZipArchiveReader._(this._raf, this._entries);

  static const int maxJsonEntryBytes = 16 * 1024 * 1024;
  static const int _eocdSig = 0x06054b50;
  static const int _cdSig = 0x02014b50;
  static const int _lfhSig = 0x04034b50;

  final RandomAccessFile _raf;
  final Map<String, ZipEntryMeta> _entries;

  Iterable<String> get entryNames => _entries.keys;

  bool hasEntry(String path) => _entries.containsKey(validatePath(path));

  static String validatePath(String rawPath) {
    if (rawPath.isEmpty ||
        rawPath.startsWith('/') ||
        rawPath.contains('\\') ||
        rawPath.contains('\u0000')) {
      throw ZipSlipException(rawPath);
    }
    final segments = rawPath.split('/');
    for (final seg in segments) {
      if (seg.isEmpty || seg == '.' || seg == '..') {
        throw ZipSlipException(rawPath);
      }
    }
    return rawPath;
  }

  static Future<ZipArchiveReader> openFile(String filePath) async {
    final file = File(filePath);
    final raf = await file.open(mode: FileMode.read);
    try {
      final fileLen = await raf.length();
      final tailLen = fileLen < 65557 ? fileLen : 65557;
      await raf.setPosition(fileLen - tailLen);
      final tail = await raf.read(tailLen);
      final tailView = ByteData.sublistView(tail);

      var eocdOffset = -1;
      for (var i = tail.length - 22; i >= 0; i -= 1) {
        if (tailView.getUint32(i, Endian.little) == _eocdSig) {
          eocdOffset = i;
          break;
        }
      }
      if (eocdOffset < 0) {
        throw const FormatException(
            'Invalid ZIP archive: EOCD record not found');
      }

      final cdSize = tailView.getUint32(eocdOffset + 12, Endian.little);
      final cdOffset = tailView.getUint32(eocdOffset + 16, Endian.little);
      await raf.setPosition(cdOffset);
      final cdBytes = await raf.read(cdSize);
      final cdView = ByteData.sublistView(cdBytes);

      final entries = <String, ZipEntryMeta>{};
      var pos = 0;
      while (pos + 46 <= cdBytes.length) {
        if (cdView.getUint32(pos, Endian.little) != _cdSig) break;
        final method = cdView.getUint16(pos + 10, Endian.little);
        final crc = cdView.getUint32(pos + 16, Endian.little);
        final compSize = cdView.getUint32(pos + 20, Endian.little);
        final uncompSize = cdView.getUint32(pos + 24, Endian.little);
        final nameLen = cdView.getUint16(pos + 28, Endian.little);
        final extraLen = cdView.getUint16(pos + 30, Endian.little);
        final commentLen = cdView.getUint16(pos + 32, Endian.little);
        final localOffset = cdView.getUint32(pos + 42, Endian.little);
        final rawName =
            utf8.decode(cdBytes.sublist(pos + 46, pos + 46 + nameLen));
        final safeName = validatePath(rawName);
        entries[safeName] = ZipEntryMeta(
          name: safeName,
          method: method,
          crc32: crc,
          compressedSize: compSize,
          uncompressedSize: uncompSize,
          localHeaderOffset: localOffset,
        );
        pos += 46 + nameLen + extraLen + commentLen;
      }

      return ZipArchiveReader._(raf, entries);
    } catch (_) {
      await raf.close();
      rethrow;
    }
  }

  Future<Uint8List?> readBytes(String path, {int? maxBytes}) async {
    final safePath = validatePath(path);
    final meta = _entries[safePath];
    if (meta == null) return null;
    if (meta.method != 0) {
      throw UnsupportedError(
          'Unsupported ZIP compression method: ${meta.method}');
    }
    if (maxBytes != null && meta.uncompressedSize > maxBytes) {
      throw FormatException('Archive entry exceeds size cap: $safePath');
    }

    await _raf.setPosition(meta.localHeaderOffset);
    final lfh = await _raf.read(30);
    final lfhView = ByteData.sublistView(lfh);
    if (lfhView.getUint32(0, Endian.little) != _lfhSig) {
      throw const FormatException('Corrupt local file header');
    }
    final nameLen = lfhView.getUint16(26, Endian.little);
    final extraLen = lfhView.getUint16(28, Endian.little);
    await _raf.setPosition(meta.localHeaderOffset + 30 + nameLen + extraLen);
    return _raf.read(meta.uncompressedSize);
  }

  Future<dynamic> readJson(String path,
      {int maxBytes = maxJsonEntryBytes}) async {
    final bytes = await readBytes(path, maxBytes: maxBytes);
    if (bytes == null) return null;
    return jsonDecode(utf8.decode(bytes));
  }

  Future<void> close() async {
    await _raf.close();
  }
}
