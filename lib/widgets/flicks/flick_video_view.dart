import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:video_player/video_player.dart';

/// Auto-playing, looping, square-cropped video widget for Flick preview/viewing.
class FlickVideoView extends StatefulWidget {
  const FlickVideoView({
    super.key,
    required this.filePath,
    this.mirror = false,
    this.muted = false,
    this.onDurationKnown,
  });

  final String filePath;
  final bool mirror;
  final bool muted;
  final ValueChanged<Duration>? onDurationKnown;

  @override
  State<FlickVideoView> createState() => _FlickVideoViewState();
}

class _FlickVideoViewState extends State<FlickVideoView> {
  VideoPlayerController? _controller;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_initController());
  }

  @override
  void didUpdateWidget(covariant FlickVideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) {
      _disposeController();
      unawaited(_initController());
    } else if (oldWidget.muted != widget.muted) {
      _controller?.setVolume(widget.muted ? 0.0 : 1.0);
    }
  }

  Future<void> _initController() async {
    final controller = VideoPlayerController.file(File(widget.filePath));
    _controller = controller;
    try {
      await controller.initialize();
      if (!mounted || _controller != controller) {
        await controller.dispose();
        return;
      }
      await controller.setLooping(true);
      await controller.setVolume(widget.muted ? 0.0 : 1.0);
      await controller.play();
      final duration = controller.value.duration;
      if (duration > Duration.zero) {
        widget.onDurationKnown?.call(duration);
      }
      setState(() => _failed = false);
    } catch (_) {
      if (mounted && _controller == controller) {
        setState(() => _failed = true);
      }
    }
  }

  void _disposeController() {
    final prev = _controller;
    _controller = null;
    if (prev != null) {
      unawaited(prev.dispose());
    }
  }

  @override
  void dispose() {
    _disposeController();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    if (_failed) {
      return const ColoredBox(
        color: Color(0xFF141820),
        child: Center(
          child: Icon(Icons.videocam_off_outlined, color: Colors.white54),
        ),
      );
    }
    if (controller == null || !controller.value.isInitialized) {
      return const ColoredBox(
        color: Color(0xFF141820),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
      );
    }
    final video = FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: controller.value.size.width,
        height: controller.value.size.height,
        child: VideoPlayer(controller),
      ),
    );
    return ClipRect(
      child: SizedBox.expand(
        child:
            widget.mirror ? Transform.flip(flipX: true, child: video) : video,
      ),
    );
  }
}
