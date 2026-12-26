import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flexiyo/storage/secure_keys.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

enum AppLockMode {
  none('none', 'Off'),
  system('system', 'System lock'),
  pin('pin', 'PIN lock');

  const AppLockMode(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static AppLockMode fromStorage(String? raw) {
    for (final mode in values) {
      if (mode.storageValue == raw) return mode;
    }
    return AppLockMode.none;
  }
}

class AppLockService {
  AppLockService._();

  static final AppLockService instance = AppLockService._();

  static const String _kModeKey = 'flexiyo.app_lock.mode';
  static const String _kPinHashKey = 'flexiyo.app_lock.pin_hash';
  static const String _kPinSaltKey = 'flexiyo.app_lock.pin_salt';
  static const String _kFailedAttemptsKey = 'flexiyo.app_lock.failed_attempts';
  static const String _kLockoutUntilKey = 'flexiyo.app_lock.lockout_until';

  static const int maxFailedAttempts = 5;
  static const Duration lockoutDuration = Duration(seconds: 30);

  final SecureKeys _store = SecureKeys.instance;
  final LocalAuthentication _localAuth = LocalAuthentication();

  Future<AppLockMode> readMode() async {
    try {
      final raw = await _store.readString(_kModeKey);
      return AppLockMode.fromStorage(raw);
    } catch (_) {
      return AppLockMode.none;
    }
  }

  Future<void> saveMode(AppLockMode mode) async {
    await _store.saveString(_kModeKey, mode.storageValue);
  }

  Future<void> savePin(String pin) async {
    final random = Random.secure();
    final saltBytes = List<int>.generate(32, (_) => random.nextInt(256));
    final salt = base64UrlEncode(saltBytes);
    final hash = _hashPin(pin, salt);
    await _store.saveString(_kPinSaltKey, salt);
    await _store.saveString(_kPinHashKey, hash);
    await resetFailedAttempts();
  }

  Future<void> clearPin() async {
    await _store.deleteString(_kPinSaltKey);
    await _store.deleteString(_kPinHashKey);
    await resetFailedAttempts();
  }

  Future<bool> hasPin() async {
    try {
      final hash = await _store.readString(_kPinHashKey);
      final salt = await _store.readString(_kPinSaltKey);
      return hash != null && hash.isNotEmpty && salt != null && salt.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<bool> verifyPin(String pin) async {
    try {
      final salt = await _store.readString(_kPinSaltKey);
      final expected = await _store.readString(_kPinHashKey);
      if (salt == null || expected == null) return false;
      final candidate = _hashPin(pin, salt);
      return _constantTimeEquals(candidate, expected);
    } catch (_) {
      return false;
    }
  }

  Future<int> readFailedAttempts() async {
    try {
      final raw = await _store.readString(_kFailedAttemptsKey);
      return int.tryParse(raw ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  Future<int?> readLockoutUntilMs() async {
    try {
      final raw = await _store.readString(_kLockoutUntilKey);
      final ms = int.tryParse(raw ?? '');
      if (ms == null) return null;
      if (ms <= DateTime.now().millisecondsSinceEpoch) {
        await _store.deleteString(_kLockoutUntilKey);
        return null;
      }
      return ms;
    } catch (_) {
      return null;
    }
  }

  Future<({int attempts, int? lockoutUntilMs})> recordFailedAttempt() async {
    final next = (await readFailedAttempts()) + 1;
    await _store.saveString(_kFailedAttemptsKey, '$next');
    if (next >= maxFailedAttempts) {
      final until =
          DateTime.now().add(lockoutDuration).millisecondsSinceEpoch;
      await _store.saveString(_kLockoutUntilKey, '$until');
      return (attempts: 0, lockoutUntilMs: until);
    }
    return (attempts: next, lockoutUntilMs: null);
  }

  Future<void> resetFailedAttempts() async {
    await _store.deleteString(_kFailedAttemptsKey);
    await _store.deleteString(_kLockoutUntilKey);
  }

  Future<bool> isSystemLockAvailable() async {
    if (kIsWeb) return false;
    try {
      final supported = await _localAuth.isDeviceSupported();
      final canCheck = await _localAuth.canCheckBiometrics;
      return supported || canCheck;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> authenticateWithSystem({
    String reason = 'Unlock Flexiyo',
  }) async {
    if (kIsWeb) return false;
    try {
      return await _localAuth.authenticate(
        localizedReason: reason,
        biometricOnly: false,
        persistAcrossBackgrounding: true,
      );
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  String _hashPin(String pin, String salt) {
    var digest = sha256.convert(utf8.encode('$salt:$pin')).bytes;
    for (var i = 0; i < 1000; i++) {
      digest = sha256.convert([...utf8.encode(salt), ...digest]).bytes;
    }
    return base64UrlEncode(digest);
  }

  bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
