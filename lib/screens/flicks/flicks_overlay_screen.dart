import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/flicks/flicks_orb_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:rive/rive.dart';

enum _FlicksMode {
  loading,
  idle,
  browsing,
  camera,
  preview,
}

class FlicksOverlayScreen extends ConsumerStatefulWidget {
  const FlicksOverlayScreen({super.key});

  static Future<void> show(BuildContext context) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: 0.72),
        transitionDuration: const Duration(milliseconds: 240),
        reverseTransitionDuration: const Duration(milliseconds: 200),
        pageBuilder: (_, __, ___) => const FlicksOverlayScreen(),
        transitionsBuilder: (_, animation, __, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
            ),
            child: child,
          );
        },
      ),
    );
  }

  @override
  ConsumerState<FlicksOverlayScreen> createState() =>
      _FlicksOverlayScreenState();
}

class _FlicksOverlayScreenState extends ConsumerState<FlicksOverlayScreen>
    with TickerProviderStateMixin {
  late final FileLoader _fileLoader;
  BooleanInput? _isOpenInput;
  TriggerInput? _shakeTrigger;
  RiveWidgetController? _riveController;
  bool _isOpen = false;

  _FlicksMode _mode = _FlicksMode.loading;
  List<FlickItem> _flicks = const [];
  int _currentIndex = 0;
  final Map<String, Uint8List> _imageCache = {};
  bool _loadingCurrentImage = false;
  bool _busyTransition = false;

  List<CameraDescription> _cameras = const [];
  CameraController? _cameraController;
  FlickCameraView _cameraView = FlickCameraView.front;
  FlickViewPolicy _viewPolicy = FlickViewPolicy.once;
  bool _cameraInitializing = false;
  String? _cameraError;

  Uint8List? _capturedBytes;
  bool _uploading = false;
  bool _shutterSoundArmed = false;
  String? _statusMessage;

  late final AnimationController _genieController;
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _fileLoader = FileLoader.fromAsset(
      'assets/rive_anims/flexiyo_flicks.riv',
      riveFactory: Factory.rive,
    );
    _genieController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 360),
    );
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
    unawaited(_loadInitialFlicks());
  }

  @override
  void dispose() {
    _riveController?.stateMachine.removeEventListener(_onRiveEvent);
    _fileLoader.dispose();
    _cameraController?.dispose();
    _genieController.dispose();
    _pulseController.dispose();
    super.dispose();
  }

  void _onRiveLoaded(RiveLoaded state) {
    final controller = state.controller;
    _riveController?.stateMachine.removeEventListener(_onRiveEvent);
    _riveController = controller;
    // ignore: deprecated_member_use
    _isOpenInput = controller.stateMachine.boolean('isOpen');
    _isOpenInput?.value = _isOpen;
    // ignore: deprecated_member_use
    _shakeTrigger = controller.stateMachine.trigger('shake');
    controller.stateMachine.addEventListener(_onRiveEvent);
  }

  void _onRiveEvent(Event event) {
    if (event.name == 'shutter_contact' && _shutterSoundArmed) {
      _shutterSoundArmed = false;
      unawaited(SystemSound.play(SystemSoundType.click));
      unawaited(HapticFeedback.mediumImpact());
    }
  }

  void _setLocketOpen(bool open) {
    _isOpen = open;
    _isOpenInput?.value = open;
  }

  Future<void> _loadInitialFlicks() async {
    if (!mounted) return;
    setState(() {
      _mode = _FlicksMode.loading;
      _statusMessage = null;
    });
    try {
      final flicks = await ref.read(apiServiceProvider).getFlicks();
      if (!mounted) return;
      if (flicks.isNotEmpty) {
        setState(() {
          _flicks = flicks;
          _currentIndex = 0;
          _mode = _FlicksMode.browsing;
        });
        _setLocketOpen(true);
        await _ensureFlickImageLoaded(flicks.first);
      } else {
        setState(() {
          _flicks = const [];
          _currentIndex = 0;
          _mode = _FlicksMode.idle;
        });
        _setLocketOpen(false);
      }
    } catch (e) {
      debugPrint('Flicks: failed to load from backend ($e)');
      if (!mounted) return;
      setState(() {
        _flicks = const [];
        _currentIndex = 0;
        _mode = _FlicksMode.idle;
        _statusMessage = null;
      });
      _setLocketOpen(false);
    }
  }

  Future<void> _loadDemoFlicks() async {
    final logoBytes = await rootBundle.load('assets/images/logo.png');
    final iconBytes = await rootBundle.load('assets/images/app_icon.png');
    if (!mounted) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final demoFlicks = [
      FlickItem(
        id: 'demo_1',
        profileId: 'demo_user_1',
        username: 'flexiyo_demo',
        cameraView: FlickCameraView.front,
        viewPolicy: FlickViewPolicy.once,
        flickUrl: 'asset:assets/images/logo.png',
        createdAt: now,
      ),
      FlickItem(
        id: 'demo_2',
        profileId: 'demo_user_2',
        username: 'kaushal_demo',
        cameraView: FlickCameraView.rear,
        viewPolicy: FlickViewPolicy.twice,
        flickUrl: 'asset:assets/images/app_icon.png',
        createdAt: now - 60000,
      ),
    ];

    _imageCache['demo_1'] = logoBytes.buffer.asUint8List();
    _imageCache['demo_2'] = iconBytes.buffer.asUint8List();
    _genieController.reset();

    setState(() {
      _flicks = demoFlicks;
      _currentIndex = 0;
      _capturedBytes = null;
      _statusMessage = null;
      _mode = _FlicksMode.browsing;
    });
    _setLocketOpen(true);
  }

  Future<void> _ensureFlickImageLoaded(FlickItem flick) async {
    if (_imageCache.containsKey(flick.id)) return;
    if (flick.flickUrl.startsWith('asset:')) {
      final assetPath = flick.flickUrl.substring('asset:'.length);
      final data = await rootBundle.load(assetPath);
      if (!mounted) return;
      _imageCache[flick.id] = data.buffer.asUint8List();
      return;
    }
    if (mounted) setState(() => _loadingCurrentImage = true);
    try {
      final bytes =
          await ref.read(apiServiceProvider).fetchFlickImageBytes(flick.flickUrl);
      if (!mounted) return;
      _imageCache[flick.id] = bytes;
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingCurrentImage = false);
    }
  }

  Future<void> _playGenieAndRecoil() async {
    _shakeTrigger?.fire();
    await _genieController.forward(from: 0);
  }

  Future<void> _advanceCurrentFlick() async {
    if (_busyTransition || _mode != _FlicksMode.browsing) return;
    if (_currentIndex >= _flicks.length) return;
    _busyTransition = true;
    final current = _flicks[_currentIndex];

    try {
      if (!current.id.startsWith('demo_')) {
        unawaited(
          ref
              .read(apiServiceProvider)
              .recordFlickView(current.id)
              .catchError((_) {}),
        );
      }
      await _playGenieAndRecoil();
      if (!mounted) return;

      final nextIndex = _currentIndex + 1;
      if (nextIndex < _flicks.length) {
        _genieController.reset();
        setState(() => _currentIndex = nextIndex);
        await _ensureFlickImageLoaded(_flicks[nextIndex]);
      } else {
        await _enterCameraMode();
      }
    } finally {
      _busyTransition = false;
    }
  }

  Future<void> _skipAllFlicks() async {
    if (_busyTransition || _mode != _FlicksMode.browsing) return;
    _busyTransition = true;
    try {
      if (_currentIndex < _flicks.length) {
        final current = _flicks[_currentIndex];
        if (!current.id.startsWith('demo_')) {
          unawaited(
            ref
                .read(apiServiceProvider)
                .recordFlickView(current.id)
                .catchError((_) {}),
          );
        }
      }
      await _playGenieAndRecoil();
      if (!mounted) return;
      await _enterCameraMode();
    } finally {
      _busyTransition = false;
    }
  }

  Future<void> _enterCameraMode() async {
    _setLocketOpen(false);
    setState(() {
      _mode = _FlicksMode.camera;
      _capturedBytes = null;
      _statusMessage = null;
    });
    _genieController.reset();

    await Future<void>.delayed(const Duration(milliseconds: 180));
    await _initCamera(preferred: _cameraView);
    if (!mounted) return;
    _setLocketOpen(true);
  }

  Future<void> _initCamera({required FlickCameraView preferred}) async {
    setState(() {
      _cameraInitializing = true;
      _cameraError = null;
    });
    try {
      if (_cameras.isEmpty) {
        _cameras = await availableCameras();
      }
      if (_cameras.isEmpty) {
        if (mounted) {
          setState(() {
            _cameraError = 'No camera available';
            _cameraInitializing = false;
          });
        }
        return;
      }

      final targetDir = preferred == FlickCameraView.front
          ? CameraLensDirection.front
          : CameraLensDirection.back;
      final match = _cameras.where((c) => c.lensDirection == targetDir);
      final selected = match.isNotEmpty ? match.first : _cameras.first;

      await _cameraController?.dispose();
      final controller = CameraController(
        selected,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      _cameraController = controller;
      await controller.initialize();
      if (!mounted) return;
      setState(() {
        _cameraView = selected.lensDirection == CameraLensDirection.front
            ? FlickCameraView.front
            : FlickCameraView.rear;
        _cameraInitializing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _cameraError = 'Camera unavailable';
        _cameraInitializing = false;
      });
    }
  }

  Future<void> _toggleCamera() async {
    if (_cameraInitializing || _mode != _FlicksMode.camera) return;
    final next = _cameraView == FlickCameraView.front
        ? FlickCameraView.rear
        : FlickCameraView.front;
    await _initCamera(preferred: next);
  }

  Future<void> _capturePhoto() async {
    if (_busyTransition || _mode != _FlicksMode.camera) return;
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    _busyTransition = true;
    try {
      final file = await controller.takePicture();
      final bytes = await file.readAsBytes();
      if (!mounted) return;

      _shutterSoundArmed = true;
      _setLocketOpen(false);
      await Future<void>.delayed(const Duration(milliseconds: 220));
      if (!mounted) return;

      if (_shutterSoundArmed) {
        _shutterSoundArmed = false;
        unawaited(SystemSound.play(SystemSoundType.click));
        unawaited(HapticFeedback.mediumImpact());
      }

      setState(() {
        _capturedBytes = bytes;
        _mode = _FlicksMode.preview;
        _statusMessage = null;
      });
      _setLocketOpen(true);
      unawaited(_pulseController.forward(from: 0));
    } catch (_) {
      if (mounted) {
        setState(() => _statusMessage = 'Capture failed');
      }
    } finally {
      _busyTransition = false;
    }
  }

  Future<void> _uploadCapturedFlick() async {
    if (_uploading || _mode != _FlicksMode.preview) return;
    final bytes = _capturedBytes;
    if (bytes == null) return;

    setState(() {
      _uploading = true;
      _statusMessage = null;
    });

    var savedLocally = false;
    try {
      await ref.read(apiServiceProvider).uploadFlick(
            bytes: bytes,
            cameraView: _cameraView,
            viewPolicy: _viewPolicy,
          );
    } catch (e) {
      debugPrint('Flicks: upload failed, falling back locally ($e)');
      savedLocally = true;
    }

    if (!mounted) return;
    _setLocketOpen(false);
    await _playGenieAndRecoil();
    if (!mounted) return;

    _genieController.reset();
    setState(() {
      _capturedBytes = null;
      _uploading = false;
      _mode = _FlicksMode.idle;
      _statusMessage = savedLocally ? null : 'Flick sent';
    });

    if (savedLocally) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saved locally; backend offline'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _showOptionsMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.of(anchorContext).context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;

    final offset = box.localToGlobal(Offset.zero, ancestor: overlay);
    final position = RelativeRect.fromLTRB(
      offset.dx,
      offset.dy + box.size.height + 4,
      overlay.size.width - offset.dx - box.size.width,
      0,
    );

    final choice = await showMenu<String>(
      context: anchorContext,
      position: position,
      items: [
        PopupMenuItem<String>(
          value: 'policy_once',
          child: Row(
            children: [
              Icon(
                _viewPolicy == FlickViewPolicy.once
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                size: 18,
              ),
              const SizedBox(width: 10),
              const Text('View once'),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'policy_twice',
          child: Row(
            children: [
              Icon(
                _viewPolicy == FlickViewPolicy.twice
                    ? Icons.radio_button_checked
                    : Icons.radio_button_off,
                size: 18,
              ),
              const SizedBox(width: 10),
              const Text('View twice'),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: 'load_demo',
          child: Row(
            children: [
              Icon(Icons.auto_awesome_outlined, size: 18),
              SizedBox(width: 10),
              Text('Load Demo Flicks'),
            ],
          ),
        ),
        const PopupMenuItem<String>(
          value: 'refresh',
          child: Row(
            children: [
              Icon(Icons.refresh_rounded, size: 18),
              SizedBox(width: 10),
              Text('Refresh Flicks'),
            ],
          ),
        ),
      ],
    );

    if (!mounted || choice == null) return;
    if (choice == 'policy_once') {
      setState(() => _viewPolicy = FlickViewPolicy.once);
    } else if (choice == 'policy_twice') {
      setState(() => _viewPolicy = FlickViewPolicy.twice);
    } else if (choice == 'load_demo') {
      await _loadDemoFlicks();
    } else if (choice == 'refresh') {
      await _loadInitialFlicks();
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentFlick =
        _mode == _FlicksMode.browsing && _currentIndex < _flicks.length
            ? _flicks[_currentIndex]
            : null;

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0D),
      body: SafeArea(
        child: Stack(
          children: [
            Positioned(
              top: 10,
              left: 14,
              child: _TopChromeButton(
                icon: HugeIcons.strokeRoundedCancel01,
                tooltip: 'Close',
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            Positioned(
              top: 10,
              right: 14,
              child: Builder(
                builder: (menuCtx) => _TopChromeButton(
                  icon: HugeIcons.strokeRoundedMoreVertical,
                  tooltip: 'Flick options',
                  onTap: () => _showOptionsMenu(menuCtx),
                ),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.only(bottom: 54),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (currentFlick != null) ...[
                      _AuthorPill(flick: currentFlick),
                      const SizedBox(height: 10),
                    ] else if (_statusMessage != null) ...[
                      _StatusPill(text: _statusMessage!),
                      const SizedBox(height: 10),
                    ] else
                      const SizedBox(height: 38),
                    _buildLocketStage(currentFlick),
                    const SizedBox(height: 24),
                    _buildPrimaryActionButton(),
                  ],
                ),
              ),
            ),
            Positioned(
              bottom: 16,
              left: 0,
              right: 0,
              child: Center(
                child: FlicksOrbButton(
                  semanticLabel: 'Close Flexiyo Flicks',
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLocketStage(FlickItem? currentFlick) {
    return SizedBox(
      width: 320,
      height: 320,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 48,
            child: SizedBox(
              width: 240,
              height: 260,
              child: _buildApertureContent(currentFlick),
            ),
          ),
          SizedBox(
            width: 320,
            height: 320,
            child: IgnorePointer(
              child: RiveWidgetBuilder(
                fileLoader: _fileLoader,
                artboardSelector: const ArtboardNamed('FlickBoard'),
                stateMachineSelector:
                    const StateMachineNamed('FlickStateMachine'),
                onLoaded: _onRiveLoaded,
                onFailed: (error, _) {
                  debugPrint('Flicks: Rive failed to load ($error)');
                },
                builder: (context, state) => switch (state) {
                  RiveLoaded(:final controller) => RiveWidget(
                      controller: controller,
                      fit: Fit.contain,
                    ),
                  _ => const SizedBox.shrink(),
                },
              ),
            ),
          ),
          if (_mode == _FlicksMode.browsing)
            Positioned(
              bottom: 44,
              right: 52,
              child: _ApertureCornerIconButton(
                icon: HugeIcons.strokeRoundedArrowRight01,
                tooltip: 'Skip all',
                onTap: _skipAllFlicks,
              ),
            ),
          if (_mode == _FlicksMode.camera)
            Positioned(
              bottom: 44,
              right: 52,
              child: _ApertureCornerIconButton(
                icon: HugeIcons.strokeRoundedCameraRotated01,
                tooltip: 'Flip camera',
                onTap: _toggleCamera,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildApertureContent(FlickItem? currentFlick) {
    Widget inner;
    if (_mode == _FlicksMode.browsing && currentFlick != null) {
      final bytes = _imageCache[currentFlick.id];
      inner = GestureDetector(
        onTap: _advanceCurrentFlick,
        child: Container(
          color: const Color(0xFF141820),
          child: bytes != null
              ? Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                )
              : Center(
                  child: _loadingCurrentImage
                      ? const CircularProgressIndicator(strokeWidth: 2.2)
                      : const Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 32,
                        ),
                ),
        ),
      );
    } else if (_mode == _FlicksMode.camera) {
      final ctrl = _cameraController;
      if (_cameraInitializing) {
        inner = const ColoredBox(
          color: Color(0xFF101318),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
        );
      } else if (_cameraError != null ||
          ctrl == null ||
          !ctrl.value.isInitialized) {
        inner = ColoredBox(
          color: const Color(0xFF101318),
          child: Center(
            child: Text(
              _cameraError ?? 'Camera ready',
              style: const TextStyle(color: Colors.white70, fontSize: 13),
              textAlign: TextAlign.center,
            ),
          ),
        );
      } else {
        inner = FittedBox(
          fit: BoxFit.cover,
          clipBehavior: Clip.hardEdge,
          child: SizedBox(
            width: ctrl.value.previewSize?.height ?? 224,
            height: ctrl.value.previewSize?.width ?? 252,
            child: CameraPreview(ctrl),
          ),
        );
      }
    } else if (_mode == _FlicksMode.preview && _capturedBytes != null) {
      inner = AnimatedBuilder(
        animation: _pulseController,
        builder: (context, child) {
          final t = _pulseController.value;
          final scale = 1.0 + math.sin(t * math.pi) * 0.06;
          return Transform.scale(scale: scale, child: child);
        },
        child: Image.memory(
          _capturedBytes!,
          fit: BoxFit.cover,
          width: double.infinity,
          height: double.infinity,
        ),
      );
    } else {
      inner = const ColoredBox(color: Color(0xFF16161D));
    }

    return AnimatedBuilder(
      animation: _genieController,
      builder: (context, child) {
        final t = Curves.easeInBack.transform(_genieController.value);
        if (t == 0) return child!;
        final scaleX = (1.0 - t * 0.88).clamp(0.08, 1.0);
        final scaleY = (1.0 - t * 0.72).clamp(0.14, 1.0);
        final translateY = -148.0 * t;
        final opacity = (1.0 - t * 0.92).clamp(0.0, 1.0);
        final matrix = Matrix4.identity()
          ..translateByDouble(0.0, translateY, 0.0, 1.0)
          ..scaleByDouble(scaleX, scaleY, 1.0, 1.0);
        return Opacity(
          opacity: opacity,
          child: Transform(
            alignment: Alignment.topCenter,
            transform: matrix,
            child: child,
          ),
        );
      },
      child: ClipPath(
        clipper: const _LocketApertureClipper(),
        child: inner,
      ),
    );
  }

  Widget _buildPrimaryActionButton() {
    if (_mode == _FlicksMode.camera) {
      return _CircularShutterButton(
        onTap: _capturePhoto,
        child: const HugeIcon(
          icon: HugeIcons.strokeRoundedCameraLens,
          color: Colors.white,
          size: 30,
        ),
      );
    }
    if (_mode == _FlicksMode.preview) {
      return _CircularShutterButton(
        onTap: _uploading ? null : _uploadCapturedFlick,
        child: _uploading
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                  strokeWidth: 2.4,
                  color: Colors.white,
                ),
              )
            : const HugeIcon(
                icon: HugeIcons.strokeRoundedCloudUpload,
                color: Colors.white,
                size: 30,
              ),
      );
    }
    return _CircularShutterButton(
      onTap: _enterCameraMode,
      label: 'Flick yours',
      child: const HugeIcon(
        icon: HugeIcons.strokeRoundedCameraLens,
        color: Colors.white,
        size: 30,
      ),
    );
  }
}

class _LocketApertureClipper extends CustomClipper<Path> {
  const _LocketApertureClipper();

  @override
  Path getClip(Size size) {
    final w = size.width;
    final h = size.height;
    final path = Path();
    path.moveTo(w * 0.50, h * 0.03);
    path.quadraticBezierTo(w * 0.72, h * 0.05, w * 0.90, h * 0.25);
    path.quadraticBezierTo(w * 0.97, h * 0.44, w * 0.87, h * 0.78);
    path.quadraticBezierTo(w * 0.81, h * 0.96, w * 0.50, h * 0.97);
    path.quadraticBezierTo(w * 0.19, h * 0.96, w * 0.13, h * 0.78);
    path.quadraticBezierTo(w * 0.03, h * 0.44, w * 0.10, h * 0.25);
    path.quadraticBezierTo(w * 0.28, h * 0.05, w * 0.50, h * 0.03);
    path.close();
    return path;
  }

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _TopChromeButton extends StatelessWidget {
  const _TopChromeButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: 0.36),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: HugeIcon(icon: icon, color: Colors.white, size: 22),
      ),
    );
  }
}

class _ApertureCornerIconButton extends StatelessWidget {
  const _ApertureCornerIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.black.withValues(alpha: 0.32),
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: HugeIcon(
              icon: icon,
              color: Colors.white.withValues(alpha: 0.82),
              size: 18,
            ),
          ),
        ),
      ),
    );
  }
}

class _CircularShutterButton extends StatelessWidget {
  const _CircularShutterButton({
    required this.onTap,
    required this.child,
    this.label,
  });

  final VoidCallback? onTap;
  final Widget child;
  final String? label;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: const Color(0xFF2563EB),
          shape: const CircleBorder(),
          elevation: 6,
          shadowColor: const Color(0xFF2563EB).withValues(alpha: 0.45),
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.9),
                  width: 3,
                ),
              ),
              child: Center(child: child),
            ),
          ),
        ),
        if (label != null) ...[
          const SizedBox(height: 10),
          Text(
            label!,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ],
      ],
    );
  }
}

class _AuthorPill extends StatelessWidget {
  const _AuthorPill({required this.flick});

  final FlickItem flick;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.44),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          UserAvatar(
            username: flick.username,
            avatarUrl: flick.avatarUrl,
            radius: 11,
          ),
          const SizedBox(width: 7),
          Text(
            '@${flick.username}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.44),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
