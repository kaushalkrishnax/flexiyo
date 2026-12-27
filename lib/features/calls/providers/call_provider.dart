import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/features/calls/models/call_models.dart';
import 'package:flexiyo/features/calls/models/call_signal_message.dart';
import 'package:flexiyo/features/calls/services/call_ice_config.dart';
import 'package:flexiyo/features/calls/services/call_platform_bridge.dart';
import 'package:flexiyo/features/calls/services/call_ringback_player.dart';
import 'package:flexiyo/features/calls/services/call_webrtc_service.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/chat/chat_provider.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/ws_service.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:uuid/uuid.dart';

class CallController extends Notifier<CallSession?> {
  static void Function(String chatId)? onOpenChatRequested;

  CallWebRtcService? _rtc;
  WsService? _roomWs;
  StreamSubscription<Map<String, dynamic>>? _roomWsSub;
  Timer? _ringTimer;
  Timer? _endResetTimer;
  String? _pendingRemoteOfferSdp;
  String? _pendingRemoteOfferType;
  final List<RTCIceCandidate> _localCandidates = <RTCIceCandidate>[];
  bool _disposing = false;

  CallWebRtcService? get rtc => _rtc;

  @override
  CallSession? build() {
    CallPlatformBridge.ensureHandlerInstalled();
    CallPlatformBridge.onCallAction = _handlePlatformAction;
    ChatsNotifier.onCallSignal = _handleSignalEvent;

    ref.onDispose(() {
      _disposing = true;
      if (ChatsNotifier.onCallSignal == _handleSignalEvent) {
        ChatsNotifier.onCallSignal = null;
      }
      _ringTimer?.cancel();
      _endResetTimer?.cancel();
      _roomWsSub?.cancel();
      _roomWs?.dispose();
      _rtc?.dispose();
    });

    unawaited(_consumeInitialPlatformAction());
    return null;
  }

  Future<void> _consumeInitialPlatformAction() async {
    final pending = await CallPlatformBridge.consumePendingCallAction();
    if (pending != null) {
      _handlePlatformAction(pending);
    }
  }

  void _handlePlatformAction(CallActionPayload payload) {
    if (payload.callId.isEmpty || payload.chatId.isEmpty) return;
    if (payload.action == 'decline') {
      if (state?.callId == payload.callId) {
        unawaited(declineIncomingCall());
      } else {
        unawaited(_postCallNotify(
          chatId: payload.chatId,
          callId: payload.callId,
          event: 'call_decline',
          callType: payload.callType,
        ));
      }
      return;
    }
    if (payload.action == 'end') {
      unawaited(endCall(reason: 'hangup'));
      return;
    }
    if (payload.action == 'toggle_mute') {
      toggleMute();
      return;
    }
    if (payload.action == 'return_to_call') {
      if (state != null) {
        maximizeCall();
      } else {
        onOpenChatRequested?.call(payload.chatId);
        receiveIncomingInvite(
          callId: payload.callId,
          chatId: payload.chatId,
          callType: payload.callType,
          callerProfileId: '',
          callerUsername: payload.callerUsername.isNotEmpty
              ? payload.callerUsername
              : 'Call',
          callerDisplayName: payload.callerDisplayName,
          callerAvatarUrl: payload.callerAvatarUrl,
          autoAccept: true,
        );
      }
      return;
    }
    if (payload.action == 'open_chat') {
      onOpenChatRequested?.call(payload.chatId);
      return;
    }
    if (payload.action == 'callback') {
      unawaited(startCall(
        chatId: payload.chatId,
        peerProfileId: payload.callerUsername,
        peerUsername: payload.callerUsername,
        peerDisplayName: payload.callerDisplayName.isNotEmpty
            ? payload.callerDisplayName
            : payload.callerUsername,
        peerAvatarUrl: payload.callerAvatarUrl.isNotEmpty
            ? payload.callerAvatarUrl
            : null,
        type: payload.callType,
      ));
      return;
    }
    if (payload.action == 'open_incoming' || payload.action == 'answer') {
      receiveIncomingInvite(
        callId: payload.callId,
        chatId: payload.chatId,
        callType: payload.callType,
        callerProfileId: '',
        callerUsername: payload.callerUsername,
        callerDisplayName: payload.callerDisplayName,
        callerAvatarUrl: payload.callerAvatarUrl,
        autoAccept: payload.action == 'answer',
      );
    }
  }

  CallParticipant _buildLocalParticipant({required bool cameraOn}) {
    final auth = ref.read(authProvider);
    final profile = auth.activeProfile;
    return CallParticipant(
      profileId: profile?.id ?? auth.activeProfileId ?? auth.user?.id ?? 'me',
      username: profile?.username ?? 'You',
      displayName: profile?.name ?? profile?.username ?? 'You',
      avatarUrl: profile?.avatarUrl,
      cameraOn: cameraOn,
      micOn: true,
    );
  }

  Future<void> startCall({
    required String chatId,
    required String peerProfileId,
    required String peerUsername,
    String? peerDisplayName,
    String? peerAvatarUrl,
    required CallMediaType type,
  }) async {
    final current = state;
    if (current != null && current.isActive) {
      if (current.chatId == chatId) {
        if (current.phase == CallPhase.incomingRinging) {
          await acceptIncomingCall();
        } else {
          maximizeCall();
        }
      }
      return;
    }

    final callId = const Uuid().v4();
    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final initialRoute = hasBt ? AudioRoute.bluetooth : AudioRoute.earpiece;
    final videoOn = type == CallMediaType.video;

    final local = _buildLocalParticipant(cameraOn: videoOn);
    final remote = CallParticipant(
      profileId: peerProfileId,
      username: peerUsername,
      displayName: peerDisplayName,
      avatarUrl: peerAvatarUrl,
    );

    state = CallSession(
      callId: callId,
      chatId: chatId,
      initialType: type,
      phase: CallPhase.outgoingRinging,
      isOutgoing: true,
      local: local,
      remote: remote,
      participants: <CallParticipant>[local, remote],
      audioRoute: initialRoute,
      hasBluetooth: hasBt,
      startedAt: DateTime.now(),
    );

    _startRingTimeout();
    unawaited(CallRingbackPlayer.instance.start());
    unawaited(CallPlatformBridge.showOngoingCall(
      callId: callId,
      chatId: chatId,
      callType: type,
      peerName: remote.label,
      peerAvatarUrl: remote.avatarUrl ?? '',
      isRinging: true,
      isMuted: false,
    ));
    ref.read(callSnapshotProvider.notifier).setStatus(
          callId,
          CallSnapshotStatus.calling,
        );
    unawaited(_emitCallChatMessage(
      chatId: chatId,
      callId: callId,
      type: type,
      status: CallSnapshotStatus.calling,
    ));

    try {
      final rtc = _attachNewRtc();
      await rtc.prepareLocalMedia(videoEnabled: videoOn, frontCamera: true);
      state = state?.copyWith(mediaRevision: (state?.mediaRevision ?? 0) + 1);
      await rtc.applyAudioRoute(initialRoute);
      await _openRoomSocket(chatId);

      final offer = await rtc.createOffer();
      _sendRoomSignal(<String, dynamic>{
        'callId': callId,
        'chatId': chatId,
        'callType': type == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_invite',
        'callerUsername': local.username,
        'callerDisplayName': local.label,
        'callerAvatarUrl': local.avatarUrl ?? '',
        'cameraOn': videoOn,
        'micOn': true,
      });
      _sendRoomSignal(<String, dynamic>{
        'callId': callId,
        'chatId': chatId,
        'callType': type == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_offer',
        'sdp': offer.sdp ?? '',
        'sdpType': offer.type ?? 'offer',
      });

      unawaited(_postCallNotify(
        chatId: chatId,
        callId: callId,
        event: 'call_invite',
        callType: type,
        sdp: offer.sdp,
        sdpType: offer.type,
      ));
    } catch (err) {
      debugPrint('[Calls] startCall failed: $err');
      await _cleanup(endReason: 'failed', errorMessage: 'Could not start call');
    }
  }

  void receiveIncomingInvite({
    required String callId,
    required String chatId,
    required CallMediaType callType,
    required String callerProfileId,
    required String callerUsername,
    String? callerDisplayName,
    String? callerAvatarUrl,
    bool autoAccept = false,
  }) {
    final current = state;
    if (current != null && current.isActive && current.callId != callId) {
      if (current.chatId == chatId &&
          current.phase == CallPhase.outgoingRinging) {
        // Resolve simultaneous outgoing glare deterministically by callId ordering.
        if (callId.compareTo(current.callId) < 0) {
          unawaited(_cleanup(endReason: 'glare').then((_) {
            receiveIncomingInvite(
              callId: callId,
              chatId: chatId,
              callType: callType,
              callerProfileId: callerProfileId,
              callerUsername: callerUsername,
              callerDisplayName: callerDisplayName,
              callerAvatarUrl: callerAvatarUrl,
              autoAccept: true,
            );
          }));
        }
        return;
      }
      _sendRoomSignal(<String, dynamic>{
        'callId': callId,
        'chatId': chatId,
        'callType': callType == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_decline',
        'reason': 'busy',
      });
      unawaited(_postCallNotify(
        chatId: chatId,
        callId: callId,
        event: 'call_decline',
        callType: callType,
        reason: 'busy',
      ));
      return;
    }
    if (current == null || current.callId != callId) {
      final videoOn = callType == CallMediaType.video;
      final local = _buildLocalParticipant(cameraOn: videoOn);
      final remote = CallParticipant(
        profileId: callerProfileId,
        username: callerUsername,
        displayName: callerDisplayName,
        avatarUrl: callerAvatarUrl,
        cameraOn: videoOn,
      );
      state = CallSession(
        callId: callId,
        chatId: chatId,
        initialType: callType,
        phase: CallPhase.incomingRinging,
        isOutgoing: false,
        local: local,
        remote: remote,
        participants: <CallParticipant>[local, remote],
        audioRoute: AudioRoute.earpiece,
        startedAt: DateTime.now(),
      );
      _startRingTimeout();
      ref.read(callSnapshotProvider.notifier).setStatus(
            callId,
            CallSnapshotStatus.join,
          );
      unawaited(_openRoomSocket(chatId));
      if (!autoAccept) {
        final isChatOpen =
            ref.read(chatsProvider.notifier).activeChatId == chatId;
        if (isChatOpen) {
          unawaited(CallRingbackPlayer.instance.startIncoming());
        } else {
          unawaited(CallPlatformBridge.showIncomingCall(
            callId: callId,
            chatId: chatId,
            callType: callType,
            callerUsername: callerUsername,
            callerDisplayName: callerDisplayName ?? callerUsername,
            callerAvatarUrl: callerAvatarUrl ?? '',
          ));
        }
      }
    }
    if (autoAccept) {
      unawaited(acceptIncomingCall());
    }
  }

  Future<void> handleRemoteCallEnd({
    required String callId,
    required String reason,
  }) async {
    final session = state;
    if (session == null) return;
    if (callId.isNotEmpty && session.callId != callId) return;
    await _cleanup(endReason: reason);
  }

  Future<void> acceptIncomingCall() async {
    final session = state;
    if (session == null || session.phase != CallPhase.incomingRinging) return;

    _ringTimer?.cancel();
    await CallRingbackPlayer.instance.stop();
    await CallPlatformBridge.stopRingtone();
    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final initialRoute = hasBt ? AudioRoute.bluetooth : AudioRoute.earpiece;
    final videoOn = session.initialType == CallMediaType.video;

    state = session.copyWith(
      phase: CallPhase.connecting,
      hasBluetooth: hasBt,
      audioRoute: initialRoute,
      local: session.local.copyWith(cameraOn: videoOn),
    );

    try {
      final rtc = _attachNewRtc();
      await rtc.prepareLocalMedia(videoEnabled: videoOn, frontCamera: true);
      state = state?.copyWith(mediaRevision: (state?.mediaRevision ?? 0) + 1);
      await rtc.applyAudioRoute(initialRoute);
      await _openRoomSocket(session.chatId);

      _sendRoomSignal(<String, dynamic>{
        'callId': session.callId,
        'chatId': session.chatId,
        'callType': session.initialType == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_answer',
        'cameraOn': videoOn,
        'micOn': true,
      });

      unawaited(_postCallNotify(
        chatId: session.chatId,
        callId: session.callId,
        event: 'call_answer',
        callType: session.initialType,
      ));

      if (_pendingRemoteOfferSdp != null && _pendingRemoteOfferType != null) {
        final sdp = _pendingRemoteOfferSdp!;
        final type = _pendingRemoteOfferType!;
        _pendingRemoteOfferSdp = null;
        _pendingRemoteOfferType = null;
        final answer = await rtc.acceptRemoteOffer(sdp: sdp, type: type, polite: true);
        if (answer != null) {
          _sendRoomSignal(<String, dynamic>{
            'callId': session.callId,
            'chatId': session.chatId,
            'callType':
                session.initialType == CallMediaType.video ? 'video' : 'voice',
            'signalType': 'call_sdp_answer',
            'sdp': answer.sdp ?? '',
            'sdpType': answer.type ?? 'answer',
          });
        }
      }

      await CallPlatformBridge.showOngoingCall(
        callId: session.callId,
        chatId: session.chatId,
        callType: session.initialType,
        peerName: session.remote.label,
      );

      state = state?.copyWith(
        phase: CallPhase.connected,
        connectedAt: DateTime.now(),
      );
      ref.read(callSnapshotProvider.notifier).setStatus(
            session.callId,
            CallSnapshotStatus.join,
          );
    } catch (err) {
      debugPrint('[Calls] acceptIncomingCall failed: $err');
      await _cleanup(endReason: 'failed', errorMessage: 'Could not join call');
    }
  }

  Future<void> declineIncomingCall() async {
    final session = state;
    if (session == null) return;
    _sendRoomSignal(<String, dynamic>{
      'callId': session.callId,
      'chatId': session.chatId,
      'callType': session.initialType == CallMediaType.video ? 'video' : 'voice',
      'signalType': 'call_decline',
      'reason': 'declined',
    });
    unawaited(_postCallNotify(
      chatId: session.chatId,
      callId: session.callId,
      event: 'call_decline',
      callType: session.initialType,
      reason: 'declined',
    ));
    await _cleanup(endReason: 'declined');
  }

  Future<void> endCall({String reason = 'hangup'}) async {
    final session = state;
    if (session == null) return;
    final event =
        session.phase == CallPhase.outgoingRinging ? 'call_cancel' : 'call_end';
    _sendRoomSignal(<String, dynamic>{
      'callId': session.callId,
      'chatId': session.chatId,
      'callType': session.initialType == CallMediaType.video ? 'video' : 'voice',
      'signalType': event,
      'reason': reason,
    });
    unawaited(_postCallNotify(
      chatId: session.chatId,
      callId: session.callId,
      event: event,
      callType: session.initialType,
      reason: reason,
    ));
    await _cleanup(endReason: reason);
  }

  void toggleMute() {
    final session = state;
    if (session == null) return;
    final nextMic = !session.local.micOn;
    _rtc?.setMicEnabled(nextMic);
    final updated = session.copyWith(
      local: session.local.copyWith(micOn: nextMic),
    );
    state = updated;
    _broadcastMediaState(updated);
    if (updated.isActive) {
      unawaited(CallPlatformBridge.showOngoingCall(
        callId: updated.callId,
        chatId: updated.chatId,
        callType: updated.initialType,
        peerName: updated.remote.label,
        peerAvatarUrl: updated.remote.avatarUrl ?? '',
        screenSharing: updated.local.screenSharing,
        isRinging: updated.isRinging,
        isMuted: !updated.local.micOn,
      ));
    }
  }

  Future<void> toggleCamera() async {
    final session = state;
    if (session == null) return;
    final nextCamera = !session.local.cameraOn;
    if (nextCamera && session.local.screenSharing) {
      await _rtc?.stopScreenShare(restoreCamera: false);
    }
    await _rtc?.setCameraEnabled(
      enabled: nextCamera,
      frontCamera: session.isFrontCamera,
    );
    final updated = session.copyWith(
      local: session.local.copyWith(
        cameraOn: nextCamera,
        screenSharing: nextCamera ? false : session.local.screenSharing,
      ),
    );
    state = updated;
    _broadcastMediaState(updated);
    if (updated.isConnected) {
      unawaited(CallPlatformBridge.showOngoingCall(
        callId: updated.callId,
        chatId: updated.chatId,
        callType: nextCamera ? CallMediaType.video : updated.initialType,
        peerName: updated.remote.label,
        screenSharing: updated.local.screenSharing,
      ));
    }
  }

  Future<void> flipCamera() async {
    final session = state;
    if (session == null || !session.local.cameraOn) return;
    await _rtc?.switchCamera();
    state = session.copyWith(isFrontCamera: !session.isFrontCamera);
  }

  Future<void> cycleAudioRoute() async {
    final session = state;
    if (session == null) return;
    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final current = session.audioRoute;
    final AudioRoute next;
    if (hasBt) {
      next = switch (current) {
        AudioRoute.bluetooth => AudioRoute.earpiece,
        AudioRoute.earpiece => AudioRoute.speaker,
        AudioRoute.speaker => AudioRoute.muted,
        AudioRoute.muted => AudioRoute.bluetooth,
      };
    } else {
      next = switch (current) {
        AudioRoute.earpiece => AudioRoute.speaker,
        AudioRoute.speaker => AudioRoute.muted,
        AudioRoute.muted => AudioRoute.earpiece,
        AudioRoute.bluetooth => AudioRoute.earpiece,
      };
    }
    await (_rtc?.applyAudioRoute(next) ??
        CallPlatformBridge.setAudioRoute(next));
    state = session.copyWith(audioRoute: next, hasBluetooth: hasBt);
  }

  Future<void> toggleScreenShare() async {
    final session = state;
    if (session == null || !session.isConnected) return;
    if (session.local.screenSharing) {
      await _rtc?.stopScreenShare(restoreCamera: session.local.cameraOn);
      final updated = session.copyWith(
        local: session.local.copyWith(screenSharing: false),
        isSwapped: false,
      );
      state = updated;
      _broadcastMediaState(updated);
      unawaited(CallPlatformBridge.showOngoingCall(
        callId: updated.callId,
        chatId: updated.chatId,
        callType: updated.initialType,
        peerName: updated.remote.label,
        screenSharing: false,
      ));
      return;
    }

    final started = await (_rtc?.startScreenShare() ?? Future.value(false));
    if (!started) {
      return;
    }
    final updated = session.copyWith(
      local: session.local.copyWith(screenSharing: true),
      isSwapped: true,
    );
    state = updated;
    _broadcastMediaState(updated);
    if (updated.isActive) {
      unawaited(CallPlatformBridge.showOngoingCall(
        callId: updated.callId,
        chatId: updated.chatId,
        callType: updated.initialType,
        peerName: updated.remote.label,
        peerAvatarUrl: updated.remote.avatarUrl ?? '',
        screenSharing: updated.local.screenSharing,
        isRinging: updated.isRinging,
        isMuted: !updated.local.micOn,
      ));
    }
  }

  void toggleSwap() {
    final session = state;
    if (session == null || !session.isConnected) return;
    state = session.copyWith(isSwapped: !session.isSwapped);
  }

  void minimizeCall() {
    final session = state;
    if (session == null || !session.isActive) return;
    state = session.copyWith(isMinimized: true, isPipDismissed: false);
  }

  void maximizeCall() {
    final session = state;
    if (session == null) return;
    state = session.copyWith(isMinimized: false, isPipDismissed: false);
  }

  void dismissPip() {
    final session = state;
    if (session == null) return;
    state = session.copyWith(isMinimized: true, isPipDismissed: true);
  }

  void dismissEndedCall() {
    _endResetTimer?.cancel();
    state = null;
  }

  Future<void> callAgain() async {
    final session = state;
    if (session == null) return;
    final chatId = session.chatId;
    final peer = session.remote;
    final type = session.initialType;
    _endResetTimer?.cancel();
    state = null;
    await startCall(
      chatId: chatId,
      peerProfileId: peer.profileId,
      peerUsername: peer.username,
      peerDisplayName: peer.displayName,
      peerAvatarUrl: peer.avatarUrl,
      type: type,
    );
  }

  void _broadcastMediaState(CallSession session) {
    _sendRoomSignal(<String, dynamic>{
      'callId': session.callId,
      'chatId': session.chatId,
      'callType': session.initialType == CallMediaType.video ? 'video' : 'voice',
      'signalType': 'call_media_state',
      'cameraOn': session.local.cameraOn,
      'micOn': session.local.micOn,
      'screenSharing': session.local.screenSharing,
    });
  }

  CallWebRtcService _attachNewRtc() {
    _rtc?.dispose();
    final rtc = CallWebRtcService();
    rtc.onIceCandidate = (RTCIceCandidate candidate) {
      final session = state;
      if (session == null) return;
      _localCandidates.add(candidate);
      _sendRoomSignal(<String, dynamic>{
        'callId': session.callId,
        'chatId': session.chatId,
        'callType':
            session.initialType == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_ice_candidate',
        'candidate': candidate.toMap(),
      });
    };
    rtc.onRemoteVideoChanged = (bool hasVideo) {
      final session = state;
      if (session == null) return;
      state = session.copyWith(
        remote: session.remote.copyWith(cameraOn: hasVideo),
        mediaRevision: session.mediaRevision + 1,
      );
    };
    rtc.onRenderersUpdated = () {
      final session = state;
      if (session == null) return;
      state = session.copyWith(mediaRevision: session.mediaRevision + 1);
    };
    rtc.onConnectionState = (RTCPeerConnectionState pcState) {
      if (pcState == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        final session = state;
        if (session != null && session.phase != CallPhase.connected) {
          state = session.copyWith(
            phase: CallPhase.connected,
            connectedAt: DateTime.now(),
          );
        }
      } else if (pcState ==
          RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(_cleanup(endReason: 'connection_failed'));
      }
    };
    rtc.onRenegotiationNeeded = () async {
      final session = state;
      if (session == null || !session.isConnected) return;
      try {
        final offer = await rtc.createOffer();
        _sendRoomSignal(<String, dynamic>{
          'callId': session.callId,
          'chatId': session.chatId,
          'callType': 'video',
          'signalType': 'call_offer',
          'sdp': offer.sdp ?? '',
          'sdpType': offer.type ?? 'offer',
        });
      } catch (_) {}
    };
    _rtc = rtc;
    return rtc;
  }

  Future<void> _openRoomSocket(String chatId) async {
    if (_roomWs?.chatId == chatId && _roomWs?.isConnected == true) return;
    await _roomWsSub?.cancel();
    await _roomWs?.dispose();

    final api = ApiService(SecureKeys.instance);
    final profileId = await SecureKeys.instance.getActiveProfileId();
    final wsUrl = await api.buildWsUrl(chatId, profileId: profileId);
    final ws = WsService(chatId: chatId, wsUrl: wsUrl);
    _roomWs = ws;
    _roomWsSub = ws.events.listen(_handleSignalEvent);
    await ws.ensureConnected();
  }

  void _sendRoomSignal(Map<String, dynamic> data) {
    final payload = <String, dynamic>{
      'type': 'call_signal',
      ...data,
    };
    if (_roomWs?.isConnected == true) {
      _roomWs!.send(payload);
    }
  }

  Future<void> _handleSignalEvent(Map<String, dynamic> event) async {
    if (event['type'] != 'call_signal') return;
    final signalType = event['signalType']?.toString() ?? '';
    final callId = event['callId']?.toString() ?? '';
    final chatId = event['chatId']?.toString() ?? '';
    final callTypeRaw = event['callType']?.toString() ?? 'voice';
    final callType =
        callTypeRaw == 'video' ? CallMediaType.video : CallMediaType.voice;
    final senderProfileId = event['senderProfileId']?.toString() ?? '';
    final auth = ref.read(authProvider);
    final myProfileId =
        auth.activeProfile?.id ?? auth.activeProfileId ?? auth.user?.id;
    if (myProfileId != null &&
        senderProfileId.isNotEmpty &&
        senderProfileId == myProfileId) {
      return;
    }

    if (signalType == 'call_invite') {
      final offerSdp = event['sdp']?.toString() ?? '';
      final offerType = event['sdpType']?.toString() ?? 'offer';
      if (offerSdp.isNotEmpty) {
        _pendingRemoteOfferSdp = offerSdp;
        _pendingRemoteOfferType = offerType;
      }
      receiveIncomingInvite(
        callId: callId,
        chatId: chatId,
        callType: callType,
        callerProfileId: senderProfileId,
        callerUsername: event['callerUsername']?.toString() ?? 'Someone',
        callerDisplayName: event['callerDisplayName']?.toString(),
        callerAvatarUrl: event['callerAvatarUrl']?.toString(),
      );
      return;
    }

    final session = state;
    if (session == null || session.callId != callId) return;

    switch (signalType) {
      case 'call_answer':
        _ringTimer?.cancel();
        unawaited(CallRingbackPlayer.instance.stop());
        state = session.copyWith(
          phase: CallPhase.connected,
          connectedAt: DateTime.now(),
          remote: session.remote.copyWith(
            cameraOn: event['cameraOn'] == true,
            micOn: event['micOn'] != false,
          ),
        );
        ref.read(callSnapshotProvider.notifier).setStatus(
              session.callId,
              CallSnapshotStatus.join,
            );
        unawaited(CallPlatformBridge.showOngoingCall(
          callId: session.callId,
          chatId: session.chatId,
          callType: session.initialType,
          peerName: session.remote.label,
        ));
        // Resend the local SDP offer and buffered ICE candidates once the callee joins the room socket.
        if (_rtc != null && !_rtc!.hasRemoteAnswer) {
          final offer = await _rtc!.getLocalOffer();
          if (offer != null && offer.sdp != null && offer.sdp!.isNotEmpty) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType': session.initialType == CallMediaType.video
                  ? 'video'
                  : 'voice',
              'signalType': 'call_offer',
              'sdp': offer.sdp!,
              'sdpType': offer.type ?? 'offer',
            });
          }
          for (final candidate in List<RTCIceCandidate>.from(_localCandidates)) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType': session.initialType == CallMediaType.video
                  ? 'video'
                  : 'voice',
              'signalType': 'call_ice_candidate',
              'candidate': candidate.toMap(),
            });
          }
        }
        break;

      case 'call_offer':
        final sdp = event['sdp']?.toString() ?? '';
        final sdpType = event['sdpType']?.toString() ?? 'offer';
        if (sdp.isEmpty) return;
        if (session.phase == CallPhase.incomingRinging) {
          _pendingRemoteOfferSdp = sdp;
          _pendingRemoteOfferType = sdpType;
        } else if (_rtc != null) {
          final answer = await _rtc!.acceptRemoteOffer(
            sdp: sdp,
            type: sdpType,
            polite: !session.isOutgoing,
          );
          if (answer != null) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType':
                  session.initialType == CallMediaType.video ? 'video' : 'voice',
              'signalType': 'call_sdp_answer',
              'sdp': answer.sdp ?? '',
              'sdpType': answer.type ?? 'answer',
            });
          }
          for (final candidate in List<RTCIceCandidate>.from(_localCandidates)) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType': session.initialType == CallMediaType.video
                  ? 'video'
                  : 'voice',
              'signalType': 'call_ice_candidate',
              'candidate': candidate.toMap(),
            });
          }
        }
        break;

      case 'call_sdp_answer':
        final sdp = event['sdp']?.toString() ?? '';
        final sdpType = event['sdpType']?.toString() ?? 'answer';
        if (sdp.isNotEmpty) {
          await _rtc?.applyRemoteAnswer(sdp: sdp, type: sdpType);
        }
        break;

      case 'call_ice_candidate':
        final candidate = event['candidate'];
        if (candidate is Map) {
          await _rtc?.addRemoteIceCandidate(
            Map<String, dynamic>.from(candidate),
          );
        }
        break;

      case 'call_media_state':
        state = session.copyWith(
          remote: session.remote.copyWith(
            cameraOn: event['cameraOn'] == true,
            micOn: event['micOn'] != false,
            screenSharing: event['screenSharing'] == true,
          ),
        );
        break;

      case 'call_decline':
        await _cleanup(endReason: 'declined');
        break;

      case 'call_cancel':
      case 'call_end':
        await _cleanup(endReason: event['reason']?.toString() ?? 'ended');
        break;
    }
  }

  void _startRingTimeout() {
    _ringTimer?.cancel();
    _ringTimer = Timer(const Duration(seconds: kCallRingTimeoutSeconds), () {
      final session = state;
      if (session == null || !session.isRinging) return;
      unawaited(endCall(reason: 'timeout'));
    });
  }

  Future<void> _postCallNotify({
    required String chatId,
    required String callId,
    required String event,
    required CallMediaType callType,
    String? reason,
    String? sdp,
    String? sdpType,
  }) async {
    try {
      final token = await SecureKeys.instance.getJwt();
      if (token == null || token.isEmpty) return;
      final profileId = await SecureKeys.instance.getActiveProfileId();
      final dio = Dio(
        BaseOptions(
          baseUrl: AppConstants.apiBaseUrl,
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 8),
          headers: <String, String>{
            'Authorization': 'Bearer $token',
            if (profileId != null && profileId.isNotEmpty)
              'X-Profile-Id': profileId,
          },
        ),
      );
      await dio.post<dynamic>(
        '/api/calls/notify',
        data: <String, dynamic>{
          'chatId': chatId,
          'callId': callId,
          'event': event,
          'callType': callType == CallMediaType.video ? 'video' : 'voice',
          if (reason != null && reason.isNotEmpty) 'reason': reason,
          if (sdp != null && sdp.isNotEmpty) 'sdp': sdp,
          if (sdpType != null && sdpType.isNotEmpty) 'sdpType': sdpType,
        },
      );
    } catch (_) {}
  }

  Future<void> _emitCallChatMessage({
    required String chatId,
    required String callId,
    required CallMediaType type,
    required CallSnapshotStatus status,
  }) async {
    try {
      final envelope = CallSignalMessage(
        callId: callId,
        callType: type,
        status: status,
        startedAtMs: DateTime.now().millisecondsSinceEpoch,
      ).toEnvelopeString();
      await ref.read(chatProvider(chatId).notifier).sendMessage(envelope);
    } catch (_) {}
  }

  Future<void> _cleanup({
    required String endReason,
    String? errorMessage,
  }) async {
    _ringTimer?.cancel();
    _ringTimer = null;
    _pendingRemoteOfferSdp = null;
    _pendingRemoteOfferType = null;
    _localCandidates.clear();

    await CallRingbackPlayer.instance.stop();
    await CallPlatformBridge.stopRingtone();
    final currentBeforeDismiss = state;
    final wasUnansweredIncoming = currentBeforeDismiss != null &&
        !currentBeforeDismiss.isOutgoing &&
        currentBeforeDismiss.connectedAt == null &&
        endReason != 'declined';
    if (wasUnansweredIncoming) {
      await CallPlatformBridge.showMissedCall(
        callId: currentBeforeDismiss.callId,
        chatId: currentBeforeDismiss.chatId,
        callType: currentBeforeDismiss.initialType,
        callerUsername: currentBeforeDismiss.remote.username,
        callerDisplayName: currentBeforeDismiss.remote.label,
        callerAvatarUrl: currentBeforeDismiss.remote.avatarUrl ?? '',
      );
    } else {
      await CallPlatformBridge.dismissCallNotification();
    }

    final rtc = _rtc;
    _rtc = null;
    await rtc?.dispose();

    await _roomWsSub?.cancel();
    _roomWsSub = null;
    await _roomWs?.dispose();
    _roomWs = null;

    if (_disposing) return;
    final current = state;
    if (current != null) {
      final durationSeconds = current.connectedAt != null
          ? DateTime.now().difference(current.connectedAt!).inSeconds
          : 0;
      final finalStatus = current.connectedAt != null
          ? CallSnapshotStatus.ended
          : endReason == 'declined'
              ? CallSnapshotStatus.declined
              : CallSnapshotStatus.missed;
      ref.read(callSnapshotProvider.notifier).setStatus(
            current.callId,
            finalStatus,
            durationSeconds: durationSeconds,
          );
      state = current.copyWith(
        phase: CallPhase.ended,
        endReason: endReason,
        errorMessage: errorMessage,
        isMinimized: false,
        isPipDismissed: false,
      );
      _endResetTimer?.cancel();
      final stayForNoAnswer =
          current.isOutgoing && endReason == 'timeout' && current.connectedAt == null;
      if (!stayForNoAnswer) {
        _endResetTimer = Timer(const Duration(milliseconds: 900), () {
          if (!_disposing && state?.phase == CallPhase.ended) {
            state = null;
          }
        });
      }
    }
  }
}

class CallSnapshotNotifier
    extends Notifier<Map<String, ({CallSnapshotStatus status, int durationSeconds})>> {
  @override
  Map<String, ({CallSnapshotStatus status, int durationSeconds})> build() =>
      const <String, ({CallSnapshotStatus status, int durationSeconds})>{};

  void setStatus(
    String callId,
    CallSnapshotStatus status, {
    int durationSeconds = 0,
  }) {
    state = <String, ({CallSnapshotStatus status, int durationSeconds})>{
      ...state,
      callId: (status: status, durationSeconds: durationSeconds),
    };
  }
}

final callSnapshotProvider = NotifierProvider<CallSnapshotNotifier,
    Map<String, ({CallSnapshotStatus status, int durationSeconds})>>(
  CallSnapshotNotifier.new,
);

final callProvider = NotifierProvider<CallController, CallSession?>(
  CallController.new,
);
