import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class AppIconService {
  AppIconService._();

  static const MethodChannel _channel =
      MethodChannel('com.flexiyo.flexiyo/app_icon');

  static Future<void> setLauncherAlias(String aliasName) async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await _channel.invokeMethod<void>('setAlias', {'alias': aliasName});
    } on MissingPluginException {
      return;
    } on PlatformException {
      return;
    }
  }
}
