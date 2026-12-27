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
  Future<void> _sdpChain = Future<void>.value();
  bool _remoteDescriptionSet = false;
  bool _hasLocalOffer = false;
  bool _hasRemoteAnswer = false;
  bool _makingOffer = false;
  bool _ignoreOffer = false;
  bool _renderersReady = false;
  bool _disposed = false;
  bool _isScreenSharing = false;

  bool get hasLocalOffer => _hasLocalOffer;
  bool get hasRemoteAnswer => _hasRemoteAnswer;
  bool get makingOffer => _makingOffer;

  bool get hasLocalVideo {
    final stream = _localCameraStream;
    if (stream == null) return false;
    return stream.getVideoTracks().any(_isLiveTrack);
  }

  bool get hasRemoteVideo {
    final stream = _remoteStream;
    if (stream == null) return false;
    return stream.getVideoTracks().any(_isLiveTrack);
  }

  void Function(RTCIceCandidate candidate)? onIceCandidate;
  void Function(RTCPeerConnectionState state)? onConnectionState;
  void Function(RTCIceConnectionState state)? onIceConnectionState;
  void Function(bool hasRemoteVideo)? onRemoteVideoChanged;
  void Function()? onRenderersUpdated;
  void Function()? onRenegotiationNeeded;
  void Function()? onLocalScreenShareEnded;

  bool _isLiveTrack(MediaStreamTrack track) {
    final rs = track.kind == 'video' ? track.enabled : true;
    return rs;
  }

  Future<T> _enqueueSdp<T>(Future<T> Function() op) {
    final completer = Completer<T>();
    _sdpChain = _sdpChain.then((_) async {
      try {
        completer.complete(await op());
      } catch (err, st) {
        completer.completeError(err, st);
      }
    });
    return completer.future;
  }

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
    if (_disposed) return;
    final hasLiveAudio =
        _localAudioStream?.getAudioTracks().isNotEmpty ?? false;
    if (!hasLiveAudio) {
      _localAudioStream = await navigator.mediaDevices.getUserMedia(
        <String, dynamic>{
          'audio': <String, dynamic>{
            'echoCancellation': true,
            'noiseSuppression': true,
            'autoGainControl': true,
          },
          'video': false,
        },
      );
    }

    if (videoEnabled) {
      await _startCameraStream(frontCamera: frontCamera);
    }
  }

  Future<void> _startCameraStream({required bool frontCamera}) async {
    final existing = _localCameraStream;
    if (existing != null) {
      await _stopAndDisposeStream(existing);
      _localCameraStream = null;
    }

    MediaStream? stream;
    try {
      stream = await navigator.mediaDevices.getUserMedia(
        <String, dynamic>{
          'audio': false,
          'video': <String, dynamic>{
            'facingMode': frontCamera ? 'user' : 'environment',
            'width': <String, dynamic>{'ideal': 1280},
            'height': <String, dynamic>{'ideal': 720},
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
    if (_disposed) {
      await _stopAndDisposeStream(stream);
      return;
    }
    _localCameraStream = stream;
    for (final track in stream.getVideoTracks()) {
      track.enabled = true;
    }
    if (!_isScreenSharing) {
      localRenderer.srcObject = stream;
    }
    onRenderersUpdated?.call();
  }

  Future<MediaStream> _ensureRemoteStream() async {
    _remoteStream ??= await createLocalMediaStream('remote_unified');
    return _remoteStream!;
  }

  Future<RTCPeerConnection> _ensurePeerConnection({
    bool createVideoTransceiver = true,
  }) async {
    if (_pc != null) return _pc!;
    final config = await buildCallIceConfig();
    if (_disposed) {
      throw StateError('CallWebRtcService disposed');
    }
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
      final activeVideo = _currentLocalVideoTrack();
      final activeStream =
          _localScreenStream ?? _localCameraStream;
      try {
        final transceiver = await pc.addTransceiver(
          track: activeVideo,
          kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
          init: RTCRtpTransceiverInit(
            direction: TransceiverDirection.SendRecv,
            streams: activeVideo != null && activeStream != null
                ? <MediaStream>[activeStream]
                : const <MediaStream>[],
          ),
        );
        _videoTransceiver = transceiver;
        _videoSender = transceiver.sender;
      } catch (_) {
        if (activeVideo != null && activeStream != null) {
          _videoSender = await pc.addTrack(activeVideo, activeStream);
        } else {
          final transceiver = await pc.addTransceiver(
            kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
            init: RTCRtpTransceiverInit(
              direction: TransceiverDirection.SendRecv,
            ),
          );
          _videoTransceiver = transceiver;
          _videoSender = transceiver.sender;
        }
      }
    }

    pc.onIceCandidate = (RTCIceCandidate candidate) {
      if (_disposed) return;
      if (candidate.candidate == null || candidate.candidate!.isEmpty) return;
      onIceCandidate?.call(candidate);
    };

    pc.onConnectionState = (RTCPeerConnectionState state) {
      if (_disposed) return;
      onConnectionState?.call(state);
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (_disposed) return;
      onIceConnectionState?.call(state);
    };

    pc.onTrack = (RTCTrackEvent event) async {
      if (_disposed) return;
      final track = event.track;
      // Keep a single unified remote stream so audio and video tracks never overwrite each other.
      final remote = await _ensureRemoteStream();
      final existingSameId =
          remote.getTracks().any((t) => t.id == track.id && t.kind == track.kind);
      if (!existingSameId) {
        if (track.kind == 'video') {
          for (final old in List<MediaStreamTrack>.from(remote.getVideoTracks())) {
            try {
              await remote.removeTrack(old);
            } catch (_) {}
          }
        }
        await remote.addTrack(track);
      }
      if (track.kind == 'video') {
        track.enabled = true;
        _refreshRemoteRenderer();
        track.onUnMute = () {
          if (_disposed) return;
          _refreshRemoteRenderer();
          onRemoteVideoChanged?.call(true);
          onRenderersUpdated?.call();
        };
        track.onMute = () {
          if (_disposed) return;
          onRenderersUpdated?.call();
        };
        track.onEnded = () {
          if (_disposed) return;
          onRemoteVideoChanged?.call(hasRemoteVideo);
          onRenderersUpdated?.call();
        };
        if (track.muted != true) {
          onRemoteVideoChanged?.call(true);
        }
        onRenderersUpdated?.call();
      } else if (track.kind == 'audio') {
        track.enabled = true;
        remoteRenderer.srcObject ??= remote;
        onRenderersUpdated?.call();
      }
    };

    return pc;
  }

  void _refreshRemoteRenderer() {
    final remote = _remoteStream;
    if (remote == null || _disposed || !_renderersReady) return;
    remoteRenderer.srcObject = remote;
  }

  MediaStreamTrack? _currentLocalVideoTrack() {
    final screenTracks = _localScreenStream?.getVideoTracks() ?? const [];
    if (screenTracks.isNotEmpty) return screenTracks.first;
    final camTracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (camTracks.isNotEmpty && camTracks.first.enabled) return camTracks.first;
    return null;
  }

  Future<RTCSessionDescription?> createOffer({bool iceRestart = false}) {
    return _enqueueSdp<RTCSessionDescription?>(() async {
      if (_disposed) return null;
      final pc = await _ensurePeerConnection();
      final state = await pc.getSignalingState();
      if (!iceRestart &&
          state != null &&
          state != RTCSignalingState.RTCSignalingStateStable) {
        return null;
      }
      _makingOffer = true;
      try {
        await _ensureVideoTransceiverSendRecv();
        final offer = await pc.createOffer(<String, dynamic>{
          'offerToReceiveAudio': 1,
          'offerToReceiveVideo': 1,
          if (iceRestart) 'iceRestart': true,
        });
        await pc.setLocalDescription(offer);
        _hasLocalOffer = true;
        return offer;
      } finally {
        _makingOffer = false;
      }
    });
  }

  Future<void> _ensureVideoTransceiverSendRecv() async {
    final pc = _pc;
    if (pc == null) return;
    if (_videoTransceiver == null) {
      await _locateVideoTransceiver();
    }
    final transceiver = _videoTransceiver;
    if (transceiver == null) return;
    try {
      final dir = await transceiver.getDirection();
      if (dir != TransceiverDirection.SendRecv) {
        await transceiver.setDirection(TransceiverDirection.SendRecv);
      }
    } catch (_) {}
  }

  Future<bool> _videoTransceiverIsSending() async {
    final transceiver = _videoTransceiver;
    if (transceiver == null) return false;
    try {
      final current = await transceiver.getCurrentDirection();
      return current == TransceiverDirection.SendRecv ||
          current == TransceiverDirection.SendOnly;
    } catch (_) {
      return false;
    }
  }

  Future<void> _locateVideoTransceiver() async {
    final pc = _pc;
    if (pc == null) return;
    try {
      final transceivers = await pc.getTransceivers();
      for (final t in transceivers) {
        final senderKind = t.sender.track?.kind;
        final receiverKind = t.receiver.track?.kind;
        if (senderKind == 'video' || receiverKind == 'video') {
          _videoTransceiver = t;
          _videoSender = t.sender;
          return;
        }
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
  }) {
    return _enqueueSdp<RTCSessionDescription?>(() async {
      if (_disposed) return null;
      final pc = await _ensurePeerConnection(createVideoTransceiver: false);
      final state = await pc.getSignalingState();
      final offerCollision = _makingOffer ||
          (state != null && state != RTCSignalingState.RTCSignalingStateStable);
      _ignoreOffer = !polite && offerCollision;
      if (_ignoreOffer) {
        return null;
      }
      if (offerCollision) {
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
    });
  }

  Future<void> _bindRemoteVideoTransceiver() async {
    final pc = _pc;
    if (pc == null) return;
    await _locateVideoTransceiver();
    final transceiver = _videoTransceiver;
    if (transceiver == null) return;
    try {
      final dir = await transceiver.getDirection();
      if (dir != TransceiverDirection.SendRecv) {
        await transceiver.setDirection(TransceiverDirection.SendRecv);
      }
      final activeTrack = _currentLocalVideoTrack();
      if (activeTrack != null) {
        await transceiver.sender.replaceTrack(activeTrack);
      }
    } catch (_) {}
  }

  Future<bool> applyRemoteAnswer({
    required String sdp,
    required String type,
  }) {
    return _enqueueSdp<bool>(() async {
      final pc = _pc;
      if (pc == null || _disposed) return false;
      final state = await pc.getSignalingState();
      if (state != RTCSignalingState.RTCSignalingStateHaveLocalOffer) {
        return false;
      }
      await pc.setRemoteDescription(RTCSessionDescription(sdp, type));
      _remoteDescriptionSet = true;
      _hasRemoteAnswer = true;
      await _flushPendingCandidates();
      return true;
    });
  }

  Future<void> addRemoteIceCandidate(Map<String, dynamic> map) async {
    if (_disposed || _ignoreOffer) return;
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
    if (_disposed) return false;
    if (enabled) {
      final existingTracks =
          _localCameraStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
      if (existingTracks.isEmpty) {
        await _startCameraStream(frontCamera: frontCamera);
      } else {
        for (final track in existingTracks) {
          track.enabled = true;
        }
      }
      final videoTracks = _localCameraStream?.getVideoTracks() ?? const [];
      if (videoTracks.isNotEmpty) {
        final track = videoTracks.first;
        await _attachLocalVideoTrack(track, _localCameraStream!);
        if (!_isScreenSharing) {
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
    if (!_isScreenSharing) {
      await _videoSender?.replaceTrack(null);
      localRenderer.srcObject = null;
    }
    onRenderersUpdated?.call();
    return false;
  }

  Future<void> _attachLocalVideoTrack(
    MediaStreamTrack track,
    MediaStream stream,
  ) async {
    final pc = _pc;
    if (pc == null || _disposed) return;

    await _ensureVideoTransceiverSendRecv();
    final alreadySending = await _videoTransceiverIsSending();
    if (_videoSender != null) {
      await _videoSender!.replaceTrack(track);
      if (!alreadySending || kIsWeb) {
        onRenegotiationNeeded?.call();
      }
      return;
    }

    try {
      final transceiver = await pc.addTransceiver(
        track: track,
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(
          direction: TransceiverDirection.SendRecv,
          streams: <MediaStream>[stream],
        ),
      );
      _videoTransceiver = transceiver;
      _videoSender = transceiver.sender;
    } catch (_) {
      _videoSender = await pc.addTrack(track, stream);
    }
    onRenegotiationNeeded?.call();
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
    if (_disposed) return false;
    try {
      final stream = await navigator.mediaDevices.getDisplayMedia(
        <String, dynamic>{
          'video': <String, dynamic>{
            'width': <String, dynamic>{'ideal': 1280},
            'height': <String, dynamic>{'ideal': 720},
            'frameRate': <String, dynamic>{'ideal': 30},
          },
          'audio': false,
        },
      );
      final screenTracks = stream.getVideoTracks();
      if (screenTracks.isEmpty || _disposed) {
        await _stopAndDisposeStream(stream);
        return false;
      }
      final prev = _localScreenStream;
      if (prev != null) {
        await _stopAndDisposeStream(prev);
      }
      _localScreenStream = stream;
      _isScreenSharing = true;
      final track = screenTracks.first;
      track.enabled = true;
      track.onEnded = () {
        if (_disposed || _localScreenStream != stream) return;
        onLocalScreenShareEnded?.call();
      };
      await _attachLocalVideoTrack(track, stream);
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
    _isScreenSharing = false;
    if (screen != null) {
      for (final track in screen.getTracks()) {
        track.onEnded = null;
      }
      await _stopAndDisposeStream(screen);
    }

    final cameraTracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (restoreCamera && cameraTracks.isNotEmpty) {
      cameraTracks.first.enabled = true;
      await _attachLocalVideoTrack(cameraTracks.first, _localCameraStream!);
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

  Future<void> _stopAndDisposeStream(MediaStream stream) async {
    for (final t in stream.getTracks()) {
      try {
        await t.stop();
      } catch (_) {}
    }
    try {
      await stream.dispose();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _disposed = true;
    onIceCandidate = null;
    onConnectionState = null;
    onIceConnectionState = null;
    onRemoteVideoChanged = null;
    onRenderersUpdated = null;
    onRenegotiationNeeded = null;
    onLocalScreenShareEnded = null;
    _pendingRemoteCandidates.clear();
    _remoteDescriptionSet = false;
    _isScreenSharing = false;

    final screen = _localScreenStream;
    _localScreenStream = null;
    if (screen != null) {
      for (final t in screen.getTracks()) {
        t.onEnded = null;
      }
      await _stopAndDisposeStream(screen);
    }

    final camera = _localCameraStream;
    _localCameraStream = null;
    if (camera != null) {
      await _stopAndDisposeStream(camera);
    }

    final audio = _localAudioStream;
    _localAudioStream = null;
    if (audio != null) {
      await _stopAndDisposeStream(audio);
    }

    final remote = _remoteStream;
    _remoteStream = null;
    if (remote != null) {
      try {
        await remote.dispose();
      } catch (_) {}
    }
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
