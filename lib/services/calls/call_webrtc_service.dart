import 'dart:async';

import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/services/calls/call_ice_config.dart';
import 'package:flexiyo/services/calls/call_platform_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

class CallWebRtcService {
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteAudioRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteScreenAudioRenderer = RTCVideoRenderer();

  RTCPeerConnection? _pc;
  MediaStream? _localAudioStream;
  MediaStream? _localCameraStream;
  MediaStream? _localScreenStream;
  MediaStream? _remoteVideoStream;
  MediaStream? _remoteAudioStream;
  MediaStream? _remoteScreenAudioStream;
  String? _remoteAudioTrackId;
  RTCRtpSender? _videoSender;
  RTCRtpSender? _screenAudioSender;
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
  bool _pendingRenegotiation = false;

  bool get hasLocalOffer => _hasLocalOffer;
  bool get hasRemoteAnswer => _hasRemoteAnswer;
  bool get makingOffer => _makingOffer;

  bool get hasLocalVideo {
    final stream = _localCameraStream;
    if (stream == null) return false;
    return stream.getVideoTracks().any(_isLiveTrack);
  }

  bool get hasRemoteVideo {
    final stream = _remoteVideoStream;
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
    await remoteAudioRenderer.initialize();
    await remoteScreenAudioRenderer.initialize();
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
      try {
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
      } catch (err) {
        debugPrint('[Calls] constrained audio getUserMedia failed: $err');
        _localAudioStream = await navigator.mediaDevices.getUserMedia(
          <String, dynamic>{
            'audio': true,
            'video': false,
          },
        );
      }
    }

    if (videoEnabled) {
      await _startCameraStream(frontCamera: frontCamera);
    }
  }

  Future<void> _startCameraStream({required bool frontCamera}) async {
    final existing = _localCameraStream;
    if (existing != null) {
      if (localRenderer.srcObject == existing) {
        localRenderer.srcObject = null;
      }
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
      if (!kIsWeb) 'sdpSemantics': 'unified-plan',
    });
    _pc = pc;

    final audioTracks = _localAudioStream?.getAudioTracks() ?? const [];
    for (final track in audioTracks) {
      await pc.addTrack(track, _localAudioStream!);
    }

    if (createVideoTransceiver) {
      final activeVideo = _currentLocalVideoTrack();
      final activeStream = _localScreenStream ?? _localCameraStream;
      try {
        final transceiver = activeVideo != null
            ? await pc.addTransceiver(
                track: activeVideo,
                kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
                init: RTCRtpTransceiverInit(
                  direction: TransceiverDirection.SendRecv,
                  streams: activeStream != null
                      ? <MediaStream>[activeStream]
                      : const <MediaStream>[],
                ),
              )
            : await pc.addTransceiver(
                kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
                init: RTCRtpTransceiverInit(
                  direction: TransceiverDirection.SendRecv,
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
      debugPrint('[Calls] pc.connectionState=$state');
      onConnectionState?.call(state);
    };

    pc.onIceConnectionState = (RTCIceConnectionState state) {
      if (_disposed) return;
      debugPrint('[Calls] pc.iceConnectionState=$state');
      onIceConnectionState?.call(state);
    };

    pc.onTrack = (RTCTrackEvent event) async {
      if (_disposed) return;
      final track = event.track;
      debugPrint(
        '[Calls] onTrack kind=${track.kind} id=${track.id} '
        'streams=${event.streams.length} muted=${track.muted}',
      );
      // Keep remote audio and video on their native event streams so Flutter Web
      // never mutes remote audio due to ownerTag == 'local' from createLocalMediaStream.
      if (track.kind == 'video') {
        track.enabled = true;
        if (event.streams.isNotEmpty) {
          _remoteVideoStream = event.streams.first;
        } else {
          _remoteVideoStream ??= await createLocalMediaStream('remote_video');
          final exists =
              _remoteVideoStream!.getVideoTracks().any((t) => t.id == track.id);
          if (!exists) {
            for (final old in List<MediaStreamTrack>.from(
              _remoteVideoStream!.getVideoTracks(),
            )) {
              try {
                await _remoteVideoStream!.removeTrack(old);
              } catch (_) {}
            }
            await _remoteVideoStream!.addTrack(track);
          }
        }
        _refreshRemoteRenderer();
        track.onUnMute = () {
          if (_disposed) return;
          _refreshRemoteRenderer(force: true);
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
        onRemoteVideoChanged?.call(true);
        onRenderersUpdated?.call();
      } else if (track.kind == 'audio') {
        track.enabled = true;
        final isPrimaryAudio =
            _remoteAudioTrackId == null || _remoteAudioTrackId == track.id;
        if (isPrimaryAudio) {
          _remoteAudioTrackId = track.id;
          if (event.streams.isNotEmpty) {
            _remoteAudioStream = event.streams.first;
          } else {
            _remoteAudioStream ??= await createLocalMediaStream('remote_audio');
            final exists = _remoteAudioStream!
                .getAudioTracks()
                .any((t) => t.id == track.id);
            if (!exists) {
              await _remoteAudioStream!.addTrack(track);
            }
          }
          if (!_disposed && _renderersReady) {
            remoteAudioRenderer.srcObject = _remoteAudioStream;
          }
        } else {
          // Second audio track (device/tab audio during screen share) plays
          // alongside mic audio instead of replacing it.
          if (event.streams.isNotEmpty) {
            _remoteScreenAudioStream = event.streams.first;
          } else {
            _remoteScreenAudioStream ??=
                await createLocalMediaStream('remote_screen_audio');
            final exists = _remoteScreenAudioStream!
                .getAudioTracks()
                .any((t) => t.id == track.id);
            if (!exists) {
              await _remoteScreenAudioStream!.addTrack(track);
            }
          }
          if (!_disposed && _renderersReady) {
            remoteScreenAudioRenderer.srcObject = _remoteScreenAudioStream;
          }
          track.onEnded = () {
            if (_disposed) return;
            _remoteScreenAudioStream = null;
            if (_renderersReady) {
              remoteScreenAudioRenderer.srcObject = null;
            }
          };
        }
        onRenderersUpdated?.call();
      }
    };

    return pc;
  }

  void _refreshRemoteRenderer({bool force = false}) {
    final remote = _remoteVideoStream;
    if (remote == null || _disposed || !_renderersReady) return;
    if (kIsWeb && force && remoteRenderer.srcObject == remote) {
      remoteRenderer.srcObject = null;
      Future<void>.microtask(() {
        if (_disposed || !_renderersReady || _remoteVideoStream != remote) {
          return;
        }
        remoteRenderer.srcObject = remote;
        onRenderersUpdated?.call();
      });
      return;
    }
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
        _pendingRenegotiation = true;
        return null;
      }
      _pendingRenegotiation = false;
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
      if (_pendingRenegotiation && !_disposed) {
        _pendingRenegotiation = false;
        Future<void>.microtask(() => onRenegotiationNeeded?.call());
      }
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
      if (_pendingRenegotiation && !_disposed) {
        _pendingRenegotiation = false;
        Future<void>.microtask(() => onRenegotiationNeeded?.call());
      }
      return true;
    });
  }

  Future<void> addRemoteIceCandidate(Map<String, dynamic> map) async {
    if (_disposed || _ignoreOffer) return;
    final candidateStr = map['candidate']?.toString();
    if (candidateStr == null || candidateStr.isEmpty) return;
    final sdpMid = map['sdpMid']?.toString();
    final sdpMLineIndex = map['sdpMLineIndex'] is int
        ? map['sdpMLineIndex'] as int
        : int.tryParse(map['sdpMLineIndex']?.toString() ?? '');
    // Avoid dart_webrtc force-unwrapping null sdpMid on web.
    final safeSdpMid = (sdpMid != null && sdpMid.isNotEmpty)
        ? sdpMid
        : (sdpMLineIndex != null ? sdpMLineIndex.toString() : '0');
    final candidate = RTCIceCandidate(
      candidateStr,
      safeSdpMid,
      sdpMLineIndex,
    );
    if (_pc == null || !_remoteDescriptionSet) {
      _pendingRemoteCandidates.add(candidate);
      return;
    }
    try {
      await _pc!.addCandidate(candidate);
    } catch (err) {
      debugPrint('[Calls] addCandidate failed: $err');
    }
  }

  Future<void> _flushPendingCandidates() async {
    final pc = _pc;
    if (pc == null || _pendingRemoteCandidates.isEmpty) return;
    final queue = List<RTCIceCandidate>.from(_pendingRemoteCandidates);
    _pendingRemoteCandidates.clear();
    for (final candidate in queue) {
      try {
        await pc.addCandidate(candidate);
      } catch (err) {
        debugPrint('[Calls] flush addCandidate failed: $err');
      }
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
      final hadTrack = _videoSender!.track != null;
      await _videoSender!.replaceTrack(track);
      // Web browsers require renegotiation when attaching a track to a
      // previously trackless sender so SDP includes its msid.
      if (!alreadySending || !hadTrack) {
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

  double _cameraZoom = 1.0;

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
      _cameraZoom = 1.0;
    } catch (_) {}
  }

  double get cameraZoom => _cameraZoom;

  Future<void> setCameraZoom(double zoomLevel) async {
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    final tracks = _localCameraStream?.getVideoTracks() ?? const [];
    if (tracks.isEmpty) return;
    final clamped = zoomLevel.clamp(1.0, 4.0);
    try {
      await Helper.setZoom(tracks.first, clamped);
      _cameraZoom = clamped;
    } catch (_) {}
  }

  Future<bool> startScreenShare({
    Future<bool> Function()? onPermissionGranted,
    Future<void> Function()? onStartFailed,
  }) async {
    if (_disposed) return false;
    final isAndroid =
        !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    if (isAndroid) {
      // Android 14+ requires user MediaProjection consent BEFORE promoting the
      // foreground service to mediaProjection, and confirmation that the FGS
      // actually holds MEDIA_PROJECTION before calling getDisplayMedia().
      try {
        final granted = await Helper.requestCapturePermission();
        if (!granted || _disposed) return false;
        final promoted =
            await (onPermissionGranted?.call() ?? Future.value(true));
        if (!promoted || _disposed) {
          debugPrint('[Calls] mediaProjection foreground service rejected');
          await onStartFailed?.call();
          return false;
        }
      } catch (err) {
        debugPrint('[Calls] requestCapturePermission error: $err');
        return false;
      }
    }
    try {
      MediaStream stream;
      try {
        stream = await navigator.mediaDevices.getDisplayMedia(
          <String, dynamic>{
            'video': true,
            'audio': kIsWeb
                ? <String, dynamic>{
                    'echoCancellation': false,
                    'noiseSuppression': false,
                    'autoGainControl': false,
                  }
                : true,
            if (kIsWeb) 'systemAudio': 'include',
            if (kIsWeb) 'selfBrowserSurface': 'exclude',
          },
        );
      } catch (_) {
        // Fallback when platform/browser rejects system-audio capture.
        stream = await navigator.mediaDevices.getDisplayMedia(
          <String, dynamic>{
            'video': true,
            'audio': false,
          },
        );
      }
      final screenTracks = stream.getVideoTracks();
      if (screenTracks.isEmpty || _disposed) {
        await _stopAndDisposeStream(stream);
        await onStartFailed?.call();
        return false;
      }
      final prev = _localScreenStream;
      if (prev != null) {
        if (localRenderer.srcObject == prev) {
          localRenderer.srcObject = null;
        }
        await _removeScreenAudioSender();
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

      final screenAudioTracks = stream.getAudioTracks();
      if (screenAudioTracks.isNotEmpty && _pc != null && !_disposed) {
        final audioTrack = screenAudioTracks.first;
        audioTrack.enabled = true;
        try {
          _screenAudioSender = await _pc!.addTrack(audioTrack, stream);
          onRenegotiationNeeded?.call();
        } catch (err) {
          debugPrint('[Calls] screen audio addTrack failed: $err');
        }
      }

      if (!_isScreenSharing) return false;
      localRenderer.srcObject = null;
      onRenderersUpdated?.call();
      return true;
    } catch (err) {
      debugPrint('[Calls] startScreenShare error: $err');
      await onStartFailed?.call();
      return false;
    }
  }

  Future<void> _removeScreenAudioSender() async {
    final sender = _screenAudioSender;
    _screenAudioSender = null;
    if (sender == null || _pc == null) return;
    try {
      await _pc!.removeTrack(sender);
      onRenegotiationNeeded?.call();
    } catch (_) {}
  }

  Future<void> stopScreenShare({required bool restoreCamera}) async {
    final screen = _localScreenStream;
    _localScreenStream = null;
    _isScreenSharing = false;
    try {
      await _removeScreenAudioSender();
    } catch (_) {}
    try {
      final cameraTracks = _localCameraStream?.getVideoTracks() ?? const [];
      if (restoreCamera && cameraTracks.isNotEmpty) {
        cameraTracks.first.enabled = true;
        await _attachLocalVideoTrack(cameraTracks.first, _localCameraStream!);
        localRenderer.srcObject = _localCameraStream;
      } else {
        if (localRenderer.srcObject == screen) {
          localRenderer.srcObject = null;
        }
        await _videoSender?.replaceTrack(null);
      }
    } catch (_) {}
    if (screen != null) {
      for (final track in screen.getTracks()) {
        track.onEnded = null;
      }
      await _stopAndDisposeStream(screen);
    }
    onRenderersUpdated?.call();
  }

  Future<double> getLocalAudioLevel() async {
    final pc = _pc;
    if (pc == null) return 0.0;
    try {
      final reports = await pc.getStats();
      for (final report in reports) {
        if (report.type == 'media-source' &&
            report.values['kind'] == 'audio') {
          final level = report.values['audioLevel'];
          if (level is num) return level.toDouble();
        }
      }
    } catch (_) {}
    return 0.0;
  }

  Future<void> applyAudioRoute(AudioRoute route) async {
    final remoteAudio = <MediaStreamTrack>[
      ...(_remoteAudioStream?.getAudioTracks() ?? const []),
      ...(_remoteScreenAudioStream?.getAudioTracks() ?? const []),
    ];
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

    _remoteVideoStream = null;
    _remoteAudioStream = null;
    _remoteScreenAudioStream = null;
    _remoteAudioTrackId = null;
    _videoSender = null;
    _screenAudioSender = null;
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
      remoteAudioRenderer.srcObject = null;
      remoteScreenAudioRenderer.srcObject = null;
      try {
        await localRenderer.dispose();
      } catch (_) {}
      try {
        await remoteRenderer.dispose();
      } catch (_) {}
      try {
        await remoteAudioRenderer.dispose();
      } catch (_) {}
      try {
        await remoteScreenAudioRenderer.dispose();
      } catch (_) {}
      _renderersReady = false;
    }

    await CallPlatformBridge.resetAudioMode();
  }
}
