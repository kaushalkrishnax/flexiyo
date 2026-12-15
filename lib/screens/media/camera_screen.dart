import 'dart:async';
import 'dart:io' if (dart.library.html) 'package:flexiyo/core/io_stub.dart';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flexiyo/providers/chat/chat_room_provider.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flexiyo/widgets/confirm_popup.dart';
import 'package:flexiyo/widgets/media/media_gallery_sheet.dart';
import 'package:flexiyo/widgets/media/media_image_bubble.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

class CameraScreen extends ConsumerStatefulWidget {
  const CameraScreen({
    super.key,
    required this.chatId,
    this.initialImage,
    this.otherUsername,
  });

  final String chatId;
  final Uint8List? initialImage;
  final String? otherUsername;

  @override
  ConsumerState<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends ConsumerState<CameraScreen> {
  static const String _lensPrefKey = 'flexiyo_camera_lens_direction';

  CameraController? _controller;
  List<CameraDescription> _cameras = [];
  int _cameraIndex = 0;
  bool _initializing = true;
  bool _capturing = false;
  bool _frontFlashActive = false;
  String? _initError;
  FlashMode _flashMode = FlashMode.off;

  Uint8List? _captured;
  ViewPolicy _policy = ViewPolicy.twice;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    if (widget.initialImage != null) {
      _captured = widget.initialImage;
      _initializing = false;
    } else {
      _initCamera();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _initCamera() async {
    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _initError = 'No camera available';
            _initializing = false;
          });
        }
        return;
      }
      var initialIndex = 0;
      try {
        final prefs = await SharedPreferences.getInstance();
        final savedLens = prefs.getString(_lensPrefKey);
        if (savedLens != null) {
          final matched = _cameras.indexWhere(
            (c) => c.lensDirection.name == savedLens,
          );
          if (matched != -1) initialIndex = matched;
        }
      } catch (_) {}
      await _bindCamera(initialIndex);
    } on CameraException catch (e) {
      if (mounted) {
        setState(() {
          _initError = _isPermissionError(e)
              ? 'Camera access is off'
              : 'Camera unavailable';
          _initializing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _initError = 'Camera unavailable';
          _initializing = false;
        });
      }
    }
  }

  bool _isPermissionError(CameraException e) => const {
        'CameraAccessDenied',
        'CameraAccessDeniedWithoutPrompt',
        'CameraAccessRestricted',
        'cameraPermission',
      }.contains(e.code);

  Future<void> _bindCamera(int index) async {
    await _controller?.dispose();
    final controller = CameraController(
      _cameras[index],
      ResolutionPreset.ultraHigh,
      enableAudio: false,
    );
    await controller.initialize();
    if (_cameras[index].lensDirection == CameraLensDirection.back) {
      try {
        await controller.setFlashMode(_flashMode);
      } catch (_) {}
    }
    if (!mounted) {
      await controller.dispose();
      return;
    }
    setState(() {
      _controller = controller;
      _cameraIndex = index;
      _initializing = false;
    });
  }

  Future<void> _flip() async {
    if (_cameras.length < 2) return;
    final next = (_cameraIndex + 1) % _cameras.length;
    setState(() => _initializing = true);
    try {
      await _bindCamera(next);
      unawaited(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            _lensPrefKey,
            _cameras[next].lensDirection.name,
          );
        } catch (_) {}
      }());
    } catch (_) {
      setState(() => _initializing = false);
    }
  }

  Future<void> _capture() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized || _capturing) {
      return;
    }
    setState(() => _capturing = true);
    final wasFrontCamera = _isFrontCamera;
    final useFrontScreenFlash = wasFrontCamera && _flashMode != FlashMode.off;
    try {
      if (useFrontScreenFlash) {
        setState(() => _frontFlashActive = true);
        await Future<void>.delayed(const Duration(milliseconds: 140));
      } else {
        try {
          await controller.setFlashMode(_flashMode);
        } catch (_) {}
      }
      unawaited(controller.pausePreview().catchError((_) {}));
      final shot = await controller.takePicture();
      if (mounted && _frontFlashActive) {
        setState(() => _frontFlashActive = false);
      }
      var bytes = await shot.readAsBytes();
      unawaited(() async {
        try {
          await File(shot.path).delete();
        } catch (_) {}
      }());
      // Flip front camera stills horizontally to match the mirrored live preview.
      if (wasFrontCamera && bytes.isNotEmpty) {
        bytes = await compute(_mirrorFrontCapture, bytes);
      }
      if (mounted) {
        setState(() {
          _captured = bytes;
          _capturing = false;
          _frontFlashActive = false;
        });
      }
    } catch (_) {
      unawaited(controller.resumePreview().catchError((_) {}));
      if (mounted) {
        setState(() {
          _capturing = false;
          _frontFlashActive = false;
        });
      }
    }
  }

  Future<void> _pickFromGallery() async {
    final result = await showMediaGallerySheet(
      context,
      pickDirectForEdit: true,
    );
    if (result != null && mounted) {
      setState(() => _captured = result.bytes);
    }
  }

  bool get _hasFlash => _controller != null && _cameras.isNotEmpty;

  bool get _isFrontCamera =>
      _cameras.isNotEmpty &&
      _cameras[_cameraIndex].lensDirection == CameraLensDirection.front;

  // Match CameraPreview aspect ratio with FittedBox cover to avoid stretching.
  Widget _buildLivePreview(CameraController controller) {
    final value = controller.value;
    final isPortrait =
        MediaQuery.orientationOf(context) == Orientation.portrait;
    final displayAspect =
        isPortrait ? 1 / value.aspectRatio : value.aspectRatio;
    return ClipRect(
      child: SizedBox.expand(
        child: FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: 1000 * displayAspect,
            height: 1000,
            child: CameraPreview(controller),
          ),
        ),
      ),
    );
  }

  List<List<dynamic>> get _flashIcon => switch (_flashMode) {
        FlashMode.off => HugeIcons.strokeRoundedFlashOff,
        FlashMode.auto => HugeIcons.strokeRoundedFlash,
        _ => HugeIcons.strokeRoundedFlash,
      };

  Future<void> _cycleFlash() async {
    final next = _isFrontCamera
        ? (_flashMode == FlashMode.off ? FlashMode.always : FlashMode.off)
        : switch (_flashMode) {
            FlashMode.off => FlashMode.always,
            FlashMode.always => FlashMode.auto,
            _ => FlashMode.off,
          };
    setState(() => _flashMode = next);
    if (!_isFrontCamera) {
      try {
        await _controller?.setFlashMode(next);
      } catch (_) {}
    }
  }

  void _showEffectsNotice() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Effects are coming soon'),
        duration: Duration(milliseconds: 900),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _handleBack() async {
    if (_captured == null) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await _showDiscardDialog();
    if (discard && mounted) {
      if (widget.initialImage != null) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => _captured = null);
      unawaited(_controller?.resumePreview().catchError((_) {}));
    }
  }

  Future<bool> _showDiscardDialog() {
    return ConfirmPopup.show(
      context,
      title: 'Discard photo?',
      message: 'If you go back now, you will lose your photo.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
    );
  }

  Future<void> _showPolicyPopup() async {
    final picked = await showDialog<ViewPolicy>(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF2A2D34),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        // Hug the chip that opens it (bottom left, just above the control row) instead of floating up in the middle of the screen.
        insetPadding: EdgeInsets.only(
          left: 16,
          right: 90,
          bottom: MediaQuery.paddingOf(context).bottom + 64,
        ),
        alignment: Alignment.bottomLeft,
        // Fit the popup to its content instead of stretching it across the screen (the dialog default enforces a 280px minimum width).
        constraints: const BoxConstraints(maxWidth: 240),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 14, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(right: 20),
                child: Text(
                  'Set how many times this photo can be viewed.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final option in ViewPolicy.values)
                _PolicyOption(
                  policy: option,
                  selected: _policy == option,
                  onTap: () => Navigator.of(ctx).pop(option),
                ),
            ],
          ),
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _policy = picked);
    }
  }

  Future<void> _send() async {
    final bytes = _captured;
    if (bytes == null || _sending) return;
    setState(() => _sending = true);
    try {
      final service = ref.read(mediaServiceProvider);
      final mediaRef = await service.encryptAndUpload(
        bytes: bytes,
        chatId: widget.chatId,
        kind: MediaKind.image,
        policy: _policy,
      );
      await ref
          .read(chatProvider(widget.chatId).notifier)
          .sendMessage(mediaRef.toEnvelopeString());
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _sending = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not send photo: $e')),
        );
      }
    }
  }

  String get _otherUsername {
    return widget.otherUsername ??
        ref
            .read(chatProvider(widget.chatId))
            .chat
            ?.otherUsername ??
        '';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOut,
              child: _captured != null
                  ? KeyedSubtree(
                      key: const ValueKey('review'),
                      child: _buildReview(),
                    )
                  : KeyedSubtree(
                      key: const ValueKey('capture'),
                      child: _buildCapture(),
                    ),
            ),
            if (_frontFlashActive)
              const Positioned.fill(
                child: IgnorePointer(
                  child: ColoredBox(color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCapture() {
    final controller = _controller;
    final previewReady =
        controller != null && controller.value.isInitialized && !_initializing;

    return Column(
      children: [
        SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 6, 8, 10),
            child: Row(
              children: [
                IconButton(
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const HugeIcon(
                    icon: HugeIcons.strokeRoundedCancel01,
                    color: Colors.white,
                    size: 32,
                  ),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      _otherUsername.isEmpty
                          ? 'Camera'
                          : 'Message $_otherUsername',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (_hasFlash)
                  IconButton(
                    onPressed: _cycleFlash,
                    tooltip: 'Flash',
                    icon: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        HugeIcon(
                          icon: _flashIcon,
                          color: _flashMode == FlashMode.always
                              ? Colors.amber
                              : Colors.white,
                          size: 24,
                        ),
                        if (_flashMode == FlashMode.auto)
                          const Positioned(
                            right: -3,
                            bottom: -2,
                            child: Text(
                              'A',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                      ],
                    ),
                  )
                else
                  const SizedBox(width: 48),
              ],
            ),
          ),
        ),
        Expanded(
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (previewReady)
                _buildLivePreview(controller)
              else if (_initializing)
                const Center(
                  child: FlexiyoSpinner(size: 28, color: Colors.white54),
                )
              else
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const HugeIcon(
                        icon: HugeIcons.strokeRoundedCameraOff01,
                        color: Colors.white38,
                        size: 42,
                      ),
                      const SizedBox(height: 10),
                      Text(
                        _initError ?? 'Camera unavailable',
                        style: const TextStyle(
                            color: Colors.white54, fontSize: 13.5),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: _EffectsChip(onTap: _showEffectsNotice),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    _BottomSquareButton(
                      onTap: _pickFromGallery,
                      child: const HugeIcon(
                        icon: HugeIcons.strokeRoundedImage01,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: _capture,
                      child: Container(
                        width: 78,
                        height: 78,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 4),
                        ),
                        padding: const EdgeInsets.all(6),
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                    const Spacer(),
                    _BottomSquareButton(
                      onTap: _cameras.length > 1 && !_capturing ? _flip : null,
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedRefresh03,
                        color:
                            _cameras.length > 1 ? Colors.white : Colors.white30,
                        size: 28,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildReview() {
    return Stack(
      children: [
        Positioned.fill(
          child: Container(
            color: Colors.black,
            alignment: Alignment.center,
            child: Image.memory(_captured!, fit: BoxFit.contain),
          ),
        ),
        SafeArea(
          child: Padding(
            // Clear gap between the status bar and the back button so the header doesn't hug the top edge of the screen.
            padding: const EdgeInsets.fromLTRB(12, 24, 12, 12),
            child: Align(
              alignment: Alignment.topLeft,
              child: Material(
                color: Colors.black.withValues(alpha: 0.35),
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _handleBack,
                  child: const SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedChevronLeft,
                        color: Colors.white,
                        size: 26,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(
                children: [
                  ViewPolicyChip(
                    policy: _policy,
                    dark: true,
                    onTap: _showPolicyPopup,
                  ),
                  const Spacer(),
                  _SendPill(
                    username: _otherUsername,
                    sending: _sending,
                    onTap: _send,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _BottomSquareButton extends StatelessWidget {
  const _BottomSquareButton({required this.child, this.onTap});

  final Widget child;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white12,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: SizedBox(width: 48, height: 48, child: Center(child: child)),
      ),
    );
  }
}

class _EffectsChip extends StatelessWidget {
  const _EffectsChip({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white12,
          borderRadius: BorderRadius.circular(16),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            HugeIcon(
              icon: HugeIcons.strokeRoundedSparkles,
              color: Colors.white,
              size: 15,
            ),
            SizedBox(width: 6),
            Text(
              'Effects',
              style: TextStyle(
                color: Colors.white,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SendPill extends StatelessWidget {
  const _SendPill({
    required this.username,
    required this.sending,
    required this.onTap,
  });

  final String username;
  final bool sending;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(26),
      child: InkWell(
        borderRadius: BorderRadius.circular(26),
        onTap: sending ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 6, 16, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              UserAvatar(username: username, radius: 15),
              const SizedBox(width: 9),
              if (sending)
                const FlexiyoSpinner(
                  size: 18,
                  strokeWidth: 2.2,
                  color: Colors.black87,
                )
              else
                const Text(
                  'Send',
                  style: TextStyle(
                    color: Colors.black,
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PolicyOption extends StatelessWidget {
  const _PolicyOption({
    required this.policy,
    required this.selected,
    required this.onTap,
  });

  final ViewPolicy policy;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 11),
        child: Row(
          children: [
            ViewPolicyGlyph(policy: policy, size: 26),
            const SizedBox(width: 13),
            Expanded(
              child: Text(
                policy.label,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            if (selected)
              const HugeIcon(
                icon: HugeIcons.strokeRoundedCheck,
                color: Colors.white,
                size: 18,
              ),
          ],
        ),
      ),
    );
  }
}

// Mirrors a front camera capture horizontally so the saved photo matches the mirrored live preview the user framed. Runs in a background isolate; returns the original bytes if the image cannot be processed.
Uint8List _mirrorFrontCapture(Uint8List jpegBytes) {
  try {
    final decoded = img.decodeImage(jpegBytes);
    if (decoded == null) return jpegBytes;
    // Apply any EXIF rotation first so the flip matches the displayed image.
    final upright = img.bakeOrientation(decoded);
    return Uint8List.fromList(
      img.encodeJpg(img.flipHorizontal(upright), quality: 90),
    );
  } catch (_) {
    return jpegBytes;
  }
}
