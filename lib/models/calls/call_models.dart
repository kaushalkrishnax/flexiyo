import 'package:flutter/foundation.dart';

const int kMaxCallParticipants = 8;

enum CallMediaType { voice, video }

enum CallTransportKind { p2p, sfu, agora }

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
    this.joinedAtMs = 0,
    this.isSpeaking = false,
  });

  final String profileId;
  final String username;
  final String? displayName;
  final String? avatarUrl;
  final bool cameraOn;
  final bool micOn;
  final bool screenSharing;
  final int joinedAtMs;
  final bool isSpeaking;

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
    int? joinedAtMs,
    bool? isSpeaking,
  }) {
    return CallParticipant(
      profileId: profileId ?? this.profileId,
      username: username ?? this.username,
      displayName: displayName ?? this.displayName,
      avatarUrl: avatarUrl ?? this.avatarUrl,
      cameraOn: cameraOn ?? this.cameraOn,
      micOn: micOn ?? this.micOn,
      screenSharing: screenSharing ?? this.screenSharing,
      joinedAtMs: joinedAtMs ?? this.joinedAtMs,
      isSpeaking: isSpeaking ?? this.isSpeaking,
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
    this.isInitiating = false,
    this.isGroupCall = false,
    this.participants = const <CallParticipant>[],
    this.ringingProfileIds = const <String>{},
    this.screenShareProfileId,
    this.maximizedProfileId,
    this.transport = CallTransportKind.p2p,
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
    this.invitedParticipantCount = 0,
  });

  final String callId;
  final String chatId;
  final CallMediaType initialType;
  final CallPhase phase;
  final bool isOutgoing;
  final CallParticipant local;
  final CallParticipant remote;
  final bool isInitiating;
  final bool isGroupCall;
  final List<CallParticipant> participants;
  final Set<String> ringingProfileIds;
  final String? screenShareProfileId;
  final String? maximizedProfileId;
  final CallTransportKind transport;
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
  final int invitedParticipantCount;

  bool get isActive => phase != CallPhase.idle && phase != CallPhase.ended;
  bool get isRinging =>
      phase == CallPhase.outgoingRinging || phase == CallPhase.incomingRinging;
  bool get isConnected =>
      phase == CallPhase.connected || phase == CallPhase.connecting;

  List<CallParticipant> get remoteParticipants {
    final remotes = participants
        .where((p) => p.profileId != local.profileId)
        .toList()
      ..sort((a, b) => a.joinedAtMs.compareTo(b.joinedAtMs));
    if (remotes.isNotEmpty) return remotes;
    return <CallParticipant>[remote];
  }

  int get joinedCount {
    if (phase == CallPhase.incomingRinging && isGroupCall) {
      if (invitedParticipantCount > 0) return invitedParticipantCount;
      if (participants.length > 2) return participants.length - 1;
    }
    final count = participants.length;
    if (count > 0) return count;
    if (invitedParticipantCount > 0) return invitedParticipantCount;
    return isConnected ? 2 : 1;
  }

  bool get isFull => joinedCount >= kMaxCallParticipants;

  bool get someoneElseSharing =>
      screenShareProfileId != null &&
      screenShareProfileId!.isNotEmpty &&
      screenShareProfileId != local.profileId;

  CallSession copyWith({
    String? callId,
    String? chatId,
    CallMediaType? initialType,
    CallPhase? phase,
    bool? isOutgoing,
    CallParticipant? local,
    CallParticipant? remote,
    bool? isInitiating,
    bool? isGroupCall,
    List<CallParticipant>? participants,
    Set<String>? ringingProfileIds,
    Object? screenShareProfileId = _unset,
    Object? maximizedProfileId = _unset,
    CallTransportKind? transport,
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
    int? invitedParticipantCount,
  }) {
    return CallSession(
      callId: callId ?? this.callId,
      chatId: chatId ?? this.chatId,
      initialType: initialType ?? this.initialType,
      phase: phase ?? this.phase,
      isOutgoing: isOutgoing ?? this.isOutgoing,
      local: local ?? this.local,
      remote: remote ?? this.remote,
      isInitiating: isInitiating ?? this.isInitiating,
      isGroupCall: isGroupCall ?? this.isGroupCall,
      participants: participants ?? this.participants,
      ringingProfileIds: ringingProfileIds ?? this.ringingProfileIds,
      screenShareProfileId: screenShareProfileId == _unset
          ? this.screenShareProfileId
          : screenShareProfileId as String?,
      maximizedProfileId: maximizedProfileId == _unset
          ? this.maximizedProfileId
          : maximizedProfileId as String?,
      transport: transport ?? this.transport,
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
      invitedParticipantCount:
          invitedParticipantCount ?? this.invitedParticipantCount,
    );
  }
}

const Object _unset = Object();

class CallActionPayload {
  const CallActionPayload({
    required this.action,
    required this.callId,
    required this.chatId,
    required this.callType,
    required this.callerUsername,
    required this.callerDisplayName,
    required this.callerAvatarUrl,
    this.isGroupCall = false,
    this.participantCount = 0,
  });

  final String action;
  final String callId;
  final String chatId;
  final CallMediaType callType;
  final String callerUsername;
  final String callerDisplayName;
  final String callerAvatarUrl;
  final bool isGroupCall;
  final int participantCount;

  factory CallActionPayload.fromMap(Map<dynamic, dynamic> map) {
    final typeRaw = map['callType']?.toString() ?? 'voice';
    final isGroupRaw = map['isGroupCall'];
    final isGroup = isGroupRaw == true || isGroupRaw == '1' || isGroupRaw == 1;
    final countRaw = map['participantCount'];
    final count = countRaw is int
        ? countRaw
        : int.tryParse(countRaw?.toString() ?? '') ?? 0;
    return CallActionPayload(
      action: map['action']?.toString() ?? '',
      callId: map['callId']?.toString() ?? '',
      chatId: map['chatId']?.toString() ?? '',
      callType: typeRaw == 'video' ? CallMediaType.video : CallMediaType.voice,
      callerUsername: map['callerUsername']?.toString() ?? 'Someone',
      callerDisplayName: map['callerDisplayName']?.toString() ?? '',
      callerAvatarUrl: map['callerAvatarUrl']?.toString() ?? '',
      isGroupCall: isGroup,
      participantCount: count,
    );
  }
}
