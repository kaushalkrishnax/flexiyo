import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flexiyo/core/image_picker/platform_image_picker.dart';
import 'package:flexiyo/services/cutout/cutout_model_manager.dart';
import 'package:flexiyo/services/cutout/edge_sam_service.dart';
import 'package:flexiyo/services/cutout/local_sticker_store.dart';
import 'package:flexiyo/services/cutout/mask_postprocess.dart';
import 'package:flexiyo/services/cutout/prompt_geometry.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image_picker/image_picker.dart';

enum _EditorTool { restoreTap, eraser }

enum _EraserMode { freeHand, pointEraser }

class _HistorySnapshot {
  const _HistorySnapshot({
    required this.points1024,
    required this.eraseMask,
    required this.lockedBaseMask,
  });

  final List<SamPointPrompt> points1024;
  final Uint8List? eraseMask;
  final Uint8List? lockedBaseMask;

  _HistorySnapshot clone() => _HistorySnapshot(
        points1024: List<SamPointPrompt>.from(points1024),
        eraseMask: eraseMask != null ? Uint8List.fromList(eraseMask!) : null,
        lockedBaseMask: lockedBaseMask != null
            ? Uint8List.fromList(lockedBaseMask!)
            : null,
      );
}

class CutoutCreatorSheet extends StatefulWidget {
  const CutoutCreatorSheet({super.key, this.initialImageBytes});

  final Uint8List? initialImageBytes;

  static Future<Uint8List?> pickSourceImageBytes() async {
    if (kIsWeb) {
      return pickImageBytes(fromCamera: false);
    }
    final picked = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1024,
      maxHeight: 1024,
      imageQuality: 92,
    );
    return picked?.readAsBytes();
  }

  static Future<LocalSticker?> show(
    BuildContext context, {
    Uint8List? initialImageBytes,
  }) {
    return showModalBottomSheet<LocalSticker>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      showDragHandle: false,
      builder: (_) => CutoutCreatorSheet(initialImageBytes: initialImageBytes),
    );
  }

  @override
  State<CutoutCreatorSheet> createState() => _CutoutCreatorSheetState();
}

class _CutoutCreatorSheetState extends State<CutoutCreatorSheet> {
  final _modelManager = CutoutModelManager.instance;

  ui.Image? _sourceUiImage;
  ui.Image? _cutoutUiImage;
  EdgeSamEncodedImage? _encoded;
  Future<EdgeSamEncodedImage>? _encodingFuture;
  EdgeSamDecodedLogits? _lastLogits;
  CutoutMaskOutput? _lastMaskOutput;

  List<SamPointPrompt> _points1024 = [];
  Uint8List? _manualEraseMask;
  Uint8List? _lockedBaseMask;
  List<Offset> _activeEraseStrokeOrig = [];
  bool _isErasingStroke = false;

  final List<_HistorySnapshot> _undoStack = [];
  final List<_HistorySnapshot> _redoStack = [];

  _EditorTool _activeTool = _EditorTool.restoreTap;
  _EraserMode _eraserMode = _EraserMode.freeHand;
  bool _eraserMenuOpen = false;
  bool _busyInferring = false;
  bool _saving = false;
  bool _showHint = true;
  String? _statusMessage;

  @override
  void initState() {
    super.initState();
    _modelManager.initialize();
    final initial = widget.initialImageBytes;
    if (initial != null && initial.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadImageBytes(initial);
      });
    }
  }

  @override
  void dispose() {
    _sourceUiImage?.dispose();
    _cutoutUiImage?.dispose();
    _encoded?.dispose();
    super.dispose();
  }

  void _pushUndoSnapshot() {
    _undoStack.add(
      _HistorySnapshot(
        points1024: _points1024,
        eraseMask: _manualEraseMask,
        lockedBaseMask: _lockedBaseMask,
      ).clone(),
    );
    _redoStack.clear();
  }

  Future<ui.Image> _decodeUiImageFromRgba(
    Uint8List rgba,
    int width,
    int height,
  ) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      width,
      height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  Rect _displayRectForCanvas(Size canvasSize, int origW, int origH) {
    final scale = math.min(canvasSize.width / origW, canvasSize.height / origH);
    final drawW = origW * scale;
    final drawH = origH * scale;
    final dx = (canvasSize.width - drawW) * 0.5;
    final dy = (canvasSize.height - drawH) * 0.5;
    return Rect.fromLTWH(dx, dy, drawW, drawH);
  }

  Offset? _canvasToOrig(Offset localPos, Size canvasSize) {
    final enc = _encoded;
    final pre = enc?.preprocessed;
    final imgW = pre?.origW ?? _sourceUiImage?.width;
    final imgH = pre?.origH ?? _sourceUiImage?.height;
    if (imgW == null || imgH == null) return null;

    final rect = _displayRectForCanvas(canvasSize, imgW, imgH);
    final clampedX = localPos.dx.clamp(rect.left, rect.right);
    final clampedY = localPos.dy.clamp(rect.top, rect.bottom);
    final origX = ((clampedX - rect.left) / rect.width) * imgW;
    final origY = ((clampedY - rect.top) / rect.height) * imgH;
    return Offset(origX, origY);
  }

  Future<void> _pickImage() async {
    final bytes = await CutoutCreatorSheet.pickSourceImageBytes();
    if (bytes == null || bytes.isEmpty || !mounted) return;
    await _loadImageBytes(bytes);
  }

  Future<void> _loadImageBytes(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 1024);
    final frame = await codec.getNextFrame();
    final uiImg = frame.image;

    await _encoded?.dispose();
    _cutoutUiImage?.dispose();
    _sourceUiImage?.dispose();

    setState(() {
      _sourceUiImage = uiImg;
      _cutoutUiImage = null;
      _encoded = null;
      _lastLogits = null;
      _lastMaskOutput = null;
      _points1024 = [];
      _manualEraseMask = null;
      _lockedBaseMask = null;
      _activeEraseStrokeOrig = [];
      _undoStack.clear();
      _redoStack.clear();
      _activeTool = _EditorTool.restoreTap;
      _eraserMenuOpen = false;
      _showHint = true;
      _statusMessage = 'Preparing image…';
    });

    final future = EdgeSamService.instance.encodeImageBytes(bytes);
    _encodingFuture = future;
    try {
      final enc = await future;
      if (!mounted || _encodingFuture != future) {
        await enc.dispose();
        return;
      }
      final exactUi = await _decodeUiImageFromRgba(
        enc.preprocessed.srcRgba,
        enc.preprocessed.origW,
        enc.preprocessed.origH,
      );
      if (!mounted) {
        exactUi.dispose();
        await enc.dispose();
        return;
      }
      _sourceUiImage?.dispose();
      setState(() {
        _sourceUiImage = exactUi;
        _encoded = enc;
        _statusMessage = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Image prepare failed: $e';
      });
    }
  }

  Future<void> _runExtraction({
    Float32List? previousLogits,
    bool unionWithLockedBase = true,
  }) async {
    if (_points1024.isEmpty) {
      _cutoutUiImage?.dispose();
      setState(() {
        _cutoutUiImage = null;
        _lastLogits = null;
        _lastMaskOutput = null;
        _lockedBaseMask = null;
      });
      return;
    }

    setState(() {
      _busyInferring = true;
      _statusMessage = null;
    });

    try {
      final enc = _encoded ?? await _encodingFuture;
      if (enc == null || !mounted) return;
      _encoded = enc;

      final decoded = await EdgeSamService.instance.decodeTapPrompts(
        enc,
        _points1024,
        previousLowResLogits: previousLogits,
      );
      if (!mounted) return;
      _lastLogits = decoded;
      await _recomputeCutoutImage(unionWithLockedBase: unionWithLockedBase);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Cutout failed: $e';
      });
    } finally {
      if (mounted) {
        setState(() => _busyInferring = false);
      }
    }
  }

  Future<void> _recomputeCutoutImage({bool unionWithLockedBase = true}) async {
    final enc = _encoded;
    final logits = _lastLogits;
    if (enc == null || logits == null) return;

    final pre = enc.preprocessed;
    final positiveOrig = _points1024
        .where((p) => p.label == 1)
        .map((p) => Offset(p.x / pre.scale, p.y / pre.scale))
        .toList();

    final maskOut = await postprocessCutoutMask(
      logits: logits.logits,
      maskW: logits.maskW,
      maskH: logits.maskH,
      srcRgba: pre.srcRgba,
      origW: pre.origW,
      origH: pre.origH,
      scaledW: pre.scaledW,
      scaledH: pre.scaledH,
      whiteOutline: true,
      manualEraseMask: _manualEraseMask,
      lockedBaseMask: unionWithLockedBase ? _lockedBaseMask : null,
      positivePointsOrig: positiveOrig,
    );
    _lockedBaseMask = maskOut.binaryMask;
    final uiCutout = await _decodeUiImageFromRgba(
      maskOut.rgbaCutout,
      maskOut.width,
      maskOut.height,
    );
    if (!mounted) {
      uiCutout.dispose();
      return;
    }
    _cutoutUiImage?.dispose();
    setState(() {
      _lastMaskOutput = maskOut;
      _cutoutUiImage = uiCutout;
    });
  }

  void _paintEraseBrushAt(Offset origPt, {Offset? prevOrigPt}) {
    final enc = _encoded;
    if (enc == null) return;
    final w = enc.preprocessed.origW;
    final h = enc.preprocessed.origH;
    _manualEraseMask ??= Uint8List(w * h);
    final mask = _manualEraseMask!;
    final radius = math.max(10.0, math.max(w, h) * 0.022);
    final r2 = radius * radius;

    final start = prevOrigPt ?? origPt;
    final dist = (origPt - start).distance;
    final steps = math.max(1, (dist / (radius * 0.35)).ceil());

    for (int s = 0; s <= steps; s++) {
      final t = s / steps;
      final cx = start.dx + (origPt.dx - start.dx) * t;
      final cy = start.dy + (origPt.dy - start.dy) * t;
      final minX = math.max(0, (cx - radius).floor());
      final maxX = math.min(w - 1, (cx + radius).ceil());
      final minY = math.max(0, (cy - radius).floor());
      final maxY = math.min(h - 1, (cy + radius).ceil());

      for (int y = minY; y <= maxY; y++) {
        final dy = y - cy;
        final row = y * w;
        for (int x = minX; x <= maxX; x++) {
          final dx = x - cx;
          final d2 = dx * dx + dy * dy;
          if (d2 <= r2) {
            final edge = 1.0 - math.sqrt(d2) / radius;
            final alpha = (edge * 2.5 * 255.0).round().clamp(0, 255);
            if (alpha > mask[row + x]) {
              mask[row + x] = alpha;
            }
          }
        }
      }
    }
  }

  Future<void> _onCanvasPointerDown(
    PointerDownEvent event,
    Size canvasSize,
  ) async {
    if (_sourceUiImage == null || _busyInferring) return;
    if (_eraserMenuOpen) {
      setState(() => _eraserMenuOpen = false);
    }
    final origPt = _canvasToOrig(event.localPosition, canvasSize);
    if (origPt == null) return;

    final enc = _encoded ?? await _encodingFuture;
    if (enc == null || !mounted) return;
    _encoded = enc;
    final s = enc.preprocessed.scale;

    if (_points1024.isNotEmpty && _activeTool == _EditorTool.eraser) {
      _pushUndoSnapshot();
      if (_eraserMode == _EraserMode.freeHand) {
        setState(() {
          _isErasingStroke = true;
          _activeEraseStrokeOrig = [origPt];
        });
      } else {
        _points1024.add(
          SamPointPrompt(x: origPt.dx * s, y: origPt.dy * s, label: 0),
        );
        _runExtraction(
          previousLogits: _lastLogits?.logits,
          unionWithLockedBase: false,
        );
      }
      return;
    }

    // Tap-to-Select (1st tap) or Tap-Anywhere Restore (2nd+ tap)
    _pushUndoSnapshot();
    setState(() {
      _showHint = false;
      _activeTool = _EditorTool.restoreTap;
      _points1024.add(
        SamPointPrompt(x: origPt.dx * s, y: origPt.dy * s, label: 1),
      );
    });
    _runExtraction(
      previousLogits: _lastLogits?.logits,
      unionWithLockedBase: true,
    );
  }

  void _onCanvasPointerMove(PointerMoveEvent event, Size canvasSize) {
    if (!_isErasingStroke) return;
    final origPt = _canvasToOrig(event.localPosition, canvasSize);
    if (origPt == null) return;
    setState(() {
      _activeEraseStrokeOrig.add(origPt);
    });
  }

  void _onCanvasPointerUp(PointerUpEvent event) {
    if (_isErasingStroke) {
      final stroke = List<Offset>.from(_activeEraseStrokeOrig);
      setState(() {
        _isErasingStroke = false;
        _activeEraseStrokeOrig = [];
      });
      for (int i = 0; i < stroke.length; i++) {
        _paintEraseBrushAt(
          stroke[i],
          prevOrigPt: i > 0 ? stroke[i - 1] : null,
        );
      }
      _recomputeCutoutImage();
    }
  }

  Future<void> _undo() async {
    if (_undoStack.isEmpty || _busyInferring) return;
    _redoStack.add(
      _HistorySnapshot(
        points1024: _points1024,
        eraseMask: _manualEraseMask,
        lockedBaseMask: _lockedBaseMask,
      ).clone(),
    );
    final prev = _undoStack.removeLast();
    final pointsChanged = prev.points1024.length != _points1024.length;
    setState(() {
      _points1024 = prev.points1024;
      _manualEraseMask = prev.eraseMask;
      _lockedBaseMask = prev.lockedBaseMask;
      if (_points1024.isEmpty) {
        _activeTool = _EditorTool.restoreTap;
        _showHint = true;
      }
    });
    if (pointsChanged) {
      await _runExtraction(unionWithLockedBase: false);
    } else {
      await _recomputeCutoutImage(unionWithLockedBase: false);
    }
  }

  Future<void> _redo() async {
    if (_redoStack.isEmpty || _busyInferring) return;
    _undoStack.add(
      _HistorySnapshot(
        points1024: _points1024,
        eraseMask: _manualEraseMask,
        lockedBaseMask: _lockedBaseMask,
      ).clone(),
    );
    final next = _redoStack.removeLast();
    final pointsChanged = next.points1024.length != _points1024.length;
    setState(() {
      _points1024 = next.points1024;
      _manualEraseMask = next.eraseMask;
      _lockedBaseMask = next.lockedBaseMask;
      if (_points1024.isNotEmpty) _showHint = false;
    });
    if (pointsChanged) {
      await _runExtraction(
        previousLogits: _lastLogits?.logits,
        unionWithLockedBase: false,
      );
    } else {
      await _recomputeCutoutImage(unionWithLockedBase: false);
    }
  }

  void _resetAll() {
    if (_points1024.isEmpty && _manualEraseMask == null) return;
    _pushUndoSnapshot();
    _cutoutUiImage?.dispose();
    setState(() {
      _cutoutUiImage = null;
      _lastLogits = null;
      _lastMaskOutput = null;
      _points1024 = [];
      _manualEraseMask = null;
      _lockedBaseMask = null;
      _activeEraseStrokeOrig = [];
      _activeTool = _EditorTool.restoreTap;
      _eraserMenuOpen = false;
      _showHint = true;
    });
  }

  Future<void> _saveSticker() async {
    final out = _lastMaskOutput;
    final pre = _encoded?.preprocessed;
    if (out == null || pre == null || _saving) return;
    setState(() => _saving = true);
    try {
      // Export borderless PNG (whiteOutline: false) — white stroke is editor-only
      final borderlessRgba = composeCutoutRgba(
        pre.srcRgba,
        out.alpha,
        out.width,
        out.height,
        whiteOutline: false,
      );
      final pngBytes = await encodeCutoutStickerPng(
        borderlessRgba,
        out.width,
        out.height,
      );
      final saved = await LocalStickerStore.instance.saveSticker(pngBytes);
      if (!mounted) return;
      Navigator.of(context).pop(saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _statusMessage = 'Save failed: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: ValueListenableBuilder<CutoutPackState>(
        valueListenable: _modelManager.state,
        builder: (context, packState, _) {
          if (packState is! CutoutPackReady) {
            return _buildPackDownloadCard(context, cs, packState);
          }
          return _buildStudio(context, cs);
        },
      ),
    );
  }

  Widget _buildPackDownloadCard(
    BuildContext context,
    ColorScheme cs,
    CutoutPackState packState,
  ) {
    final isDownloading = packState is CutoutPackDownloading;
    final progress =
        packState is CutoutPackDownloading ? packState.progress : 0.0;
    final errorMsg = packState is CutoutPackError ? packState.message : null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => Navigator.of(context).pop(),
              icon: const Icon(Icons.close_rounded),
              tooltip: 'Close',
            ),
            const Spacer(),
          ],
        ),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.auto_fix_high_rounded, size: 36, color: cs.primary),
              const SizedBox(height: 12),
              Text(
                'On-Device Sticker Cutouts',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'Download the EdgeSAM cutout pack (~38 MB) once to create custom stickers privately on your device.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
              ),
              if (errorMsg != null) ...[
                const SizedBox(height: 10),
                Text(
                  errorMsg,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.error, fontSize: 12),
                ),
              ],
              const SizedBox(height: 16),
              if (isDownloading) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    value: progress > 0 ? progress : null,
                    minHeight: 8,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Downloading… ${(progress * 100).round()}%',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ] else
                FilledButton(
                  onPressed: () {
                    _modelManager.downloadPack().catchError((_) {});
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                  ),
                  child: const Text('Download Cutout Pack (~38 MB)'),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStudio(BuildContext context, ColorScheme cs) {
    final hasCutout = _cutoutUiImage != null;

    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
              ),
              Text(
                'Create Sticker',
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const Spacer(),
              IconButton(
                onPressed: _undoStack.isNotEmpty && !_busyInferring ? _undo : null,
                icon: const HugeIcon(icon: HugeIcons.strokeRoundedUndo, size: 20),
                tooltip: 'Undo',
              ),
              IconButton(
                onPressed: _redoStack.isNotEmpty && !_busyInferring ? _redo : null,
                icon: const HugeIcon(icon: HugeIcons.strokeRoundedRedo, size: 20),
                tooltip: 'Redo',
              ),
              TextButton.icon(
                onPressed: _pickImage,
                icon: const HugeIcon(
                  icon: HugeIcons.strokeRoundedImage01,
                  size: 18,
                ),
                label: Text(_sourceUiImage == null ? 'Pick Photo' : 'Change'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF10131A),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cs.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: _sourceUiImage == null
                    ? InkWell(
                        onTap: _pickImage,
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              HugeIcon(
                                icon: HugeIcons.strokeRoundedImageAdd01,
                                size: 36,
                                color: cs.primary,
                              ),
                              const SizedBox(height: 10),
                              const Text('Tap to pick a photo'),
                            ],
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final size = Size(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          );
                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              Listener(
                                behavior: HitTestBehavior.opaque,
                                onPointerDown: (e) =>
                                    _onCanvasPointerDown(e, size),
                                onPointerMove: (e) =>
                                    _onCanvasPointerMove(e, size),
                                onPointerUp: _onCanvasPointerUp,
                                child: CustomPaint(
                                  painter: _CutoutCanvasPainter(
                                    sourceImage: _sourceUiImage!,
                                    cutoutImage: _cutoutUiImage,
                                    eraseStrokeOrig: _activeEraseStrokeOrig,
                                    displayRectFor: _displayRectForCanvas,
                                  ),
                                ),
                              ),
                              if (_showHint && _points1024.isEmpty)
                                Positioned(
                                  top: 12,
                                  left: 16,
                                  right: 16,
                                  child: IgnorePointer(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black
                                            .withValues(alpha: 0.72),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: const Text(
                                        'Tap on an object to cut it out',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              if (_busyInferring)
                                Container(
                                  color: Colors.black.withValues(alpha: 0.25),
                                  child: const Center(
                                    child: CircularProgressIndicator(),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
              ),
            ),
          ),
          if (_statusMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _statusMessage!,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: 12),
          if (_sourceUiImage != null)
            Wrap(
              alignment: WrapAlignment.center,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed:
                      _points1024.isEmpty && !hasCutout ? null : _resetAll,
                  child: const Text('Reset'),
                ),
                Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.bottomCenter,
                  children: [
                    if (_eraserMenuOpen)
                      Positioned(
                        bottom: 48,
                        child: Material(
                          elevation: 8,
                          borderRadius: BorderRadius.circular(12),
                          color: cs.surfaceContainerHigh,
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: cs.outlineVariant),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _EraserModeChip(
                                  label: 'Free Hand',
                                  selected:
                                      _eraserMode == _EraserMode.freeHand,
                                  onTap: () => setState(() {
                                    _eraserMode = _EraserMode.freeHand;
                                    _activeTool = _EditorTool.eraser;
                                    _eraserMenuOpen = false;
                                  }),
                                ),
                                const SizedBox(width: 6),
                                _EraserModeChip(
                                  label: 'Point Eraser',
                                  selected:
                                      _eraserMode == _EraserMode.pointEraser,
                                  onTap: () => setState(() {
                                    _eraserMode = _EraserMode.pointEraser;
                                    _activeTool = _EditorTool.eraser;
                                    _eraserMenuOpen = false;
                                  }),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    _EraserToolButton(
                      active: _activeTool == _EditorTool.eraser,
                      enabled: hasCutout,
                      label: _eraserMode == _EraserMode.freeHand
                          ? 'Eraser'
                          : 'Point Eraser',
                      onTap: () {
                        setState(() {
                          if (_activeTool == _EditorTool.eraser) {
                            _activeTool = _EditorTool.restoreTap;
                            _eraserMenuOpen = false;
                          } else {
                            _activeTool = _EditorTool.eraser;
                          }
                        });
                      },
                      onModeMenuTap: () {
                        setState(() {
                          _activeTool = _EditorTool.eraser;
                          _eraserMenuOpen = !_eraserMenuOpen;
                        });
                      },
                    ),
                  ],
                ),
                FilledButton(
                  onPressed: hasCutout && !_saving ? _saveSticker : null,
                  child: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Text('Save & Use'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _EraserToolButton extends StatelessWidget {
  const _EraserToolButton({
    required this.active,
    required this.enabled,
    required this.label,
    required this.onTap,
    required this.onModeMenuTap,
  });

  final bool active;
  final bool enabled;
  final String label;
  final VoidCallback onTap;
  final VoidCallback onModeMenuTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = !enabled
        ? cs.onSurface.withValues(alpha: 0.38)
        : (active ? cs.primary : cs.onSurface);
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: active
              ? cs.primary.withValues(alpha: 0.14)
              : cs.surfaceContainer,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: active ? cs.primary : cs.outlineVariant,
          ),
        ),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                HugeIcon(
                  icon: HugeIcons.strokeRoundedEraser,
                  size: 18,
                  color: fg,
                ),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: fg,
                  ),
                ),
              ],
            ),
            Positioned(
              right: -12,
              bottom: -8,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: enabled ? onModeMenuTap : null,
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: CustomPaint(
                    size: const Size(7, 7),
                    painter: _CornerTrianglePainter(color: fg),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CornerTrianglePainter extends CustomPainter {
  const _CornerTrianglePainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _CornerTrianglePainter oldDelegate) =>
      oldDelegate.color != color;
}

class _EraserModeChip extends StatelessWidget {
  const _EraserModeChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: selected ? Colors.white : cs.onSurface,
          ),
        ),
      ),
    );
  }
}

class _CutoutCanvasPainter extends CustomPainter {
  const _CutoutCanvasPainter({
    required this.sourceImage,
    required this.cutoutImage,
    required this.eraseStrokeOrig,
    required this.displayRectFor,
  });

  final ui.Image sourceImage;
  final ui.Image? cutoutImage;
  final List<Offset> eraseStrokeOrig;
  final Rect Function(Size canvasSize, int origW, int origH) displayRectFor;

  @override
  void paint(Canvas canvas, Size size) {
    final srcRect = Rect.fromLTWH(
      0,
      0,
      sourceImage.width.toDouble(),
      sourceImage.height.toDouble(),
    );
    final dstRect = displayRectFor(size, sourceImage.width, sourceImage.height);

    // 1. Original source image underneath in exact BoxFit.contain alignment
    canvas.drawImageRect(sourceImage, srcRect, dstRect, Paint());

    if (cutoutImage != null) {
      // 2. Dimming scrim over rejected background region
      canvas.drawRect(
        dstRect,
        Paint()..color = Colors.black.withValues(alpha: 0.58),
      );
      // 3. Extracted cutout rendered directly on top in exact pixel alignment
      final cutSrc = Rect.fromLTWH(
        0,
        0,
        cutoutImage!.width.toDouble(),
        cutoutImage!.height.toDouble(),
      );
      canvas.drawImageRect(cutoutImage!, cutSrc, dstRect, Paint());
    }

    // 4. Live pink/coral highlighter trail while dragging Free Hand eraser
    if (eraseStrokeOrig.isNotEmpty) {
      final scaleX = dstRect.width / sourceImage.width;
      final scaleY = dstRect.height / sourceImage.height;
      final radiusOrig = math.max(
        10.0,
        math.max(sourceImage.width, sourceImage.height) * 0.022,
      );
      final strokePaint = Paint()
        ..color = const Color(0xFFF43F5E).withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = radiusOrig * 2 * scaleX
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      final path = Path();
      final p0 = eraseStrokeOrig.first;
      path.moveTo(dstRect.left + p0.dx * scaleX, dstRect.top + p0.dy * scaleY);
      for (int i = 1; i < eraseStrokeOrig.length; i++) {
        final p = eraseStrokeOrig[i];
        path.lineTo(dstRect.left + p.dx * scaleX, dstRect.top + p.dy * scaleY);
      }
      if (eraseStrokeOrig.length == 1) {
        canvas.drawCircle(
          Offset(dstRect.left + p0.dx * scaleX, dstRect.top + p0.dy * scaleY),
          radiusOrig * scaleX,
          Paint()..color = const Color(0xFFF43F5E).withValues(alpha: 0.55),
        );
      } else {
        canvas.drawPath(path, strokePaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CutoutCanvasPainter oldDelegate) =>
      oldDelegate.sourceImage != sourceImage ||
      oldDelegate.cutoutImage != cutoutImage ||
      oldDelegate.eraseStrokeOrig != eraseStrokeOrig;
}
