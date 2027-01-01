import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

sealed class AiPackState {
  const AiPackState();
}

class AiPackNotInstalled extends AiPackState {
  const AiPackNotInstalled();
}

class AiPackInstalling extends AiPackState {
  const AiPackInstalling({required this.progress, required this.status});
  final double progress;
  final String status;
}

class AiPackInstalled extends AiPackState {
  const AiPackInstalled();
}

class AiPackError extends AiPackState {
  const AiPackError(this.message);
  final String message;
}

class AiPackService {
  AiPackService._();

  static final AiPackService instance = AiPackService._();

  static const MethodChannel _channel =
      MethodChannel('dev.kkrx.flexiyo/ai_pack');
  static const EventChannel _events =
      EventChannel('dev.kkrx.flexiyo/ai_pack/events');

  static bool get isSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final ValueNotifier<AiPackState> state =
      ValueNotifier<AiPackState>(const AiPackNotInstalled());

  bool _initialized = false;
  bool _statusChecked = false;
  StreamSubscription<dynamic>? _eventSub;

  Future<void> initialize() async {
    if (!isSupported) return;
    if (!_initialized) {
      _initialized = true;
      _eventSub ??= _events.receiveBroadcastStream().listen(
        _onEvent,
        onError: (Object error) {
          if (state.value is AiPackInstalling) {
            state.value = const AiPackError(
              'AI Pack download failed unexpectedly. Please try again later.',
            );
          }
        },
      );
    }
    if (!_statusChecked) {
      await refreshStatus();
    }
  }

  void _onEvent(dynamic raw) {
    if (raw is! Map) return;
    final status = raw['status']?.toString() ?? '';
    final progress = (raw['progress'] as num?)?.toDouble() ?? 0.0;
    switch (status) {
      case 'pending':
      case 'downloading':
      case 'downloaded':
      case 'installing':
        state.value = AiPackInstalling(progress: progress, status: status);
        break;
      case 'installed':
        state.value = const AiPackInstalled();
        break;
      case 'failed':
        final code = raw['errorCode'];
        state.value = AiPackError(_formatInstallError(code));
        break;
      case 'canceled':
        state.value = const AiPackNotInstalled();
        break;
      case 'permission_required':
        state.value = const AiPackError(
          'Confirmation required to finish installing AI Pack',
        );
        break;
    }
  }

  String _formatInstallError(Object? code) {
    final numeric = code is num ? code.toInt() : int.tryParse('$code');
    return switch (numeric) {
      -1 => 'Another AI Pack install is already running. Try again shortly.',
      -2 => 'AI Pack is unavailable for this build.',
      -3 => 'AI Pack install request was invalid.',
      -4 => 'AI Pack install session expired. Try again.',
      -5 => 'Dynamic delivery is unavailable on this device.',
      -6 =>
        'AI Pack download failed (code -6). Check your connection or update to the latest release.',
      -7 => 'Permission denied while installing AI Pack.',
      -8 =>
        'Incompatible AI Pack session in progress. Restart the app and retry.',
      -9 => 'AI Pack installer stopped unexpectedly. Try again.',
      -10 => 'Not enough storage space to install AI Pack.',
      _ => 'AI Pack install failed (code $code)',
    };
  }

  Future<bool?> _queryInstalled() async {
    if (!isSupported) return false;
    try {
      final installed = await _channel.invokeMethod<bool>('isInstalled');
      return installed == true;
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<bool> isInstalled() async {
    return (await _queryInstalled()) ?? (state.value is AiPackInstalled);
  }

  Future<bool> refreshStatus() async {
    final result = await _queryInstalled();
    if (result != null) {
      _statusChecked = true;
      state.value =
          result ? const AiPackInstalled() : const AiPackNotInstalled();
      return result;
    }
    return state.value is AiPackInstalled;
  }

  Future<void> install() async {
    if (!isSupported) {
      throw UnsupportedError('AI Pack is only available on Android');
    }
    await initialize();
    state.value = const AiPackInstalling(progress: 0.0, status: 'pending');
    try {
      await _channel.invokeMethod<bool>('install');
    } on PlatformException catch (e) {
      state.value = AiPackError(e.message ?? 'Could not install AI Pack');
      rethrow;
    }
  }

  Future<void> uninstall() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<bool>('uninstall');
      state.value = const AiPackNotInstalled();
    } on PlatformException catch (e) {
      state.value = AiPackError(e.message ?? 'Could not delete AI Pack');
      rethrow;
    }
  }

  Future<Map<String, dynamic>> encodeImage(Uint8List rawBytes) async {
    final result = await _channel.invokeMethod<Map<Object?, Object?>>(
      'encodeImage',
      {'bytes': rawBytes},
    );
    if (result == null) {
      throw StateError('AI Pack returned no image encoding result');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<Map<String, dynamic>> decodePrompts({
    required Float32List coords,
    required Float32List labels,
    required int numPoints,
    Float32List? previousLowResLogits,
  }) async {
    final result = await _channel.invokeMethod<Map<Object?, Object?>>(
      'decodePrompts',
      {
        'coords': coords,
        'labels': labels,
        'numPoints': numPoints,
        'previousLowResLogits': previousLowResLogits,
      },
    );
    if (result == null) {
      throw StateError('AI Pack returned no mask logits');
    }
    return Map<String, dynamic>.from(result);
  }

  Future<void> disposeEngine() async {
    if (!isSupported) return;
    try {
      await _channel.invokeMethod<void>('dispose');
    } catch (_) {}
  }

  void disposeListener() {
    _eventSub?.cancel();
    _eventSub = null;
  }
}
