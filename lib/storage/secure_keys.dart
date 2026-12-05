import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

abstract interface class SecureKeyValueStore {
  Future<void> saveString(String key, String value);
  Future<String?> readString(String key);
  Future<void> deleteString(String key);
}

class SecureKeys implements SecureKeyValueStore {
  SecureKeys._();

  static final SecureKeys instance = SecureKeys._();

  static const FlutterSecureStorage _storage = FlutterSecureStorage(
    // Encryption (AES-GCM with Keystore-backed key wrapping) is always on.
    aOptions: AndroidOptions(),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
    mOptions: MacOsOptions(
      usesDataProtectionKeychain: false,
    ),
  );

  Future<void> saveJwt(String token) async {
    await _storage.write(key: 'flexiyo.jwt', value: token);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('flexiyo.has_session', true);
    } catch (_) {}
  }

  Future<String?> getJwt() async {
    return _storage.read(key: 'flexiyo.jwt');
  }

  Future<void> clearJwt() async {
    await _storage.delete(key: 'flexiyo.jwt');
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('flexiyo.has_session', false);
    } catch (_) {}
  }

  Future<void> saveActiveProfileId(String profileId) async {
    await _storage.write(key: 'flexiyo.active_profile_id', value: profileId);
  }

  Future<String?> getActiveProfileId() async {
    return _storage.read(key: 'flexiyo.active_profile_id');
  }

  Future<void> clearActiveProfileId() async {
    await _storage.delete(key: 'flexiyo.active_profile_id');
  }

  @override
  Future<void> saveString(String key, String value) async {
    await _storage.write(key: key, value: value);
  }

  @override
  Future<String?> readString(String key) async {
    return _storage.read(key: key);
  }

  @override
  Future<void> deleteString(String key) async {
    await _storage.delete(key: key);
  }
}

final secureKeysProvider = Provider<SecureKeys>((ref) => SecureKeys.instance);
