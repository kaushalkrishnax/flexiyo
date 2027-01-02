import 'dart:async';

import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/services/calls/call_web_notifier.dart';
import 'package:flexiyo/services/local_notifications_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class CallPlatformBridge {
  CallPlatformBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.flexiyo.flexiyo/calls',
  );

  static bool _handlerInstalled = false;
  static void Function(CallActionPayload payload)? onCallAction;
  static void Function(bool isInPip)? onPipModeChanged;

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void ensureHandlerInstalled() {
    if (!_isAndroid || _handlerInstalled) return;
    _handlerInstalled = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onCallAction' && call.arguments is Map) {
        final payload = CallActionPayload.fromMap(
          call.arguments as Map<dynamic, dynamic>,
        );
        onCallAction?.call(payload);
      } else if (call.method == 'onPipModeChanged' && call.arguments is bool) {
        onPipModeChanged?.call(call.arguments as bool);
      }
    });
  }

  static Future<CallActionPayload?> consumePendingCallAction() async {
    if (!_isAndroid) return null;
    try {
      final raw = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'getPendingCallAction',
      );
      if (raw == null) return null;
      return CallActionPayload.fromMap(raw);
    } catch (_) {
      return null;
    }
  }

  static Future<void> showIncomingCall({
    required String callId,
    required String chatId,
    required CallMediaType callType,
    required String callerUsername,
    String callerDisplayName = '',
    String callerAvatarUrl = '',
  }) async {
    final isVideo = callType == CallMediaType.video;
    if (kIsWeb) {
      CallWebNotifier.showIncoming(
        callId: callId,
        callerUsername: callerUsername,
        isVideo: isVideo,
        callerAvatarUrl: callerAvatarUrl,
      );
      return;
    }
    if (!_isAndroid) {
      await LocalNotificationsService.instance.showIncomingCallFallback(
        callId: callId,
        chatId: chatId,
        callerUsername: callerUsername,
        isVideo: isVideo,
      );
      return;
    }
    try {
      await _channel.invokeMethod<void>('showIncomingCall', <String, dynamic>{
        'callId': callId,
        'chatId': chatId,
        'callType': isVideo ? 'video' : 'voice',
        'callerUsername': callerUsername,
        'callerDisplayName': callerDisplayName,
        'callerAvatarUrl': callerAvatarUrl,
      });
    } catch (_) {}
  }

  static Future<void> showOngoingCall({
    required String callId,
    required String chatId,
    required CallMediaType callType,
    required String peerName,
    String peerAvatarUrl = '',
    bool screenSharing = false,
    bool isRinging = false,
    bool isMuted = false,
    bool isSpeakerOn = false,
  }) async {
    if (kIsWeb) {
      CallWebNotifier.showOngoing(
        callId: callId,
        peerName: peerName,
        isVideo: callType == CallMediaType.video,
        isRinging: isRinging,
        isMuted: isMuted,
        peerAvatarUrl: peerAvatarUrl,
      );
      return;
    }
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('showOngoingCall', <String, dynamic>{
        'callId': callId,
        'chatId': chatId,
        'callType': callType == CallMediaType.video ? 'video' : 'voice',
        'peerName': peerName,
        'peerAvatarUrl': peerAvatarUrl,
        'screenSharing': screenSharing,
        'isRinging': isRinging,
        'isMuted': isMuted,
        'isSpeakerOn': isSpeakerOn,
      });
    } catch (_) {}
  }

  static Future<bool> promoteMediaProjection({
    required String callId,
    required String chatId,
    required CallMediaType callType,
    required String peerName,
    String peerAvatarUrl = '',
    bool isRinging = false,
    bool isMuted = false,
    bool isSpeakerOn = false,
  }) async {
    if (!_isAndroid) return true;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'promoteMediaProjection',
        <String, dynamic>{
          'callId': callId,
          'chatId': chatId,
          'callType': callType == CallMediaType.video ? 'video' : 'voice',
          'peerName': peerName,
          'peerAvatarUrl': peerAvatarUrl,
          'isRinging': isRinging,
          'isMuted': isMuted,
          'isSpeakerOn': isSpeakerOn,
        },
      );
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> enterPipMode({
    String callId = '',
    String chatId = '',
    CallMediaType callType = CallMediaType.voice,
    String peerName = '',
    String peerAvatarUrl = '',
    bool isMuted = false,
    bool isSpeakerOn = false,
  }) async {
    if (!_isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>(
        'enterPipMode',
        <String, dynamic>{
          'callId': callId,
          'chatId': chatId,
          'callType': callType == CallMediaType.video ? 'video' : 'voice',
          'peerName': peerName,
          'peerAvatarUrl': peerAvatarUrl,
          'isMuted': isMuted,
          'isSpeakerOn': isSpeakerOn,
        },
      );
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> updatePipParams({
    required String callId,
    required String chatId,
    required CallMediaType callType,
    required String peerName,
    String peerAvatarUrl = '',
    required bool isMuted,
    required bool isSpeakerOn,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>(
        'updatePipParams',
        <String, dynamic>{
          'callId': callId,
          'chatId': chatId,
          'callType': callType == CallMediaType.video ? 'video' : 'voice',
          'peerName': peerName,
          'peerAvatarUrl': peerAvatarUrl,
          'isMuted': isMuted,
          'isSpeakerOn': isSpeakerOn,
        },
      );
    } catch (_) {}
  }

  static Future<void> stopRingtone() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopRingtone');
    } catch (_) {}
  }

  static Future<void> showMissedCall({
    required String callId,
    required String chatId,
    required CallMediaType callType,
    required String callerUsername,
    String callerDisplayName = '',
    String callerAvatarUrl = '',
  }) async {
    final isVideo = callType == CallMediaType.video;
    if (kIsWeb) {
      CallWebNotifier.showMissed(
        callId: callId,
        callerUsername: callerUsername,
        isVideo: isVideo,
        callerAvatarUrl: callerAvatarUrl,
      );
      return;
    }
    if (!_isAndroid) {
      await LocalNotificationsService.instance.showIncomingCallFallback(
        callId: 'missed_$callId',
        chatId: chatId,
        callerUsername: callerUsername,
        isVideo: isVideo,
      );
      return;
    }
    try {
      await _channel.invokeMethod<void>('showMissedCall', <String, dynamic>{
        'callId': callId,
        'chatId': chatId,
        'callType': isVideo ? 'video' : 'voice',
        'callerUsername': callerUsername,
        'callerDisplayName': callerDisplayName,
        'callerAvatarUrl': callerAvatarUrl,
      });
    } catch (_) {}
  }

  static Future<void> dismissCallNotification() async {
    if (kIsWeb) {
      CallWebNotifier.dismiss();
      return;
    }
    if (!_isAndroid) {
      await LocalNotificationsService.instance.cancelIncomingCallFallback();
      return;
    }
    try {
      await _channel.invokeMethod<void>('dismissCallNotification');
    } catch (_) {}
  }

  static Future<bool> hasBluetoothAudio() async {
    if (!_isAndroid) return false;
    try {
      final result = await _channel.invokeMethod<bool>('hasBluetoothAudio');
      return result ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> getBluetoothDeviceName() async {
    if (!_isAndroid) return null;
    try {
      return await _channel.invokeMethod<String>('getBluetoothDeviceName');
    } catch (_) {
      return null;
    }
  }

  static Future<void> setAudioRoute(AudioRoute route) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('setAudioRoute', <String, dynamic>{
        'route': route.name,
      });
    } catch (_) {}
  }

  static Future<void> resetAudioMode() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('resetAudioMode');
    } catch (_) {}
  }

  static Future<bool> canUseFullScreenIntent() async {
    if (!_isAndroid) return true;
    try {
      final allowed =
          await _channel.invokeMethod<bool>('canUseFullScreenIntent');
      return allowed ?? true;
    } catch (_) {
      return true;
    }
  }

  static Future<void> openFullScreenIntentSettings() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('openFullScreenIntentSettings');
    } catch (_) {}
  }
}
