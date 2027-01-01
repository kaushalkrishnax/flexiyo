import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';

class CallAvatarGradient {
  CallAvatarGradient._();

  static final Map<String, List<Color>> _cache = <String, List<Color>>{};

  static List<Color> fallbackFor(String seed) {
    final hash =
        seed.codeUnits.fold<int>(0, (acc, c) => (acc * 31 + c) & 0xFFFF);
    final hue = (hash % 360).toDouble();
    final top = HSLColor.fromAHSL(1, hue, 0.42, 0.24).toColor();
    final bottom = HSLColor.fromAHSL(1, (hue + 48) % 360, 0.46, 0.10).toColor();
    return <Color>[top, bottom];
  }

  static Future<List<Color>> resolve({
    required String seed,
    String? avatarUrl,
  }) async {
    final key = '${avatarUrl ?? ''}|$seed';
    final cached = _cache[key];
    if (cached != null) return cached;

    if (avatarUrl == null || avatarUrl.trim().isEmpty) {
      final fallback = fallbackFor(seed);
      _cache[key] = fallback;
      return fallback;
    }

    try {
      final dio = Dio(
        BaseOptions(
          responseType: ResponseType.bytes,
          connectTimeout: const Duration(seconds: 5),
          receiveTimeout: const Duration(seconds: 5),
        ),
      );
      final response = await dio.get<List<int>>(avatarUrl);
      final data = response.data;
      if (data != null && data.isNotEmpty) {
        final extracted = await compute(
          _extractGradientFromBytes,
          Uint8List.fromList(data),
        );
        if (extracted != null) {
          final colors = extracted.map((value) => Color(value)).toList();
          _cache[key] = colors;
          return colors;
        }
      }
    } catch (_) {}

    final fallback = fallbackFor(seed);
    _cache[key] = fallback;
    return fallback;
  }
}

List<int>? _extractGradientFromBytes(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  final sample = img.copyResize(decoded, width: 24, height: 24);
  double sumR = 0;
  double sumG = 0;
  double sumB = 0;
  int count = 0;

  for (int y = 0; y < sample.height; y++) {
    for (int x = 0; x < sample.width; x++) {
      final pixel = sample.getPixel(x, y);
      final r = pixel.r.toDouble();
      final g = pixel.g.toDouble();
      final b = pixel.b.toDouble();
      final lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      if (lum < 14 || lum > 245) continue;
      sumR += r;
      sumG += g;
      sumB += b;
      count++;
    }
  }

  if (count == 0) return null;
  final avgR = (sumR / count).round().clamp(0, 255);
  final avgG = (sumG / count).round().clamp(0, 255);
  final avgB = (sumB / count).round().clamp(0, 255);

  final topR = max(18, (avgR * 0.62).round());
  final topG = max(18, (avgG * 0.62).round());
  final topB = max(22, (avgB * 0.62).round());

  final botR = max(8, (avgR * 0.26).round());
  final botG = max(8, (avgG * 0.26).round());
  final botB = max(12, (avgB * 0.26).round());

  final top = (0xFF << 24) | (topR << 16) | (topG << 8) | topB;
  final bottom = (0xFF << 24) | (botR << 16) | (botG << 8) | botB;
  return <int>[top, bottom];
}
