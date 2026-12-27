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

  final List<RTCIceCandidate> _pendingRemoteCandidates = <RTCIceCandidate>[];
  bool _remoteDescriptionSet = false;
  bool _hasLocalOffer = false;
  bool _hasRemoteAnswer = false;
  bool _renderersReady = false;
  bool _disposed = false;

  bool get hasLocalOffer => _hasLocalOffer;
  bool get hasRemoteAnswer => _hasRemoteAnswer;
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
    localRenderer.srcObject = null;
    localRenderer.srcObject = stream;
    onRenderersUpdated?.call();
  }

  Future<RTCPeerConnection> _ensurePeerConnection() async {
    if (_pc != null) return _pc!;
    final config = await buildCallIceConfig();
    final pc = await createPeerConnection(config);
    _pc = pc;

    final audioTracks = _localAudioStream?.getAudioTracks() ?? const [];
    for (final track in audioTracks) {
      await pc.addTrack(track, _localAudioStream!);
    }

    final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (videoTracks.isNotEmpty) {
      _videoSender = await pc.addTrack(videoTracks.first, _localCameraStream!);
    } else {
      // Pre negotiate video transceiver so mid call camera and screen share only need replaceTrack without renegotiation.
      try {
        final transceiver = await pc.addTransceiver(
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendRecv,
          ),
        );
        _videoSender = transceiver.sender;
      } catch (_) {}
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
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams.first;
      } else {
        _remoteStream ??= await createLocalMediaStream('remote_stream');
        await _remoteStream!.addTrack(event.track);
      }
      if (event.track.kind == 'video') {
        event.track.enabled = true;
        remoteRenderer.srcObject = null;
        remoteRenderer.srcObject = _remoteStream;
        event.track.onMute = () => onRemoteVideoChanged?.call(false);
        event.track.onUnMute = () => onRemoteVideoChanged?.call(true);
        onRemoteVideoChanged?.call(true);
        onRenderersUpdated?.call();
      } else if (event.track.kind == 'audio') {
        event.track.enabled = true;
        remoteRenderer.srcObject ??= _remoteStream;
        onRenderersUpdated?.call();
      }
    };

    return pc;
  }

  Future<RTCSessionDescription> createOffer() async {
    final pc = await _ensurePeerConnection();
    final offer = await pc.createOffer(<String, dynamic>{
      'offerToReceiveAudio': 1,
      'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(offer);
    _hasLocalOffer = true;
    return offer;
  }

  Future<RTCSessionDescription?> getLocalOffer() async {
    final pc = _pc;
    if (pc == null) return null;
    final desc = await pc.getLocalDescription();
    if (desc == null || desc.type != 'offer') return null;
    return desc;
  }

  Future<RTCSessionDescription> acceptRemoteOffer({
    required String sdp,
    required String type,
  }) async {
    final pc = await _ensurePeerConnection();
    await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
    _remoteDescriptionSet = true;
    await _flushPendingCandidates();
    final answer = await pc.createAnswer(<String, dynamic>{
      'offerToReceiveAudio': 1,
      'offerToReceiveVideo': 1,
    });
    await pc.setLocalDescription(answer);
    return answer;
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
        final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
        if (videoTracks.isNotEmpty) {
          final track = videoTracks.first;
          if (_videoSender != null) {
            await _videoSender!.replaceTrack(track);
          } else if (_pc != null) {
            _videoSender = await _pc!.addTrack(track, _localCameraStream!);
            onRenegotiationNeeded?.call();
          }
        }
      } else {
        for (final track in _localCameraStream!.getVideoTracks()) {
          track.enabled = true;
        }
        if (_localScreenStream == null) {
          localRenderer.srcObject = _localCameraStream;
        }
      }
      return true;
    }

    final tracks = _localCameraStream?.getVideoTracks() ?? const [];
    for (final track in tracks) {
      track.enabled = false;
    }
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
      if (_videoSender != null) {
        await _videoSender!.replaceTrack(track);
      } else if (_pc != null) {
        _videoSender = await _pc!.addTrack(track, stream);
        onRenegotiationNeeded?.call();
      }
      localRenderer.srcObject = stream;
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
      await _videoSender?.replaceTrack(cameraTracks.first);
      localRenderer.srcObject = _localCameraStream;
    } else if (_videoSender != null) {
      await _videoSender!.replaceTrack(null);
      localRenderer.srcObject = null;
    }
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
