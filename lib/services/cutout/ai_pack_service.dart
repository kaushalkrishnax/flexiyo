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
  StreamSubscription<dynamic>? _eventSub;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    if (!isSupported) return;
    _eventSub ??= _events.receiveBroadcastStream().listen(_onEvent, onError: (_) {});
    await refreshStatus();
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
        state.value = AiPackError('AI Pack install failed (code $code)');
        break;
      case 'canceled':
        state.value = const AiPackNotInstalled();
        break;
      case 'permission_required':
        state.value = const AiPackError(
          'Allow installing unknown apps to install AI Pack',
        );
        break;
    }
  }

  Future<bool> isInstalled() async {
    if (!isSupported) return false;
    try {
      final installed = await _channel.invokeMethod<bool>('isInstalled');
      return installed == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<bool> refreshStatus() async {
    final installed = await isInstalled();
    state.value =
        installed ? const AiPackInstalled() : const AiPackNotInstalled();
    return installed;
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
