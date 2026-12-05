import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

class CutoutPostprocessConfig {
  const CutoutPostprocessConfig._();

  // Locked tuning from Cutout Editor specification
  static const double threshold = -1.00;
  static const double featherPx = 1.00;
  static const double stickerBorderPx = 6.0;
}

class CutoutMaskOutput {
  const CutoutMaskOutput({
    required this.alpha,
    required this.binaryMask,
    required this.rgbaCutout,
    required this.width,
    required this.height,
  });

  final Uint8List alpha;
  final Uint8List binaryMask;
  final Uint8List rgbaCutout;
  final int width;
  final int height;
}

Float32List upsampleLogitsBilinear(
  Float32List logits,
  int maskW,
  int maskH,
  int origW,
  int origH,
  int scaledW,
  int scaledH,
) {
  final out = Float32List(origW * origH);
  final validMaskW = (scaledW / 1024.0) * maskW;
  final validMaskH = (scaledH / 1024.0) * maskH;
  final scaleX = validMaskW / origW;
  final scaleY = validMaskH / origH;

  for (int y = 0; y < origH; y++) {
    final fy = (y + 0.5) * scaleY - 0.5;
    final y0 = fy.floor().clamp(0, maskH - 1);
    final y1 = math.min(maskH - 1, y0 + 1);
    final wy = (fy - y0).clamp(0.0, 1.0);
    final row0 = y0 * maskW;
    final row1 = y1 * maskW;
    final outRow = y * origW;

    for (int x = 0; x < origW; x++) {
      final fx = (x + 0.5) * scaleX - 0.5;
      final x0 = fx.floor().clamp(0, maskW - 1);
      final x1 = math.min(maskW - 1, x0 + 1);
      final wx = (fx - x0).clamp(0.0, 1.0);

      final v00 = logits[row0 + x0];
      final v10 = logits[row0 + x1];
      final v01 = logits[row1 + x0];
      final v11 = logits[row1 + x1];

      final top = v00 + (v10 - v00) * wx;
      final bot = v01 + (v11 - v01) * wx;
      out[outRow + x] = top + (bot - top) * wy;
    }
  }
  return out;
}

const double _sigmoidK = 2.5;
final double _sigMin = 1.0 / (1.0 + math.exp(_sigmoidK * 1.5));
final double _sigMax = 1.0 / (1.0 + math.exp(-_sigmoidK * 1.5));
final double _sigSpan = _sigMax - _sigMin;

Uint8List logitsToSoftAlpha(Float32List upsampledLogits, double threshold) {
  final alpha = Uint8List(upsampledLogits.length);
  for (int i = 0; i < upsampledLogits.length; i++) {
    final shifted = upsampledLogits[i] - threshold;
    if (shifted <= -1.5) {
      alpha[i] = 0;
    } else if (shifted >= 1.5) {
      alpha[i] = 255;
    } else {
      final s = 1.0 / (1.0 + math.exp(-_sigmoidK * shifted));
      alpha[i] = (((s - _sigMin) / _sigSpan) * 255.0).round().clamp(0, 255);
    }
  }
  return alpha;
}

Uint8List gaussianFeatherAlpha(
  Uint8List alpha,
  int width,
  int height,
  double featherPx,
) {
  if (featherPx <= 0.05) return alpha;
  final radius = math.max(1, (featherPx * 2.5).ceil());
  final size = radius * 2 + 1;
  final kernel = Float32List(size);
  final twoSigmaSq = 2.0 * featherPx * featherPx;
  double sum = 0.0;
  for (int i = -radius; i <= radius; i++) {
    final w = math.exp(-(i * i) / twoSigmaSq);
    kernel[i + radius] = w;
    sum += w;
  }
  for (int i = 0; i < size; i++) {
    kernel[i] /= sum;
  }

  final temp = Float32List(width * height);
  final out = Uint8List(width * height);

  for (int y = 0; y < height; y++) {
    final row = y * width;
    for (int x = 0; x < width; x++) {
      double acc = 0.0;
      for (int k = -radius; k <= radius; k++) {
        final sx = (x + k).clamp(0, width - 1);
        acc += alpha[row + sx] * kernel[k + radius];
      }
      temp[row + x] = acc;
    }
  }

  for (int y = 0; y < height; y++) {
    final row = y * width;
    for (int x = 0; x < width; x++) {
      double acc = 0.0;
      for (int k = -radius; k <= radius; k++) {
        final sy = (y + k).clamp(0, height - 1);
        acc += temp[sy * width + x] * kernel[k + radius];
      }
      out[row + x] = acc.round().clamp(0, 255);
    }
  }

  return out;
}

Uint8List dilateAlphaForSticker(
  Uint8List alpha,
  int width,
  int height,
  double borderPx,
) {
  final n = width * height;
  const inf = 1e6;
  final g = Float64List(n);

  for (int x = 0; x < width; x++) {
    double dist = inf;
    for (int y = 0; y < height; y++) {
      final idx = y * width + x;
      if (alpha[idx] >= 128) {
        dist = 0;
      } else {
        dist += 1;
      }
      g[idx] = dist * dist;
    }
    dist = inf;
    for (int y = height - 1; y >= 0; y--) {
      final idx = y * width + x;
      if (alpha[idx] >= 128) {
        dist = 0;
      } else {
        dist += 1;
      }
      final d2 = dist * dist;
      if (d2 < g[idx]) g[idx] = d2;
    }
  }

  final out = Uint8List(n);
  final v = Int32List(width);
  final z = Float64List(width + 1);
  final rInner = borderPx - 0.75;
  final rOuter = borderPx + 0.75;

  for (int y = 0; y < height; y++) {
    final row = y * width;
    int k = 0;
    v[0] = 0;
    z[0] = -double.infinity;
    z[1] = double.infinity;

    for (int q = 1; q < width; q++) {
      double s;
      while (true) {
        final r = v[k];
        s = (g[row + q] + q * q - (g[row + r] + r * r)) / (2 * q - 2 * r);
        if (k == 0 || s > z[k]) break;
        k--;
      }
      k++;
      v[k] = q;
      z[k] = s;
      z[k + 1] = double.infinity;
    }

    k = 0;
    for (int q = 0; q < width; q++) {
      while (z[k + 1] < q) {
        k++;
      }
      final r = v[k];
      final dx = q - r;
      final dist = math.sqrt(dx * dx + g[row + r]);
      if (dist <= rInner) {
        out[row + q] = 255;
      } else if (dist >= rOuter) {
        out[row + q] = 0;
      } else {
        final t = 1.0 - (dist - rInner) / (rOuter - rInner);
        out[row + q] = (t * 255.0).round().clamp(0, 255);
      }
    }
  }
  return out;
}

Uint8List composeCutoutRgba(
  Uint8List srcRgba,
  Uint8List alpha,
  int width,
  int height, {
  bool whiteOutline = false,
}) {
  final dst = Uint8List(width * height * 4);
  if (!whiteOutline) {
    for (int i = 0, p = 0; i < alpha.length; i++, p += 4) {
      dst[p] = srcRgba[p];
      dst[p + 1] = srcRgba[p + 1];
      dst[p + 2] = srcRgba[p + 2];
      dst[p + 3] = alpha[i];
    }
    return dst;
  }

  final borderAlpha = dilateAlphaForSticker(
    alpha,
    width,
    height,
    CutoutPostprocessConfig.stickerBorderPx,
  );
  for (int i = 0, p = 0; i < alpha.length; i++, p += 4) {
    final fgA = alpha[i] / 255.0;
    final bgA = borderAlpha[i] / 255.0;
    final outA = fgA + bgA * (1.0 - fgA);
    if (outA < 1e-4) {
      dst[p] = 0;
      dst[p + 1] = 0;
      dst[p + 2] = 0;
      dst[p + 3] = 0;
    } else {
      dst[p] = ((srcRgba[p] * fgA + 255.0 * bgA * (1.0 - fgA)) / outA)
          .round()
          .clamp(0, 255);
      dst[p + 1] = ((srcRgba[p + 1] * fgA + 255.0 * bgA * (1.0 - fgA)) / outA)
          .round()
          .clamp(0, 255);
      dst[p + 2] = ((srcRgba[p + 2] * fgA + 255.0 * bgA * (1.0 - fgA)) / outA)
          .round()
          .clamp(0, 255);
      dst[p + 3] = (outA * 255.0).round().clamp(0, 255);
    }
  }
  return dst;
}

/// Filters out disconnected foreground islands that do not contain any positive
/// tap point in [positivePointsOrig].
Uint8List filterDisconnectedIslands(
  Uint8List alpha,
  int width,
  int height,
  List<Offset> positivePointsOrig,
) {
  if (positivePointsOrig.isEmpty) return alpha;
  final n = width * height;
  final labels = Int32List(n);
  final queue = Int32List(n);
  final keepLabels = <int>{};
  int currentLabel = 0;

  for (int i = 0; i < n; i++) {
    if (alpha[i] <= 16 || labels[i] != 0) continue;
    currentLabel++;
    int head = 0;
    int tail = 0;
    labels[i] = currentLabel;
    queue[tail++] = i;

    while (head < tail) {
      final idx = queue[head++];
      final x = idx % width;
      final y = idx ~/ width;

      if (x + 1 < width) {
        final r = idx + 1;
        if (alpha[r] > 16 && labels[r] == 0) {
          labels[r] = currentLabel;
          queue[tail++] = r;
        }
      }
      if (x - 1 >= 0) {
        final l = idx - 1;
        if (alpha[l] > 16 && labels[l] == 0) {
          labels[l] = currentLabel;
          queue[tail++] = l;
        }
      }
      if (y + 1 < height) {
        final d = idx + width;
        if (alpha[d] > 16 && labels[d] == 0) {
          labels[d] = currentLabel;
          queue[tail++] = d;
        }
      }
      if (y - 1 >= 0) {
        final u = idx - width;
        if (alpha[u] > 16 && labels[u] == 0) {
          labels[u] = currentLabel;
          queue[tail++] = u;
        }
      }
    }
  }

  for (final pt in positivePointsOrig) {
    final px = pt.dx.round().clamp(0, width - 1);
    final py = pt.dy.round().clamp(0, height - 1);
    final direct = labels[py * width + px];
    if (direct != 0) {
      keepLabels.add(direct);
      continue;
    }
    // Search small 6px neighborhood in case tap landed on a soft edge
    for (int dy = -6; dy <= 6; dy++) {
      final ny = (py + dy).clamp(0, height - 1);
      for (int dx = -6; dx <= 6; dx++) {
        final nx = (px + dx).clamp(0, width - 1);
        final lbl = labels[ny * width + nx];
        if (lbl != 0) keepLabels.add(lbl);
      }
    }
  }

  if (keepLabels.isEmpty) return alpha;
  final out = Uint8List(n);
  for (int i = 0; i < n; i++) {
    if (keepLabels.contains(labels[i])) {
      out[i] = alpha[i];
    }
  }
  return out;
}

/// Snaps interior pixels to 255 and exterior pixels to 0, preserving 1.0px
/// anti-aliased smoothing strictly along the 1px boundary contour.
Uint8List smoothBoundaryOnly(
  Uint8List binary,
  int width,
  int height,
) {
  final feathered = gaussianFeatherAlpha(
    binary,
    width,
    height,
    CutoutPostprocessConfig.featherPx,
  );
  final out = Uint8List(binary.length);
  for (int y = 0; y < height; y++) {
    final row = y * width;
    for (int x = 0; x < width; x++) {
      final idx = row + x;
      final center = binary[idx];
      bool isBoundary = false;
      for (int dy = -1; dy <= 1 && !isBoundary; dy++) {
        final ny = y + dy;
        if (ny < 0 || ny >= height) {
          if (center != 0) isBoundary = true;
          continue;
        }
        final nRow = ny * width;
        for (int dx = -1; dx <= 1; dx++) {
          final nx = x + dx;
          if (nx < 0 || nx >= width) {
            if (center != 0) {
              isBoundary = true;
              break;
            }
            continue;
          }
          if (binary[nRow + nx] != center) {
            isBoundary = true;
            break;
          }
        }
      }
      out[idx] = isBoundary ? feathered[idx] : center;
    }
  }
  return out;
}

CutoutMaskOutput _runPostprocessSync({
  required Float32List logits,
  required int maskW,
  required int maskH,
  required Uint8List srcRgba,
  required int origW,
  required int origH,
  required int scaledW,
  required int scaledH,
  required bool whiteOutline,
  Uint8List? manualEraseMask,
  Uint8List? lockedBaseMask,
  List<Offset> positivePointsOrig = const [],
}) {
  final upsampled = upsampleLogitsBilinear(
    logits,
    maskW,
    maskH,
    origW,
    origH,
    scaledW,
    scaledH,
  );
  // Hard threshold at -1.00 for solid opaque interior + transparent exterior
  var binary = Uint8List(upsampled.length);
  for (int i = 0; i < upsampled.length; i++) {
    binary[i] = upsampled[i] >= CutoutPostprocessConfig.threshold ? 255 : 0;
  }
  if (positivePointsOrig.isNotEmpty) {
    binary = filterDisconnectedIslands(binary, origW, origH, positivePointsOrig);
  }
  if (lockedBaseMask != null && lockedBaseMask.length == binary.length) {
    for (int i = 0; i < binary.length; i++) {
      if (lockedBaseMask[i] > 0) binary[i] = 255;
    }
  }

  final smoothed = smoothBoundaryOnly(binary, origW, origH);

  if (manualEraseMask != null && manualEraseMask.length == smoothed.length) {
    for (int i = 0; i < smoothed.length; i++) {
      if (manualEraseMask[i] > 0) {
        final keep = 1.0 - (manualEraseMask[i] / 255.0);
        smoothed[i] = (smoothed[i] * keep).round().clamp(0, 255);
      }
    }
  }

  final rgba = composeCutoutRgba(
    srcRgba,
    smoothed,
    origW,
    origH,
    whiteOutline: whiteOutline,
  );
  return CutoutMaskOutput(
    alpha: smoothed,
    binaryMask: binary,
    rgbaCutout: rgba,
    width: origW,
    height: origH,
  );
}

Future<CutoutMaskOutput> postprocessCutoutMask({
  required Float32List logits,
  required int maskW,
  required int maskH,
  required Uint8List srcRgba,
  required int origW,
  required int origH,
  required int scaledW,
  required int scaledH,
  required bool whiteOutline,
  Uint8List? manualEraseMask,
  Uint8List? lockedBaseMask,
  List<Offset> positivePointsOrig = const [],
}) async {
  if (kIsWeb) {
    return _runPostprocessSync(
      logits: logits,
      maskW: maskW,
      maskH: maskH,
      srcRgba: srcRgba,
      origW: origW,
      origH: origH,
      scaledW: scaledW,
      scaledH: scaledH,
      whiteOutline: whiteOutline,
      manualEraseMask: manualEraseMask,
      lockedBaseMask: lockedBaseMask,
      positivePointsOrig: positivePointsOrig,
    );
  }
  return Isolate.run(
    () => _runPostprocessSync(
      logits: logits,
      maskW: maskW,
      maskH: maskH,
      srcRgba: srcRgba,
      origW: origW,
      origH: origH,
      scaledW: scaledW,
      scaledH: scaledH,
      whiteOutline: whiteOutline,
      manualEraseMask: manualEraseMask,
      lockedBaseMask: lockedBaseMask,
      positivePointsOrig: positivePointsOrig,
    ),
  );
}

Uint8List _encodeCroppedPngSync(Uint8List rgba, int width, int height) {
  // Trim transparent margins with a 4px pad so exported stickers are compact
  int minX = width;
  int minY = height;
  int maxX = -1;
  int maxY = -1;
  for (int y = 0; y < height; y++) {
    final row = y * width;
    for (int x = 0; x < width; x++) {
      if (rgba[(row + x) * 4 + 3] > 4) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }

  if (maxX < minX || maxY < minY) {
    final empty = img.Image(width: 1, height: 1, numChannels: 4);
    return Uint8List.fromList(img.encodePng(empty));
  }

  minX = math.max(0, minX - 4);
  minY = math.max(0, minY - 4);
  maxX = math.min(width - 1, maxX + 4);
  maxY = math.min(height - 1, maxY + 4);
  final cropW = maxX - minX + 1;
  final cropH = maxY - minY + 1;

  final out = img.Image(width: cropW, height: cropH, numChannels: 4);
  for (int y = 0; y < cropH; y++) {
    final srcY = minY + y;
    for (int x = 0; x < cropW; x++) {
      final p = (srcY * width + (minX + x)) * 4;
      out.setPixelRgba(x, y, rgba[p], rgba[p + 1], rgba[p + 2], rgba[p + 3]);
    }
  }
  return Uint8List.fromList(img.encodePng(out));
}

Future<Uint8List> encodeCutoutStickerPng(
  Uint8List rgba,
  int width,
  int height,
) async {
  if (kIsWeb) {
    return _encodeCroppedPngSync(rgba, width, height);
  }
  return Isolate.run(() => _encodeCroppedPngSync(rgba, width, height));
}
