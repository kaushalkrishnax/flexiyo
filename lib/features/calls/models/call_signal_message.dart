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
  });

  final String callId;
  final CallMediaType callType;
  final CallSnapshotStatus status;
  final int startedAtMs;
  final int durationSeconds;

  bool get isVideo => callType == CallMediaType.video;

  String get typeNoun => isVideo ? 'video call' : 'audio call';

  String get titleLabel {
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

  String get previewLabel {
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
      return CallSignalMessage(
        callId: callId,
        callType: typeRaw == 'video' ? CallMediaType.video : CallMediaType.voice,
        status: status,
        startedAtMs: startedAtMs,
        durationSeconds: durationSeconds,
      );
    } catch (_) {
      return null;
    }
  }
}
