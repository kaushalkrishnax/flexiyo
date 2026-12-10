import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class ScreenSecurity {
  ScreenSecurity._();

  static const _channel = MethodChannel('com.flexiyo.flexiyo/screen_security');

  static Future<void> setSecure(bool enabled) async {
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    try {
      await _channel.invokeMethod<void>('setSecure', {'enabled': enabled});
    } catch (_) {}
  }

  static Future<void> setMaxBrightness(bool enabled) async {
    if (kIsWeb) return;
    if (defaultTargetPlatform != TargetPlatform.android &&
        defaultTargetPlatform != TargetPlatform.macOS) {
      return;
    }
    try {
      await _channel
          .invokeMethod<void>('setMaxBrightness', {'enabled': enabled});
    } catch (_) {}
  }
}
