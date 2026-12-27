import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flexiyo/features/calls/models/call_models.dart';
import 'package:flexiyo/features/calls/services/call_platform_bridge.dart';
import 'package:flutter/foundation.dart';

const Set<String> kCallPushTypes = <String>{
  'call_invite',
  'call_cancel',
  'call_decline',
  'call_end',
  'call_answer',
};

@pragma('vm:entry-point')
Future<void> callFirebaseBackgroundHandler(RemoteMessage message) async {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
  final data = message.data;
  final type = data['type']?.toString() ?? '';
  if (!kCallPushTypes.contains(type)) return;

  if (type == 'call_invite') {
    final callId = data['callId']?.toString() ?? '';
    final chatId = data['chatId']?.toString() ?? '';
    final callTypeRaw = data['callType']?.toString() ?? 'voice';
    final callerUsername = data['callerUsername']?.toString() ?? 'Someone';
    final callerDisplayName = data['callerDisplayName']?.toString() ?? '';
    final callerAvatarUrl = data['callerAvatarUrl']?.toString() ?? '';
    if (callId.isEmpty || chatId.isEmpty) return;

    await CallPlatformBridge.showIncomingCall(
      callId: callId,
      chatId: chatId,
      callType:
          callTypeRaw == 'video' ? CallMediaType.video : CallMediaType.voice,
      callerUsername: callerUsername,
      callerDisplayName: callerDisplayName,
      callerAvatarUrl: callerAvatarUrl,
    );
    return;
  }

  if (type == 'call_cancel') {
    final callId = data['callId']?.toString() ?? '';
    final chatId = data['chatId']?.toString() ?? '';
    final callTypeRaw = data['callType']?.toString() ?? 'voice';
    final callerUsername = data['callerUsername']?.toString() ?? 'Someone';
    final callerDisplayName = data['callerDisplayName']?.toString() ?? '';
    final callerAvatarUrl = data['callerAvatarUrl']?.toString() ?? '';
    if (callId.isNotEmpty && chatId.isNotEmpty) {
      await CallPlatformBridge.showMissedCall(
        callId: callId,
        chatId: chatId,
        callType:
            callTypeRaw == 'video' ? CallMediaType.video : CallMediaType.voice,
        callerUsername: callerUsername,
        callerDisplayName: callerDisplayName,
        callerAvatarUrl: callerAvatarUrl,
      );
      return;
    }
  }

  if (type == 'call_cancel' ||
      type == 'call_decline' ||
      type == 'call_end' ||
      type == 'call_answer') {
    await CallPlatformBridge.dismissCallNotification();
  }
}
