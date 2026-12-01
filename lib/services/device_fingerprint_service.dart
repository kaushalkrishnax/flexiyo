import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_udid/flutter_udid.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

class DeviceFingerprintService {
  DeviceFingerprintService._();

  static const _fallbackKey = 'flexiyo_device_udid_fallback';
  static String? _cachedUdid;

  static Future<String> getConsistentUdid() async {
    if (_cachedUdid != null) return _cachedUdid!;
    if (!kIsWeb) {
      try {
        final udid = await FlutterUdid.consistentUdid;
        if (udid.trim().isNotEmpty) {
          _cachedUdid = udid.trim();
          return _cachedUdid!;
        }
      } on MissingPluginException {
        // Test environment fallback below.
      } on PlatformException {
        // Platform fallback below.
      }
    }
    final prefs = await SharedPreferences.getInstance();
    var fallback = prefs.getString(_fallbackKey);
    if (fallback == null || fallback.isEmpty) {
      fallback = const Uuid().v4();
      await prefs.setString(_fallbackKey, fallback);
    }
    _cachedUdid = fallback;
    return fallback;
  }

  static Future<String> getDeviceRateLimitHash() async {
    final udid = await getConsistentUdid();
    return sha256.convert(utf8.encode(udid)).toString();
  }

  static Future<String> getSessionDeviceHash(String userId) async {
    final udid = await getConsistentUdid();
    return sha256.convert(utf8.encode('$userId:$udid')).toString();
  }
}
