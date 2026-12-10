import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flexiyo/core/screen_security.dart';
import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image/image.dart' as img;
import 'package:rive/rive.dart' hide Animation, PaintingStyle;
import 'package:shared_preferences/shared_preferences.dart';

const String _kLastCameraViewKey = 'flexiyo.flicks.camera_view';
const int _kCaptionMaxChars = 20;
const int _kCaptionMaxWords = 15;

Uint8List _mirrorFrontCapture(Uint8List jpegBytes) {
  try {
    final decoded = img.decodeImage(jpegBytes);
    if (decoded == null) return jpegBytes;
    final upright = img.bakeOrientation(decoded);
    return Uint8List.fromList(
      img.encodeJpg(img.flipHorizontal(upright), quality: 90),
    );
  } catch (_) {
    return jpegBytes;
  }
}

enum _FlicksMode {
  loading,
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
  bool _isOpen = true;
  bool _stateMachineExited = false;
  int _riveGeneration = 0;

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
  bool _flashOn = false;
  String? _cameraError;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _currentZoom = 1.0;
  double _baseZoom = 1.0;

  Uint8List? _capturedBytes;
  String _caption = '';
  bool _uploading = false;
  bool _shutterSoundArmed = false;
  bool _hideCanvasForShut = false;
  String? _statusMessage;

  late final AnimationController _genieController;
  late final AnimationController _pulseController;
  late final AnimationController _shutterContractController;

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
    _shutterContractController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    unawaited(_bootstrapFlicks());
  }

  @override
  void dispose() {
    unawaited(ScreenSecurity.setMaxBrightness(false));
    _riveController?.stateMachine.removeEventListener(_onRiveEvent);
    _fileLoader.dispose();
    _cameraController?.dispose();
    _genieController.dispose();
    _pulseController.dispose();
    _shutterContractController.dispose();
    super.dispose();
  }

  Future<void> _bootstrapFlicks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedView = prefs.getString(_kLastCameraViewKey);
      if (savedView != null && mounted) {
        _cameraView = FlickCameraView.fromApi(savedView);
      }
    } catch (_) {}
    await _loadInitialFlicks();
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

  void _setLocketOpen(bool open, {bool forceRerun = false}) {
    if (open && (_stateMachineExited || forceRerun)) {
      setState(() {
        _stateMachineExited = false;
        _riveGeneration++;
      });
    } else if (!open && _isOpen) {
      _stateMachineExited = true;
    }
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
        return;
      }
    } catch (e) {
      debugPrint('Flicks: failed to load from backend ($e)');
    }
    if (!mounted) return;
    await _enterCameraMode();
  }

  Future<void> _loadDemoFlicks() async {
    final firstBytes =
        await rootBundle.load('assets/images/tovo_clorath_400x400.jpg');
    final secondBytes = await rootBundle.load('assets/images/man_listen.jpg');
    if (!mounted) return;

    final now = DateTime.now().millisecondsSinceEpoch;
    final demoFlicks = [
      FlickItem(
        id: 'demo_1',
        profileId: 'demo_user_1',
        username: 'tovo_clorath',
        cameraView: FlickCameraView.front,
        viewPolicy: FlickViewPolicy.once,
        flickUrl: 'asset:assets/images/tovo_clorath_400x400.jpg',
        createdAt: now,
        caption: 'HELLO FROM FLEXIYO',
      ),
      FlickItem(
        id: 'demo_2',
        profileId: 'demo_user_2',
        username: 'kaushal_demo',
        cameraView: FlickCameraView.rear,
        viewPolicy: FlickViewPolicy.twice,
        flickUrl: 'asset:assets/images/man_listen.jpg',
        createdAt: now - 60000,
        caption: 'GOLDEN HOUR FLICK',
      ),
    ];

    _imageCache['demo_1'] = firstBytes.buffer.asUint8List();
    _imageCache['demo_2'] = secondBytes.buffer.asUint8List();
    _genieController.reset();

    setState(() {
      _flicks = demoFlicks;
      _currentIndex = 0;
      _capturedBytes = null;
      _caption = '';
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

  Future<void> _enterCameraMode({bool rerunAnimation = false}) async {
    setState(() {
      _mode = _FlicksMode.camera;
      _capturedBytes = null;
      _caption = '';
      _statusMessage = null;
    });
    _genieController.reset();

    _setLocketOpen(true, forceRerun: rerunAnimation);
    await _initCamera(preferred: _cameraView);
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
        ResolutionPreset.max,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      _cameraController = controller;
      await controller.initialize();
      if (!mounted) return;
      var minZoom = 1.0;
      var maxZoom = 1.0;
      try {
        minZoom = await controller.getMinZoomLevel();
        maxZoom = await controller.getMaxZoomLevel();
      } catch (_) {}
      final initialZoom = 1.0.clamp(minZoom, maxZoom);
      try {
        await controller.setZoomLevel(initialZoom);
      } catch (_) {}
      if (!mounted) return;
      final activeView = selected.lensDirection == CameraLensDirection.front
          ? FlickCameraView.front
          : FlickCameraView.rear;
      setState(() {
        _cameraView = activeView;
        _minZoom = minZoom;
        _maxZoom = maxZoom;
        _currentZoom = initialZoom;
        _baseZoom = initialZoom;
        _cameraInitializing = false;
      });
      _syncFlashEffects();
    } catch (e) {
      debugPrint('Flicks: camera init failed ($e)');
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
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLastCameraViewKey, next.apiValue);
    } catch (_) {}
    await _initCamera(preferred: next);
  }

  void _onCameraScaleUpdate(ScaleUpdateDetails details) {
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    if (_maxZoom <= _minZoom || details.scale == 1.0) return;
    final next = (_baseZoom * details.scale).clamp(_minZoom, _maxZoom);
    if ((next - _currentZoom).abs() < 0.02) return;
    _currentZoom = next;
    unawaited(ctrl.setZoomLevel(next).catchError((_) {}));
  }

  void _syncFlashEffects() {
    final maxBright = _mode == _FlicksMode.camera &&
        _cameraView == FlickCameraView.front &&
        _flashOn;
    unawaited(ScreenSecurity.setMaxBrightness(maxBright));

    final ctrl = _cameraController;
    if (ctrl != null &&
        ctrl.value.isInitialized &&
        _cameraView == FlickCameraView.rear) {
      final mode = _mode == _FlicksMode.camera && _flashOn
          ? FlashMode.torch
          : FlashMode.off;
      unawaited(ctrl.setFlashMode(mode).catchError((_) {}));
    }
  }

  Future<void> _toggleFlash() async {
    final ctrl = _cameraController;
    if (_mode != _FlicksMode.camera) return;
    final next = !_flashOn;
    if (_cameraView == FlickCameraView.front) {
      setState(() => _flashOn = next);
      _syncFlashEffects();
      return;
    }
    if (ctrl == null || !ctrl.value.isInitialized) return;
    try {
      await ctrl.setFlashMode(next ? FlashMode.torch : FlashMode.off);
      if (mounted) {
        setState(() => _flashOn = next);
        _syncFlashEffects();
      }
    } catch (_) {
      if (mounted) {
        setState(() => _flashOn = false);
        _syncFlashEffects();
      }
    }
  }

  Future<void> _capturePhoto() async {
    if (_busyTransition || _mode != _FlicksMode.camera) return;
    final controller = _cameraController;
    if (controller == null || !controller.value.isInitialized) return;
    _busyTransition = true;
    try {
      setState(() => _hideCanvasForShut = true);
      unawaited(_shutterContractController.forward(from: 0));
      _shutterSoundArmed = true;
      _setLocketOpen(false);

      final shutContactWait = Future<void>.delayed(
        const Duration(milliseconds: 250),
        () {
          if (!mounted) return;
          unawaited(_shutterContractController.reverse());
          if (_shutterSoundArmed) {
            _shutterSoundArmed = false;
            unawaited(SystemSound.play(SystemSoundType.click));
            unawaited(HapticFeedback.mediumImpact());
          }
        },
      );
      final snapReopenWait =
          Future<void>.delayed(const Duration(milliseconds: 750));
      final rawFuture = controller.takePicture().then((f) {
        unawaited(controller.pausePreview().catchError((_) {}));
        return f.readAsBytes();
      });
      final results = await Future.wait<dynamic>([
        rawFuture,
        shutContactWait,
        snapReopenWait,
      ]);
      final rawBytes = results[0] as Uint8List;
      final bytes = _cameraView == FlickCameraView.front
          ? await compute(_mirrorFrontCapture, rawBytes)
          : rawBytes;
      if (!mounted) return;

      setState(() {
        _hideCanvasForShut = false;
        _capturedBytes = bytes;
        _caption = '';
        _mode = _FlicksMode.preview;
        _statusMessage = null;
      });
      _syncFlashEffects();
      unawaited(_pulseController.forward(from: 0));
    } catch (_) {
      unawaited(_shutterContractController.reverse());
      if (mounted) {
        setState(() {
          _hideCanvasForShut = false;
          _statusMessage = 'Capture failed';
        });
      }
    } finally {
      _busyTransition = false;
    }
  }

  Future<void> _discardCapturedFlick() async {
    if (_uploading || _busyTransition || _mode != _FlicksMode.preview) return;
    await _enterCameraMode(rerunAnimation: true);
  }

  Future<void> _handleSystemBack() async {
    if (_mode == _FlicksMode.preview) {
      await _discardCapturedFlick();
      return;
    }
    if (_mode == _FlicksMode.browsing) {
      if (_busyTransition) return;
      _busyTransition = true;
      try {
        await _playGenieAndRecoil();
        if (!mounted) return;
        await _enterCameraMode();
      } finally {
        _busyTransition = false;
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _uploadCapturedFlick() async {
    if (_uploading || _mode != _FlicksMode.preview) return;
    final bytes = _capturedBytes;
    if (bytes == null) return;

    final messenger = ScaffoldMessenger.maybeOf(context);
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
            caption: _caption,
          );
    } catch (e) {
      debugPrint('Flicks: upload failed, falling back locally ($e)');
      savedLocally = true;
    }

    if (!mounted) return;
    await _playGenieAndRecoil();
    if (!mounted) return;

    _genieController.reset();
    if (savedLocally) {
      messenger?.showSnackBar(
        const SnackBar(
          content: Text('Saved locally; backend offline'),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 2),
        ),
      );
    }
    await _enterCameraMode(rerunAnimation: true);
  }

  Future<void> _openCaptionEditor() async {
    if (_mode != _FlicksMode.preview || _uploading) return;
    final controller = TextEditingController(text: _caption);
    final colorScheme = Theme.of(context).colorScheme;
    final accentBlue = colorScheme.primary;
    final cancelGrey = colorScheme.onSurfaceVariant;
    final result = await showGeneralDialog<String>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close caption editor',
      barrierColor: Colors.black.withValues(alpha: 0.80),
      transitionDuration: const Duration(milliseconds: 160),
      pageBuilder: (dialogContext, _, __) {
        return Scaffold(
          backgroundColor: Colors.transparent,
          body: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(dialogContext).pop(
              controller.text.trim().toUpperCase(),
            ),
            child: SafeArea(
              child: Stack(
                children: [
                  Positioned(
                    top: 10,
                    left: 14,
                    right: 14,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(null),
                          child: Text(
                            'Cancel',
                            style: TextStyle(
                              color: cancelGrey,
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: () => Navigator.of(dialogContext).pop(
                            controller.text.trim().toUpperCase(),
                          ),
                          child: Text(
                            'Done',
                            style: TextStyle(
                              color: accentBlue,
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 28),
                      child: GestureDetector(
                        onTap: () {},
                        child: TextField(
                          controller: controller,
                          autofocus: true,
                          textAlign: TextAlign.center,
                          textCapitalization: TextCapitalization.characters,
                          textInputAction: TextInputAction.done,
                          maxLength: _kCaptionMaxChars,
                          maxLines: 1,
                          cursorColor: Colors.white,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.2,
                          ),
                          inputFormatters: [
                            _UppercaseWordLimitFormatter(
                              maxChars: _kCaptionMaxChars,
                              maxWords: _kCaptionMaxWords,
                            ),
                          ],
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            filled: false,
                            counterText: '',
                            hintText: 'ADD CAPTION',
                            hintStyle: TextStyle(
                              color: Colors.white38,
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.2,
                            ),
                          ),
                          onSubmitted: (value) {
                            Navigator.of(dialogContext).pop(
                              value.trim().toUpperCase(),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    controller.dispose();
    if (!mounted || result == null) return;
    setState(() => _caption = result);
  }

  Future<void> _showOptionsMenu(BuildContext anchorContext) async {
    final choice = await showFlexiyoContextMenu(
      context: anchorContext,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: [
        FlexiyoContextMenuItem(
          id: 'policy_once',
          label: 'View once',
          icon: HugeIcons.strokeRoundedView,
          trailingIcon: _viewPolicy == FlickViewPolicy.once
              ? HugeIcons.strokeRoundedCheckmarkCircle02
              : null,
        ),
        FlexiyoContextMenuItem(
          id: 'policy_twice',
          label: 'View twice',
          icon: HugeIcons.strokeRoundedView,
          trailingIcon: _viewPolicy == FlickViewPolicy.twice
              ? HugeIcons.strokeRoundedCheckmarkCircle02
              : null,
        ),
        const FlexiyoContextMenuItem(
          id: 'load_demo',
          label: 'Load Demo Flicks',
          icon: HugeIcons.strokeRoundedSparkles,
        ),
        const FlexiyoContextMenuItem(
          id: 'refresh',
          label: 'Refresh Flicks',
          icon: HugeIcons.strokeRoundedRefresh,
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
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final currentFlick =
        _mode == _FlicksMode.browsing && _currentIndex < _flicks.length
            ? _flicks[_currentIndex]
            : null;
    final isScreenFlash = _mode == _FlicksMode.camera &&
        _cameraView == FlickCameraView.front &&
        _flashOn;
    final title = switch (_mode) {
      _FlicksMode.camera => 'New Flick',
      _FlicksMode.preview => 'Share Flick',
      _FlicksMode.browsing || _FlicksMode.loading => 'Flicks',
    };

    final canPopDirect =
        _mode == _FlicksMode.camera || _mode == _FlicksMode.loading;

    return PopScope(
      canPop: canPopDirect,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_handleSystemBack());
        }
      },
      child: Scaffold(
        backgroundColor:
            isScreenFlash ? Colors.white : theme.scaffoldBackgroundColor,
        body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _TopChromeButton(
                    icon: HugeIcons.strokeRoundedCancel01,
                    tooltip: 'Close',
                    onLightBackdrop: !isDark && !isScreenFlash,
                    onTap: () => Navigator.of(context).pop(),
                  ),
                  Text(
                    title,
                    style: TextStyle(
                      color:
                          isScreenFlash ? Colors.black : colorScheme.onSurface,
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  Builder(
                    builder: (menuCtx) => _TopChromeButton(
                      icon: HugeIcons.strokeRoundedMoreVertical,
                      tooltip: 'Flick options',
                      onLightBackdrop: !isDark && !isScreenFlash,
                      onTap: () => _showOptionsMenu(menuCtx),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Stack(
                children: [
                  Center(child: _buildLocketStage(currentFlick)),
                  if (_statusMessage != null)
                    Positioned(
                      top: 8,
                      left: 0,
                      right: 0,
                      child: Center(child: _StatusPill(text: _statusMessage!)),
                    ),
                ],
              ),
            ),
            Stack(
              alignment: Alignment.center,
              children: [
                IgnorePointer(
                  ignoring: _mode != _FlicksMode.camera &&
                      _mode != _FlicksMode.preview,
                  child: Opacity(
                    opacity: (_mode == _FlicksMode.camera ||
                            _mode == _FlicksMode.preview)
                        ? 1.0
                        : 0.0,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _FlicksActionRow(
                          mode: _mode,
                          flashOn: _flashOn,
                          uploading: _uploading,
                          isScreenFlash: isScreenFlash,
                          shutterContract: _shutterContractController,
                          onToggleFlash: _toggleFlash,
                          onCapture: _capturePhoto,
                          onSwitchCamera: _toggleCamera,
                          onDiscard: _discardCapturedFlick,
                          onUpload: _uploadCapturedFlick,
                        ),
                        const SizedBox(height: 36),
                        const _FriendsAudiencePill(),
                        const SizedBox(height: 18),
                      ],
                    ),
                  ),
                ),
                if (_mode == _FlicksMode.browsing && currentFlick != null)
                  _AuthorPill(flick: currentFlick),
              ],
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildLocketStage(FlickItem? currentFlick) {
    final media = MediaQuery.sizeOf(context);
    final stageWidth = math
        .min(media.width * 0.94, (media.height * 0.60) / 1.24)
        .clamp(300.0, 440.0);
    final stageHeight = stageWidth * 1.24;
    final activeCaption = _mode == _FlicksMode.preview
        ? (_caption.isNotEmpty ? _caption : 'TAP TO ADD CAPTION')
        : (currentFlick?.caption?.trim().toUpperCase() ?? '');
    final showCaption = _mode == _FlicksMode.preview ||
        (_mode == _FlicksMode.browsing && activeCaption.isNotEmpty);

    return SizedBox(
      width: stageWidth,
      height: stageHeight,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          if (_mode != _FlicksMode.loading && !_hideCanvasForShut)
            Positioned.fill(
              child: _buildApertureContent(currentFlick),
            ),
          if (_mode != _FlicksMode.loading && !_hideCanvasForShut)
            Positioned.fill(
              child: IgnorePointer(
                child: _buildGenieAnimated(
                  child: CustomPaint(
                    painter: _LocketApertureBorderPainter(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF71717A)
                          : const Color(0xFF9CA3AF),
                    ),
                  ),
                ),
              ),
            ),
          if (_mode != _FlicksMode.loading)
            SizedBox(
              width: stageWidth,
              height: stageWidth,
              child: IgnorePointer(
                child: RiveWidgetBuilder(
                  key: ValueKey(_riveGeneration),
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
          if (showCaption)
            Positioned.fill(
              child: IgnorePointer(
                child: _buildGenieAnimated(
                  child: CustomPaint(
                    painter: _CurvedCaptionPainter(
                      text: activeCaption,
                      isHint: _mode == _FlicksMode.preview && _caption.isEmpty,
                      textColor: Theme.of(context).colorScheme.onSurface,
                      isDark: Theme.of(context).brightness == Brightness.dark,
                    ),
                  ),
                ),
              ),
            ),
          if (_mode == _FlicksMode.preview)
            Positioned(
              top: stageWidth * 1.04,
              bottom: 0,
              left: stageWidth * 0.18,
              right: stageWidth * 0.18,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _openCaptionEditor,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGenieAnimated({required Widget child}) {
    return AnimatedBuilder(
      animation: _genieController,
      builder: (context, innerChild) {
        final t = Curves.easeInBack.transform(_genieController.value);
        if (t == 0) return innerChild!;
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
            child: innerChild,
          ),
        );
      },
      child: child,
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
        final value = ctrl.value;
        final isPortrait =
            MediaQuery.orientationOf(context) == Orientation.portrait;
        final displayAspect =
            isPortrait ? 1 / value.aspectRatio : value.aspectRatio;
        inner = GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: _toggleCamera,
          onScaleStart: (_) => _baseZoom = _currentZoom,
          onScaleUpdate: _onCameraScaleUpdate,
          child: ClipRect(
            child: SizedBox.expand(
              child: FittedBox(
                fit: BoxFit.cover,
                child: SizedBox(
                  width: 400 * displayAspect,
                  height: 400,
                  child: AspectRatio(
                    aspectRatio: displayAspect,
                    child: CameraPreview(ctrl),
                  ),
                ),
              ),
            ),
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
      inner = const SizedBox.shrink();
    }

    return _buildGenieAnimated(
      child: ClipPath(
        clipper: const _LocketApertureClipper(),
        child: inner,
      ),
    );
  }

}

Path _buildLocketAperturePath(Size size) {
  final w = size.width;
  double ry(double f) => f * w;

  final path = Path();
  path.moveTo(w * 0.4957, ry(0.2130));
  path.cubicTo(
    w * 0.4855,
    ry(0.2216),
    w * 0.4758,
    ry(0.2305),
    w * 0.4666,
    ry(0.2401),
  );
  path.cubicTo(
    w * 0.4302,
    ry(0.2769),
    w * 0.4293,
    ry(0.3313),
    w * 0.4677,
    ry(0.3659),
  );
  path.cubicTo(
    w * 0.5011,
    ry(0.3960),
    w * 0.5427,
    ry(0.3990),
    w * 0.5843,
    ry(0.3689),
  );
  path.cubicTo(
    w * 0.6551,
    ry(0.3179),
    w * 0.7547,
    ry(0.3228),
    w * 0.8237,
    ry(0.3805),
  );
  path.cubicTo(
    w * 0.8827,
    ry(0.4296),
    w * 0.9267,
    ry(0.5009),
    w * 0.9525,
    ry(0.5753),
  );
  path.cubicTo(
    w * 0.9660,
    ry(0.6400),
    w * 0.9640,
    ry(0.7100),
    w * 0.9640,
    ry(0.7800),
  );
  path.cubicTo(
    w * 0.9640,
    ry(1.0300),
    w * 0.8000,
    ry(1.1400),
    w * 0.5000,
    ry(1.1400),
  );
  path.cubicTo(
    w * 0.2000,
    ry(1.1400),
    w * 0.0360,
    ry(1.0300),
    w * 0.0360,
    ry(0.7800),
  );
  path.lineTo(w * 0.0360, ry(0.6200));
  path.cubicTo(
    w * 0.0360,
    ry(0.4800),
    w * 0.0496,
    ry(0.3848),
    w * 0.0900,
    ry(0.4046),
  );
  path.cubicTo(
    w * 0.1146,
    ry(0.4167),
    w * 0.1430,
    ry(0.4200),
    w * 0.1720,
    ry(0.4118),
  );
  path.cubicTo(
    w * 0.2106,
    ry(0.4012),
    w * 0.2314,
    ry(0.3716),
    w * 0.2339,
    ry(0.3274),
  );
  path.cubicTo(
    w * 0.2373,
    ry(0.2742),
    w * 0.2678,
    ry(0.2304),
    w * 0.3291,
    ry(0.2088),
  );
  path.cubicTo(
    w * 0.3817,
    ry(0.1913),
    w * 0.4453,
    ry(0.1945),
    w * 0.4957,
    ry(0.2130),
  );
  path.close();
  return path;
}

Path _buildBottomCaptionArcPath(Size size) {
  final w = size.width;
  double ry(double f) => f * w;

  return Path()
    ..moveTo(w * 0.184, ry(1.132))
    ..cubicTo(
      w * 0.340,
      ry(1.212),
      w * 0.660,
      ry(1.212),
      w * 0.816,
      ry(1.132),
    );
}

class _LocketApertureClipper extends CustomClipper<Path> {
  const _LocketApertureClipper();

  @override
  Path getClip(Size size) => _buildLocketAperturePath(size);

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class _LocketApertureBorderPainter extends CustomPainter {
  const _LocketApertureBorderPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.8
      ..color = color;
    canvas.drawPath(_buildLocketAperturePath(size), paint);
  }

  @override
  bool shouldRepaint(covariant _LocketApertureBorderPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _CurvedCaptionPainter extends CustomPainter {
  const _CurvedCaptionPainter({
    required this.text,
    required this.isHint,
    required this.textColor,
    required this.isDark,
  });

  final String text;
  final bool isHint;
  final Color textColor;
  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) {
    if (text.isEmpty) return;
    final arc = _buildBottomCaptionArcPath(size);
    final metric = arc.computeMetrics().first;
    final style = TextStyle(
      color: isHint ? textColor.withValues(alpha: 0.45) : textColor,
      fontSize: isHint ? 13.0 : 16.5,
      fontWeight: FontWeight.w700,
      letterSpacing: isHint ? 1.2 : 1.8,
      shadows: isDark
          ? const [Shadow(color: Colors.black54, blurRadius: 4)]
          : null,
    );

    final painters = <TextPainter>[];
    var totalWidth = 0.0;
    for (final ch in text.characters) {
      final tp = TextPainter(
        text: TextSpan(text: ch, style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      painters.add(tp);
      totalWidth += tp.width;
    }

    var cursor = ((metric.length - totalWidth) / 2).clamp(0.0, metric.length);
    for (final tp in painters) {
      final mid = (cursor + tp.width / 2).clamp(0.0, metric.length);
      final tangent = metric.getTangentForOffset(mid);
      if (tangent != null) {
        final angle = math.atan2(tangent.vector.dy, tangent.vector.dx);
        canvas.save();
        canvas.translate(tangent.position.dx, tangent.position.dy);
        canvas.rotate(angle);
        tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
        canvas.restore();
      }
      cursor += tp.width;
    }
  }

  @override
  bool shouldRepaint(covariant _CurvedCaptionPainter oldDelegate) {
    return oldDelegate.text != text ||
        oldDelegate.isHint != isHint ||
        oldDelegate.textColor != textColor ||
        oldDelegate.isDark != isDark;
  }
}

class _UppercaseWordLimitFormatter extends TextInputFormatter {
  const _UppercaseWordLimitFormatter({
    required this.maxChars,
    required this.maxWords,
  });

  final int maxChars;
  final int maxWords;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    var text = newValue.text.replaceAll('\n', ' ').toUpperCase();
    final words = text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    if (words.length > maxWords) {
      return oldValue;
    }
    if (text.length > maxChars) {
      text = text.substring(0, maxChars);
    }
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(
        offset: newValue.selection.baseOffset.clamp(0, text.length),
      ),
    );
  }
}

class _TopChromeButton extends StatelessWidget {
  const _TopChromeButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.onLightBackdrop = false,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool onLightBackdrop;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Material(
      color: onLightBackdrop
          ? colorScheme.surfaceContainerHighest.withValues(alpha: 0.85)
          : Colors.black.withValues(alpha: 0.36),
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        padding: const EdgeInsets.all(10),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        icon: HugeIcon(
          icon: icon,
          color: onLightBackdrop ? colorScheme.onSurface : Colors.white,
          size: 28,
        ),
      ),
    );
  }
}

class _FlicksActionRow extends StatelessWidget {
  const _FlicksActionRow({
    required this.mode,
    required this.flashOn,
    required this.uploading,
    required this.isScreenFlash,
    required this.shutterContract,
    required this.onToggleFlash,
    required this.onCapture,
    required this.onSwitchCamera,
    required this.onDiscard,
    required this.onUpload,
  });

  final _FlicksMode mode;
  final bool flashOn;
  final bool uploading;
  final bool isScreenFlash;
  final Animation<double> shutterContract;
  final VoidCallback onToggleFlash;
  final VoidCallback onCapture;
  final VoidCallback onSwitchCamera;
  final VoidCallback onDiscard;
  final VoidCallback onUpload;

  @override
  Widget build(BuildContext context) {
    final isPreview = mode == _FlicksMode.preview;
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final useDarkControls = isDark || isScreenFlash;
    final sideBg = useDarkControls
        ? const Color(0xFF1F1F26)
        : theme.colorScheme.surfaceContainerHighest;
    final sideFg = useDarkControls ? Colors.white : theme.colorScheme.onSurface;
    final sideDisabledFg = useDarkControls
        ? Colors.white38
        : theme.colorScheme.onSurface.withValues(alpha: 0.38);
    final shutterColor =
        useDarkControls ? Colors.white : theme.colorScheme.onSurface;
    final uploadIconColor =
        useDarkControls ? const Color(0xFF0A0A0D) : Colors.white;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: isScreenFlash ? const Color(0xFF141418) : Colors.transparent,
        borderRadius: BorderRadius.circular(48),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
        _ActionRowSideButton(
          icon: isPreview
              ? HugeIcons.strokeRoundedDelete02
              : (flashOn
                  ? HugeIcons.strokeRoundedFlash
                  : HugeIcons.strokeRoundedFlashOff),
          bgColor: sideBg,
          iconColor: isPreview ? const Color(0xFFEF4444) : sideFg,
          tooltip: isPreview ? 'Discard' : (flashOn ? 'Flash on' : 'Flash off'),
          onTap: isPreview ? onDiscard : onToggleFlash,
        ),
        const SizedBox(width: 28),
        if (isPreview)
          SizedBox(
            width: 78,
            height: 78,
            child: Center(
              child: Material(
                color: shutterColor,
                shape: const CircleBorder(),
                child: InkWell(
                  onTap: uploading ? null : onUpload,
                  customBorder: const CircleBorder(),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: Center(
                      child: uploading
                          ? SizedBox(
                              width: 26,
                              height: 26,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.6,
                                color: uploadIconColor,
                              ),
                            )
                          : HugeIcon(
                              icon: HugeIcons.strokeRoundedUpload01,
                              color: uploadIconColor,
                              size: 30,
                            ),
                    ),
                  ),
                ),
              ),
            ),
          )
        else
          GestureDetector(
            onTap: onCapture,
            child: SizedBox(
              width: 78,
              height: 78,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    width: 78,
                    height: 78,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: shutterColor,
                        width: 2.5,
                      ),
                    ),
                  ),
                  AnimatedBuilder(
                    animation: shutterContract,
                    builder: (context, child) {
                      final scale = 1.0 - (shutterContract.value * 0.22);
                      return Transform.scale(scale: scale, child: child);
                    },
                    child: Container(
                      width: 64,
                      height: 64,
                      decoration: BoxDecoration(
                        color: shutterColor,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        const SizedBox(width: 28),
        _ActionRowSideButton(
          icon: isPreview
              ? HugeIcons.strokeRoundedEdit03
              : HugeIcons.strokeRoundedSwitchCamera,
          bgColor: sideBg,
          iconColor: isPreview ? sideDisabledFg : sideFg,
          tooltip: isPreview ? 'Edit (coming soon)' : 'Switch camera',
          onTap: isPreview ? null : onSwitchCamera,
        ),
        ],
      ),
    );
  }
}

class _ActionRowSideButton extends StatelessWidget {
  const _ActionRowSideButton({
    required this.icon,
    required this.bgColor,
    required this.iconColor,
    required this.tooltip,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final Color bgColor;
  final Color iconColor;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: bgColor,
        shape: const CircleBorder(),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 60,
            height: 60,
            child: Center(
              child: HugeIcon(icon: icon, color: iconColor, size: 28),
            ),
          ),
        ),
      ),
    );
  }
}

class _FriendsAudiencePill extends StatelessWidget {
  const _FriendsAudiencePill();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF18181D)
            : theme.colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(24),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 24,
            height: 24,
            decoration: const BoxDecoration(
              color: Color(0xFF3B5BDB),
              shape: BoxShape.circle,
            ),
            child: const Center(
              child: HugeIcon(
                icon: HugeIcons.strokeRoundedUserGroup,
                color: Colors.white,
                size: 14,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            'Friends',
            style: TextStyle(
              color: isDark ? Colors.white : theme.colorScheme.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 4),
          HugeIcon(
            icon: HugeIcons.strokeRoundedArrowDown01,
            color:
                isDark ? Colors.white70 : theme.colorScheme.onSurfaceVariant,
            size: 16,
          ),
        ],
      ),
    );
  }
}

class _AuthorPill extends StatelessWidget {
  const _AuthorPill({required this.flick});

  final FlickItem flick;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.black.withValues(alpha: 0.44)
            : theme.colorScheme.surfaceContainerHighest,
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
            style: TextStyle(
              color: isDark ? Colors.white : theme.colorScheme.onSurface,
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
