import 'dart:math' as math;
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

class ImageCropperDialog extends StatefulWidget {
  const ImageCropperDialog({
    super.key,
    required this.imageBytes,
    required this.aspectRatio,
    required this.title,
    this.maxOutputWidth = 1024,
  });

  final Uint8List imageBytes;
  final double aspectRatio;
  final String title;
  final int maxOutputWidth;

  static Future<Uint8List?> show(
    BuildContext context, {
    required Uint8List imageBytes,
    required double aspectRatio,
    required String title,
    int maxOutputWidth = 1024,
  }) {
    return showDialog<Uint8List>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ImageCropperDialog(
        imageBytes: imageBytes,
        aspectRatio: aspectRatio,
        title: title,
        maxOutputWidth: maxOutputWidth,
      ),
    );
  }

  @override
  State<ImageCropperDialog> createState() => _ImageCropperDialogState();
}

class _ImageCropperDialogState extends State<ImageCropperDialog> {
  final TransformationController _transformController =
      TransformationController();
  img.Image? _decoded;
  bool _processing = false;
  Size _viewportSize = Size.zero;

  @override
  void initState() {
    super.initState();
    _decoded = img.decodeImage(widget.imageBytes);
  }

  @override
  void dispose() {
    _transformController.dispose();
    super.dispose();
  }

  Future<void> _confirmCrop() async {
    final source = _decoded;
    if (source == null || _processing || _viewportSize == Size.zero) return;
    setState(() => _processing = true);

    try {
      final matrix = _transformController.value;
      final scale = matrix.getMaxScaleOnAxis();
      final translation = matrix.getTranslation();

      final fitScale = math.min(
        _viewportSize.width / source.width,
        _viewportSize.height / source.height,
      );
      final displayedWidth = source.width * fitScale;
      final displayedHeight = source.height * fitScale;
      final offsetX = (_viewportSize.width - displayedWidth) / 2;
      final offsetY = (_viewportSize.height - displayedHeight) / 2;

      final cropLeft = ((-translation.x / scale) - offsetX) / fitScale;
      final cropTop = ((-translation.y / scale) - offsetY) / fitScale;
      final cropWidth = (_viewportSize.width / scale) / fitScale;
      final cropHeight = (_viewportSize.height / scale) / fitScale;

      final x = cropLeft.round().clamp(0, source.width - 1);
      final y = cropTop.round().clamp(0, source.height - 1);
      final w = cropWidth.round().clamp(1, source.width - x);
      final h = cropHeight.round().clamp(1, source.height - y);

      var cropped = img.copyCrop(source, x: x, y: y, width: w, height: h);
      if (cropped.width > widget.maxOutputWidth) {
        final targetHeight =
            (widget.maxOutputWidth / widget.aspectRatio).round().clamp(1, 2048);
        cropped = img.copyResize(
          cropped,
          width: widget.maxOutputWidth,
          height: targetHeight,
          interpolation: img.Interpolation.linear,
        );
      }

      final webpBytes = img.encodeWebP(cropped, lossless: false, quality: 80);
      if (!mounted) return;
      Navigator.of(context).pop(webpBytes);
    } catch (_) {
      if (!mounted) return;
      setState(() => _processing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not process image')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final source = _decoded;
    return AlertDialog(
      backgroundColor: cs.surfaceContainerHigh,
      title: Text(widget.title, style: TextStyle(color: cs.onSurface)),
      content: source == null
          ? Text(
              'Unsupported image format.',
              style: TextStyle(color: cs.onSurfaceVariant),
            )
          : SizedBox(
              width: 340,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AspectRatio(
                    aspectRatio: widget.aspectRatio,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        _viewportSize = constraints.biggest;
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            color: cs.surfaceContainerHighest,
                            child: InteractiveViewer(
                              transformationController: _transformController,
                              minScale: 1.0,
                              maxScale: 4.0,
                              boundaryMargin: const EdgeInsets.all(80),
                              child: Image.memory(
                                widget.imageBytes,
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Pinch or drag to adjust crop',
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: cs.onSurfaceVariant),
                  ),
                ],
              ),
            ),
      actions: [
        TextButton(
          onPressed: _processing ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _processing || source == null ? null : _confirmCrop,
          child: _processing
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Apply'),
        ),
      ],
    );
  }
}
