import 'package:flutter/foundation.dart';

enum CallMediaType { voice, video }

enum CallPhase {
  idle,
  outgoingRinging,
  incomingRinging,
  connecting,
  connected,
  ended,
}

enum AudioRoute { bluetooth, earpiece, speaker, muted }

@immutable
class CallParticipant {
  const CallParticipant({
    required this.profileId,
    required this.username,
    this.displayName,
    this.avatarUrl,
    this.cameraOn = false,
    this.micOn = true,
    this.screenSharing = false,
  });

  final String profileId;
  final String username;
  final String? displayName;
  final String? avatarUrl;
  final bool cameraOn;
  final bool micOn;
  final bool screenSharing;

  String get label {
    final trimmed = displayName?.trim();
    if (trimmed != null && trimmed.isNotEmpty) return trimmed;
    return username;
  }

  CallParticipant copyWith({
    String? profileId,
    String? username,
    String? displayName,
    String? avatarUrl,
    bool? cameraOn,
    bool? micOn,
    bool? screenSharing,
  }) {
    return CallParticipant(
      profileId: profileId ?? this.profileId,
      username: username ?? this.username,
      displayName: displayName ?? this.displayName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      cameraOn: cameraOn ?? this.cameraOn,
      micOn: micOn ?? this.micOn,
      screenSharing: screenSharing ?? this.screenSharing,
    );
  }
}

@immutable
class CallSession {
  const CallSession({
    required this.callId,
    required this.chatId,
    required this.initialType,
    required this.phase,
    required this.isOutgoing,
    required this.local,
    required this.remote,
    this.participants = const <CallParticipant>[],
    this.audioRoute = AudioRoute.earpiece,
    this.hasBluetooth = false,
    this.isFrontCamera = true,
    this.isSwapped = false,
    this.isMinimized = false,
    this.isPipDismissed = false,
    this.mediaRevision = 0,
    this.startedAt,
    this.connectedAt,
    this.endReason,
    this.errorMessage,
  });

  final String callId;
  final String chatId;
  final CallMediaType initialType;
  final CallPhase phase;
  final bool isOutgoing;
  final CallParticipant local;
  final CallParticipant remote;
  // Keeps session shape ready for multi participant meetings later.
  final List<CallParticipant> participants;
  final AudioRoute audioRoute;
  final bool hasBluetooth;
  final bool isFrontCamera;
  final bool isSwapped;
  final bool isMinimized;
  final bool isPipDismissed;
  final int mediaRevision;
  final DateTime? startedAt;
  final DateTime? connectedAt;
  final String? endReason;
  final String? errorMessage;

  bool get isActive => phase != CallPhase.idle && phase != CallPhase.ended;
  bool get isRinging =>
      phase == CallPhase.outgoingRinging || phase == CallPhase.incomingRinging;
  bool get isConnected =>
      phase == CallPhase.connected || phase == CallPhase.connecting;

  CallSession copyWith({
    String? callId,
    String? chatId,
    CallMediaType? initialType,
    CallPhase? phase,
    bool? isOutgoing,
    CallParticipant? local,
    CallParticipant? remote,
    List<CallParticipant>? participants,
    AudioRoute? audioRoute,
    bool? hasBluetooth,
    bool? isFrontCamera,
    bool? isSwapped,
    bool? isMinimized,
    bool? isPipDismissed,
    int? mediaRevision,
    DateTime? startedAt,
    DateTime? connectedAt,
    String? endReason,
    String? errorMessage,
  }) {
    return CallSession(
      callId: callId ?? this.callId,
      chatId: chatId ?? this.chatId,
      initialType: initialType ?? this.initialType,
      phase: phase ?? this.phase,
      isOutgoing: isOutgoing ?? this.isOutgoing,
      local: local ?? this.local,
      remote: remote ?? this.remote,
      participants: participants ?? this.participants,
      audioRoute: audioRoute ?? this.audioRoute,
      hasBluetooth: hasBluetooth ?? this.hasBluetooth,
      isFrontCamera: isFrontCamera ?? this.isFrontCamera,
      isSwapped: isSwapped ?? this.isSwapped,
      isMinimized: isMinimized ?? this.isMinimized,
      isPipDismissed: isPipDismissed ?? this.isPipDismissed,
      mediaRevision: mediaRevision ?? this.mediaRevision,
      startedAt: startedAt ?? this.startedAt,
      connectedAt: connectedAt ?? this.connectedAt,
      endReason: endReason ?? this.endReason,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

class CallActionPayload {
  const CallActionPayload({
    required this.action,
    required this.callId,
    required this.chatId,
    required this.callType,
    required this.callerUsername,
    required this.callerDisplayName,
    required this.callerAvatarUrl,
  });

  final String action;
  final String callId;
  final String chatId;
  final CallMediaType callType;
  final String callerUsername;
  final String callerDisplayName;
  final String callerAvatarUrl;

  factory CallActionPayload.fromMap(Map<dynamic, dynamic> map) {
    final typeRaw = map['callType']?.toString() ?? 'voice';
    return CallActionPayload(
      action: map['action']?.toString() ?? '',
      callId: map['callId']?.toString() ?? '',
      chatId: map['chatId']?.toString() ?? '',
      callType: typeRaw == 'video' ? CallMediaType.video : CallMediaType.voice,
      callerUsername: map['callerUsername']?.toString() ?? 'Someone',
      callerDisplayName: map['callerDisplayName']?.toString() ?? '',
      callerAvatarUrl: map['callerAvatarUrl']?.toString() ?? '',
    );
  }
}
