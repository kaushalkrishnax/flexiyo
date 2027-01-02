import 'package:flutter/foundation.dart';

/// Lightweight diagnostic logger & anonymized analytics hooks for closed beta testing.
class BetaDiagnostics {
  BetaDiagnostics._();

  static final List<String> _ringBuffer = [];
  static const int _maxEntries = 100;

  static void log(String tag, String message) {
    final entry = '[${DateTime.now().toIso8601String()}] [$tag] $message';
    _ringBuffer.add(entry);
    if (_ringBuffer.length > _maxEntries) {
      _ringBuffer.removeAt(0);
    }
    if (kDebugMode) {
      debugPrint(entry);
    }
  }

  static void trackEvent(String name,
      [Map<String, Object?> params = const {}]) {
    log('analytics', params.isEmpty ? name : '$name $params');
  }

  static List<String> recentLogs() => List.unmodifiable(_ringBuffer);

  static String dumpReport() => _ringBuffer.join('\n');

  static void clear() => _ringBuffer.clear();
}
