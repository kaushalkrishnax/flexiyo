import 'dart:isolate';
import 'dart:math' as math;
import 'dart:ui';

import 'package:flexiyo/services/cutout/ai_pack_service.dart';
import 'package:flexiyo/services/cutout/cutout_model_manager.dart';
import 'package:flexiyo/services/cutout/prompt_geometry.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:image/image.dart' as img;

class EdgeSamPreprocessed {
  const EdgeSamPreprocessed({
    required this.nchwTensor,
    required this.srcRgba,
    required this.origW,
    required this.origH,
    required this.scaledW,
    required this.scaledH,
    required this.scale,
  });

  final Float32List nchwTensor;
  final Uint8List srcRgba;
  final int origW;
  final int origH;
  final int scaledW;
  final int scaledH;
  final double scale;
}

class EdgeSamEncodedImage {
  const EdgeSamEncodedImage({
    required this.preprocessed,
    required this.embeddings,
  });

  final EdgeSamPreprocessed preprocessed;
  final Map<String, OrtValue> embeddings;

  Future<void> dispose() async {
    for (final v in embeddings.values) {
      await v.dispose();
    }
  }
}

class EdgeSamDecodedLogits {
  const EdgeSamDecodedLogits({
    required this.logits,
    required this.maskW,
    required this.maskH,
  });

  final Float32List logits;
  final int maskW;
  final int maskH;
}

EdgeSamPreprocessed _preprocessSync(Uint8List rawBytes) {
  var decoded = img.decodeImage(rawBytes);
  if (decoded == null) {
    throw ArgumentError('Could not decode image');
  }
  decoded = img.bakeOrientation(decoded);

  // Cap working resolution to 1024px (matches EdgeSAM encoder input, keeps mobile RAM low)
  const maxWorkEdge = 1024;
  if (math.max(decoded.width, decoded.height) > maxWorkEdge) {
    if (decoded.width >= decoded.height) {
      decoded = img.copyResize(
        decoded,
        width: maxWorkEdge,
        interpolation: img.Interpolation.linear,
      );
    } else {
      decoded = img.copyResize(
        decoded,
        height: maxWorkEdge,
        interpolation: img.Interpolation.linear,
      );
    }
  }

  final origW = decoded.width;
  final origH = decoded.height;
  final srcRgba = Uint8List(origW * origH * 4);
  for (int y = 0, p = 0; y < origH; y++) {
    for (int x = 0; x < origW; x++, p += 4) {
      final px = decoded.getPixel(x, y);
      srcRgba[p] = px.r.toInt();
      srcRgba[p + 1] = px.g.toInt();
      srcRgba[p + 2] = px.b.toInt();
      srcRgba[p + 3] = px.a.toInt();
    }
  }

  final scale = 1024.0 / math.max(origW, origH);
  final scaledW = (origW * scale).round();
  final scaledH = (origH * scale).round();

  final resized = img.copyResize(
    decoded,
    width: scaledW,
    height: scaledH,
    interpolation: img.Interpolation.linear,
  );

  const planeSize = 1024 * 1024;
  final nchw = Float32List(3 * planeSize);

  const meanR = 123.675;
  const meanG = 116.28;
  const meanB = 103.53;
  const stdR = 58.395;
  const stdG = 57.12;
  const stdB = 57.375;

  // Fill letterbox padded region with normalized black (0, mean) / std
  final padR = (0.0 - meanR) / stdR;
  final padG = (0.0 - meanG) / stdG;
  final padB = (0.0 - meanB) / stdB;
  for (int i = 0; i < planeSize; i++) {
    nchw[i] = padR;
    nchw[planeSize + i] = padG;
    nchw[2 * planeSize + i] = padB;
  }

  for (int y = 0; y < scaledH; y++) {
    final rowOffset = y * 1024;
    for (int x = 0; x < scaledW; x++) {
      final px = resized.getPixel(x, y);
      final idx = rowOffset + x;
      nchw[idx] = (px.r.toDouble() - meanR) / stdR;
      nchw[planeSize + idx] = (px.g.toDouble() - meanG) / stdG;
      nchw[2 * planeSize + idx] = (px.b.toDouble() - meanB) / stdB;
    }
  }

  return EdgeSamPreprocessed(
    nchwTensor: nchw,
    srcRgba: srcRgba,
    origW: origW,
    origH: origH,
    scaledW: scaledW,
    scaledH: scaledH,
    scale: scale,
  );
}

class EdgeSamService {
  EdgeSamService._();

  static final EdgeSamService instance = EdgeSamService._();

  final OnnxRuntime _ort = OnnxRuntime();
  OrtSession? _encoder;
  OrtSession? _decoder;
  Future<void>? _encoderInitFuture;
  Future<void>? _decoderInitFuture;

  OrtSessionOptions? get _sessionOptions => kIsWeb
      ? null
      : OrtSessionOptions(
          intraOpNumThreads: 2,
          interOpNumThreads: 1,
          useArena: false,
        );

  Future<void> ensureEncoderLoaded() {
    if (_encoder != null) return Future.value();
    if (_encoderInitFuture != null) return _encoderInitFuture!;
    final future = () async {
      await CutoutModelManager.instance.initialize();
      final encPath = await CutoutModelManager.instance.getEncoderPath();
      _encoder = await _ort.createSession(encPath, options: _sessionOptions);
    }();
    _encoderInitFuture = future;
    return future.whenComplete(() {
      if (_encoderInitFuture == future) {
        _encoderInitFuture = null;
      }
    });
  }

  Future<void> ensureDecoderLoaded() {
    if (_decoder != null) return Future.value();
    if (_decoderInitFuture != null) return _decoderInitFuture!;
    final future = () async {
      await CutoutModelManager.instance.initialize();
      final decPath = await CutoutModelManager.instance.getDecoderPath();
      _decoder = await _ort.createSession(decPath, options: _sessionOptions);
    }();
    _decoderInitFuture = future;
    return future.whenComplete(() {
      if (_decoderInitFuture == future) {
        _decoderInitFuture = null;
      }
    });
  }

  Future<EdgeSamEncodedImage> encodeImageBytes(Uint8List rawBytes) async {
    if (AiPackService.isSupported) {
      await AiPackService.instance.initialize();
      final res = await AiPackService.instance.encodeImage(rawBytes);
      final srcRgba = res['srcRgba'] as Uint8List;
      final origW = (res['origW'] as num).toInt();
      final origH = (res['origH'] as num).toInt();
      final scaledW = (res['scaledW'] as num).toInt();
      final scaledH = (res['scaledH'] as num).toInt();
      final scale = (res['scale'] as num).toDouble();
      return EdgeSamEncodedImage(
        preprocessed: EdgeSamPreprocessed(
          nchwTensor: Float32List(0),
          srcRgba: srcRgba,
          origW: origW,
          origH: origH,
          scaledW: scaledW,
          scaledH: scaledH,
          scale: scale,
        ),
        embeddings: const {},
      );
    }

    await ensureEncoderLoaded();
    final preprocessed = kIsWeb
        ? _preprocessSync(rawBytes)
        : await Isolate.run(() => _preprocessSync(rawBytes));

    final encoder = _encoder!;
    final inputName = encoder.inputNames.first;
    final inputTensor = await OrtValue.fromList(
      preprocessed.nchwTensor,
      [1, 3, 1024, 1024],
    );
    try {
      final outputs = await encoder.run({inputName: inputTensor});
      return EdgeSamEncodedImage(
        preprocessed: preprocessed,
        embeddings: outputs,
      );
    } finally {
      await inputTensor.dispose();
    }
  }

  Future<EdgeSamDecodedLogits> decodeTapPrompts(
    EdgeSamEncodedImage encoded,
    List<SamPointPrompt> points1024, {
    Float32List? previousLowResLogits,
  }) async {
    if (points1024.isEmpty) {
      throw ArgumentError('At least one tap point is required');
    }
    final coords = Float32List(points1024.length * 2);
    final labels = Float32List(points1024.length);
    for (int i = 0; i < points1024.length; i++) {
      coords[i * 2] = points1024[i].x;
      coords[i * 2 + 1] = points1024[i].y;
      labels[i] = points1024[i].label.toDouble();
    }
    return _runDecoderWithPrompts(
      encoded,
      SamPrompts(coords: coords, labels: labels, numPoints: points1024.length),
      previousLowResLogits: previousLowResLogits,
    );
  }

  Future<EdgeSamDecodedLogits> decodePrompts(
    EdgeSamEncodedImage encoded,
    List<Offset> polygon1024, {
    List<SamPointPrompt> extraPoints1024 = const [],
  }) {
    final prompts = PromptGeometry.buildSamPrompts(
      polygon1024,
      extraPoints1024: extraPoints1024,
    );
    return _runDecoderWithPrompts(encoded, prompts);
  }

  Future<EdgeSamDecodedLogits> _runDecoderWithPrompts(
    EdgeSamEncodedImage encoded,
    SamPrompts prompts, {
    Float32List? previousLowResLogits,
  }) async {
    if (AiPackService.isSupported) {
      final res = await AiPackService.instance.decodePrompts(
        coords: prompts.coords,
        labels: prompts.labels,
        numPoints: prompts.numPoints,
        previousLowResLogits: previousLowResLogits,
      );
      return EdgeSamDecodedLogits(
        logits: res['logits'] as Float32List,
        maskW: (res['maskW'] as num).toInt(),
        maskH: (res['maskH'] as num).toInt(),
      );
    }

    await ensureDecoderLoaded();
    final decoder = _decoder!;
    final hasPrevMask = previousLowResLogits != null &&
        previousLowResLogits.length == 256 * 256;

    final primaryEmbedKey = encoded.embeddings.keys.firstWhere(
      (k) => k.toLowerCase().contains('embed'),
      orElse: () => encoded.embeddings.keys.first,
    );

    final feeds = <String, OrtValue>{};
    final ownedInputs = <OrtValue>[];

    try {
      for (final name in decoder.inputNames) {
        final existing = encoded.embeddings[name];
        if (existing != null) {
          feeds[name] = existing;
        } else if (name.toLowerCase().contains('embed')) {
          feeds[name] = encoded.embeddings[primaryEmbedKey]!;
        } else if (name == 'point_coords') {
          final t = await OrtValue.fromList(
            prompts.coords,
            [1, prompts.numPoints, 2],
          );
          feeds[name] = t;
          ownedInputs.add(t);
        } else if (name == 'point_labels') {
          final t = await OrtValue.fromList(
            prompts.labels,
            [1, prompts.numPoints],
          );
          feeds[name] = t;
          ownedInputs.add(t);
        } else if (name == 'mask_input') {
          final t = await OrtValue.fromList(
            hasPrevMask ? previousLowResLogits : Float32List(1 * 1 * 256 * 256),
            [1, 1, 256, 256],
          );
          feeds[name] = t;
          ownedInputs.add(t);
        } else if (name == 'has_mask_input') {
          final t = await OrtValue.fromList(
            Float32List.fromList([hasPrevMask ? 1.0 : 0.0]),
            [1],
          );
          feeds[name] = t;
          ownedInputs.add(t);
        } else if (name == 'orig_im_size') {
          final t = await OrtValue.fromList(
            Float32List.fromList([1024.0, 1024.0]),
            [2],
          );
          feeds[name] = t;
          ownedInputs.add(t);
        }
      }

      final outputs = await decoder.run(feeds);
      try {
        final maskKey = decoder.outputNames.firstWhere(
          (n) => n.toLowerCase().contains('low_res_masks'),
          orElse: () => decoder.outputNames.firstWhere(
            (n) => n.toLowerCase().contains('mask'),
            orElse: () => decoder.outputNames.first,
          ),
        );
        final maskVal = outputs[maskKey]!;
        final shape = maskVal.shape;
        final numMasks = shape.length == 4 ? shape[1] : 1;
        final maskH = shape[shape.length - 2];
        final maskW = shape[shape.length - 1];

        final flatMasks = await maskVal.asFlattenedList();
        final stride = maskH * maskW;

        int bestIdx = 0;
        final iouKey = decoder.outputNames.cast<String?>().firstWhere(
              (n) =>
                  n != null &&
                  (n.toLowerCase().contains('iou') ||
                      n.toLowerCase().contains('score')),
              orElse: () => null,
            );
        if (iouKey != null && numMasks > 1) {
          final iouFlat = await outputs[iouKey]!.asFlattenedList();
          final scores = List<double>.generate(
            numMasks,
            (i) => i < iouFlat.length ? (iouFlat[i] as num).toDouble() : 0.0,
          );
          final topScore = scores.reduce(math.max);

          // Prefer whole object foreground subject within 0.08 IoU of top score, while rejecting masks that cover >75% of the frame (background).
          int bestArea = -1;
          int fallbackIdx = 0;
          double fallbackScore = double.negativeInfinity;
          for (int i = 0; i < numMasks; i++) {
            if (scores[i] > fallbackScore) {
              fallbackScore = scores[i];
              fallbackIdx = i;
            }
            if (scores[i] < topScore - 0.08) continue;
            int area = 0;
            final base = i * stride;
            for (int k = 0; k < stride; k++) {
              if ((flatMasks[base + k] as num).toDouble() > 0.0) area++;
            }
            if (area > stride * 0.75) continue;
            if (area > bestArea) {
              bestArea = area;
              bestIdx = i;
            }
          }
          if (bestArea < 0) {
            bestIdx = fallbackIdx;
          }
        }

        final offset = bestIdx * stride;
        final logits = Float32List(stride);
        for (int i = 0; i < stride; i++) {
          logits[i] = (flatMasks[offset + i] as num).toDouble();
        }

        return EdgeSamDecodedLogits(
          logits: logits,
          maskW: maskW,
          maskH: maskH,
        );
      } finally {
        for (final v in outputs.values) {
          await v.dispose();
        }
      }
    } finally {
      for (final v in ownedInputs) {
        await v.dispose();
      }
    }
  }

  Future<void> disposeSessions() async {
    if (AiPackService.isSupported) {
      await AiPackService.instance.disposeEngine();
      return;
    }
    await _encoder?.close();
    await _decoder?.close();
    _encoder = null;
    _decoder = null;
  }
}
