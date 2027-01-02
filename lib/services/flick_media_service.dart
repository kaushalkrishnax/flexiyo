import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class FlickMediaService {
  FlickMediaService._();

  static const MethodChannel _channel =
      MethodChannel('com.flexiyo.flexiyo/flick_media');

  /// Extracts a center-cropped square JPEG thumbnail from a local video file
  /// using the OS media retriever (zero extra binary size).
  static Future<Uint8List?> extractVideoThumbnail(String videoPath) async {
    if (kIsWeb || videoPath.isEmpty) return null;
    try {
      return await _channel.invokeMethod<Uint8List>(
        'extractVideoThumbnail',
        {'videoPath': videoPath},
      );
    } catch (_) {
      return null;
    }
  }
}
