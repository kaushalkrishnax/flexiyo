import 'dart:async';
import 'dart:io';

import 'package:flexiyo/features/p2p_transfer/models/p2p_signal_message.dart';
import 'package:flexiyo/features/p2p_transfer/models/p2p_transfer_models.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_chunk_protocol.dart';
import 'package:flexiyo/features/p2p_transfer/services/p2p_ice_diagnostics.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

typedef P2pProgressCallback = void Function({
  required int bytesTransferred,
  required double speedBytesPerSec,
  int? etaSeconds,
});

typedef P2pStateCallback = void Function(P2pTransferStatus status);
typedef P2pDiagnosticsCallback = void Function(P2pIceDiagnostics diagnostics);
typedef P2pCompleteCallback = void Function({
  String? savedPath,
  required String sha256,
  required bool verified,
});
typedef P2pErrorCallback = void Function(String message);

class P2pWebRtcEngine {
  P2pWebRtcEngine({
    required this.transferId,
    required this.tuning,
    required this.onStateChanged,
    required this.onDiagnostics,
    required this.onProgress,
    required this.onCompleted,
    required this.onError,
  });

  final String transferId;
  final P2pNetworkTuning tuning;
  final P2pStateCallback onStateChanged;
  final P2pDiagnosticsCallback onDiagnostics;
  final P2pProgressCallback onProgress;
  final P2pCompleteCallback onCompleted;
  final P2pErrorCallback onError;

  static const int _maxBufferedBytes = 4 * 1024 * 1024;
  static const int _lowBufferThreshold = 512 * 1024;

  RTCPeerConnection? _pc;
  RTCDataChannel? _dc;
  bool _disposed = false;
  bool _cancelled = false;
  bool _transferFinished = false;
  P2pIceDiagnostics _diagnostics = const P2pIceDiagnostics();

  String? _sendFilePath;
  P2pFileMetadata? _fileMeta;
  bool _sendingStarted = false;

  IOSink? _receiveSink;
  File? _receiveTempFile;
  int _bytesReceived = 0;
  P2pStreamingHasher? _receiveHasher;
  P2pThroughputTracker? _receiveTracker;
  String? _expectedSenderSha256;
  bool _senderSignaledComplete = false;
  bool _receiveFinalized = false;

  Future<Map<String, dynamic>> _buildRtcConfig(P2pIceConfig? offerConfig) async {
    final stunList = offerConfig?.stunServers ?? kDefaultStunServers;
    final iceServers = <Map<String, dynamic>>[
      <String, dynamic>{'urls': stunList},
    ];
    if (tuning.hasValidTurn) {
      final turn = <String, dynamic>{
        'urls': <String>[tuning.turnUrl.trim()],
      };
      if (tuning.turnUsername.trim().isNotEmpty) {
        turn['username'] = tuning.turnUsername.trim();
      }
      if (tuning.turnCredential.trim().isNotEmpty) {
        turn['credential'] = tuning.turnCredential.trim();
      }
      iceServers.add(turn);
    }
    return <String, dynamic>{
      'iceServers': iceServers,
      'sdpSemantics': 'unified-plan',
      'iceCandidatePoolSize': 0,
    };
  }

  Future<RTCPeerConnection> _createPeerConnection(P2pIceConfig? offerConfig) async {
    final config = await _buildRtcConfig(offerConfig);
    final pc = await createPeerConnection(config);

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      _diagnostics = _diagnostics.copyWith(iceState: state.name);
      onDiagnostics(_diagnostics);
      if (_disposed || _transferFinished) return;
      if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _fail('Direct peer connection failed. Peers may be behind symmetric NAT.');
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _diagnostics = _diagnostics.copyWith(iceState: state.name);
      }
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      _diagnostics = _diagnostics.copyWith(peerState: state.name);
      onDiagnostics(_diagnostics);
      if (_disposed || _transferFinished) return;
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        _fail('WebRTC peer connection failed.');
      }
    };

    pc.onDataChannel = (RTCDataChannel channel) {
      if (_dc != null) return;
      _attachDataChannel(channel, isSender: false);
    };

    return pc;
  }

  // Gathers all ICE candidates locally before returning the full SDP payload.
  Future<P2pRtcPayload> _waitForIceComplete(RTCPeerConnection pc, String sdpType) async {
    final started = DateTime.now();
    final completer = Completer<void>();

    pc.onIceGatheringState = (RTCIceGatheringState state) {
      if (state == RTCIceGatheringState.RTCIceGatheringStateComplete &&
          !completer.isCompleted) {
        completer.complete();
      }
    };

    final current = await pc.getLocalDescription();
    if (current != null &&
        current.sdp != null &&
        await pc.getIceGatheringState() ==
            RTCIceGatheringState.RTCIceGatheringStateComplete) {
      completer.complete();
    }

    var iceComplete = false;
    try {
      await completer.future.timeout(
        Duration(seconds: tuning.iceGatheringTimeoutSeconds.clamp(2, 30)),
      );
      iceComplete = true;
    } on TimeoutException {
      iceComplete = false;
    }

    final durationMs = DateTime.now().difference(started).inMilliseconds;
    final localDesc = await pc.getLocalDescription();
    final sdp = localDesc?.sdp ?? '';
    if (sdp.isEmpty) {
      throw StateError('Failed to generate local SDP description.');
    }

    _diagnostics = P2pIceDiagnosticsParser.parseFromSdp(
      sdp,
      gatheringDurationMs: durationMs,
      iceState: _diagnostics.iceState,
      peerState: _diagnostics.peerState,
    );
    onDiagnostics(_diagnostics);

    return P2pRtcPayload(
      sdp: sdp,
      sdpType: sdpType,
      iceComplete: iceComplete,
    );
  }

  // Sender step 1: create DataChannel, gather full vanilla ICE offer SDP.
  Future<P2pRtcPayload> createOffer({
    required String filePath,
    required P2pFileMetadata fileMeta,
  }) async {
    _sendFilePath = filePath;
    _fileMeta = fileMeta;
    onStateChanged(P2pTransferStatus.gatheringIce);

    final pc = await _createPeerConnection(
      P2pIceConfig(ordered: tuning.ordered),
    );
    _pc = pc;

    final init = RTCDataChannelInit()
      ..ordered = tuning.ordered
      ..binaryType = 'binary';
    final channel = await pc.createDataChannel('flexiyo_p2p_file', init);
    _attachDataChannel(channel, isSender: true);

    final offer = await pc.createOffer();
    await pc.setLocalDescription(offer);
    final payload = await _waitForIceComplete(pc, 'offer');
    onStateChanged(P2pTransferStatus.awaitingAccept);
    return payload;
  }

  // Sender step 2: apply receiver answer SDP and wait for DataChannel open.
  Future<void> applyAnswer(P2pRtcPayload answer) async {
    final pc = _pc;
    if (pc == null || _disposed) {
      throw StateError('PeerConnection is no longer active.');
    }
    onStateChanged(P2pTransferStatus.connecting);
    await pc.setRemoteDescription(
      RTCSessionDescription(answer.sdp, answer.sdpType),
    );
  }

  // Receiver step: apply sender offer SDP and gather full vanilla ICE answer SDP.
  Future<P2pRtcPayload> acceptOffer({
    required P2pSignalMessage offer,
  }) async {
    final fileMeta = offer.file;
    final offerRtc = offer.rtc;
    if (fileMeta == null || offerRtc == null) {
      throw StateError('Invalid P2P offer payload.');
    }
    _fileMeta = fileMeta;
    _bytesReceived = 0;
    _receiveHasher = P2pStreamingHasher();
    _receiveTracker = P2pThroughputTracker(totalBytes: fileMeta.size);
    _expectedSenderSha256 = fileMeta.sha256;

    if (!kIsWeb) {
      final tempDir = await getTemporaryDirectory();
      final safeName = _sanitizeFileName(fileMeta.name);
      final tempFile = File(p.join(tempDir.path, 'p2p_${transferId}_$safeName.part'));
      await tempFile.parent.create(recursive: true);
      if (await tempFile.exists()) await tempFile.delete();
      _receiveTempFile = tempFile;
      _receiveSink = tempFile.openWrite();
    }

    onStateChanged(P2pTransferStatus.gatheringIce);
    final pc = await _createPeerConnection(offer.config);
    _pc = pc;

    await pc.setRemoteDescription(
      RTCSessionDescription(offerRtc.sdp, offerRtc.sdpType),
    );
    final answer = await pc.createAnswer();
    await pc.setLocalDescription(answer);
    final payload = await _waitForIceComplete(pc, 'answer');
    onStateChanged(P2pTransferStatus.connecting);
    return payload;
  }

  void _attachDataChannel(RTCDataChannel channel, {required bool isSender}) {
    _dc = channel;
    channel.bufferedAmountLowThreshold = _lowBufferThreshold;

    channel.onDataChannelState = (RTCDataChannelState state) {
      if (_disposed) return;
      if (state == RTCDataChannelState.RTCDataChannelOpen) {
        onStateChanged(P2pTransferStatus.transferring);
        if (isSender && !_sendingStarted) {
          _sendingStarted = true;
          unawaited(_streamFileToChannel());
        } else if (!isSender) {
          _sendControl(const P2pControlPacket(type: 'ready'));
        }
      } else if (state == RTCDataChannelState.RTCDataChannelClosed &&
          !_transferFinished &&
          !_cancelled) {
        _fail('DataChannel closed before transfer completed.');
      }
    };

    channel.onMessage = (RTCDataChannelMessage message) {
      if (_disposed || _cancelled) return;
      if (message.isBinary) {
        if (!isSender) {
          unawaited(_handleBinaryChunk(message.binary));
        }
      } else {
        final control = P2pControlPacket.tryDecode(message.text);
        if (control != null) {
          unawaited(_handleControl(control, isSender: isSender));
        }
      }
    };
  }

  Future<void> _sendControl(P2pControlPacket packet) async {
    final dc = _dc;
    if (dc == null || _disposed) return;
    try {
      await dc.send(RTCDataChannelMessage(packet.encode()));
    } catch (_) {}
  }

  Future<void> _handleControl(
    P2pControlPacket control, {
    required bool isSender,
  }) async {
    switch (control.type) {
      case 'ready':
        if (isSender && !_sendingStarted) {
          _sendingStarted = true;
          unawaited(_streamFileToChannel());
        }
        break;
      case 'cancel':
        _cancelled = true;
        onStateChanged(P2pTransferStatus.cancelled);
        await dispose();
        break;
      case 'complete':
        if (!isSender) {
          _expectedSenderSha256 = control.sha256 ?? _expectedSenderSha256;
          _senderSignaledComplete = true;
          await _tryFinalizeReceive();
        }
        break;
      case 'ack':
        if (isSender && !_transferFinished) {
          _transferFinished = true;
          onStateChanged(P2pTransferStatus.completed);
          onCompleted(
            savedPath: _sendFilePath,
            sha256: control.sha256 ?? '',
            verified: true,
          );
          await dispose();
        }
        break;
    }
  }

  Future<void> _streamFileToChannel() async {
    final filePath = _sendFilePath;
    final meta = _fileMeta;
    final dc = _dc;
    if (filePath == null || meta == null || dc == null) {
      _fail('Missing file metadata for transfer.');
      return;
    }
    if (kIsWeb) {
      _fail('File streaming on Web is not enabled in this Android build.');
      return;
    }

    final file = File(filePath);
    if (!await file.exists()) {
      _fail('Selected file is no longer accessible.');
      return;
    }

    final hasher = P2pStreamingHasher();
    final tracker = P2pThroughputTracker(totalBytes: meta.size);
    final chunkSize = meta.chunkSize > 0 ? meta.chunkSize : kP2pDefaultChunkSize;
    var chunkIndex = 0;
    var bytesSent = 0;
    var lastProgressMs = 0;

    RandomAccessFile? raf;
    try {
      raf = await file.open(mode: FileMode.read);
      while (!_disposed && !_cancelled) {
        final chunk = await raf.read(chunkSize);
        if (chunk.isEmpty) break;

        await _waitForBufferSpace(dc);
        if (_disposed || _cancelled) break;

        hasher.add(chunk);
        final frame = P2pChunkFrame.encode(chunkIndex, chunk);
        await dc.send(RTCDataChannelMessage.fromBinary(frame));
        chunkIndex++;
        bytesSent += chunk.length;

        final nowMs = DateTime.now().millisecondsSinceEpoch;
        if (nowMs - lastProgressMs >= 120 || bytesSent >= meta.size) {
          lastProgressMs = nowMs;
          final stats = tracker.sample(bytesSent);
          onProgress(
            bytesTransferred: bytesSent,
            speedBytesPerSec: stats.speedBytesPerSec,
            etaSeconds: stats.etaSeconds,
          );
        }
      }

      if (_disposed || _cancelled) return;

      final digest = hasher.finalizeHex();
      onStateChanged(P2pTransferStatus.verifying);
      await _sendControl(P2pControlPacket(
        type: 'complete',
        sha256: digest,
        bytesReceived: bytesSent,
      ));
    } catch (e) {
      if (!_disposed && !_cancelled) {
        _fail('Failed while sending file: $e');
      }
    } finally {
      await raf?.close();
    }
  }

  Future<void> _waitForBufferSpace(RTCDataChannel dc) async {
    while (!_disposed && !_cancelled) {
      final buffered = dc.bufferedAmount ?? 0;
      if (buffered < _maxBufferedBytes) return;
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
  }

  Future<void> _handleBinaryChunk(Uint8List rawFrame) async {
    final frame = P2pChunkFrame.decode(rawFrame);
    final meta = _fileMeta;
    final sink = _receiveSink;
    if (frame == null || meta == null) return;

    final payload = frame.payload;
    if (sink != null) {
      sink.add(payload);
    }
    _receiveHasher?.add(payload);
    _bytesReceived += payload.length;

    final stats = _receiveTracker?.sample(_bytesReceived);
    onProgress(
      bytesTransferred: _bytesReceived,
      speedBytesPerSec: stats?.speedBytesPerSec ?? 0,
      etaSeconds: stats?.etaSeconds,
    );

    if (_senderSignaledComplete && _bytesReceived >= meta.size) {
      await _tryFinalizeReceive();
    }
  }

  Future<void> _tryFinalizeReceive() async {
    if (_receiveFinalized || _disposed || _cancelled) return;
    final meta = _fileMeta;
    if (meta == null) return;
    if (_bytesReceived < meta.size) return;
    _receiveFinalized = true;
    onStateChanged(P2pTransferStatus.verifying);

    String? finalPath;
    try {
      await _receiveSink?.flush();
      await _receiveSink?.close();
      _receiveSink = null;

      final digest = _receiveHasher?.finalizeHex() ?? '';
      final expected = _expectedSenderSha256;
      final verified = expected == null || expected.isEmpty || digest == expected;

      final tempFile = _receiveTempFile;
      if (tempFile != null && await tempFile.exists()) {
        final targetDir = await _resolveDownloadDirectory();
        final safeName = _sanitizeFileName(meta.name);
        final destFile = _uniqueFile(targetDir, safeName);
        await tempFile.copy(destFile.path);
        await tempFile.delete();
        finalPath = destFile.path;
      }

      if (!verified) {
        _fail('SHA256 verification mismatch. File may be corrupted.');
        return;
      }

      _transferFinished = true;
      await _sendControl(P2pControlPacket(
        type: 'ack',
        sha256: digest,
        bytesReceived: _bytesReceived,
      ));
      onStateChanged(P2pTransferStatus.completed);
      onCompleted(
        savedPath: finalPath,
        sha256: digest,
        verified: verified,
      );
      await dispose();
    } catch (e) {
      _fail('Failed to save received file: $e');
    }
  }

  Future<Directory> _resolveDownloadDirectory() async {
    if (Platform.isAndroid) {
      final ext = await getExternalStorageDirectory();
      if (ext != null) {
        final dir = Directory(p.join(ext.path, 'FlexiyoTransfers'));
        await dir.create(recursive: true);
        return dir;
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'FlexiyoTransfers'));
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

  String _sanitizeFileName(String raw) {
    final base = p.basename(raw.trim());
    if (base.isEmpty) return 'transfer.bin';
    return base.replaceAll(RegExp(r'[^a-zA-Z0-9._\- ]'), '_');
  }

  void _fail(String message) {
    if (_disposed || _transferFinished) return;
    _transferFinished = true;
    onStateChanged(P2pTransferStatus.failed);
    onError(message);
    unawaited(dispose());
  }

  Future<void> cancel() async {
    if (_disposed) return;
    _cancelled = true;
    await _sendControl(const P2pControlPacket(type: 'cancel'));
    onStateChanged(P2pTransferStatus.cancelled);
    await dispose();
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    try {
      await _receiveSink?.close();
    } catch (_) {}
    _receiveSink = null;
    try {
      await _dc?.close();
    } catch (_) {}
    _dc = null;
    try {
      await _pc?.close();
    } catch (_) {}
    _pc = null;
  }
}
