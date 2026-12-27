import 'dart:async';

import 'package:flexiyo/features/calls/models/call_models.dart';
import 'package:flexiyo/features/calls/services/call_ice_config.dart';
import 'package:flexiyo/features/calls/services/call_platform_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class CallWebRtcService {
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();

  RTCPeerConnection? _pc;
  MediaStream? _localAudioStream;
  MediaStream? _localCameraStream;
  MediaStream? _localScreenStream;
  MediaStream? _remoteStream;
  RTCRtpSender? _videoSender;
  RTCRtpTransceiver? _videoTransceiver;

  final List<RTCIceCandidate> _pendingRemoteCandidates = <RTCIceCandidate>[];
  bool _remoteDescriptionSet = false;
  bool _hasLocalOffer = false;
  bool _hasRemoteAnswer = false;
  bool _makingOffer = false;
  bool _renderersReady = false;
  bool _disposed = false;

  bool get hasLocalOffer => _hasLocalOffer;
  bool get hasRemoteAnswer => _hasRemoteAnswer;
  bool get makingOffer => _makingOffer;
  bool get hasLocalVideo {
    final stream = _localCameraStream;
    if (stream == null) return false;
    return stream.getVideoTracks().isNotEmpty;
  }

  bool get hasRemoteVideo {
    final stream = _remoteStream;
    if (stream == null) return false;
    return stream.getVideoTracks().isNotEmpty;
  }

  void Function(RTCIceCandidate candidate)? onIceCandidate;
  void Function(RTCPeerConnectionState state)? onConnectionState;
  void Function(bool hasRemoteVideo)? onRemoteVideoChanged;
  void Function()? onRenderersUpdated;
  void Function()? onRenegotiationNeeded;

  Future<void> ensureRenderers() async {
    if (_renderersReady || _disposed) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersReady = true;
  }

  Future<void> prepareLocalMedia({
    required bool videoEnabled,
    required bool frontCamera,
  }) async {
    await ensureRenderers();
    _localAudioStream ??= await navigator.mediaDevices.getUserMedia(
      <String, dynamic>{
        'audio': <String, dynamic>{
          'echoCancellation': true,
          'noiseSuppression': true,
          'autoGainControl': true,
        },
        'video': false,
      },
    );

    if (videoEnabled) {
      await _startCameraStream(frontCamera: frontCamera);
    }
  }

  Future<void> _startCameraStream({required bool frontCamera}) async {
    MediaStream? stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia(
        <String, dynamic>{
          'audio': false,
          'video': <String, dynamic>{
            'facingMode': frontCamera ? 'user' : 'environment',
            'width': <String, dynamic>{'ideal': 640},
            'height': <String, dynamic>{'ideal': 480},
            'frameRate': <String, dynamic>{'ideal': 30},
          },
        },
      );
    } catch (_) {
      try {
        stream = await navigator.mediaDevices.getUserMedia(
          <String, dynamic>{
            'audio': false,
            'video': <String, dynamic>{
              'facingMode': frontCamera ? 'user' : 'environment',
            },
          },
        );
      } catch (_) {
        stream = await navigator.mediaDevices.getUserMedia(
          <String, dynamic>{
            'audio': false,
            'video': true,
          },
        );
      }
    }
    _localCameraStream = stream;
    for (final track in stream.getVideoTracks()) {
      track.enabled = true;
    }
    localRenderer.srcObject = stream;
    onRenderersUpdated?.call();
  }

  Future<RTCPeerConnection> _ensurePeerConnection({
    bool createVideoTransceiver = true,
  }) async {
    if (_pc != null) return _pc!;
    final config = await buildCallIceConfig();
    final pc = await createPeerConnection(<String, dynamic>{
      ...config,
      'sdpSemantics': 'unified-plan',
    });
    _pc = pc;

    final audioTracks = _localAudioStream?.getAudioTracks() ?? const [];
    for (final track in audioTracks) {
      await pc.addTrack(track, _localAudioStream!);
    }

    if (createVideoTransceiver) {
      final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
      try {
        final transceiver = await pc.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendRecv,
            streams: videoTracks.isNotEmpty && _localCameraStream != null
                ? <MediaStream>[_localCameraStream!]
                : const <MediaStream>[],
          ),
        );
        _videoTransceiver = transceiver;
        _videoSender = transceiver.sender;
        if (videoTracks.isNotEmpty) {
          await transceiver.sender.replaceTrack(videoTracks.first);
        }
      } catch (_) {
        if (videoTracks.isNotEmpty && _localCameraStream != null) {
          _videoSender =
              await pc.addTrack(videoTracks.first, _localCameraStream!);
        }
      }
    }

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (_disposed) return;
      onIceCandidate?.call(candidate);
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (_disposed) return;
      onConnectionState?.call(state);
    };

    pc.onTrack = (RTCTrackEvent event) async {
      if (_disposed) return;
      final track = event.track;
      if (event.streams.isNotEmpty) {
        final incomingStream = event.streams.first;
        _remoteStream = incomingStream;
      } else {
        _remoteStream ??= await createLocalMediaStream('remote_stream');
        final exists = _remoteStream!
            .getTracks()
            .any((t) => t.id == track.id && t.kind == track.kind);
        if (!exists) {
          await _remoteStream!.addTrack(track);
        }
      }
      if (track.kind == 'video') {
        track.enabled = true;
        if (remoteRenderer.srcObject?.id != _remoteStream?.id) {
          remoteRenderer.srcObject = _remoteStream;
        }
        track.onUnMute = () {
          if (_disposed) return;
          if (remoteRenderer.srcObject?.id != _remoteStream?.id) {
            remoteRenderer.srcObject = _remoteStream;
          }
          onRemoteVideoChanged?.call(true);
          onRenderersUpdated?.call();
        };
        onRemoteVideoChanged?.call(true);
        onRenderersUpdated?.call();
      } else if (track.kind == 'audio') {
        track.enabled = true;
        remoteRenderer.srcObject ??= _remoteStream;
        onRenderersUpdated?.call();
      }
    };

    return pc;
  }

  Future<RTCSessionDescription> createOffer() async {
    final pc = await _ensurePeerConnection();
    _makingOffer = true;
    try {
      await _ensureVideoTransceiverSendRecv();
      final offer = await pc.createOffer(<String, dynamic>{
        'offerToReceiveAudio': 1,
        'offerToReceiveVideo': 1,
      });
      await pc.setLocalDescription(offer);
      _hasLocalOffer = true;
      return offer;
    } finally {
      _makingOffer = false;
    }
  }

  Future<void> _ensureVideoTransceiverSendRecv() async {
    final transceiver = _videoTransceiver;
    if (transceiver == null) return;
    try {
      final dir = await transceiver.getDirection();
      if (dir != TransceiverDirection.SendRecv) {
        await transceiver.setDirection(TransceiverDirection.SendRecv);
      }
    } catch (_) {}
  }

  Future<RTCSessionDescription?> getLocalOffer() async {
    final pc = _pc;
    if (pc == null) return null;
    final desc = await pc.getLocalDescription();
    if (desc == null || desc.type != 'offer') return null;
    return desc;
  }

  Future<RTCSessionDescription?> acceptRemoteOffer({
    required String sdp,
    required String type,
    bool polite = true,
  }) async {
    final pc = await _ensurePeerConnection(createVideoTransceiver: false);
    final state = await pc.getSignalingState();
    final offerCollision = _makingOffer ||
        (state != null && state != RTCSignalingState.RTCSignalingStateStable);
    if (offerCollision) {
      if (!polite) return null;
      try {
        await pc.setLocalDescription(RTCSessionDescription('', 'rollback'));
      } catch (_) {}
    }

    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    _remoteDescriptionSet = true;
    await _bindRemoteVideoTransceiver();
    await _flushPendingCandidates();
    final answer = await pc.createAnswer(<String, dynamic>{
      'offerToReceiveAudio': 1,
      'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(answer);
    return answer;
  }

  Future<void> _bindRemoteVideoTransceiver() async {
    final pc = _pc;
    if (pc == null) return;
    try {
      final transceivers = await pc.getTransceivers();
      for (final t in transceivers) {
        if (t.sender.track?.kind == 'video' ||
            t.receiver.track?.kind == 'video') {
          _videoTransceiver = t;
          _videoSender = t.sender;
          final dir = await t.getDirection();
          if (dir != TransceiverDirection.SendRecv) {
            await t.setDirection(TransceiverDirection.SendRecv);
          }
          final cameraTracks = _localCameraStream?.getVideoTracks() ?? const [];
          final screenTracks = _localScreenStream?.getVideoTracks() ?? const [];
          final activeTrack = screenTracks.isNotEmpty
              ? screenTracks.first
              : (cameraTracks.isNotEmpty ? cameraTracks.first : null);
          if (activeTrack != null) {
            await t.sender.replaceTrack(activeTrack);
          }
          break;
        }
      }
    } catch (_) {}
  }

  Future<void> applyRemoteAnswer({
    required String sdp,
    required String type,
  }) async {
    final pc = _pc;
    if (pc == null) return;
    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    _remoteDescriptionSet = true;
    _hasRemoteAnswer = true;
    await _flushPendingCandidates();
  }

  Future<void> addRemoteIceCandidate(Map<String, dynamic> map) async {
    final candidateStr = map['candidate']?.toString();
    if (candidateStr == null || candidateStr.isEmpty) return;
    final candidate = RTCIceCandidate(
      candidateStr,
      map['sdpMid']?.toString(),
      map['sdpMLineIndex'] is int
          ? map['sdpMLineIndex'] as int
          : int.tryParse(map['sdpMLineIndex']?.toString() ?? ''),
    );
    if (_pc == null || !_remoteDescriptionSet) {
      _pendingRemoteCandidates.add(candidate);
      return;
    }
    try {
      await _pc!.addCandidate(candidate);
    } catch (_) {}
  }

  Future<void> _flushPendingCandidates() async {
    final pc = _pc;
    if (pc == null || _pendingRemoteCandidates.isEmpty) return;
    final queue = List<RTCIceCandidate>.from(_pendingRemoteCandidates);
    _pendingRemoteCandidates.clear();
    for (final candidate in queue) {
      try {
        await pc.addCandidate(candidate);
      } catch (_) {}
    }
  }

  void setMicEnabled(bool enabled) {
    final tracks = _localAudioStream?.getAudioTracks() ?? const [];
    for (final track in tracks) {
      track.enabled = enabled;
    }
  }

  Future<bool> setCameraEnabled({
    required bool enabled,
    required bool frontCamera,
  }) async {
    if (enabled) {
      if (_localCameraStream == null) {
        await _startCameraStream(frontCamera: frontCamera);
      } else {
        for (final track in _localCameraStream!.getVideoTracks()) {
          track.enabled = true;
        }
      }
      final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
      if (videoTracks.isNotEmpty) {
        final track = videoTracks.first;
        await _ensureVideoTransceiverSendRecv();
        if (_videoSender != null) {
          await _videoSender!.replaceTrack(track);
          if (kIsWeb) {
            onRenegotiationNeeded?.call();
          }
        } else if (_pc != null) {
          _videoSender = await _pc!.addTrack(track, _localCameraStream!);
          onRenegotiationNeeded?.call();
        }
        if (_localScreenStream == null) {
          localRenderer.srcObject = _localCameraStream;
        }
        onRenderersUpdated?.call();
      }
      return true;
    }

    final tracks = _localCameraStream?.getVideoTracks() ?? const [];
    for (final track in tracks) {
      track.enabled = false;
    }
    if (_localScreenStream == null) {
      localRenderer.srcObject = null;
    }
    onRenderersUpdated?.call();
    return false;
  }

  Future<void> switchCamera() async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    final tracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (tracks.isEmpty) return;
    try {
      await Helper.switchCamera(tracks.first);
    } catch (_) {}
  }

  Future<bool> startScreenShare() async {
    try {
      final stream = await navigator.mediaDevices.getDisplayMedia(
        <String, dynamic>{
          'video': true,
          'audio': false,
        },
      );
      final screenTracks = stream.getVideoTracks();
      if (screenTracks.isEmpty) {
        await stream.dispose();
        return false;
      }
      _localScreenStream = stream;
      final track = screenTracks.first;
      track.enabled = true;
      track.onEnded = () {
        if (_disposed || _localScreenStream == null) return;
        unawaited(stopScreenShare(restoreCamera: hasLocalVideo));
      };
      await _ensureVideoTransceiverSendRecv();
      if (_videoSender == null && _pc != null) {
        final senders = await _pc!.getSenders();
        for (final s in senders) {
          if (s.track?.kind == 'video') {
            _videoSender = s;
            break;
          }
        }
      }
      if (_videoSender != null) {
        await _videoSender!.replaceTrack(track);
        if (kIsWeb) {
          onRenegotiationNeeded?.call();
        }
      } else if (_pc != null) {
        _videoSender = await _pc!.addTrack(track, stream);
        onRenegotiationNeeded?.call();
      }
      localRenderer.srcObject = stream;
      onRenderersUpdated?.call();
      return true;
    } catch (err) {
      debugPrint('[Calls] startScreenShare error: $err');
      return false;
    }
  }

  Future<void> stopScreenShare({required bool restoreCamera}) async {
    final screen = _localScreenStream;
    _localScreenStream = null;
    if (screen != null) {
      for (final track in screen.getTracks()) {
        await track.stop();
      }
      await screen.dispose();
    }

    final cameraTracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (restoreCamera && cameraTracks.isNotEmpty) {
      cameraTracks.first.enabled = true;
      await _ensureVideoTransceiverSendRecv();
      await _videoSender?.replaceTrack(cameraTracks.first);
      localRenderer.srcObject = _localCameraStream;
    } else if (_videoSender != null) {
      await _videoSender!.replaceTrack(null);
      localRenderer.srcObject = null;
    }
    onRenderersUpdated?.call();
  }

  Future<void> applyAudioRoute(AudioRoute route) async {
    final remoteAudio = _remoteStream?.getAudioTracks() ?? const [];
    final muteOutput = route == AudioRoute.muted;
    for (final track in remoteAudio) {
      track.enabled = !muteOutput;
    }
    if (muteOutput) return;
    await CallPlatformBridge.setAudioRoute(route);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        await Helper.setSpeakerphoneOn(route == AudioRoute.speaker);
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    onIceCandidate = null;
    onConnectionState = null;
    onRemoteVideoChanged = null;
    onRenegotiationNeeded = null;
    _pendingRemoteCandidates.clear();
    _remoteDescriptionSet = false;

    final screen = _localScreenStream;
    _localScreenStream = null;
    if (screen != null) {
      for (final t in screen.getTracks()) {
        try {
          await t.stop();
        } catch (_) {}
      }
      try {
        await screen.dispose();
      } catch (_) {}
    }

    final camera = _localCameraStream;
    _localCameraStream = null;
    if (camera != null) {
      for (final t in camera.getTracks()) {
        try {
          await t.stop();
        } catch (_) {}
      }
      try {
        await camera.dispose();
      } catch (_) {}
    }

    final audio = _localAudioStream;
    _localAudioStream = null;
    if (audio != null) {
      for (final t in audio.getTracks()) {
        try {
          await t.stop();
        } catch (_) {}
      }
      try {
        await audio.dispose();
      } catch (_) {}
    }

    _remoteStream = null;
    _videoSender = null;
    _videoTransceiver = null;

    final pc = _pc;
    _pc = null;
    if (pc != null) {
      try {
        await pc.close();
      } catch (_) {}
      try {
        await pc.dispose();
      } catch (_) {}
    }

    if (_renderersReady) {
      localRenderer.srcObject = null;
      remoteRenderer.srcObject = null;
      try {
        await localRenderer.dispose();
      } catch (_) {}
      try {
        await remoteRenderer.dispose();
      } catch (_) {}
      _renderersReady = false;
    }

    await CallPlatformBridge.resetAudioMode();
  }
}
