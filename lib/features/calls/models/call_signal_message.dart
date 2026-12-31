import 'dart:convert';

import 'package:flexiyo/features/calls/models/call_models.dart';
import 'package:flutter/foundation.dart';

const String kCallMessagePrefix = 'FY_CALL:';

enum CallSnapshotStatus {
  calling,
  join,
  missed,
  declined,
  ended,
}

@immutable
class CallSignalMessage {
  const CallSignalMessage({
    required this.callId,
    required this.callType,
    required this.status,
    required this.startedAtMs,
    this.durationSeconds = 0,
    this.isGroupCall = false,
    this.participantCount = 0,
    this.forwardCount = 0,
  });

  final String callId;
  final CallMediaType callType;
  final CallSnapshotStatus status;
  final int startedAtMs;
  final int durationSeconds;
  final bool isGroupCall;
  final int participantCount;
  final int forwardCount;

  bool get isVideo => callType == CallMediaType.video;

  String get typeNoun {
    if (isGroupCall) return isVideo ? 'group video call' : 'group audio call';
    return isVideo ? 'video call' : 'audio call';
  }

  String get titleLabel {
    if (isGroupCall) {
      return switch (status) {
        CallSnapshotStatus.missed =>
          isVideo ? 'Missed group video call' : 'Missed group audio call',
        CallSnapshotStatus.declined =>
          isVideo ? 'Declined group video call' : 'Declined group audio call',
        _ => isVideo ? 'Group Video Call' : 'Group Audio Call',
      };
    }
    return switch (status) {
      CallSnapshotStatus.calling => isVideo ? 'Video call' : 'Audio call',
      CallSnapshotStatus.join => isVideo ? 'Video call' : 'Audio call',
      CallSnapshotStatus.missed =>
        isVideo ? 'Missed video call' : 'Missed audio call',
      CallSnapshotStatus.declined =>
        isVideo ? 'Declined video call' : 'Declined audio call',
      CallSnapshotStatus.ended => isVideo ? 'Video call' : 'Audio call',
    };
  }

  String get previewLabel => titleLabel;

  String formatDuration() {
    if (durationSeconds <= 0) return '';
    final hours = durationSeconds ~/ 3600;
    final mins = (durationSeconds % 3600) ~/ 60;
    final secs = durationSeconds % 60;
    if (hours > 0) return '${hours}h ${mins}m';
    if (mins > 0) return '${mins}m ${secs}s';
    return '${secs}s';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'callId': callId,
        'callType': isVideo ? 'video' : 'voice',
        'status': status.name,
        'startedAtMs': startedAtMs,
        if (durationSeconds > 0) 'durationSeconds': durationSeconds,
        if (isGroupCall) 'isGroupCall': true,
        if (participantCount > 0) 'participantCount': participantCount,
        if (forwardCount > 0) 'forwardCount': forwardCount,
      };

  String toEnvelopeString() => '$kCallMessagePrefix${jsonEncode(toJson())}';

  static bool isCallEnvelope(String? text) =>
      text != null && text.startsWith(kCallMessagePrefix);

  static CallSignalMessage? tryParse(String? text) {
    if (text == null || !text.startsWith(kCallMessagePrefix)) return null;
    try {
      final decoded = jsonDecode(text.substring(kCallMessagePrefix.length));
      if (decoded is! Map) return null;
      final callId = decoded['callId']?.toString() ?? '';
      if (callId.isEmpty) return null;
      final typeRaw = decoded['callType']?.toString() ?? 'voice';
      final statusRaw = decoded['status']?.toString() ?? 'missed';
      final status = CallSnapshotStatus.values.firstWhere(
        (s) => s.name == statusRaw,
        orElse: () => CallSnapshotStatus.missed,
      );
      final startedAtMs = decoded['startedAtMs'] is int
          ? decoded['startedAtMs'] as int
          : int.tryParse(decoded['startedAtMs']?.toString() ?? '') ?? 0;
      final durationSeconds = decoded['durationSeconds'] is int
          ? decoded['durationSeconds'] as int
          : int.tryParse(decoded['durationSeconds']?.toString() ?? '') ?? 0;
      final isGroupCall = decoded['isGroupCall'] == true ||
          decoded['isGroupCall'] == 1 ||
          decoded['isGroupCall'] == '1';
      final participantCount = decoded['participantCount'] is int
          ? decoded['participantCount'] as int
          : int.tryParse(decoded['participantCount']?.toString() ?? '') ?? 0;
      final forwardCount = decoded['forwardCount'] is int
          ? decoded['forwardCount'] as int
          : int.tryParse(decoded['forwardCount']?.toString() ?? '') ?? 0;
      return CallSignalMessage(
        callId: callId,
        callType:
            typeRaw == 'video' ? CallMediaType.video : CallMediaType.voice,
        status: status,
        startedAtMs: startedAtMs,
        durationSeconds: durationSeconds,
        isGroupCall: isGroupCall,
        participantCount: participantCount,
        forwardCount: forwardCount,
      );
    } catch (_) {
      return null;
    }
  }
}
