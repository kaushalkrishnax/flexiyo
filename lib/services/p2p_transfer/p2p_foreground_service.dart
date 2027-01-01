import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class P2pForegroundService {
  static const MethodChannel _channel =
      MethodChannel('com.flexiyo.flexiyo/p2p_transfer');

  static bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> start({
    required String title,
    required String message,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('startService', <String, dynamic>{
        'title': title,
        'message': message,
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  static Future<void> updateProgress({
    required String title,
    required String message,
    required int progressPercent,
  }) async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('updateProgress', <String, dynamic>{
        'title': title,
        'message': message,
        'progress': progressPercent.clamp(0, 100),
      });
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  static Future<void> stop() async {
    if (!_isAndroid) return;
    try {
      await _channel.invokeMethod<void>('stopService');
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}
