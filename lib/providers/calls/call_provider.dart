import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flexiyo/core/constants.dart';
import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/models/calls/call_signal_message.dart';
import 'package:flexiyo/services/calls/call_ice_config.dart';
import 'package:flexiyo/services/calls/call_platform_bridge.dart';
import 'package:flexiyo/services/calls/call_ringback_player.dart';
import 'package:flexiyo/services/calls/call_webrtc_service.dart';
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
  final Map<String, CallWebRtcService> _peerRtcs =
      <String, CallWebRtcService>{};
  WsService? _roomWs;
  StreamSubscription<Map<String, dynamic>>? _roomWsSub;
  Timer? _ringTimer;
  Timer? _endResetTimer;
  Timer? _iceDisconnectTimer;
  Timer? _reconnectTimeoutTimer;
  Timer? _renegotiateTimer;
  Timer? _speakingPollTimer;
  bool _isLocalSpeaking = false;
  int _speakingSilenceTicks = 0;
  final Map<String, ({String sdp, String type})> _pendingRemoteOffers =
      <String, ({String sdp, String type})>{};
  final Map<String, List<RTCIceCandidate>> _peerCandidates =
      <String, List<RTCIceCandidate>>{};
  final Map<String, List<Map<String, dynamic>>> _pendingPeerCandidates =
      <String, List<Map<String, dynamic>>>{};
  final Map<String, String> _inviteChatIds = <String, String>{};
  final Map<String, DateTime> _endedCallIds = <String, DateTime>{};
  int _iceRestartAttempts = 0;
  bool _disposing = false;

  static const int _maxIceRestarts = 2;
  static const Duration _endedCallTtl = Duration(minutes: 2);

  void _markCallEnded(String callId) {
    if (callId.isEmpty) return;
    final now = DateTime.now();
    _endedCallIds.removeWhere((_, ts) => now.difference(ts) > _endedCallTtl);
    if (_endedCallIds.length >= 50) {
      _endedCallIds.remove(_endedCallIds.keys.first);
    }
    _endedCallIds[callId] = now;
  }

  bool _isCallRecentlyEnded(String callId) {
    final ts = _endedCallIds[callId];
    if (ts == null) return false;
    if (DateTime.now().difference(ts) > _endedCallTtl) {
      _endedCallIds.remove(callId);
      return false;
    }
    return true;
  }

  CallWebRtcService? get rtc => _rtc;
  CallWebRtcService? rtcFor(String profileId) => _peerRtcs[profileId];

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
      _speakingPollTimer?.cancel();
      _endResetTimer?.cancel();
      _iceDisconnectTimer?.cancel();
      _renegotiateTimer?.cancel();
      _roomWsSub?.cancel();
      _roomWs?.dispose();
      for (final rtc in _peerRtcs.values) {
        rtc.dispose();
      }
      _peerRtcs.clear();
      _rtc = null;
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
    if (payload.action == 'toggle_speaker') {
      unawaited(toggleSpeaker());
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
          isGroupCall: payload.isGroupCall,
          participantCount: payload.participantCount,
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
        peerAvatarUrl:
            payload.callerAvatarUrl.isNotEmpty ? payload.callerAvatarUrl : null,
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
        isGroupCall: payload.isGroupCall,
        participantCount: payload.participantCount,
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

    final requestedCallId = const Uuid().v4();
    _inviteChatIds.clear();
    final originType = ref
                .read(chatsProvider)
                .chats
                .where((chat) => chat.id == chatId)
                .firstOrNull
                ?.isGroup ==
            true
        ? 'group'
        : 'chat';
    final videoOn = type == CallMediaType.video;
    final initialRoute = videoOn ? AudioRoute.speaker : AudioRoute.earpiece;
    final local = _buildLocalParticipant(cameraOn: videoOn);
    final remote = CallParticipant(
      profileId: peerProfileId,
      username: peerUsername,
      displayName: peerDisplayName,
      avatarUrl: peerAvatarUrl,
    );

    // Show outgoing call UI immediately while negotiating the room session.
    state = CallSession(
      callId: requestedCallId,
      chatId: chatId,
      initialType: type,
      phase: CallPhase.outgoingRinging,
      isOutgoing: true,
      isInitiating: true,
      local: local,
      remote: remote,
      isGroupCall: originType == 'group',
      participants: <CallParticipant>[local, remote],
      audioRoute: initialRoute,
      startedAt: DateTime.now(),
    );

    late final String callId;
    var joinedExisting = false;
    try {
      final response = await ApiService(SecureKeys.instance).startCallSession(
        chatId: chatId,
        originType: originType,
        mode: type == CallMediaType.video ? 'video' : 'audio',
        callId: requestedCallId,
      );
      joinedExisting = response['joinedExisting'] == true;
      callId = response['canonicalCallId'] as String? ??
          (joinedExisting
              ? response['callId'] as String? ?? requestedCallId
              : requestedCallId);
    } catch (error) {
      debugPrint('[Calls] Could not start active call session: $error');
      await _cleanup(endReason: 'failed', errorMessage: 'Could not start call');
      return;
    }

    if (state?.callId != requestedCallId) return;

    if (joinedExisting) {
      await _connectToExistingCall(
        callId: callId,
        chatId: chatId,
        type: type,
        local: local,
        remote: remote,
        isGroupCall: originType == 'group',
      );
      return;
    }

    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final resolvedRoute = hasBt ? AudioRoute.bluetooth : initialRoute;

    if (state?.callId != requestedCallId) return;

    state = state!.copyWith(
      callId: callId,
      isInitiating: false,
      audioRoute: resolvedRoute,
      hasBluetooth: hasBt,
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
      isSpeakerOn: resolvedRoute == AudioRoute.speaker ||
          resolvedRoute == AudioRoute.bluetooth,
    ));
    ref.read(callSnapshotProvider.notifier).setStatus(
          callId,
          CallSnapshotStatus.calling,
          chatId: chatId,
        );
    unawaited(_emitCallChatMessage(
      chatId: chatId,
      callId: callId,
      type: type,
      status: CallSnapshotStatus.calling,
    ));

    try {
      final rtc = _attachNewRtc(peerProfileId: peerProfileId);
      await rtc.prepareLocalMedia(videoEnabled: videoOn, frontCamera: true);
      state = state?.copyWith(mediaRevision: (state?.mediaRevision ?? 0) + 1);
      await rtc.applyAudioRoute(resolvedRoute);
      await _openRoomSocket(callId);

      final offer = await rtc.createOffer();
      if (state?.callId != callId || _rtc != rtc) return;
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
      if (offer != null && (offer.sdp?.isNotEmpty ?? false)) {
        _sendRoomSignal(<String, dynamic>{
          'callId': callId,
          'chatId': chatId,
          'callType': type == CallMediaType.video ? 'video' : 'voice',
          'signalType': 'call_offer',
          'sdp': offer.sdp ?? '',
          'sdpType': offer.type ?? 'offer',
          'targetProfileId': peerProfileId,
        });
      }

      unawaited(_postCallNotify(
        chatId: chatId,
        callId: callId,
        event: 'call_invite',
        callType: type,
        sdp: offer?.sdp,
        sdpType: offer?.type,
      ));
    } catch (err) {
      debugPrint('[Calls] startCall failed: $err');
      await _cleanup(endReason: 'failed', errorMessage: 'Could not start call');
    }
  }

  Future<void> joinCall({
    required String chatId,
    String? callId,
    required String peerProfileId,
    required String peerUsername,
    String? peerDisplayName,
    String? peerAvatarUrl,
    required CallMediaType type,
    bool isGroupCall = false,
    int participantCount = 0,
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

    _ringTimer?.cancel();
    unawaited(CallRingbackPlayer.instance.stop());
    unawaited(CallPlatformBridge.stopRingtone());

    final provisionalId =
        (callId != null && callId.isNotEmpty) ? callId : const Uuid().v4();
    final videoOn = type == CallMediaType.video;
    final initialRoute = videoOn ? AudioRoute.speaker : AudioRoute.earpiece;
    final local = _buildLocalParticipant(cameraOn: videoOn);
    final remote = CallParticipant(
      profileId: peerProfileId,
      username: peerUsername,
      displayName: peerDisplayName,
      avatarUrl: peerAvatarUrl,
      cameraOn: videoOn,
    );

    // Open connecting screen synchronously before any async cleanup or API call.
    state = CallSession(
      callId: provisionalId,
      chatId: chatId,
      initialType: type,
      phase: CallPhase.connecting,
      isOutgoing: false,
      local: local,
      remote: remote,
      isGroupCall: isGroupCall,
      participants: <CallParticipant>[local, remote],
      invitedParticipantCount: participantCount,
      audioRoute: initialRoute,
      startedAt: DateTime.now(),
    );

    final originType = ref
                .read(chatsProvider)
                .chats
                .where((chat) => chat.id == chatId)
                .firstOrNull
                ?.isGroup ==
            true
        ? 'group'
        : 'chat';
    String canonicalCallId = provisionalId;
    try {
      final response = await ApiService(SecureKeys.instance).startCallSession(
        chatId: chatId,
        originType: originType,
        mode: type == CallMediaType.video ? 'video' : 'audio',
        callId: provisionalId,
      );
      canonicalCallId = response['canonicalCallId'] as String? ??
          response['callId'] as String? ??
          provisionalId;
    } catch (error) {
      debugPrint('[Calls] Could not join active call session: $error');
      await _cleanup(endReason: 'failed', errorMessage: 'Could not join call');
      return;
    }

    if (state?.callId != provisionalId) return;

    await _connectToExistingCall(
      callId: canonicalCallId,
      chatId: chatId,
      type: type,
      local: local,
      remote: remote,
      isGroupCall: isGroupCall || originType == 'group',
    );
  }

  Future<void> _connectToExistingCall({
    required String callId,
    required String chatId,
    required CallMediaType type,
    required CallParticipant local,
    required CallParticipant remote,
    required bool isGroupCall,
  }) async {
    _ringTimer?.cancel();
    unawaited(CallRingbackPlayer.instance.stop());
    unawaited(CallPlatformBridge.stopRingtone());

    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final videoOn = type == CallMediaType.video;
    final initialRoute = hasBt
        ? AudioRoute.bluetooth
        : (videoOn ? AudioRoute.speaker : AudioRoute.earpiece);

    final current = state;
    if (current == null) return;
    state = current.copyWith(
      callId: callId,
      phase: CallPhase.connecting,
      isOutgoing: false,
      isInitiating: false,
      isGroupCall: isGroupCall,
      hasBluetooth: hasBt,
      audioRoute: initialRoute,
      local: local.copyWith(cameraOn: videoOn),
    );

    try {
      final rtc = _attachNewRtc(peerProfileId: remote.profileId);
      await rtc.prepareLocalMedia(videoEnabled: videoOn, frontCamera: true);
      if (state?.callId != callId || _rtc != rtc) return;
      state = state?.copyWith(mediaRevision: (state?.mediaRevision ?? 0) + 1);
      await rtc.applyAudioRoute(initialRoute);
      await _openRoomSocket(callId);
      if (state?.callId != callId || _rtc != rtc) return;

      final remoteIds = (state?.participants ?? const <CallParticipant>[])
          .map((participant) => participant.profileId)
          .where((profileId) =>
              profileId.isNotEmpty && profileId != local.profileId)
          .toSet();
      if (remote.profileId.isNotEmpty) {
        remoteIds.add(remote.profileId);
      }
      for (final peerProfileId in remoteIds) {
        _sendRoomSignal(<String, dynamic>{
          'callId': callId,
          'callType': type == CallMediaType.video ? 'video' : 'voice',
          'signalType': 'call_answer',
          'cameraOn': videoOn,
          'micOn': true,
          'targetProfileId': peerProfileId,
        });
      }

      unawaited(CallPlatformBridge.showOngoingCall(
        callId: callId,
        chatId: chatId,
        callType: type,
        peerName: remote.label,
        peerAvatarUrl: remote.avatarUrl ?? '',
        isMuted: false,
        isSpeakerOn: initialRoute == AudioRoute.speaker ||
            initialRoute == AudioRoute.bluetooth,
      ));

      ref.read(callSnapshotProvider.notifier).setStatus(
            callId,
            CallSnapshotStatus.join,
            chatId: chatId,
          );
    } catch (err) {
      debugPrint('[Calls] joinCall failed: $err');
      await _cleanup(endReason: 'failed', errorMessage: 'Could not join call');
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
    bool isGroupCall = false,
    int participantCount = 0,
    String? offerSdp,
    String? offerType,
    bool autoAccept = false,
  }) {
    if (_isCallRecentlyEnded(callId)) return;

    final current = state;
    if (current != null && current.isActive && current.callId != callId) {
      if (current.chatId == chatId &&
          current.phase == CallPhase.outgoingRinging) {
        // Resolve simultaneous outgoing glare deterministically by callId ordering.
        if (callId.compareTo(current.callId) < 0) {
          final losingCallId = current.callId;
          final losingChatId = current.chatId;
          final losingType = current.initialType;
          _sendRoomSignal(<String, dynamic>{
            'callId': losingCallId,
            'chatId': losingChatId,
            'callType': losingType == CallMediaType.video ? 'video' : 'voice',
            'signalType': 'call_cancel',
            'reason': 'glare',
          });
          unawaited(_cleanup(endReason: 'glare').then((_) {
            receiveIncomingInvite(
              callId: callId,
              chatId: chatId,
              callType: callType,
              callerProfileId: callerProfileId,
              callerUsername: callerUsername,
              callerDisplayName: callerDisplayName,
              callerAvatarUrl: callerAvatarUrl,
              isGroupCall: isGroupCall,
              participantCount: participantCount,
              offerSdp: offerSdp,
              offerType: offerType,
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

    if (offerSdp != null && offerSdp.isNotEmpty) {
      _pendingRemoteOffers[callerProfileId] = (
        sdp: offerSdp,
        type: offerType != null && offerType.isNotEmpty ? offerType : 'offer',
      );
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
        isGroupCall: isGroupCall,
        participants: <CallParticipant>[local, remote],
        invitedParticipantCount: participantCount,
        audioRoute: videoOn ? AudioRoute.speaker : AudioRoute.earpiece,
        startedAt: DateTime.now(),
      );
      _startRingTimeout();
      ref.read(callSnapshotProvider.notifier).setStatus(
            callId,
            CallSnapshotStatus.join,
            chatId: chatId,
          );
      unawaited(_openRoomSocket(callId));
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
    final videoOn = session.initialType == CallMediaType.video;
    final initialRoute = videoOn ? AudioRoute.speaker : AudioRoute.earpiece;

    state = session.copyWith(
      phase: CallPhase.connecting,
      audioRoute: initialRoute,
      local: session.local.copyWith(cameraOn: videoOn),
    );

    unawaited(CallRingbackPlayer.instance.stop());
    unawaited(CallPlatformBridge.stopRingtone());
    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    if (state?.callId != session.callId) return;
    final resolvedRoute = hasBt ? AudioRoute.bluetooth : initialRoute;
    state = state!.copyWith(
      hasBluetooth: hasBt,
      audioRoute: resolvedRoute,
    );

    try {
      final rtc = _attachNewRtc(peerProfileId: session.remote.profileId);
      await rtc.prepareLocalMedia(videoEnabled: videoOn, frontCamera: true);
      if (state?.callId != session.callId || _rtc != rtc) return;
      state = state?.copyWith(mediaRevision: (state?.mediaRevision ?? 0) + 1);
      await rtc.applyAudioRoute(resolvedRoute);
      await _openRoomSocket(session.callId);
      if (state?.callId != session.callId || _rtc != rtc) return;

      final remoteIds = session.participants
          .map((participant) => participant.profileId)
          .where((profileId) =>
              profileId.isNotEmpty && profileId != session.local.profileId)
          .toSet();
      if (session.remote.profileId.isNotEmpty) {
        remoteIds.add(session.remote.profileId);
      }
      for (final peerProfileId in remoteIds) {
        _sendRoomSignal(<String, dynamic>{
          'callId': session.callId,
          'callType':
              session.initialType == CallMediaType.video ? 'video' : 'voice',
          'signalType': 'call_answer',
          'cameraOn': videoOn,
          'micOn': true,
          'targetProfileId': peerProfileId,
        });
      }

      unawaited(_postCallNotify(
        chatId: session.chatId,
        callId: session.callId,
        event: 'call_answer',
        callType: session.initialType,
      ));

      final pendingOffers = Map<String, ({String sdp, String type})>.from(
        _pendingRemoteOffers,
      );
      _pendingRemoteOffers.clear();
      for (final entry in pendingOffers.entries) {
        final senderProfileId = entry.key;
        if (senderProfileId.isEmpty) continue;
        final peerRtc = _attachNewRtc(peerProfileId: senderProfileId);
        if (peerRtc != rtc) {
          await peerRtc.prepareLocalMedia(
            videoEnabled: videoOn,
            frontCamera: session.isFrontCamera,
          );
          await peerRtc.applyAudioRoute(resolvedRoute);
        }
        final answer = await peerRtc.acceptRemoteOffer(
          sdp: entry.value.sdp,
          type: entry.value.type,
          polite: true,
        );
        if (answer != null && state?.callId == session.callId) {
          _sendRoomSignal(<String, dynamic>{
            'callId': session.callId,
            'callType':
                session.initialType == CallMediaType.video ? 'video' : 'voice',
            'signalType': 'call_sdp_answer',
            'sdp': answer.sdp ?? '',
            'sdpType': answer.type ?? 'answer',
            'targetProfileId': senderProfileId,
          });
        }
        for (final candidate
            in _pendingPeerCandidates.remove(senderProfileId) ?? const []) {
          await peerRtc.addRemoteIceCandidate(candidate);
        }
      }

      await CallPlatformBridge.showOngoingCall(
        callId: session.callId,
        chatId: session.chatId,
        callType: session.initialType,
        peerName: session.remote.label,
        peerAvatarUrl: session.remote.avatarUrl ?? '',
        isMuted: !session.local.micOn,
        isSpeakerOn: session.audioRoute == AudioRoute.speaker ||
            session.audioRoute == AudioRoute.bluetooth,
      );

      ref.read(callSnapshotProvider.notifier).setStatus(
            session.callId,
            CallSnapshotStatus.join,
            chatId: session.chatId,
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
      'callType':
          session.initialType == CallMediaType.video ? 'video' : 'voice',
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
    if (session.isGroupCall && session.phase != CallPhase.outgoingRinging) {
      if (_roomWs?.isConnected == true) {
        _roomWs!.send(<String, dynamic>{
          'type': 'call_leave',
          'callId': session.callId,
          'reason': reason,
        });
      }
      await _cleanup(endReason: reason);
      return;
    }
    final event =
        session.phase == CallPhase.outgoingRinging ? 'call_cancel' : 'call_end';
    _sendRoomSignal(<String, dynamic>{
      'callId': session.callId,
      'chatId': session.chatId,
      'callType':
          session.initialType == CallMediaType.video ? 'video' : 'voice',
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
    for (final rtc in _peerRtcs.values) {
      rtc.setMicEnabled(nextMic);
    }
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
        isSpeakerOn: updated.audioRoute == AudioRoute.speaker ||
            updated.audioRoute == AudioRoute.bluetooth,
      ));
    }
  }

  Future<void> toggleCamera() async {
    final session = state;
    if (session == null) return;
    final nextCamera = !session.local.cameraOn;
    for (final rtc in _peerRtcs.values) {
      if (nextCamera && session.local.screenSharing) {
        await rtc.stopScreenShare(restoreCamera: false);
      }
      await rtc.setCameraEnabled(
        enabled: nextCamera,
        frontCamera: session.isFrontCamera,
      );
    }
    var nextRoute = session.audioRoute;
    var hasBt = session.hasBluetooth;
    if (nextCamera) {
      hasBt = await CallPlatformBridge.hasBluetoothAudio();
      nextRoute = hasBt ? AudioRoute.bluetooth : AudioRoute.speaker;
      if (_peerRtcs.isEmpty) {
        await CallPlatformBridge.setAudioRoute(nextRoute);
      } else {
        for (final rtc in _peerRtcs.values) {
          await rtc.applyAudioRoute(nextRoute);
        }
      }
    }
    final updated = session.copyWith(
      local: session.local.copyWith(
        cameraOn: nextCamera,
        screenSharing: nextCamera ? false : session.local.screenSharing,
      ),
      audioRoute: nextRoute,
      hasBluetooth: hasBt,
    );
    state = updated;
    _broadcastMediaState(updated);
    if (updated.isConnected) {
      unawaited(CallPlatformBridge.showOngoingCall(
        callId: updated.callId,
        chatId: updated.chatId,
        callType: nextCamera ? CallMediaType.video : updated.initialType,
        peerName: updated.remote.label,
        peerAvatarUrl: updated.remote.avatarUrl ?? '',
        screenSharing: updated.local.screenSharing,
        isMuted: !updated.local.micOn,
        isSpeakerOn: updated.audioRoute == AudioRoute.speaker ||
            updated.audioRoute == AudioRoute.bluetooth,
      ));
    }
  }

  Future<void> flipCamera() async {
    final session = state;
    if (session == null || !session.local.cameraOn) return;
    for (final rtc in _peerRtcs.values) {
      await rtc.switchCamera();
    }
    state = session.copyWith(isFrontCamera: !session.isFrontCamera);
  }

  Future<void> cycleAudioRoute() async {
    final session = state;
    if (session == null) return;
    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final isCameraOn = session.local.cameraOn;
    final current = session.audioRoute;
    final AudioRoute next;
    if (isCameraOn) {
      next = hasBt ? AudioRoute.bluetooth : AudioRoute.speaker;
    } else if (hasBt) {
      next = current == AudioRoute.speaker
          ? AudioRoute.bluetooth
          : AudioRoute.speaker;
    } else {
      next = current == AudioRoute.speaker
          ? AudioRoute.earpiece
          : AudioRoute.speaker;
    }
    if (_peerRtcs.isEmpty) {
      await CallPlatformBridge.setAudioRoute(next);
    } else {
      for (final rtc in _peerRtcs.values) {
        await rtc.applyAudioRoute(next);
      }
    }
    final updated = session.copyWith(audioRoute: next, hasBluetooth: hasBt);
    state = updated;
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
        isSpeakerOn: updated.audioRoute == AudioRoute.speaker ||
            updated.audioRoute == AudioRoute.bluetooth,
      ));
    }
  }

  Future<void> toggleSpeaker() async {
    final session = state;
    if (session == null) return;
    final hasBt = await CallPlatformBridge.hasBluetoothAudio();
    final next = session.audioRoute == AudioRoute.speaker
        ? AudioRoute.earpiece
        : AudioRoute.speaker;
    if (_peerRtcs.isEmpty) {
      await CallPlatformBridge.setAudioRoute(next);
    } else {
      for (final rtc in _peerRtcs.values) {
        await rtc.applyAudioRoute(next);
      }
    }
    final updated = session.copyWith(audioRoute: next, hasBluetooth: hasBt);
    state = updated;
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
        isSpeakerOn: updated.audioRoute == AudioRoute.speaker ||
            updated.audioRoute == AudioRoute.bluetooth,
      ));
    }
  }

  Future<void> toggleScreenShare() async {
    final session = state;
    if (session == null || !session.isConnected) return;
    if (session.local.screenSharing) {
      if (_peerRtcs.isEmpty) {
        await _rtc?.stopScreenShare(restoreCamera: session.local.cameraOn);
      } else {
        for (final rtc in _peerRtcs.values) {
          await rtc.stopScreenShare(restoreCamera: session.local.cameraOn);
        }
      }
      final updated = session.copyWith(
        local: session.local.copyWith(screenSharing: false),
        screenShareProfileId: null,
        maximizedProfileId: null,
        isSwapped: false,
      );
      state = updated;
      _broadcastMediaState(updated);
      unawaited(CallPlatformBridge.showOngoingCall(
        callId: updated.callId,
        chatId: updated.chatId,
        callType: updated.initialType,
        peerName: updated.remote.label,
        peerAvatarUrl: updated.remote.avatarUrl ?? '',
        screenSharing: false,
        isMuted: !updated.local.micOn,
        isSpeakerOn: updated.audioRoute == AudioRoute.speaker ||
            updated.audioRoute == AudioRoute.bluetooth,
      ));
      return;
    }

    final started = await (_rtc?.startScreenShare(
          onPermissionGranted: () => CallPlatformBridge.promoteMediaProjection(
            callId: session.callId,
            chatId: session.chatId,
            callType: session.initialType,
            peerName: session.remote.label,
            peerAvatarUrl: session.remote.avatarUrl ?? '',
            isRinging: session.isRinging,
            isMuted: !session.local.micOn,
            isSpeakerOn: session.audioRoute == AudioRoute.speaker ||
                session.audioRoute == AudioRoute.bluetooth,
          ),
          onStartFailed: () async {
            await CallPlatformBridge.showOngoingCall(
              callId: session.callId,
              chatId: session.chatId,
              callType: session.initialType,
              peerName: session.remote.label,
              peerAvatarUrl: session.remote.avatarUrl ?? '',
              screenSharing: false,
              isRinging: session.isRinging,
              isMuted: !session.local.micOn,
              isSpeakerOn: session.audioRoute == AudioRoute.speaker ||
                  session.audioRoute == AudioRoute.bluetooth,
            );
          },
        ) ??
        Future.value(false));
    if (!started) {
      return;
    }
    final updated = session.copyWith(
      local: session.local.copyWith(screenSharing: true),
      screenShareProfileId: session.local.profileId,
      maximizedProfileId: session.local.profileId,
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
        isSpeakerOn: updated.audioRoute == AudioRoute.speaker ||
            updated.audioRoute == AudioRoute.bluetooth,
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
      'callType':
          session.initialType == CallMediaType.video ? 'video' : 'voice',
      'signalType': 'call_media_state',
      'cameraOn': session.local.cameraOn,
      'micOn': session.local.micOn,
      'screenSharing': session.local.screenSharing,
    });
  }

  void _ensureSpeakingMonitor() {
    if (_speakingPollTimer != null) return;
    _speakingPollTimer =
        Timer.periodic(const Duration(milliseconds: 280), (_) {
      unawaited(_pollLocalSpeaking());
    });
  }

  Future<void> _pollLocalSpeaking() async {
    final session = state;
    final inGroupGrid = session != null &&
        session.isConnected &&
        session.remoteParticipants.length > 1;
    if (!inGroupGrid || !session.local.micOn) {
      if (_isLocalSpeaking) {
        _setLocalSpeaking(false);
      }
      return;
    }
    final rtc = _peerRtcs.values.firstOrNull ?? _rtc;
    if (rtc == null) return;
    final level = await rtc.getLocalAudioLevel();
    if (level > 0.04) {
      _speakingSilenceTicks = 0;
      if (!_isLocalSpeaking) {
        _setLocalSpeaking(true);
      }
    } else if (_isLocalSpeaking) {
      _speakingSilenceTicks++;
      if (_speakingSilenceTicks >= 2) {
        _setLocalSpeaking(false);
      }
    }
  }

  void _setLocalSpeaking(bool speaking) {
    _isLocalSpeaking = speaking;
    _speakingSilenceTicks = 0;
    final session = state;
    if (session == null) return;
    final localId = session.local.profileId;
    final updatedParticipants = session.participants
        .map((p) => p.profileId == localId ? p.copyWith(isSpeaking: speaking) : p)
        .toList();
    state = session.copyWith(
      local: session.local.copyWith(isSpeaking: speaking),
      participants: updatedParticipants,
    );
    if (session.remoteParticipants.length > 1) {
      _sendRoomSignal(<String, dynamic>{
        'callId': session.callId,
        'chatId': session.chatId,
        'callType':
            session.initialType == CallMediaType.video ? 'video' : 'voice',
        'signalType': speaking ? 'speaking_start' : 'speaking_stop',
      });
    }
  }

  Future<void> _triggerIceRestart({String? peerProfileId}) async {
    final session = state;
    final peerId = peerProfileId ?? session?.remote.profileId ?? '';
    final rtc = _peerRtcs[peerId] ?? _rtc;
    if (session == null || rtc == null || !session.isConnected) return;
    if (_iceRestartAttempts >= _maxIceRestarts) {
      await _cleanup(endReason: 'connection_failed');
      return;
    }
    _iceRestartAttempts++;
    _peerCandidates[peerId]?.clear();
    try {
      final offer = await rtc.createOffer(iceRestart: true);
      if (offer == null ||
          state?.callId != session.callId ||
          _peerRtcs[peerId] != rtc) {
        return;
      }
      _sendRoomSignal(<String, dynamic>{
        'callId': session.callId,
        'chatId': session.chatId,
        'callType':
            session.initialType == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_offer',
        'sdp': offer.sdp ?? '',
        'sdpType': offer.type ?? 'offer',
        'iceRestart': true,
        'targetProfileId': peerId,
      });
    } catch (_) {}
  }

  void _markConnectedIfReady() {
    final session = state;
    if (session == null || session.phase == CallPhase.connected) return;
    if (session.phase == CallPhase.ended || session.phase == CallPhase.idle) {
      return;
    }
    _ringTimer?.cancel();
    _iceDisconnectTimer?.cancel();
    _reconnectTimeoutTimer?.cancel();
    _reconnectTimeoutTimer = null;
    _iceRestartAttempts = 0;
    unawaited(CallRingbackPlayer.instance.stop());
    state = session.copyWith(
      phase: CallPhase.connected,
      connectedAt: session.connectedAt ?? DateTime.now(),
    );
    _broadcastMediaState(state!);
  }

  CallWebRtcService _attachNewRtc({String? peerProfileId}) {
    final peerId = peerProfileId ?? state?.remote.profileId ?? '';
    final existing = _peerRtcs[peerId];
    if (existing != null) return existing;
    final rtc = CallWebRtcService();
    final boundCallId = state?.callId;
    bool isActiveRtc() =>
        _peerRtcs[peerId] == rtc &&
        (boundCallId == null || state?.callId == boundCallId);

    rtc.onIceCandidate = (RTCIceCandidate candidate) {
      if (!isActiveRtc()) return;
      final session = state;
      if (session == null) return;
      _peerCandidates
          .putIfAbsent(peerId, () => <RTCIceCandidate>[])
          .add(candidate);
      _sendRoomSignal(<String, dynamic>{
        'callId': session.callId,
        'chatId': session.chatId,
        'callType':
            session.initialType == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_ice_candidate',
        'candidate': candidate.toMap(),
        'targetProfileId': peerId,
      });
    };
    rtc.onRemoteVideoChanged = (bool hasVideo) {
      if (!isActiveRtc()) return;
      final session = state;
      if (session == null) return;
      _updateCallParticipant(
        peerId,
        (participant) => participant.screenSharing
            ? participant
            : participant.copyWith(cameraOn: hasVideo),
      );
    };
    rtc.onRenderersUpdated = () {
      if (!isActiveRtc()) return;
      final session = state;
      if (session == null) return;
      state = session.copyWith(mediaRevision: session.mediaRevision + 1);
    };
    rtc.onConnectionState = (RTCPeerConnectionState pcState) {
      if (!isActiveRtc()) return;
      if (pcState == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        _markConnectedIfReady();
      } else if (pcState ==
          RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        unawaited(_triggerIceRestart(peerProfileId: peerId));
      }
    };
    rtc.onIceConnectionState = (RTCIceConnectionState iceState) {
      if (!isActiveRtc()) return;
      if (iceState == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          iceState == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        _markConnectedIfReady();
      } else if (iceState ==
          RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        _iceDisconnectTimer?.cancel();
        _reconnectTimeoutTimer?.cancel();
        _reconnectTimeoutTimer = Timer(const Duration(seconds: 20), () {
          if (isActiveRtc()) {
            unawaited(_cleanup(endReason: 'connection_failed'));
          }
        });
        _iceDisconnectTimer = Timer(const Duration(seconds: 3), () {
          if (isActiveRtc()) {
            unawaited(_triggerIceRestart(peerProfileId: peerId));
          }
        });
      } else if (iceState ==
          RTCIceConnectionState.RTCIceConnectionStateFailed) {
        _iceDisconnectTimer?.cancel();
        _reconnectTimeoutTimer ??= Timer(const Duration(seconds: 20), () {
          if (isActiveRtc()) {
            unawaited(_cleanup(endReason: 'connection_failed'));
          }
        });
        unawaited(_triggerIceRestart(peerProfileId: peerId));
      }
    };
    rtc.onRenegotiationNeeded = () {
      if (!isActiveRtc()) return;
      _renegotiateTimer?.cancel();
      _renegotiateTimer = Timer(const Duration(milliseconds: 120), () async {
        if (!isActiveRtc()) return;
        final session = state;
        if (session == null || !session.isConnected) return;
        try {
          final offer = await rtc.createOffer();
          if (offer == null || !isActiveRtc()) return;
          _sendRoomSignal(<String, dynamic>{
            'callId': session.callId,
            'chatId': session.chatId,
            'callType': session.local.cameraOn || session.local.screenSharing
                ? 'video'
                : (session.initialType == CallMediaType.video
                    ? 'video'
                    : 'voice'),
            'signalType': 'call_offer',
            'sdp': offer.sdp ?? '',
            'sdpType': offer.type ?? 'offer',
            'targetProfileId': peerId,
          });
        } catch (_) {}
      });
    };
    rtc.onLocalScreenShareEnded = () {
      if (!isActiveRtc()) return;
      final session = state;
      if (session == null || !session.local.screenSharing) return;
      unawaited(toggleScreenShare());
    };
    _rtc ??= rtc;
    _peerRtcs[peerId] = rtc;
    _peerCandidates[peerId] = <RTCIceCandidate>[];
    return rtc;
  }

  Future<void> _openRoomSocket(String callId) async {
    if (_roomWs?.chatId == callId && _roomWs?.isConnected == true) return;
    await _roomWsSub?.cancel();
    await _roomWs?.dispose();

    final api = ApiService(SecureKeys.instance);
    final profileId = await SecureKeys.instance.getActiveProfileId();
    final wsUrl = await api.buildCallWsUrl(callId, profileId: profileId);
    final ws = WsService(chatId: callId, wsUrl: wsUrl);
    _roomWs = ws;
    _roomWsSub = ws.events.listen(_handleSignalEvent);
    await ws.ensureConnected();
    _ensureSpeakingMonitor();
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

  CallParticipant? _participantFromEvent(dynamic raw) {
    if (raw is! Map) return null;
    final map = Map<String, dynamic>.from(raw);
    final profileId = map['profileId']?.toString() ?? '';
    if (profileId.isEmpty) return null;
    final joinedAt = map['joinedAt'];
    return CallParticipant(
      profileId: profileId,
      username: map['username']?.toString() ?? 'Someone',
      displayName: map['displayName']?.toString(),
      avatarUrl: map['avatarUrl']?.toString(),
      cameraOn: map['cameraOn'] == true,
      micOn: map['micOn'] != false,
      screenSharing: map['screenSharing'] == true,
      joinedAtMs: joinedAt is num ? joinedAt.toInt() : 0,
    );
  }

  void _updateCallParticipant(
    String profileId,
    CallParticipant Function(CallParticipant) update,
  ) {
    final session = state;
    if (session == null) return;
    final participants = [...session.participants];
    final index = participants.indexWhere((p) => p.profileId == profileId);
    if (index >= 0) {
      participants[index] = update(participants[index]);
    } else {
      final remote = profileId == session.remote.profileId
          ? session.remote
          : CallParticipant(profileId: profileId, username: 'Someone');
      participants.add(update(remote));
    }
    final remoteParticipants = participants
        .where((p) => p.profileId != session.local.profileId)
        .toList()
      ..sort((a, b) => a.joinedAtMs.compareTo(b.joinedAtMs));
    final primaryRemote = remoteParticipants
            .where((p) => p.profileId == session.remote.profileId)
            .firstOrNull ??
        remoteParticipants.firstOrNull ??
        session.remote;
    state = session.copyWith(
      participants: participants,
      remote: primaryRemote,
      isGroupCall: session.isGroupCall || remoteParticipants.length > 1,
      invitedParticipantCount: participants.length,
      ringingProfileIds: <String>{...session.ringingProfileIds}
        ..remove(profileId),
      mediaRevision: session.mediaRevision + 1,
    );
  }

  void _applyCallSnapshot(Map<String, dynamic> event) {
    final session = state;
    if (session == null || event['callId'] != session.callId) return;
    final rawParticipants = event['participants'];
    final participants = <CallParticipant>[session.local];
    if (rawParticipants is List) {
      for (final raw in rawParticipants) {
        final participant = _participantFromEvent(raw);
        if (participant == null ||
            participant.profileId == session.local.profileId) {
          continue;
        }
        participants.add(participant);
      }
    }
    if (participants.length == 1) {
      participants.add(session.remote);
    }
    final primaryRemote = participants
            .where((p) => p.profileId != session.local.profileId)
            .where((p) => p.profileId == session.remote.profileId)
            .firstOrNull ??
        participants.firstWhere((p) => p.profileId != session.local.profileId);
    final participantCount =
        (event['participantCount'] as num?)?.toInt() ?? participants.length;
    final joinedProfileIds =
        participants.map((participant) => participant.profileId).toSet();
    state = session.copyWith(
      remote: primaryRemote,
      participants: participants,
      isGroupCall: event['isGroupCall'] == true || participants.length > 2,
      invitedParticipantCount: participantCount,
      ringingProfileIds: session.ringingProfileIds.difference(joinedProfileIds),
    );
  }

  Future<void> _offerParticipant(CallParticipant participant) async {
    final session = state;
    if (session == null || participant.profileId == session.local.profileId) {
      return;
    }
    try {
      final rtc = _attachNewRtc(peerProfileId: participant.profileId);
      await rtc.prepareLocalMedia(
        videoEnabled: session.local.cameraOn,
        frontCamera: session.isFrontCamera,
      );
      await rtc.applyAudioRoute(session.audioRoute);
      if (state?.callId != session.callId) return;
      final offer = await rtc.createOffer();
      if (offer == null || state?.callId != session.callId) return;
      _sendRoomSignal(<String, dynamic>{
        'callId': session.callId,
        'callType':
            session.initialType == CallMediaType.video ? 'video' : 'voice',
        'signalType': 'call_offer',
        'sdp': offer.sdp ?? '',
        'sdpType': offer.type ?? 'offer',
        'targetProfileId': participant.profileId,
      });
    } catch (error) {
      debugPrint(
          '[Calls] Could not connect participant ${participant.profileId}: $error');
    }
  }

  Future<void> _handleSignalEvent(Map<String, dynamic> event) async {
    final eventType = event['type'];
    if (eventType == 'call_snapshot') {
      _applyCallSnapshot(event);
      return;
    }
    if (eventType == 'participant_joined') {
      final participant = _participantFromEvent(event['participant']);
      final session = state;
      if (participant == null ||
          session == null ||
          event['callId'] != session.callId) {
        return;
      }
      _updateCallParticipant(participant.profileId, (_) => participant);
      final updated = state;
      if (updated != null &&
          participant.profileId != updated.local.profileId &&
          !_peerRtcs.containsKey(participant.profileId)) {
        await _offerParticipant(participant);
      }
      return;
    }
    if (eventType == 'participant_left') {
      final profileId = event['profileId']?.toString() ?? '';
      final session = state;
      if (profileId.isEmpty ||
          session == null ||
          event['callId'] != session.callId) {
        return;
      }
      final participants = session.participants
          .where((participant) => participant.profileId != profileId)
          .toList();
      final remainingRemotes = participants
          .where(
              (participant) => participant.profileId != session.local.profileId)
          .toList();
      state = session.copyWith(
        participants: participants,
        remote: remainingRemotes
                .where((participant) =>
                    participant.profileId == session.remote.profileId)
                .firstOrNull ??
            remainingRemotes.firstOrNull ??
            session.remote,
        isGroupCall: session.isGroupCall || participants.length > 2,
        invitedParticipantCount:
            (event['participantCount'] as num?)?.toInt() ?? participants.length,
        mediaRevision: session.mediaRevision + 1,
      );
      final inviteChatId = _inviteChatIds.remove(profileId);
      if (inviteChatId != null) {
        ref.read(callSnapshotProvider.notifier).setStatus(
              session.callId,
              CallSnapshotStatus.ended,
              chatId: inviteChatId,
            );
      }
      final rtc = _peerRtcs.remove(profileId);
      _peerCandidates.remove(profileId);
      if (rtc != null) {
        if (identical(_rtc, rtc)) {
          _rtc = _peerRtcs.values.firstOrNull;
        }
        await rtc.dispose();
      }
      return;
    }
    if (eventType == 'call_ended') {
      final session = state;
      if (session != null && event['callId'] == session.callId) {
        await _cleanup(endReason: 'ended');
      }
      return;
    }
    if (eventType == 'call_invite_updated') {
      final session = state;
      if (session == null || event['callId'] != session.callId) return;
      final ringing = event['ringing'];
      final ringingIds = ringing is List
          ? ringing
              .whereType<Map>()
              .map((item) => item['profileId']?.toString() ?? '')
              .where((id) => id.isNotEmpty)
              .toSet()
          : session.ringingProfileIds;
      final expiredInvites = session.ringingProfileIds.difference(ringingIds);
      for (final profileId in expiredInvites) {
        final inviteChatId = _inviteChatIds.remove(profileId);
        if (inviteChatId != null) {
          ref.read(callSnapshotProvider.notifier).setStatus(
                session.callId,
                CallSnapshotStatus.missed,
                chatId: inviteChatId,
              );
        }
      }
      state = session.copyWith(
        isGroupCall: event['isGroupCall'] == true || session.isGroupCall,
        invitedParticipantCount: (event['participantCount'] as num?)?.toInt() ??
            session.invitedParticipantCount,
        ringingProfileIds: ringingIds,
      );
      return;
    }
    if (eventType != 'call_signal') return;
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
      final cur = state;
      if (cur != null &&
          cur.callId == callId &&
          cur.phase == CallPhase.incomingRinging) {
        if (signalType == 'call_answer') {
          await _cleanup(endReason: 'answered_elsewhere');
        } else if (signalType == 'call_decline') {
          await _cleanup(endReason: 'declined_elsewhere');
        }
      }
      return;
    }

    if (_isCallRecentlyEnded(callId)) return;

    if (signalType == 'call_invite') {
      final offerSdp = event['sdp']?.toString();
      final offerType = event['sdpType']?.toString() ?? 'offer';
      final groupCall = event['isGroupCall'] == true;
      final participantCount =
          (event['participantCount'] as num?)?.toInt() ?? 0;
      final existingSession = state;
      if (existingSession != null && existingSession.callId == callId) {
        state = existingSession.copyWith(
          isGroupCall: existingSession.isGroupCall || groupCall,
          invitedParticipantCount:
              participantCount > 0 ? participantCount : null,
        );
      }
      receiveIncomingInvite(
        callId: callId,
        chatId: chatId,
        callType: callType,
        callerProfileId: senderProfileId,
        callerUsername: event['callerUsername']?.toString() ?? 'Someone',
        callerDisplayName: event['callerDisplayName']?.toString(),
        callerAvatarUrl: event['callerAvatarUrl']?.toString(),
        isGroupCall: groupCall,
        participantCount: participantCount,
        offerSdp: offerSdp,
        offerType: offerType,
      );
      return;
    }

    final session = state;
    if (session == null || session.callId != callId) {
      if (signalType == 'call_cancel' && chatId.isNotEmpty) {
        ref.read(callSnapshotProvider.notifier).setStatus(
              callId,
              CallSnapshotStatus.missed,
              chatId: chatId,
            );
      }
      return;
    }

    switch (signalType) {
      case 'call_answer':
        if (session.phase == CallPhase.ended ||
            session.phase == CallPhase.idle) {
          return;
        }
        _ringTimer?.cancel();
        unawaited(CallRingbackPlayer.instance.stop());
        _updateCallParticipant(
          senderProfileId,
          (participant) => participant.copyWith(
            cameraOn: event['cameraOn'] == true,
            micOn: event['micOn'] != false,
          ),
        );
        if (session.phase == CallPhase.outgoingRinging) {
          state = state?.copyWith(
            phase: CallPhase.connecting,
          );
          ref.read(callSnapshotProvider.notifier).setStatus(
                session.callId,
                CallSnapshotStatus.join,
                chatId: session.chatId,
              );
          unawaited(CallPlatformBridge.showOngoingCall(
            callId: session.callId,
            chatId: session.chatId,
            callType: session.initialType,
            peerName: session.remote.label,
            peerAvatarUrl: session.remote.avatarUrl ?? '',
            isMuted: !session.local.micOn,
            isSpeakerOn: session.audioRoute == AudioRoute.speaker ||
                session.audioRoute == AudioRoute.bluetooth,
          ));
        }
        final inviteChatId =
            _inviteChatIds[senderProfileId] ?? event['chatId']?.toString();
        if (inviteChatId != null && inviteChatId.isNotEmpty) {
          ref.read(callSnapshotProvider.notifier).setStatus(
                session.callId,
                CallSnapshotStatus.join,
                chatId: inviteChatId,
              );
        }
        // Resend the local SDP offer and buffered ICE candidates once the callee joins the room socket.
        final senderRtc = _peerRtcs[senderProfileId];
        if (senderRtc != null && !senderRtc.hasRemoteAnswer) {
          final offer = await senderRtc.getLocalOffer();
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
              'targetProfileId': senderProfileId,
            });
          }
          for (final candidate in List<RTCIceCandidate>.from(
            _peerCandidates[senderProfileId] ?? const <RTCIceCandidate>[],
          )) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType': session.initialType == CallMediaType.video
                  ? 'video'
                  : 'voice',
              'signalType': 'call_ice_candidate',
              'candidate': candidate.toMap(),
              'targetProfileId': senderProfileId,
            });
          }
        }
        break;

      case 'call_offer':
        final sdp = event['sdp']?.toString() ?? '';
        final sdpType = event['sdpType']?.toString() ?? 'offer';
        final isIceRestart = event['iceRestart'] == true;
        if (sdp.isEmpty) return;
        if (session.phase == CallPhase.incomingRinging) {
          _pendingRemoteOffers[senderProfileId] = (
            sdp: sdp,
            type: sdpType,
          );
        } else {
          final peerRtc = _peerRtcs[senderProfileId] ??
              _attachNewRtc(peerProfileId: senderProfileId);
          if (peerRtc != _rtc) {
            await peerRtc.prepareLocalMedia(
              videoEnabled: session.local.cameraOn,
              frontCamera: session.isFrontCamera,
            );
          }
          if (isIceRestart) {
            _peerCandidates[senderProfileId]?.clear();
          }
          final answer = await peerRtc.acceptRemoteOffer(
            sdp: sdp,
            type: sdpType,
            polite: !session.isOutgoing,
          );
          if (answer != null && state?.callId == session.callId) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType': session.initialType == CallMediaType.video
                  ? 'video'
                  : 'voice',
              'signalType': 'call_sdp_answer',
              'sdp': answer.sdp ?? '',
              'sdpType': answer.type ?? 'answer',
              'targetProfileId': senderProfileId,
            });
          }
          for (final candidate in List<RTCIceCandidate>.from(
            _peerCandidates[senderProfileId] ?? const <RTCIceCandidate>[],
          )) {
            _sendRoomSignal(<String, dynamic>{
              'callId': session.callId,
              'chatId': session.chatId,
              'callType': session.initialType == CallMediaType.video
                  ? 'video'
                  : 'voice',
              'signalType': 'call_ice_candidate',
              'candidate': candidate.toMap(),
              'targetProfileId': senderProfileId,
            });
          }
        }
        break;

      case 'call_sdp_answer':
        final sdp = event['sdp']?.toString() ?? '';
        final sdpType = event['sdpType']?.toString() ?? 'answer';
        if (sdp.isNotEmpty) {
          await _peerRtcs[senderProfileId]
              ?.applyRemoteAnswer(sdp: sdp, type: sdpType);
        }
        break;

      case 'call_ice_candidate':
        final candidate = event['candidate'];
        if (candidate is Map) {
          final peerRtc = _peerRtcs[senderProfileId];
          final candidateMap = Map<String, dynamic>.from(candidate);
          if (peerRtc == null) {
            _pendingPeerCandidates
                .putIfAbsent(senderProfileId, () => <Map<String, dynamic>>[])
                .add(candidateMap);
          } else {
            await peerRtc.addRemoteIceCandidate(candidateMap);
          }
        }
        break;

      case 'call_media_state':
        final nextScreenSharing = event['screenSharing'] == true;
        final remoteParticipant = session.participants
                .where((p) => p.profileId == senderProfileId)
                .firstOrNull ??
            session.remote;
        final startedScreenShare =
            !remoteParticipant.screenSharing && nextScreenSharing;
        final stoppedScreenShare =
            remoteParticipant.screenSharing && !nextScreenSharing;
        _updateCallParticipant(
          senderProfileId,
          (participant) => participant.copyWith(
            cameraOn: event['cameraOn'] == true,
            micOn: event['micOn'] != false,
            screenSharing: nextScreenSharing,
          ),
        );
        if (startedScreenShare) {
          final current = state;
          if (current != null) {
            state = current.copyWith(
              screenShareProfileId: senderProfileId,
              maximizedProfileId: senderProfileId,
            );
          }
          unawaited(CallRingbackPlayer.instance.playScreenShareStart());
        } else if (stoppedScreenShare) {
          final current = state;
          if (current != null &&
              current.maximizedProfileId == senderProfileId) {
            state = current.copyWith(
              screenShareProfileId: null,
              maximizedProfileId: null,
            );
          }
        }
        break;

      case 'speaking_start':
        _updateCallParticipant(
          senderProfileId,
          (participant) => participant.copyWith(isSpeaking: true),
        );
        break;

      case 'speaking_stop':
        _updateCallParticipant(
          senderProfileId,
          (participant) => participant.copyWith(isSpeaking: false),
        );
        break;

      case 'call_decline':
        final inviteChatId = _inviteChatIds.remove(senderProfileId) ??
            event['chatId']?.toString();
        if (inviteChatId != null && inviteChatId.isNotEmpty) {
          ref.read(callSnapshotProvider.notifier).setStatus(
                session.callId,
                CallSnapshotStatus.declined,
                chatId: inviteChatId,
              );
        }
        if (session.isGroupCall) {
          final participants = session.participants
              .where((p) => p.profileId != senderProfileId)
              .toList();
          final remainingRemotes = participants
              .where((p) => p.profileId != session.local.profileId)
              .toList();
          state = session.copyWith(
            participants: participants,
            remote: remainingRemotes
                    .where((p) => p.profileId == session.remote.profileId)
                    .firstOrNull ??
                remainingRemotes.firstOrNull ??
                session.remote,
            ringingProfileIds: <String>{...session.ringingProfileIds}
              ..remove(senderProfileId),
            invitedParticipantCount:
                (event['participantCount'] as num?)?.toInt() ??
                    participants.length,
          );
          final rtc = _peerRtcs.remove(senderProfileId);
          _peerCandidates.remove(senderProfileId);
          if (rtc != null) {
            if (identical(_rtc, rtc)) {
              _rtc = _peerRtcs.values.firstOrNull;
            }
            await rtc.dispose();
          }
        } else {
          await _cleanup(endReason: 'declined');
        }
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
    bool isGroupCall = false,
    int participantCount = 0,
    int forwardCount = 0,
  }) async {
    try {
      final envelope = CallSignalMessage(
        callId: callId,
        callType: type,
        status: status,
        startedAtMs: DateTime.now().millisecondsSinceEpoch,
        isGroupCall: isGroupCall,
        participantCount: participantCount,
        forwardCount: forwardCount,
      ).toEnvelopeString();
      await ref.read(chatProvider(chatId).notifier).sendMessage(envelope);
    } catch (err) {
      debugPrint('[Calls] emitCallChatMessage failed for chat=$chatId: $err');
    }
  }

  Future<void> _cleanup({
    required String endReason,
    String? errorMessage,
  }) async {
    debugPrint('[Calls] cleanup endReason=$endReason error=$errorMessage');
    _ringTimer?.cancel();
    _ringTimer = null;
    _iceDisconnectTimer?.cancel();
    _iceDisconnectTimer = null;
    _reconnectTimeoutTimer?.cancel();
    _reconnectTimeoutTimer = null;
    _renegotiateTimer?.cancel();
    _renegotiateTimer = null;
    _speakingPollTimer?.cancel();
    _speakingPollTimer = null;
    _isLocalSpeaking = false;
    _speakingSilenceTicks = 0;
    _iceRestartAttempts = 0;
    _pendingRemoteOffers.clear();
    _peerCandidates.clear();
    _pendingPeerCandidates.clear();

    await CallRingbackPlayer.instance.stop();
    await CallPlatformBridge.stopRingtone();
    final currentBeforeDismiss = state;
    if (currentBeforeDismiss != null) {
      _markCallEnded(currentBeforeDismiss.callId);
    }
    const silentEndReasons = <String>{
      'declined',
      'glare',
      'answered_elsewhere',
      'declined_elsewhere',
    };
    final wasUnansweredIncoming = currentBeforeDismiss != null &&
        !currentBeforeDismiss.isOutgoing &&
        currentBeforeDismiss.connectedAt == null &&
        !silentEndReasons.contains(endReason);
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

    _roomWs?.send(const <String, dynamic>{'type': 'call_leave'});
    final peerRtcs = _peerRtcs.values.toList();
    _peerRtcs.clear();
    _peerCandidates.clear();
    _pendingPeerCandidates.clear();
    _rtc = null;
    for (final rtc in peerRtcs) {
      await rtc.dispose();
    }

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
            chatId: current.chatId,
          );
      for (final inviteChatId in _inviteChatIds.values.toSet()) {
        ref.read(callSnapshotProvider.notifier).setStatus(
              current.callId,
              finalStatus,
              durationSeconds: durationSeconds,
              chatId: inviteChatId,
            );
      }
      _inviteChatIds.clear();
      state = current.copyWith(
        phase: CallPhase.ended,
        endReason: endReason,
        errorMessage: errorMessage,
        isMinimized: false,
        isPipDismissed: false,
      );
      _endResetTimer?.cancel();
      final stayForNoAnswer = current.isOutgoing &&
          endReason == 'timeout' &&
          current.connectedAt == null;
      if (!stayForNoAnswer) {
        final delay =
            (endReason == 'failed' || endReason == 'connection_failed')
                ? const Duration(milliseconds: 3500)
                : const Duration(milliseconds: 900);
        _endResetTimer = Timer(delay, () {
          if (!_disposing && state?.phase == CallPhase.ended) {
            state = null;
          }
        });
      }
    }
  }

  void toggleMaximizeParticipant(String? profileId) {
    final session = state;
    if (session == null) return;
    final next = session.maximizedProfileId == profileId ? null : profileId;
    state = session.copyWith(maximizedProfileId: next);
  }

  Future<bool> inviteToCall({
    required String inviteeProfileId,
    String? inviteChatId,
  }) async {
    final session = state;
    if (session == null || !session.isActive || session.isFull) return false;
    final nextRinging = <String>{
      ...session.ringingProfileIds,
      inviteeProfileId
    };
    // Promote immediately so invited users and UI reflect a group call right away.
    state = session.copyWith(
      isGroupCall: true,
      ringingProfileIds: nextRinging,
    );
    if (inviteChatId != null && inviteChatId.isNotEmpty) {
      _inviteChatIds[inviteeProfileId] = inviteChatId;
    }
    try {
      final token = await SecureKeys.instance.getJwt();
      if (token == null || token.isEmpty) {
        throw StateError('Authentication is required to invite a caller');
      }
      final profileId = await SecureKeys.instance.getActiveProfileId();
      final originType = ref
                  .read(chatsProvider)
                  .chats
                  .where((chat) => chat.id == session.chatId)
                  .firstOrNull
                  ?.isGroup ==
              true
          ? 'group'
          : 'chat';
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
      await dio.post<Map<String, dynamic>>(
        '/api/calls/${session.callId}/invite',
        data: <String, dynamic>{
          'inviteeProfileId': inviteeProfileId,
          'originChatId': session.chatId,
          'originType': originType,
          'callType':
              session.initialType == CallMediaType.video ? 'video' : 'audio',
          if (inviteChatId != null && inviteChatId.isNotEmpty)
            'inviteChatId': inviteChatId,
        },
      );
      if (state?.callId != session.callId || state?.isActive != true) {
        return false;
      }
      if (inviteChatId != null && inviteChatId.isNotEmpty) {
        unawaited(_emitCallChatMessage(
          chatId: inviteChatId,
          callId: session.callId,
          type: session.initialType,
          status: CallSnapshotStatus.calling,
          isGroupCall: true,
          participantCount: session.joinedCount,
          forwardCount: 1,
        ));
        if (state?.ringingProfileIds.contains(inviteeProfileId) == true) {
          ref.read(callSnapshotProvider.notifier).setStatus(
                session.callId,
                CallSnapshotStatus.calling,
                chatId: inviteChatId,
              );
        }
      }
      return true;
    } catch (err) {
      debugPrint('[Calls] inviteToCall failed: $err');
      _inviteChatIds.remove(inviteeProfileId);
      final current = state;
      if (current != null && current.callId == session.callId) {
        final rollback = <String>{...current.ringingProfileIds}
          ..remove(inviteeProfileId);
        state = current.copyWith(
          isGroupCall: session.isGroupCall,
          ringingProfileIds: rollback,
        );
      }
      return false;
    }
  }

  Future<void> cancelInvite({
    required String inviteeProfileId,
    String? inviteChatId,
  }) async {
    final session = state;
    if (session == null) return;
    final nextRinging = <String>{...session.ringingProfileIds}
      ..remove(inviteeProfileId);
    state = session.copyWith(ringingProfileIds: nextRinging);
    try {
      final token = await SecureKeys.instance.getJwt();
      if (token == null || token.isEmpty) {
        throw StateError('Authentication is required to cancel a call invite');
      }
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
      await dio.post<Map<String, dynamic>>(
        '/api/calls/${session.callId}/cancel-invite',
        data: <String, dynamic>{
          'inviteeProfileId': inviteeProfileId,
          if (inviteChatId != null && inviteChatId.isNotEmpty)
            'inviteChatId': inviteChatId,
        },
      );
      if (inviteChatId != null && inviteChatId.isNotEmpty) {
        _inviteChatIds.remove(inviteeProfileId);
        ref.read(callSnapshotProvider.notifier).setStatus(
              session.callId,
              CallSnapshotStatus.missed,
              chatId: inviteChatId,
            );
      }
    } catch (err) {
      debugPrint('[Calls] cancelInvite failed: $err');
      final current = state;
      if (current != null && current.callId == session.callId) {
        state = current.copyWith(
          ringingProfileIds: <String>{
            ...current.ringingProfileIds,
            inviteeProfileId,
          },
        );
      }
    }
  }
}

class CallSnapshotNotifier extends Notifier<
    Map<String, ({CallSnapshotStatus status, int durationSeconds})>> {
  static String snapshotKey(String callId, {String? chatId}) =>
      chatId == null || chatId.isEmpty ? callId : '$chatId::$callId';

  @override
  Map<String, ({CallSnapshotStatus status, int durationSeconds})> build() =>
      const <String, ({CallSnapshotStatus status, int durationSeconds})>{};

  void setStatus(
    String callId,
    CallSnapshotStatus status, {
    int durationSeconds = 0,
    String? chatId,
  }) {
    state = <String, ({CallSnapshotStatus status, int durationSeconds})>{
      ...state,
      snapshotKey(callId, chatId: chatId): (
        status: status,
        durationSeconds: durationSeconds
      ),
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
