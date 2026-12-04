import 'package:flexiyo/services/cutout/cutout_model_storage.dart' as storage;
import 'package:flutter/foundation.dart';

sealed class CutoutPackState {
  const CutoutPackState();
}

class CutoutPackNotInstalled extends CutoutPackState {
  const CutoutPackNotInstalled();
}

class CutoutPackDownloading extends CutoutPackState {
  const CutoutPackDownloading(this.progress);
  final double progress;
}

class CutoutPackReady extends CutoutPackState {
  const CutoutPackReady();
}

class CutoutPackError extends CutoutPackState {
  const CutoutPackError(this.message);
  final String message;
}

class CutoutModelManager {
  CutoutModelManager._();

  static final CutoutModelManager instance = CutoutModelManager._();

  static const String encoderFilename = 'edge_sam_3x_encoder.onnx';
  static const String decoderFilename = 'edge_sam_3x_decoder.onnx';
  static const List<String> requiredFiles = [
    encoderFilename,
    decoderFilename,
  ];

  static const String _defaultBaseUrl =
      'https://huggingface.co/chongzhou/EdgeSAM/resolve/main';
  static const String _baseUrl = String.fromEnvironment(
    'CUTOUT_MODEL_BASE_URL',
    defaultValue: _defaultBaseUrl,
  );

  // Approximate byte sizes for weighted progress across the two files (~38 MB)
  static const int _encoderApproxBytes = 22100000;
  static const int _decoderApproxBytes = 15900000;

  final ValueNotifier<CutoutPackState> state =
      ValueNotifier<CutoutPackState>(const CutoutPackNotInstalled());

  bool _initialized = false;
  Future<void>? _inFlightDownload;

  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    await refreshStatus();
  }

  Future<bool> refreshStatus() async {
    final ready = await storage.hasCachedModels(requiredFiles);
    state.value =
        ready ? const CutoutPackReady() : const CutoutPackNotInstalled();
    return ready;
  }

  Future<void> downloadPack() {
    if (_inFlightDownload != null) return _inFlightDownload!;
    final future = _doDownload();
    _inFlightDownload = future;
    return future.whenComplete(() {
      if (_inFlightDownload == future) {
        _inFlightDownload = null;
      }
    });
  }

  Future<void> _doDownload() async {
    state.value = const CutoutPackDownloading(0.0);
    final base = _baseUrl.endsWith('/')
        ? _baseUrl.substring(0, _baseUrl.length - 1)
        : _baseUrl;

    try {
      await storage.downloadAndCacheModel(
        '$base/$encoderFilename',
        encoderFilename,
        (received, total) {
          final denom = total > 0 ? total : _encoderApproxBytes;
          final frac = (received / denom).clamp(0.0, 1.0);
          state.value = CutoutPackDownloading(frac * 0.58);
        },
      );

      await storage.downloadAndCacheModel(
        '$base/$decoderFilename',
        decoderFilename,
        (received, total) {
          final denom = total > 0 ? total : _decoderApproxBytes;
          final frac = (received / denom).clamp(0.0, 1.0);
          state.value = CutoutPackDownloading(0.58 + frac * 0.42);
        },
      );

      state.value = const CutoutPackReady();
    } catch (e) {
      state.value = CutoutPackError('Download failed: $e');
      rethrow;
    }
  }

  Future<String> getEncoderPath() =>
      storage.getModelSessionPath(encoderFilename);

  Future<String> getDecoderPath() =>
      storage.getModelSessionPath(decoderFilename);

  Future<void> deletePack() async {
    await storage.deleteCachedModels();
    state.value = const CutoutPackNotInstalled();
  }
}
