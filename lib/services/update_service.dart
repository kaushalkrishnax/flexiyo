import 'dart:async';
import 'dart:io' if (dart.library.html) 'package:flexiyo/core/io_stub.dart'
    show Directory, File;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flexiyo/core/exceptions.dart';
import 'package:flexiyo/models/app_update.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Native bridge implemented by MainActivity.kt on Android.
const MethodChannel _appUpdateChannel = MethodChannel(
  'com.flexiyo.flexiyo/app_update',
);

const String _lastCheckedKey = 'flexiyo.update_last_checked';
const String _seenVersionKey = 'flexiyo.update_seen_version';

// Minimum time between automatic update checks (24h).
const Duration _checkInterval = Duration(hours: 24);

bool get _isAndroid =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

class UpdateService {
  UpdateService(this._api);

  final ApiService _api;
  bool? _isPlayDistributionCache;

  Future<bool> isPlayDistribution() async {
    if (!_isAndroid) return false;
    final cached = _isPlayDistributionCache;
    if (cached != null) return cached;
    try {
      final result = await _appUpdateChannel.invokeMethod<bool>(
        'isPlayDistribution',
      );
      _isPlayDistributionCache = result ?? false;
      return _isPlayDistributionCache!;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<AppUpdateInfo?> fetchLatestRelease() async {
    try {
      final data = await _api.getLatestRelease();
      return AppUpdateInfo.fromJson(data);
    } catch (_) {
      return null;
    }
  }

  Future<AppUpdateInfo?> checkForUpdates({bool ignoreThrottle = false}) async {
    if (!_isAndroid) {
      return fetchLatestRelease();
    }
    if (await isPlayDistribution()) return null;

    if (!ignoreThrottle && !await _shouldCheckNow()) return null;

    try {
      final version = await getCurrentVersion();
      final arch = await getDeviceArchitecture();

      final data = await _api.checkForUpdate(
        version: version,
        arch: arch,
        platform: 'android',
      );
      final info = AppUpdateInfo.fromJson(data);

      await _markCheckedNow();
      return info;
    } catch (_) {
      return null;
    }
  }

  Future<bool> _shouldCheckNow() async {
    final prefs = await SharedPreferences.getInstance();
    final last = prefs.getInt(_lastCheckedKey) ?? 0;
    if (last == 0) return true;
    final elapsed = DateTime.now().millisecondsSinceEpoch - last;
    return elapsed >= _checkInterval.inMilliseconds;
  }

  Future<void> _markCheckedNow() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      _lastCheckedKey,
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<String?> getSeenVersion() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_seenVersionKey);
  }

  Future<void> markVersionSeen(String version) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_seenVersionKey, version);
  }

  // Downloads the APK, reports progress in `[0, 1]`, verifies SHA-256 when provided, then opens the installer.
  Future<String> downloadAndInstall({
    required String apkUrl,
    String? expectedDigest,
    void Function(double progress)? onProgress,
  }) async {
    if (!_isAndroid) {
      throw const FlexiyoException('Updates are only supported on Android');
    }
    if (await isPlayDistribution()) {
      throw const FlexiyoException('Updates are managed by Google Play.');
    }

    final hasPermission = await canInstallPackages();
    if (!hasPermission) {
      throw const InstallPermissionRequiredException();
    }

    final apkPath = await _downloadApk(apkUrl, onProgress);

    final normalizedDigest = _normalizeSha256(expectedDigest);
    if (normalizedDigest != null) {
      final file = File(apkPath);
      final actual =
          (await sha256.bind(file.openRead()).first).toString().toLowerCase();
      if (actual != normalizedDigest) {
        if (await file.exists()) await file.delete();
        throw const FlexiyoException(
          'Downloaded update failed integrity verification.',
        );
      }
    }

    await installApk(apkPath);
    return apkPath;
  }

  static String? _normalizeSha256(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().toLowerCase().replaceFirst('sha256:', '');
    if (cleaned.length != 64) return null;
    return cleaned;
  }

  Future<String> _downloadApk(
    String apkUrl,
    void Function(double progress)? onProgress,
  ) async {
    final dir = await getTemporaryDirectory();
    final updatesDir = Directory('${dir.path}/updates');
    if (!await updatesDir.exists()) {
      await updatesDir.create(recursive: true);
    }
    final savePath = '${updatesDir.path}/app-update.apk';

    try {
      final dio = Dio();
      await dio.download(
        apkUrl,
        savePath,
        onReceiveProgress: (received, total) {
          if (onProgress == null) return;
          if (total > 0) {
            onProgress((received / total).clamp(0, 1).toDouble());
          }
        },
      );
      return savePath;
    } on DioException catch (e) {
      throw FlexiyoException(e.message ?? 'Could not download update.');
    }
  }

  Future<bool> canInstallPackages() async {
    if (!_isAndroid) return false;
    if (await isPlayDistribution()) return false;
    try {
      return await _appUpdateChannel.invokeMethod<bool>(
            'canInstallPackages',
          ) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }

  Future<void> openInstallPermissionSettings() async {
    if (await isPlayDistribution()) return;
    try {
      await _appUpdateChannel.invokeMethod<void>('openInstallSettings');
    } on PlatformException {
      // Dialog stays visible so the user can retry.
    } on MissingPluginException {
      // No native channel (e.g. tests).
    }
  }

  Future<void> openUrl(String url) async {
    try {
      await _appUpdateChannel.invokeMethod<void>('openUrl', {'url': url});
    } on PlatformException {
      // Best effort.
    } on MissingPluginException {
      // No op outside Android.
    }
  }

  Future<void> installApk(String path) async {
    if (await isPlayDistribution()) {
      throw const FlexiyoException('Updates are managed by Google Play.');
    }
    try {
      await _appUpdateChannel.invokeMethod<void>('installApk', {'path': path});
    } on PlatformException catch (e) {
      throw FlexiyoException(e.message ?? 'Could not start the installer.');
    } on MissingPluginException {
      throw const FlexiyoException(
          'Installer is unavailable on this platform.');
    }
  }

  Future<String> getCurrentVersion() async {
    if (!_isAndroid) return '0.0.0';
    try {
      return await _appUpdateChannel.invokeMethod<String>('getVersion') ??
          '0.0.0';
    } on PlatformException {
      return '0.0.0';
    } on MissingPluginException {
      return '0.0.0';
    }
  }

  Future<String> getDeviceArchitecture() async {
    if (!_isAndroid) return 'arm64-v8a';
    try {
      return await _appUpdateChannel.invokeMethod<String>('getArchitecture') ??
          'arm64-v8a';
    } on PlatformException {
      return 'arm64-v8a';
    } on MissingPluginException {
      return 'arm64-v8a';
    }
  }
}

// Thrown when the user has not granted "install unknown apps" permission.
class InstallPermissionRequiredException extends FlexiyoException {
  const InstallPermissionRequiredException()
      : super('Install permission required');
}
