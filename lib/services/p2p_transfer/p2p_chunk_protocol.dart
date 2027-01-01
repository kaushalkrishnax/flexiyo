import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class P2pChunkFrame {
  const P2pChunkFrame({
    required this.index,
    required this.payload,
  });

  final int index;
  final Uint8List payload;

  static const int headerSize = 8;

  static Uint8List encode(int index, Uint8List payload) {
    final frame = Uint8List(headerSize + payload.length);
    final header = ByteData.sublistView(frame, 0, headerSize);
    header.setUint32(0, index, Endian.big);
    header.setUint32(4, payload.length, Endian.big);
    frame.setRange(headerSize, frame.length, payload);
    return frame;
  }

  static P2pChunkFrame? decode(Uint8List frame) {
    if (frame.length < headerSize) return null;
    final header = ByteData.sublistView(frame, 0, headerSize);
    final index = header.getUint32(0, Endian.big);
    final length = header.getUint32(4, Endian.big);
    if (frame.length < headerSize + length) return null;
    final payload =
        Uint8List.sublistView(frame, headerSize, headerSize + length);
    return P2pChunkFrame(index: index, payload: payload);
  }
}

class P2pControlPacket {
  const P2pControlPacket({
    required this.type,
    this.sha256,
    this.bytesReceived,
    this.reason,
  });

  final String type;
  final String? sha256;
  final int? bytesReceived;
  final String? reason;

  String encode() {
    final map = <String, dynamic>{'t': type};
    if (sha256 != null) map['sha256'] = sha256;
    if (bytesReceived != null) map['bytes'] = bytesReceived;
    if (reason != null) map['reason'] = reason;
    return jsonEncode(map);
  }

  static P2pControlPacket? tryDecode(String text) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is! Map) return null;
      final type = decoded['t'];
      if (type is! String || type.isEmpty) return null;
      final rawBytes = decoded['bytes'];
      return P2pControlPacket(
        type: type,
        sha256: decoded['sha256'] as String?,
        bytesReceived: rawBytes is num ? rawBytes.toInt() : null,
        reason: decoded['reason'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

class P2pDigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

class P2pStreamingHasher {
  P2pStreamingHasher() {
    _sink = P2pDigestSink();
    _input = sha256.startChunkedConversion(_sink);
  }

  late final P2pDigestSink _sink;
  late final ByteConversionSink _input;
  bool _closed = false;

  void add(Uint8List chunk) {
    if (_closed || chunk.isEmpty) return;
    _input.add(chunk);
  }

  String finalizeHex() {
    if (!_closed) {
      _closed = true;
      _input.close();
    }
    return _sink.value?.toString() ?? '';
  }
}

class P2pThroughputTracker {
  P2pThroughputTracker({required this.totalBytes});

  final int totalBytes;
  final DateTime _startedAt = DateTime.now();
  DateTime _lastSampleAt = DateTime.now();
  int _lastSampleBytes = 0;
  double _emaSpeed = 0;

  ({double speedBytesPerSec, int? etaSeconds}) sample(int bytesTransferred) {
    final now = DateTime.now();
    final deltaMs = now.difference(_lastSampleAt).inMilliseconds;
    if (deltaMs >= 250) {
      final deltaBytes = bytesTransferred - _lastSampleBytes;
      final instant = deltaBytes > 0 ? (deltaBytes * 1000.0) / deltaMs : 0.0;
      _emaSpeed =
          _emaSpeed == 0 ? instant : (_emaSpeed * 0.7) + (instant * 0.3);
      _lastSampleAt = now;
      _lastSampleBytes = bytesTransferred;
    } else if (_emaSpeed == 0) {
      final totalMs = now.difference(_startedAt).inMilliseconds;
      if (totalMs > 0 && bytesTransferred > 0) {
        _emaSpeed = (bytesTransferred * 1000.0) / totalMs;
      }
    }

    int? eta;
    if (_emaSpeed > 0 && totalBytes > bytesTransferred) {
      eta = ((totalBytes - bytesTransferred) / _emaSpeed).ceil();
    } else if (bytesTransferred >= totalBytes && totalBytes > 0) {
      eta = 0;
    }
    return (speedBytesPerSec: _emaSpeed, etaSeconds: eta);
  }
}
