import 'dart:async';
import 'dart:io' as io;
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flexiyo/core/screen_security.dart';
import 'package:flexiyo/models/flick.dart';
import 'package:flexiyo/services/media/media_service.dart' show ViewPolicy;
import 'package:flexiyo/providers/app_theme_provider.dart';
import 'package:flexiyo/providers/auth_provider.dart';
import 'package:flexiyo/providers/flicks_badge_provider.dart';
import 'package:flexiyo/providers/chat_crypto_provider.dart';
import 'package:flexiyo/screens/flicks/your_flicks_screen.dart';
import 'package:flexiyo/services/api_service.dart';
import 'package:flexiyo/services/flick_media_service.dart';
import 'package:flexiyo/services/private_feed_reply_sender.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flexiyo/widgets/common/private_feed_reply_composer.dart';
import 'package:flexiyo/widgets/common/share_with_audience_sheet.dart';
import 'package:flexiyo/widgets/context_menu.dart';
import 'package:flexiyo/widgets/emoji_reactions_drawer.dart';
import 'package:flexiyo/widgets/flicks/flick_aperture_clipper.dart';
import 'package:flexiyo/widgets/flicks/flick_caption_editor_dialog.dart';
import 'package:flexiyo/widgets/flicks/flick_countdown_ring.dart';
import 'package:flexiyo/widgets/flicks/flick_video_view.dart';
import 'package:flexiyo/widgets/flicks/flicks_ambient_backdrop.dart';
import 'package:flexiyo/widgets/media/media_image_bubble.dart'
    show ViewPolicyGlyph;
import 'package:flexiyo/widgets/safety/report_sheet.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:image/image.dart' as img;
import 'package:rive/rive.dart' hide Animation, PaintingStyle;
import 'package:rive/rive.dart' as rive show Animation;
import 'package:shared_preferences/shared_preferences.dart';

const String _kLastCameraViewKey = 'flexiyo.flicks.camera_view';
const String _kLastViewPolicyKey = 'flexiyo.flicks.view_policy';
const String _kLastUploadMutedKey = 'flexiyo.flicks.upload_muted';
const String _kLastViewerMutedKey = 'flexiyo.flicks.viewer_muted';
const Duration _kMaxVideoDuration = Duration(seconds: 30);
const Duration _kImageViewTimerDuration = Duration(seconds: 10);
const Duration _kVideoHoldThreshold = Duration(milliseconds: 120);

Uint8List _processSquareCapture(({Uint8List bytes, bool mirror}) input) {
  try {
    final decoded = img.decodeImage(input.bytes);
    if (decoded == null) return input.bytes;
    var processed = img.bakeOrientation(decoded);
    if (input.mirror) {
      processed = img.flipHorizontal(processed);
    }
    final side = math.min(processed.width, processed.height);
    if (processed.width != side || processed.height != side) {
      processed = img.copyCrop(
        processed,
        x: (processed.width - side) ~/ 2,
        y: (processed.height - side) ~/ 2,
        width: side,
        height: side,
      );
    }
    if (side > 1080) {
      processed = img.copyResize(
        processed,
        width: 1080,
        height: 1080,
        interpolation: img.Interpolation.average,
      );
    }
    return Uint8List.fromList(img.encodeJpg(processed, quality: 90));
  } catch (_) {
    return input.bytes;
  }
}

enum _FlicksMode {
  loading,
  browsing,
  camera,
  preview,
}

final class _FlickBladesController extends RiveWidgetController {
  _FlickBladesController(
    super.file, {
    required this.onShutterContact,
  }) : super(
          artboardSelector: const ArtboardNamed('FlickBoard'),
          stateMachineSelector: const StateMachineNamed('FlickStateMachine'),
        ) {
    _bladeShake = artboard.animationAt(0);
    _snapshot = artboard.animationAt(1);
    _bladeShake.time = 0;
    _bladeShake.advanceAndApply(0);
  }

  final VoidCallback onShutterContact;
  late final rive.Animation _bladeShake;
  late final rive.Animation _snapshot;
  rive.Animation? _activeAnimation;
  Completer<void>? _activeCompleter;
  bool _shutterSoundPending = false;
  double _snapshotElapsed = 0.0;

  Future<void> playBladeShake() => _play(_bladeShake, isSnapshot: false);

  Future<void> playSnapshot() => _play(_snapshot, isSnapshot: true);

  Future<void> _play(rive.Animation anim, {required bool isSnapshot}) {
    _activeCompleter?.complete();
    final completer = Completer<void>();
    _activeCompleter = completer;
    _activeAnimation = anim;
    _shutterSoundPending = isSnapshot;
    _snapshotElapsed = 0.0;
    anim.time = 0;
    anim.advanceAndApply(0);
    scheduleRepaint();
    return completer.future;
  }

  @override
  bool advance(double elapsedSeconds) {
    final anim = _activeAnimation;
    if (anim == null) return false;
    if (_shutterSoundPending) {
      _snapshotElapsed += elapsedSeconds;
      if (_snapshotElapsed >= 0.25) {
        _shutterSoundPending = false;
        onShutterContact();
      }
    }
    final more = anim.advanceAndApply(elapsedSeconds);
    if (!more) {
      _activeAnimation = null;
      _shutterSoundPending = false;
      _activeCompleter?.complete();
      _activeCompleter = null;
    }
    return more;
  }

  @override
  void dispose() {
    _activeCompleter?.complete();
    _activeCompleter = null;
    _bladeShake.dispose();
    _snapshot.dispose();
    super.dispose();
  }
}

enum _GenieDirection {
  upCenter,
  downCenter,
  downLeft,
}

class _GenieWarpPainter extends CustomPainter {
  _GenieWarpPainter({
    required this.image,
    required this.progress,
    required this.direction,
    required this.stageRect,
    required this.targetPoint,
  });

  final ui.Image image;
  final double progress;
  final _GenieDirection direction;
  final Rect stageRect;
  final Offset targetPoint;

  static const int _cols = 18;
  static const int _rows = 24;

  @override
  void paint(Canvas canvas, Size size) {
    if (progress <= 0 || progress >= 1) return;

    final p = Curves.easeInOutCubic.transform(progress);
    final opacity = (1.0 - Curves.easeInQuad.transform(p)).clamp(0.0, 1.0);
    if (opacity <= 0.005) return;

    final imgW = image.width.toDouble();
    final imgH = image.height.toDouble();
    final isUpward = direction == _GenieDirection.upCenter;

    final positions = <Offset>[];
    final texCoords = <Offset>[];
    final indices = <int>[];

    for (var r = 0; r <= _rows; r++) {
      final v = r / _rows;
      final lead = isUpward ? v : (1.0 - v);
      final sRaw = ((p * 1.45) - lead * 0.45).clamp(0.0, 1.0);
      final pullRaw = ((p * 1.35) - lead * 0.35).clamp(0.0, 1.0);
      final s = Curves.easeInOutSine.transform(sRaw);
      final pull = Curves.easeInCubic.transform(pullRaw);

      final widthScale = 1.0 - 0.94 * s;
      final rowCx = ui.lerpDouble(stageRect.center.dx, targetPoint.dx, s)!;
      final baseY = stageRect.top + v * stageRect.height;
      final rowY = ui.lerpDouble(baseY, targetPoint.dy, pull)!;

      for (var c = 0; c <= _cols; c++) {
        final u = c / _cols;
        final x = rowCx + (u - 0.5) * stageRect.width * widthScale;
        positions.add(Offset(x, rowY));
        texCoords.add(Offset(u * imgW, v * imgH));
      }
    }

    final stride = _cols + 1;
    for (var r = 0; r < _rows; r++) {
      for (var c = 0; c < _cols; c++) {
        final i0 = r * stride + c;
        final i1 = i0 + 1;
        final i2 = (r + 1) * stride + c;
        final i3 = i2 + 1;
        indices
          ..add(i0)
          ..add(i1)
          ..add(i2)
          ..add(i1)
          ..add(i3)
          ..add(i2);
      }
    }

    final vertices = ui.Vertices(
      ui.VertexMode.triangles,
      positions,
      textureCoordinates: texCoords,
      indices: indices,
    );
    final shader = ui.ImageShader(
      image,
      ui.TileMode.clamp,
      ui.TileMode.clamp,
      Matrix4.identity().storage,
      filterQuality: ui.FilterQuality.high,
    );
    final paint = Paint()
      ..shader = shader
      ..isAntiAlias = true;

    canvas.saveLayer(
      null,
      Paint()..color = Color.fromRGBO(255, 255, 255, opacity),
    );
    canvas.drawVertices(vertices, ui.BlendMode.srcOver, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _GenieWarpPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.direction != direction ||
      oldDelegate.stageRect != stageRect ||
      oldDelegate.targetPoint != targetPoint ||
      oldDelegate.image != image;
}

class FlicksOverlayScreen extends ConsumerStatefulWidget {
  const FlicksOverlayScreen({super.key, this.initialFlickId});

  final String? initialFlickId;

  static Future<void> show(BuildContext context, {String? initialFlickId}) {
    return Navigator.of(context, rootNavigator: true).push<void>(
      PageRouteBuilder<void>(
        opaque: false,
        barrierDismissible: true,
        barrierColor: Colors.black.withValues(alpha: 0.72),
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) =>
            FlicksOverlayScreen(initialFlickId: initialFlickId),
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
  _FlickBladesController? _bladesController;
  final Completer<void> _initialShakeCompleter = Completer<void>();
  final int _riveGeneration = 0;

  _FlicksMode _mode = _FlicksMode.loading;
  List<FlickItem> _flicks = const [];
  int _currentIndex = 0;
  final Map<String, Uint8List> _imageCache = {};
  final Set<String> _recordedViewIds = {};
  final Map<String, String> _myReactions = {};
  bool _loadingCurrentImage = false;
  bool _busyTransition = false;

  List<CameraDescription> _cameras = const [];
  CameraController? _cameraController;
  FlickCameraView _cameraView = FlickCameraView.front;
  FlickAudienceScope _audienceScope = FlickAudienceScope.friends;
  FlickViewPolicy _viewPolicy = FlickViewPolicy.once;
  bool _cameraInitializing = false;
  bool _flashOn = false;
  String? _cameraError;
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _currentZoom = 1.0;
  double _baseZoom = 1.0;
  double _cameraFlipTurns = 0.0;

  Uint8List? _capturedBytes;
  String? _capturedVideoPath;
  bool _isRecordingVideo = false;
  bool _uploadMuted = false;
  bool _viewerMuted = false;
  Timer? _recordHoldTimer;
  bool _capturedNeedsMirror = false;
  Future<Uint8List>? _mirrorFuture;
  String _caption = '';
  bool _uploading = false;
  bool _shutterSoundArmed = false;
  bool _hideCanvasForShut = false;
  bool _longPressInspecting = false;
  String? _statusMessage;
  String? _timedFlickId;

  final GlobalKey _backdropKey = GlobalKey();
  final GlobalKey _stageKey = GlobalKey();
  final GlobalKey _deleteButtonKey = GlobalKey();
  final GlobalKey _uploadButtonKey = GlobalKey();
  Offset? _squircleCenter;
  double? _squircleRadius;
  ui.Image? _outgoingImage;

  late final AnimationController _slideOutController;
  late final AnimationController _openRevealController;
  late final AnimationController _longPressController;
  late final AnimationController _shutterContractController;
  late final AnimationController _recordProgressController;
  late final AnimationController _viewTimerController;
  late final AnimationController _genieController;
  late final FlicksRippleController _rippleController;

  _GenieDirection? _genieDirection;
  bool _genieActive = false;
  ui.Image? _genieSourceImage;
  Rect? _genieStageRect;
  Offset? _genieTargetPoint;

  @override
  void initState() {
    super.initState();
    _fileLoader = FileLoader.fromAsset(
      'assets/rive_anims/flexiyo_flicks.riv',
      riveFactory: Factory.rive,
    );
    _slideOutController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 300),
    );
    _openRevealController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _longPressController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      reverseDuration: const Duration(milliseconds: 240),
    );
    _shutterContractController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _recordProgressController = AnimationController(
      vsync: this,
      duration: _kMaxVideoDuration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && _isRecordingVideo) {
          unawaited(_stopVideoRecording());
        }
      });
    _viewTimerController = AnimationController(
      vsync: this,
      duration: _kImageViewTimerDuration,
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed &&
            _mode == _FlicksMode.browsing &&
            _currentIndex < _flicks.length) {
          _recordViewOnce(_flicks[_currentIndex]);
        }
      });
    _genieController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    );
    _rippleController = FlicksRippleController();
    _flickReplyFocusNode.addListener(_onReplyFocusChanged);
    unawaited(_bootstrapFlicks());
  }

  final TextEditingController _flickReplyController = TextEditingController();
  final FocusNode _flickReplyFocusNode = FocusNode();
  bool _replyFocused = false;
  bool _sendingFlickReply = false;

  void _onReplyFocusChanged() {
    if (!mounted) return;
    final focused = _flickReplyFocusNode.hasFocus;
    if (focused != _replyFocused) {
      setState(() => _replyFocused = focused);
    }
  }

  @override
  void dispose() {
    unawaited(ScreenSecurity.setMaxBrightness(false));
    unawaited(ScreenSecurity.setSecure(false));
    _bladesController = null;
    _flickReplyFocusNode.removeListener(_onReplyFocusChanged);
    _flickReplyFocusNode.dispose();
    _flickReplyController.dispose();
    _fileLoader.dispose();
    _cameraController?.dispose();
    _slideOutController.dispose();
    _openRevealController.dispose();
    _longPressController.dispose();
    _shutterContractController.dispose();
    _recordHoldTimer?.cancel();
    _recordProgressController.dispose();
    _viewTimerController.dispose();
    _genieController.dispose();
    _rippleController.dispose();
    _outgoingImage?.dispose();
    _genieSourceImage?.dispose();
    super.dispose();
  }

  void _syncSquircleGeometry() {
    if (!mounted) return;
    final backdropObj = _backdropKey.currentContext?.findRenderObject();
    final stageObj = _stageKey.currentContext?.findRenderObject();
    if (backdropObj is! RenderBox ||
        stageObj is! RenderBox ||
        !backdropObj.hasSize ||
        !stageObj.hasSize) {
      return;
    }
    final bounds = flickSquircleBounds(stageObj.size);
    final globalCenter = stageObj.localToGlobal(bounds.center);
    final localCenter = backdropObj.globalToLocal(globalCenter);
    final radius = bounds.width * 0.5;
    final prevCenter = _squircleCenter;
    final prevRadius = _squircleRadius;
    if (prevCenter == null ||
        prevRadius == null ||
        (localCenter - prevCenter).distance > 0.5 ||
        (radius - prevRadius).abs() > 0.5) {
      setState(() {
        _squircleCenter = localCenter;
        _squircleRadius = radius;
      });
    }
  }

  void _setLongPressInspecting(bool active) {
    if (_longPressInspecting == active) return;
    if (active && _mode != _FlicksMode.browsing) return;
    setState(() => _longPressInspecting = active);
    if (active) {
      unawaited(HapticFeedback.selectionClick());
      unawaited(_longPressController.forward());
    } else {
      unawaited(_longPressController.reverse());
    }
  }

  Future<void> _bootstrapFlicks() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedView = prefs.getString(_kLastCameraViewKey);
      if (savedView != null && mounted) {
        _cameraView = FlickCameraView.fromApi(savedView);
      }
      final savedPolicy = prefs.getString(_kLastViewPolicyKey);
      if (savedPolicy != null && mounted) {
        _viewPolicy = FlickViewPolicy.fromApi(savedPolicy);
      }
      if (mounted) {
        _uploadMuted = prefs.getBool(_kLastUploadMutedKey) ?? false;
        _viewerMuted = prefs.getBool(_kLastViewerMutedKey) ?? false;
      }
    } catch (_) {}
    await _loadInitialFlicks();
  }

  Future<void> _toggleUploadMuted() async {
    unawaited(HapticFeedback.selectionClick());
    final next = !_uploadMuted;
    setState(() => _uploadMuted = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kLastUploadMutedKey, next);
    } catch (_) {}
  }

  Future<void> _toggleViewerMuted() async {
    unawaited(HapticFeedback.selectionClick());
    final next = !_viewerMuted;
    setState(() => _viewerMuted = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kLastViewerMutedKey, next);
    } catch (_) {}
  }

  void _onShutterDown() {
    if (_isRecordingVideo || _mode != _FlicksMode.camera) return;
    _recordHoldTimer?.cancel();
    _recordHoldTimer = Timer(_kVideoHoldThreshold, () {
      if (mounted && _mode == _FlicksMode.camera && !_isRecordingVideo) {
        unawaited(_startVideoRecording());
      }
    });
  }

  void _onShutterUp() {
    final timer = _recordHoldTimer;
    _recordHoldTimer = null;
    if (_isRecordingVideo) {
      unawaited(_stopVideoRecording());
    } else if (timer != null && timer.isActive) {
      timer.cancel();
      unawaited(_capturePhoto());
    }
  }

  void _onShutterCancel() {
    _recordHoldTimer?.cancel();
    _recordHoldTimer = null;
    if (_isRecordingVideo) {
      unawaited(_stopVideoRecording());
    }
  }

  Future<void> _cycleViewPolicy() async {
    unawaited(HapticFeedback.selectionClick());
    final next = _viewPolicy.next;
    setState(() => _viewPolicy = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLastViewPolicyKey, next.apiValue);
    } catch (_) {}
  }

  void _startViewTimerForFlick(FlickItem flick, {Duration? videoDuration}) {
    final target = videoDuration != null
        ? (videoDuration > _kMaxVideoDuration
            ? _kMaxVideoDuration
            : videoDuration)
        : _kImageViewTimerDuration;
    _timedFlickId = flick.id;
    _viewTimerController
      ..stop()
      ..duration = target
      ..forward(from: 0.0);
  }

  Future<void> _startVideoRecording() async {
    if (_isRecordingVideo || _mode != _FlicksMode.camera) return;
    final ctrl = _cameraController;
    if (ctrl == null ||
        !ctrl.value.isInitialized ||
        ctrl.value.isRecordingVideo) {
      return;
    }
    try {
      await ctrl.startVideoRecording();
      if (!mounted) return;
      unawaited(HapticFeedback.mediumImpact());
      setState(() => _isRecordingVideo = true);
      // Contract briefly for tactile feedback, then normalize so it reads as tap-to-stop.
      unawaited(
        _shutterContractController.forward(from: 0).then((_) {
          if (mounted && _isRecordingVideo) {
            unawaited(_shutterContractController.reverse());
          }
        }),
      );
      unawaited(_recordProgressController.forward(from: 0));
    } catch (_) {
      if (mounted) setState(() => _isRecordingVideo = false);
    }
  }

  Future<void> _stopVideoRecording() async {
    if (!_isRecordingVideo) return;
    _recordProgressController.stop();
    unawaited(_shutterContractController.reverse());
    final ctrl = _cameraController;
    if (ctrl == null || !ctrl.value.isRecordingVideo) {
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _recordProgressController.value = 0;
        });
      }
      return;
    }
    try {
      final file = await ctrl.stopVideoRecording();
      final thumb = await FlickMediaService.extractVideoThumbnail(file.path);
      if (!mounted) return;
      setState(() {
        _isRecordingVideo = false;
        _recordProgressController.value = 0;
        _capturedVideoPath = file.path;
        _capturedBytes = thumb;
        _capturedNeedsMirror = _cameraView == FlickCameraView.front;
        _mode = _FlicksMode.preview;
        _caption = '';
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _isRecordingVideo = false;
          _recordProgressController.value = 0;
        });
      }
    }
  }

  void _onRiveLoaded(RiveLoaded state) {
    final controller = state.controller as _FlickBladesController;
    _bladesController = controller;
    unawaited(
      controller.playBladeShake().whenComplete(() {
        if (!_initialShakeCompleter.isCompleted) {
          _initialShakeCompleter.complete();
        }
      }),
    );
  }

  void _onShutterContact() {
    if (!mounted) return;
    unawaited(_shutterContractController.reverse());
    if (_shutterSoundArmed) {
      _shutterSoundArmed = false;
      unawaited(SystemSound.play(SystemSoundType.click));
      unawaited(HapticFeedback.mediumImpact());
    }
  }

  Future<void> _runBladeShake() async {
    await _bladesController?.playBladeShake();
  }

  Future<void> _runSnapshot() async {
    await _bladesController?.playSnapshot();
  }

  void _syncScreenSecurity() {
    unawaited(ScreenSecurity.setSecure(_mode == _FlicksMode.browsing));
  }

  void _recordViewOnce(FlickItem flick) {
    if (_recordedViewIds.add(flick.id)) {
      unawaited(
        ref
            .read(apiServiceProvider)
            .recordFlickView(flick.id)
            .catchError((_) {}),
      );
      final remaining =
          _flicks.where((f) => !_recordedViewIds.contains(f.id)).toList();
      final nextFlick = remaining.isNotEmpty ? remaining.first : null;
      unawaited(
        ref.read(flicksBadgeProvider.notifier).markFlickViewed(
              flick.id,
              remainingCount: remaining.length,
              nextFlick: nextFlick,
            ),
      );
    }
  }

  Future<void> _reactToFlick(FlickItem flick, String emoji) async {
    unawaited(HapticFeedback.lightImpact());
    setState(() => _myReactions[flick.id] = emoji);
    unawaited(EmojiReactionsDrawer.recordRecent(emoji));
    try {
      await ref.read(apiServiceProvider).reactToFlick(flick.id, emoji);
    } catch (_) {}
  }

  Future<void> _sendFlickReply(FlickItem flick) async {
    final text = _flickReplyController.text.trim();
    if (text.isEmpty || _sendingFlickReply) return;
    setState(() => _sendingFlickReply = true);
    try {
      final createdAtMs = flick.createdAt > 1000000000000
          ? flick.createdAt
          : flick.createdAt * 1000;
      await sendPrivateFeedReply(
        ref: ref,
        recipientProfileId: flick.profileId,
        type: 'flick',
        contentId: flick.id,
        createdAt: createdAtMs,
        expiresAt: createdAtMs + 86400000,
        replyText: text,
      );
      if (!mounted) return;
      _flickReplyController.clear();
      FocusScope.of(context).unfocus();
      setState(() => _sendingFlickReply = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Replied to ${flick.username}')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _sendingFlickReply = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not send reply: $e')),
      );
    }
  }

  Future<void> _openFullEmojiPicker(FlickItem flick) async {
    final chosen = await EmojiReactionsDrawer.show(
      context,
      selectedEmoji: _myReactions[flick.id],
    );
    if (!mounted || chosen == null || chosen.isEmpty) return;
    await _reactToFlick(flick, chosen);
  }

  Future<void> _openBrowsingAuthorMenu(
    BuildContext anchorContext,
    FlickItem flick,
  ) async {
    final selected = await showFlexiyoContextMenu(
      context: anchorContext,
      anchor: FlexiyoContextMenuAnchor.fromContext(anchorContext),
      align: FlexiyoContextMenuAlign.right,
      items: const [
        FlexiyoContextMenuItem(
          id: 'view_profile',
          label: 'View Profile',
          icon: HugeIcons.strokeRoundedUserCircle,
        ),
        FlexiyoContextMenuItem(
          id: 'unfollow',
          label: 'Unfollow',
          icon: HugeIcons.strokeRoundedUserRemove01,
        ),
        FlexiyoContextMenuItem(
          id: 'report',
          label: 'Report',
          icon: HugeIcons.strokeRoundedMessageSquareWarning,
          destructive: true,
        ),
      ],
    );
    if (!mounted || selected == null) return;

    switch (selected) {
      case 'view_profile':
        unawaited(context.push('/${flick.username}'));
      case 'unfollow':
        try {
          await ref.read(apiServiceProvider).unfollowProfile(flick.profileId);
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('Unfollowed @${flick.username}')),
          );
          await _advanceCurrentFlick();
        } catch (e) {
          if (!mounted) return;
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(
            SnackBar(content: Text('Failed to unfollow: $e')),
          );
        }
      case 'report':
        await showReportSheet(
          context,
          ref: ref,
          targetType: ReportTargetType.flick,
          targetId: flick.id,
          targetLabel: '@${flick.username}',
        );
    }
  }

  Future<void> _warmOwnFeedKey({
    FlickAudienceScope? scope,
    bool forceRotate = false,
  }) async {
    final auth = ref.read(authProvider);
    final userId = auth.user?.id;
    final profileId = auth.activeProfile?.id;
    if (userId == null || profileId == null) return;
    try {
      await ref.read(flickCryptoProvider).ensureOwnFeedKey(
            userId: userId,
            profileId: profileId,
            scope: scope ?? _audienceScope,
            forceRotate: forceRotate,
          );
    } catch (e) {
      debugPrint('Flicks: failed to warm feed key ($e)');
    }
  }

  Future<void> _loadInitialFlicks() async {
    if (!mounted) return;
    setState(() {
      _mode = _FlicksMode.loading;
      _statusMessage = null;
    });
    _syncScreenSecurity();
    unawaited(_warmOwnFeedKey());
    List<FlickItem> flicks = const [];
    try {
      final auth = ref.read(authProvider);
      final userId = auth.user?.id;
      final deviceId = userId != null
          ? await ref.read(localChatKeyStoreProvider).readDeviceId(userId)
          : null;
      final results = await Future.wait<dynamic>([
        ref.read(apiServiceProvider).getFlicks(deviceId: deviceId),
        _initialShakeCompleter.future,
      ]);
      final rawFlicks = results[0] as List<FlickItem>;
      if (userId != null && rawFlicks.isNotEmpty) {
        final crypto = ref.read(flickCryptoProvider);
        flicks = await Future.wait(
          rawFlicks.map(
            (f) => crypto.decryptCaptionIfNeeded(userId: userId, item: f),
          ),
        );
      } else {
        flicks = rawFlicks;
      }
    } catch (e) {
      debugPrint('Flicks: failed to load from backend ($e)');
      await _initialShakeCompleter.future;
    }
    if (!mounted) return;
    if (flicks.isNotEmpty) {
      final targetId = widget.initialFlickId;
      final targetIdx = (targetId != null && targetId.isNotEmpty)
          ? flicks.indexWhere((f) => f.id == targetId)
          : -1;
      setState(() {
        _flicks = flicks;
        _currentIndex = targetIdx >= 0 ? targetIdx : 0;
        _mode = _FlicksMode.browsing;
      });
      _syncScreenSecurity();
      unawaited(_openRevealController.forward(from: 0));
      await _ensureFlickImageLoaded(flicks.first);
      if (!mounted) return;
      _recordViewOnce(flicks.first);
      if (flicks.length > 1) {
        unawaited(_ensureFlickImageLoaded(flicks[1], silent: true));
      }
      return;
    }
    await _enterCameraMode();
    if (mounted) {
      unawaited(_openRevealController.forward(from: 0));
    }
  }

  Future<void> _ensureFlickImageLoaded(
    FlickItem flick, {
    bool silent = false,
  }) async {
    if (_imageCache.containsKey(flick.id)) return;
    if (flick.flickUrl.startsWith('asset:')) {
      final assetPath = flick.flickUrl.substring('asset:'.length);
      final data = await rootBundle.load(assetPath);
      if (!mounted) return;
      _imageCache[flick.id] = data.buffer.asUint8List();
      return;
    }
    if (!silent && mounted) setState(() => _loadingCurrentImage = true);
    try {
      final rawBytes = await ref
          .read(apiServiceProvider)
          .fetchFlickImageBytes(flick.flickUrl);
      Uint8List bytes = rawBytes;
      if (flick.isEncrypted) {
        final userId = ref.read(authProvider).user?.id;
        if (userId != null) {
          bytes = await ref.read(flickCryptoProvider).decryptMedia(
                userId: userId,
                item: flick,
                encryptedBytes: rawBytes,
              );
        }
      }
      if (!mounted) return;
      _imageCache[flick.id] = bytes;
    } catch (_) {
    } finally {
      if (!silent && mounted) setState(() => _loadingCurrentImage = false);
    }
  }

  Future<void> _advanceCurrentFlick() async {
    if (_busyTransition || _mode != _FlicksMode.browsing) return;
    if (_currentIndex >= _flicks.length) return;
    _busyTransition = true;
    if (_longPressInspecting) {
      _setLongPressInspecting(false);
    }
    final current = _flicks[_currentIndex];
    final outgoingBytes = _imageCache[current.id];

    try {
      _recordViewOnce(current);

      final nextIndex = _currentIndex + 1;
      final hasMoreFlicks = nextIndex < _flicks.length;

      if (hasMoreFlicks) {
        if (outgoingBytes != null) {
          await _prepareGenieExit(outgoingBytes, _GenieDirection.upCenter);
        }
        await Future.wait([
          if (_genieActive) _runGenieWarp(),
          _runBladeShake(),
          _ensureFlickImageLoaded(_flicks[nextIndex]),
        ]);
        if (!mounted) return;
        setState(() {
          _currentIndex = nextIndex;
          _clearGenieState();
        });
        _recordViewOnce(_flicks[nextIndex]);
        if (nextIndex + 1 < _flicks.length) {
          unawaited(
            _ensureFlickImageLoaded(_flicks[nextIndex + 1], silent: true),
          );
        }
      } else {
        if (outgoingBytes != null) {
          await _prepareGenieExit(outgoingBytes, _GenieDirection.upCenter);
        }
        await Future.wait([
          if (_genieActive) _runGenieWarp(),
          _enterCameraMode(rerunBladeShake: true),
        ]);
        if (!mounted) return;
        setState(_clearGenieState);
      }
    } finally {
      _busyTransition = false;
    }
  }

  Offset? _centerInBackdrop(GlobalKey key) {
    final backdropObj = _backdropKey.currentContext?.findRenderObject();
    final targetObj = key.currentContext?.findRenderObject();
    if (backdropObj is! RenderBox ||
        targetObj is! RenderBox ||
        !backdropObj.hasSize ||
        !targetObj.hasSize) {
      return null;
    }
    final global = targetObj.localToGlobal(targetObj.size.center(Offset.zero));
    return backdropObj.globalToLocal(global);
  }

  Rect _stageRectInBackdrop(Size stageSize) {
    final backdropObj = _backdropKey.currentContext?.findRenderObject();
    final stageObj = _stageKey.currentContext?.findRenderObject();
    if (backdropObj is RenderBox &&
        stageObj is RenderBox &&
        backdropObj.hasSize &&
        stageObj.hasSize) {
      final topLeft = backdropObj.globalToLocal(
        stageObj.localToGlobal(Offset.zero),
      );
      return topLeft & stageObj.size;
    }
    final backdropSize = backdropObj is RenderBox && backdropObj.hasSize
        ? backdropObj.size
        : MediaQuery.sizeOf(context);
    return Rect.fromCenter(
      center: backdropSize.center(Offset.zero),
      width: stageSize.width,
      height: stageSize.height,
    );
  }

  Future<ui.Image> _renderApertureImage(
    Uint8List bytes,
    Size stageSize, {
    bool mirror = false,
  }) async {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final raw = await _bytesToImage(bytes);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.scale(dpr);
    final aperture = buildFlickAperturePath(stageSize);
    canvas.clipPath(aperture);
    final srcSize = Size(raw.width.toDouble(), raw.height.toDouble());
    final squareBounds = flickSquircleBounds(stageSize);
    final fillBounds = squareBounds;
    final fitted = applyBoxFit(BoxFit.cover, srcSize, fillBounds.size);
    final srcRect = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & srcSize,
    );
    final dstRect = Alignment.center.inscribe(
      fitted.destination,
      fillBounds,
    );
    if (mirror) {
      canvas.save();
      canvas.translate(stageSize.width, 0);
      canvas.scale(-1, 1);
      canvas.drawImageRect(
        raw,
        srcRect,
        dstRect,
        Paint()..filterQuality = FilterQuality.high,
      );
      canvas.restore();
    } else {
      canvas.drawImageRect(
        raw,
        srcRect,
        dstRect,
        Paint()..filterQuality = FilterQuality.high,
      );
    }
    raw.dispose();
    final picture = recorder.endRecording();
    final out = await picture.toImage(
      (stageSize.width * dpr).round().clamp(1, 2048),
      (stageSize.height * dpr).round().clamp(1, 2048),
    );
    picture.dispose();
    return out;
  }

  Future<void> _prepareGenieExit(
    Uint8List bytes,
    _GenieDirection direction, {
    bool mirror = false,
  }) async {
    final stageSize = _stageSize();
    final stageRect = _stageRectInBackdrop(stageSize);
    final target = switch (direction) {
      _GenieDirection.upCenter =>
        Offset(stageRect.center.dx, stageRect.top + stageSize.width * 0.24),
      _GenieDirection.downCenter => _centerInBackdrop(_uploadButtonKey) ??
          Offset(stageRect.center.dx, stageRect.bottom + 90),
      _GenieDirection.downLeft => _centerInBackdrop(_deleteButtonKey) ??
          Offset(
              stageRect.left + stageSize.width * 0.22, stageRect.bottom + 90),
    };
    final img = await _renderApertureImage(bytes, stageSize, mirror: mirror);
    if (!mounted) {
      img.dispose();
      return;
    }
    _genieSourceImage?.dispose();
    setState(() {
      _genieDirection = direction;
      _genieStageRect = stageRect;
      _genieTargetPoint = target;
      _genieSourceImage = img;
      _genieActive = true;
    });
  }

  void _clearGenieState() {
    _genieActive = false;
    _genieStageRect = null;
    _genieTargetPoint = null;
    _genieSourceImage?.dispose();
    _genieSourceImage = null;
  }

  Future<ui.Image> _bytesToImage(Uint8List bytes) async {
    final codec = await ui.instantiateImageCodec(bytes);
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  Future<void> _runGenieWarp() async {
    await _genieController.forward(from: 0);
    _genieController.reset();
  }

  Future<void> _enterCameraMode({
    bool rerunBladeShake = false,
    bool clearOutgoing = true,
  }) async {
    if (_longPressInspecting) {
      _setLongPressInspecting(false);
    }
    setState(() {
      _mode = _FlicksMode.camera;
      _uploading = false;
      _capturedBytes = null;
      _capturedNeedsMirror = false;
      _mirrorFuture = null;
      _caption = '';
      _statusMessage = null;
    });
    if (clearOutgoing) {
      _slideOutController.reset();
    }
    _syncScreenSecurity();

    if (rerunBladeShake) {
      unawaited(_runBladeShake());
    }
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
        enableAudio: true,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      _cameraController = controller;
      await controller.initialize();
      if (!mounted) return;
      var minZoom = 1.0;
      var maxZoom = 1.0;
      try {
        final zooms = await Future.wait([
          controller.getMinZoomLevel(),
          controller.getMaxZoomLevel(),
        ]);
        minZoom = zooms[0];
        maxZoom = zooms[1];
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
    if (mounted) {
      setState(() => _cameraFlipTurns += 0.5);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kLastCameraViewKey, next.apiValue);
    } catch (_) {}

    final ctrl = _cameraController;
    if (_isRecordingVideo && ctrl != null && ctrl.value.isInitialized) {
      try {
        if (_cameras.isEmpty) {
          _cameras = await availableCameras();
        }
        final targetDir = next == FlickCameraView.front
            ? CameraLensDirection.front
            : CameraLensDirection.back;
        final match = _cameras.where((c) => c.lensDirection == targetDir);
        if (match.isEmpty) return;
        await ctrl.setDescription(match.first);
        if (!mounted) return;
        setState(() => _cameraView = next);
        // Re-apply torch/screen-flash live for the newly active lens.
        if (next == FlickCameraView.rear && _flashOn) {
          await ctrl.setFlashMode(FlashMode.torch).catchError((_) {});
        } else if (next == FlickCameraView.front) {
          await ctrl.setFlashMode(FlashMode.off).catchError((_) {});
        }
        _syncFlashEffects();
      } catch (_) {}
      return;
    }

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

      final isFront = _cameraView == FlickCameraView.front;
      final snapshotFuture = _runSnapshot();
      final snapReopenWait =
          Future<void>.delayed(const Duration(milliseconds: 583));
      final rawFuture = controller.takePicture().then((f) async {
        unawaited(controller.pausePreview().catchError((_) {}));
        return f.readAsBytes();
      });
      final results = await Future.wait<dynamic>([
        rawFuture,
        snapReopenWait,
      ]);
      final rawBytes = results[0] as Uint8List;
      if (!mounted) return;

      _mirrorFuture = compute(
        _processSquareCapture,
        (bytes: rawBytes, mirror: isFront),
      );
      setState(() {
        _hideCanvasForShut = false;
        _capturedBytes = rawBytes;
        _capturedNeedsMirror = isFront;
        _caption = '';
        _mode = _FlicksMode.preview;
        _statusMessage = null;
      });
      _syncFlashEffects();
      await snapshotFuture;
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
    _busyTransition = true;
    try {
      final videoPath = _capturedVideoPath;
      _capturedVideoPath = null;
      if (videoPath != null) {
        unawaited(
          io.File(videoPath).delete().catchError((_) => io.File(videoPath)),
        );
      }
      final bytes = _capturedBytes;
      final needsMirror = _capturedNeedsMirror;
      if (mounted) {
        setState(() => _uploading = false);
      }
      if (bytes != null) {
        await _prepareGenieExit(
          bytes,
          _GenieDirection.downLeft,
          mirror: needsMirror,
        );
      }
      await Future.wait([
        if (_genieActive) _runGenieWarp(),
        _enterCameraMode(clearOutgoing: false),
      ]);
      if (!mounted) return;
      setState(_clearGenieState);
    } finally {
      _busyTransition = false;
    }
  }

  Future<void> _handleSystemBack() async {
    if (_mode == _FlicksMode.preview) {
      await _discardCapturedFlick();
      return;
    }
    if (_mode == _FlicksMode.browsing) {
      if (_busyTransition) return;
      _busyTransition = true;
      if (_longPressInspecting) {
        _setLongPressInspecting(false);
      }
      final outgoingBytes = _currentIndex < _flicks.length
          ? _imageCache[_flicks[_currentIndex].id]
          : null;
      try {
        if (outgoingBytes != null) {
          await _prepareGenieExit(outgoingBytes, _GenieDirection.upCenter);
          await Future.wait([
            if (_genieActive) _runGenieWarp(),
            _enterCameraMode(rerunBladeShake: true, clearOutgoing: false),
          ]);
          if (!mounted) return;
          setState(_clearGenieState);
        } else {
          await _enterCameraMode(rerunBladeShake: true, clearOutgoing: false);
        }
      } finally {
        _busyTransition = false;
      }
      return;
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _uploadCapturedFlick() async {
    if (_uploading || _mode != _FlicksMode.preview) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final videoPath = _capturedVideoPath;
    var bytes = videoPath != null
        ? await io.File(videoPath).readAsBytes()
        : _capturedBytes;
    if (bytes == null || !mounted) return;

    setState(() {
      _uploading = true;
      _statusMessage = null;
    });

    if (_mirrorFuture != null) {
      bytes = await _mirrorFuture!;
    }

    final mimeType = videoPath != null ? 'video/mp4' : 'image/jpeg';
    final FlickItem uploaded;
    final auth = ref.read(authProvider);
    final profile = auth.activeProfile;
    final userId = auth.user?.id;
    final profileId = profile?.id ?? userId;
    try {
      if (userId != null && profileId != null) {
        final encrypted = await ref.read(flickCryptoProvider).encryptFlick(
              userId: userId,
              profileId: profileId,
              mediaBytes: bytes,
              scope: _audienceScope,
              caption: _caption,
            );
        final res = await ref.read(apiServiceProvider).uploadFlick(
              id: encrypted.flickId,
              bytes: encrypted.mediaCiphertext,
              cameraView: _cameraView,
              scope: _audienceScope,
              viewPolicy: _viewPolicy,
              mimeType: mimeType,
              encryptionVersion: 2,
              keyEpoch: encrypted.keyEpoch,
              mediaNonce: encrypted.mediaNonce,
              mediaAuthTag: encrypted.mediaAuthTag,
              captionCiphertext: encrypted.captionCiphertext,
              captionNonce: encrypted.captionNonce,
              captionAuthTag: encrypted.captionAuthTag,
            );
        uploaded = res.copyWith(
          caption: _caption.isNotEmpty ? _caption : null,
          clearCaption: _caption.isEmpty,
        );
      } else {
        uploaded = await ref.read(apiServiceProvider).uploadFlick(
              bytes: bytes,
              cameraView: _cameraView,
              scope: _audienceScope,
              viewPolicy: _viewPolicy,
              mimeType: mimeType,
              caption: _caption,
            );
      }
    } catch (e) {
      debugPrint('Flicks: upload failed ($e)');
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _statusMessage = 'Upload failed. Please try again.';
      });
      messenger?.showSnackBar(
        SnackBar(
          content: Text('Failed to upload flick: $e'),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 3),
        ),
      );
      return;
    }

    LocalFlickStore.add(
      item: uploaded,
      bytes: bytes,
    );

    if (!mounted) return;
    await _prepareGenieExit(bytes, _GenieDirection.downCenter);
    await Future.wait([
      if (_genieActive) _runGenieWarp(),
      _enterCameraMode(rerunBladeShake: true, clearOutgoing: false),
    ]);
    if (!mounted) return;
    _slideOutController.reset();
    setState(_clearGenieState);
  }

  Future<void> _openCaptionEditor() async {
    if (_mode != _FlicksMode.preview || _uploading) return;
    final result = await showFlickCaptionEditor(
      context,
      initialCaption: _caption,
    );
    if (!mounted || result == null) return;
    setState(() => _caption = result);
  }

  Future<void> _openAudienceSelector() async {
    if (_uploading) return;
    final result = await ShareWithAudienceSheet.show(
      context,
      initialAudience: _audienceScope.apiValue,
    );
    if (!mounted || result == null) return;
    final nextScope = FlickAudienceScope.fromApi(result.audience);
    setState(() => _audienceScope = nextScope);
    if (result.closeFriendsEdited &&
        nextScope == FlickAudienceScope.closeFriends) {
      await _warmOwnFeedKey(
        scope: FlickAudienceScope.closeFriends,
        forceRotate: true,
      );
    } else {
      unawaited(_warmOwnFeedKey(scope: nextScope));
    }
  }

  Future<void> _openYourFlicks() async {
    final ctrl = _cameraController;
    final pauseCamera =
        _mode == _FlicksMode.camera && ctrl != null && ctrl.value.isInitialized;
    if (pauseCamera) {
      unawaited(ctrl.pausePreview().catchError((_) {}));
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const YourFlicksScreen()),
    );
    if (!mounted) return;
    if (_mode == _FlicksMode.camera &&
        _cameraController != null &&
        _cameraController!.value.isInitialized) {
      unawaited(_cameraController!.resumePreview().catchError((_) {}));
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _syncSquircleGeometry());

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final currentFlick =
        _mode == _FlicksMode.browsing && _currentIndex < _flicks.length
            ? _flicks[_currentIndex]
            : null;
    final isScreenFlash = _mode == _FlicksMode.camera &&
        _cameraView == FlickCameraView.front &&
        _flashOn;
    final canInspectLongPress =
        _mode == _FlicksMode.browsing && currentFlick != null;
    final hideChrome = _longPressInspecting && canInspectLongPress;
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
        backgroundColor: Colors.transparent,
        resizeToAvoidBottomInset: false,
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onLongPressStart:
              canInspectLongPress ? (_) => _setLongPressInspecting(true) : null,
          onLongPressEnd: (_) => _setLongPressInspecting(false),
          onLongPressCancel: () => _setLongPressInspecting(false),
          child: Stack(
            key: _backdropKey,
            children: [
              Positioned.fill(
                child: AnimatedBuilder(
                  animation: _longPressController,
                  builder: (context, _) {
                    return FlicksAmbientBackdrop(
                      rippleController: _rippleController,
                      squircleCenter: _squircleCenter,
                      squircleRadius: _squircleRadius,
                      longPressProgress: Curves.easeOutCubic.transform(
                        _longPressController.value,
                      ),
                      isScreenFlash: isScreenFlash,
                    );
                  },
                ),
              ),
              SafeArea(
                child: Column(
                  children: [
                    IgnorePointer(
                      ignoring: hideChrome,
                      child: AnimatedOpacity(
                        opacity: hideChrome ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              _TopChromeButton(
                                icon: HugeIcons.strokeRoundedCancel01,
                                tooltip: 'Close',
                                iconColor: isScreenFlash
                                    ? Colors.black
                                    : colorScheme.onSurface,
                                onTap: () => Navigator.of(context).pop(),
                              ),
                              Text(
                                title,
                                style: TextStyle(
                                  color: isScreenFlash
                                      ? Colors.black
                                      : colorScheme.onSurface,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (_mode == _FlicksMode.camera &&
                                      ref
                                              .watch(flicksBadgeProvider)
                                              .unviewedCount >
                                          0) ...[
                                    Builder(
                                      builder: (ctx) {
                                        final badge =
                                            ref.watch(flicksBadgeProvider);
                                        final unviewed = _flicks
                                            .where((f) => !_recordedViewIds
                                                .contains(f.id))
                                            .toList();
                                        return GestureDetector(
                                          onTap: () {
                                            if (unviewed.isNotEmpty) {
                                              setState(() {
                                                _flicks = unviewed;
                                                _currentIndex = 0;
                                                _mode = _FlicksMode.browsing;
                                              });
                                            } else {
                                              unawaited(_bootstrapFlicks());
                                            }
                                          },
                                          child: SizedBox(
                                            width: 48,
                                            height: 48,
                                            child: Center(
                                              child: Stack(
                                                clipBehavior: Clip.none,
                                                children: [
                                                  Container(
                                                    width: 36,
                                                    height: 36,
                                                    decoration: BoxDecoration(
                                                      color: colorScheme
                                                          .surfaceContainerHighest,
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                      border: Border.all(
                                                        color: Colors.white
                                                            .withValues(
                                                                alpha: 0.2),
                                                        width: 1,
                                                      ),
                                                    ),
                                                    child: ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              9),
                                                      child:
                                                          badge.latestPreviewBytes !=
                                                                  null
                                                              ? Image.memory(
                                                                  badge
                                                                      .latestPreviewBytes!,
                                                                  fit: BoxFit
                                                                      .cover,
                                                                  gaplessPlayback:
                                                                      true,
                                                                )
                                                              : const Center(
                                                                  child:
                                                                      HugeIcon(
                                                                    icon: HugeIcons
                                                                        .strokeRoundedCamera01,
                                                                    size: 18,
                                                                    color: Colors
                                                                        .white,
                                                                  ),
                                                                ),
                                                    ),
                                                  ),
                                                  Positioned(
                                                    top: -5,
                                                    right: -6,
                                                    child: Container(
                                                      constraints:
                                                          const BoxConstraints(
                                                        minWidth: 18,
                                                        minHeight: 18,
                                                      ),
                                                      padding: const EdgeInsets
                                                          .symmetric(
                                                        horizontal: 4,
                                                        vertical: 1,
                                                      ),
                                                      decoration:
                                                          const BoxDecoration(
                                                        color:
                                                            Color(0xFFFF3040),
                                                        borderRadius:
                                                            BorderRadius.all(
                                                          Radius.circular(999),
                                                        ),
                                                      ),
                                                      child: Center(
                                                        child: Text(
                                                          badge.unviewedCount >=
                                                                  4
                                                              ? '4+'
                                                              : '${badge.unviewedCount}',
                                                          style:
                                                              const TextStyle(
                                                            color: Colors.white,
                                                            fontSize: 10,
                                                            fontWeight:
                                                                FontWeight.w700,
                                                            height: 1.1,
                                                          ),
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
                                    ),
                                    const SizedBox(width: 8),
                                  ] else if (_mode == _FlicksMode.browsing) ...[
                                    _TopChromeButton(
                                      icon: HugeIcons.strokeRoundedCamera01,
                                      tooltip: 'Take a Flick',
                                      iconColor: isScreenFlash
                                          ? Colors.black
                                          : colorScheme.onSurface,
                                      onTap: () => unawaited(
                                        _enterCameraMode(
                                            rerunBladeShake: false),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      _TopChromeButton(
                                        icon: HugeIcons
                                            .strokeRoundedDashboardSquare01,
                                        tooltip: 'Your Flicks',
                                        iconColor: isScreenFlash
                                            ? Colors.black
                                            : colorScheme.onSurface,
                                        onTap: _openYourFlicks,
                                      ),
                                      if (ref
                                          .watch(flicksBadgeProvider)
                                          .hasUnseenReactions)
                                        Positioned(
                                          top: 6,
                                          right: 6,
                                          child: IgnorePointer(
                                            child: Container(
                                              width: 9,
                                              height: 9,
                                              decoration: const BoxDecoration(
                                                color: Color(0xFFFF3040),
                                                shape: BoxShape.circle,
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Expanded(
                      child: Stack(
                        children: [
                          Center(
                            child: _buildLocketStage(
                              currentFlick,
                              hideOverlayChrome: hideChrome,
                            ),
                          ),
                          if (_statusMessage != null)
                            Positioned(
                              top: 8,
                              left: 0,
                              right: 0,
                              child: IgnorePointer(
                                ignoring: hideChrome,
                                child: AnimatedOpacity(
                                  opacity: hideChrome ? 0.0 : 1.0,
                                  duration: const Duration(milliseconds: 180),
                                  curve: Curves.easeOutCubic,
                                  child: Center(
                                    child: _StatusPill(text: _statusMessage!),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    IgnorePointer(
                      ignoring: hideChrome,
                      child: AnimatedOpacity(
                        opacity: hideChrome ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 180),
                        curve: Curves.easeOutCubic,
                        child: (_mode == _FlicksMode.browsing &&
                                currentFlick != null)
                            ? Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!_replyFocused) ...[
                                    _BrowsingAuthorBar(
                                      flick: currentFlick,
                                      onOpenMenu: (btnCtx) =>
                                          _openBrowsingAuthorMenu(
                                        btnCtx,
                                        currentFlick,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    _BrowsingReactionCluster(
                                      selectedEmoji:
                                          _myReactions[currentFlick.id],
                                      onSelectEmoji: (emoji) =>
                                          _reactToFlick(currentFlick, emoji),
                                      onOpenPicker: () =>
                                          _openFullEmojiPicker(currentFlick),
                                    ),
                                    const SizedBox(height: 14),
                                  ],
                                  Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      16,
                                      0,
                                      16,
                                      _replyFocused
                                          ? MediaQuery.viewInsetsOf(context)
                                              .bottom
                                          : 0,
                                    ),
                                    child: PrivateFeedReplyComposer(
                                      controller: _flickReplyController,
                                      focusNode: _flickReplyFocusNode,
                                      hintText:
                                          'Reply to ${currentFlick.username}...',
                                      isSending: _sendingFlickReply,
                                      onSend: () =>
                                          _sendFlickReply(currentFlick),
                                    ),
                                  ),
                                  const SizedBox(height: 12),
                                ],
                              )
                            : IgnorePointer(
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
                                        isRecordingVideo: _isRecordingVideo,
                                        viewPolicy: _viewPolicy,
                                        recordProgress:
                                            _recordProgressController,
                                        gradientColors: [
                                          ref
                                              .watch(appThemePresetProvider)
                                              .gradientStart,
                                          ref
                                              .watch(appThemePresetProvider)
                                              .gradientEnd,
                                        ],
                                        shutterContract:
                                            _shutterContractController,
                                        deleteButtonKey: _deleteButtonKey,
                                        uploadButtonKey: _uploadButtonKey,
                                        onToggleFlash: _toggleFlash,
                                        onCapture: _capturePhoto,
                                        onShutterDown: _onShutterDown,
                                        onShutterUp: _onShutterUp,
                                        onShutterCancel: _onShutterCancel,
                                        onStartVideoRecord:
                                            _startVideoRecording,
                                        onStopVideoRecord: _stopVideoRecording,
                                        onCycleViewPolicy: _cycleViewPolicy,
                                        cameraFlipTurns: _cameraFlipTurns,
                                        onSwitchCamera: _toggleCamera,
                                        onDiscard: _discardCapturedFlick,
                                        onUpload: _uploadCapturedFlick,
                                      ),
                                      const SizedBox(height: 36),
                                      _FriendsAudiencePill(
                                        scope: _audienceScope,
                                        onTap: _openAudienceSelector,
                                      ),
                                      const SizedBox(height: 18),
                                    ],
                                  ),
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              if (_genieActive &&
                  _genieSourceImage != null &&
                  _genieStageRect != null &&
                  _genieTargetPoint != null)
                Positioned.fill(
                  child: IgnorePointer(
                    child: AnimatedBuilder(
                      animation: _genieController,
                      builder: (context, _) => CustomPaint(
                        painter: _GenieWarpPainter(
                          image: _genieSourceImage!,
                          progress: _genieController.value,
                          direction: _genieDirection!,
                          stageRect: _genieStageRect!,
                          targetPoint: _genieTargetPoint!,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Size _stageSize() {
    final media = MediaQuery.sizeOf(context);
    final stageWidth = math
        .min(media.width * 0.94, (media.height * 0.60) / 1.24)
        .clamp(300.0, 440.0);
    final stageHeight = stageWidth * 1.24;
    return Size(stageWidth, stageHeight);
  }

  Widget _buildLocketStage(
    FlickItem? currentFlick, {
    required bool hideOverlayChrome,
  }) {
    final stageSize = _stageSize();
    final stageWidth = stageSize.width;
    final stageHeight = stageSize.height;
    final activeCaption = _mode == _FlicksMode.preview
        ? (_caption.isNotEmpty ? _caption : 'TAP TO ADD CAPTION')
        : (currentFlick?.caption?.trim().toUpperCase() ?? '');
    final showCaption = _mode == _FlicksMode.preview ||
        (_mode == _FlicksMode.browsing && activeCaption.isNotEmpty);
    final shutFadeDuration = _hideCanvasForShut
        ? const Duration(milliseconds: 110)
        : const Duration(milliseconds: 280);

    return SizedBox(
      key: _stageKey,
      width: stageWidth,
      height: stageHeight,
      child: Stack(
        alignment: Alignment.topCenter,
        children: [
          if (_mode != _FlicksMode.loading)
            Positioned.fill(
              child: FadeTransition(
                opacity: CurvedAnimation(
                  parent: _openRevealController,
                  curve: Curves.easeOutCubic,
                ),
                child: AnimatedOpacity(
                  opacity: _hideCanvasForShut ? 0.0 : 1.0,
                  duration: shutFadeDuration,
                  curve: Curves.easeOutCubic,
                  child: _buildApertureContent(currentFlick),
                ),
              ),
            ),
          SizedBox(
            key: ValueKey('rive_stage_$_riveGeneration'),
            width: stageWidth,
            height: stageWidth,
            child: IgnorePointer(
              child: AnimatedOpacity(
                opacity: hideOverlayChrome ? 0.0 : 1.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: Transform.translate(
                  offset: Offset(0, stageWidth * 0.0165),
                  child: RiveWidgetBuilder(
                    key: ValueKey(_riveGeneration),
                    fileLoader: _fileLoader,
                    controller: (file) => _FlickBladesController(
                      file,
                      onShutterContact: _onShutterContact,
                    ),
                    onLoaded: _onRiveLoaded,
                    onFailed: (error, _) {
                      debugPrint('Flicks: Rive failed to load ($error)');
                      if (!_initialShakeCompleter.isCompleted) {
                        _initialShakeCompleter.complete();
                      }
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
            ),
          ),
          if (showCaption)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: hideOverlayChrome ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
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
              left: stageWidth * 0.16,
              right: stageWidth * 0.16,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: _openCaptionEditor,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildApertureContent(FlickItem? currentFlick) {
    Widget inner;
    if (_mode == _FlicksMode.browsing && currentFlick != null) {
      if (_timedFlickId != currentFlick.id) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _mode == _FlicksMode.browsing &&
              _timedFlickId != currentFlick.id) {
            _startViewTimerForFlick(currentFlick);
          }
        });
      }
      final bytes = _imageCache[currentFlick.id];
      inner = GestureDetector(
        onTap: _advanceCurrentFlick,
        child: Container(
          color: const Color(0xFF141820),
          child: Stack(
            fit: StackFit.expand,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                child: bytes != null
                    ? Image.memory(
                        bytes,
                        key: ValueKey('flick_img_${currentFlick.id}'),
                        fit: BoxFit.cover,
                        gaplessPlayback: true,
                        width: double.infinity,
                        height: double.infinity,
                      )
                    : Center(
                        key: ValueKey('flick_loading_${currentFlick.id}'),
                        child: _loadingCurrentImage
                            ? const CircularProgressIndicator(strokeWidth: 2.2)
                            : const Icon(
                                Icons.broken_image_outlined,
                                color: Colors.white54,
                                size: 32,
                              ),
                      ),
              ),
              Positioned(
                top: 16,
                right: 16,
                child: AnimatedBuilder(
                  animation: _viewTimerController,
                  builder: (context, _) {
                    final progress = 1.0 - _viewTimerController.value;
                    final totalSecs =
                        (_viewTimerController.duration?.inSeconds ?? 10);
                    final secsLeft = (totalSecs * progress).ceil();
                    return FlickCountdownRing(
                      progress: progress,
                      secondsLeft: secsLeft > 0 ? secsLeft : 0,
                    );
                  },
                ),
              ),
              Positioned(
                bottom: 16,
                left: 16,
                child: _FlickMuteButton(
                  muted: _viewerMuted,
                  onTap: _toggleViewerMuted,
                ),
              ),
            ],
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
    } else if (_mode == _FlicksMode.preview && _capturedVideoPath != null) {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          FlickVideoView(
            filePath: _capturedVideoPath!,
            mirror: _capturedNeedsMirror,
            muted: _uploadMuted,
          ),
          Positioned(
            bottom: 28,
            right: 28,
            child: _FlickMuteButton(
              muted: _uploadMuted,
              onTap: _toggleUploadMuted,
            ),
          ),
        ],
      );
    } else if (_mode == _FlicksMode.preview && _capturedBytes != null) {
      inner = Transform.flip(
        flipX: _capturedNeedsMirror,
        child: Image.memory(
          _capturedBytes!,
          fit: BoxFit.cover,
          gaplessPlayback: true,
          width: double.infinity,
          height: double.infinity,
        ),
      );
    } else {
      inner = const SizedBox.shrink();
    }

    final stageSize = _stageSize();
    final fillRect = flickSquircleBounds(stageSize);
    return ClipPath(
      clipper: const FlickApertureClipper(),
      child: Stack(
        children: [
          Positioned.fromRect(
            rect: fillRect,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 240),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              child: KeyedSubtree(
                key: ValueKey('aperture_mode_${_mode.name}'),
                child: inner,
              ),
            ),
          ),
        ],
      ),
    );
  }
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
    final arc = buildFlickBottomCaptionPath(size);
    final metric = arc.computeMetrics().first;
    var style = TextStyle(
      color: isHint ? textColor.withValues(alpha: 0.45) : textColor,
      fontSize: isHint ? 13.0 : 16.5,
      fontWeight: FontWeight.w700,
      letterSpacing: isHint ? 1.2 : 1.8,
      shadows:
          isDark ? const [Shadow(color: Colors.black54, blurRadius: 4)] : null,
    );

    List<TextPainter> layoutChars(TextStyle s) {
      final list = <TextPainter>[];
      for (final ch in text.characters) {
        final tp = TextPainter(
          text: TextSpan(text: ch, style: s),
          textDirection: TextDirection.ltr,
        )..layout();
        list.add(tp);
      }
      return list;
    }

    var painters = layoutChars(style);
    var totalWidth = painters.fold<double>(0.0, (sum, tp) => sum + tp.width);
    if (totalWidth > metric.length && totalWidth > 0) {
      final scale = (metric.length / totalWidth).clamp(0.72, 1.0);
      style = style.copyWith(
        fontSize: (style.fontSize ?? 16.5) * scale,
        letterSpacing: (style.letterSpacing ?? 1.8) * scale,
      );
      painters = layoutChars(style);
      totalWidth = painters.fold<double>(0.0, (sum, tp) => sum + tp.width);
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

class _TopChromeButton extends StatelessWidget {
  const _TopChromeButton({
    required this.icon,
    required this.tooltip,
    required this.iconColor,
    required this.onTap,
  });

  final List<List<dynamic>> icon;
  final String tooltip;
  final Color iconColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        padding: const EdgeInsets.all(10),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
        icon: HugeIcon(
          icon: icon,
          color: iconColor,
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
    required this.isRecordingVideo,
    required this.viewPolicy,
    required this.recordProgress,
    required this.gradientColors,
    required this.shutterContract,
    required this.deleteButtonKey,
    required this.uploadButtonKey,
    required this.onToggleFlash,
    required this.onCapture,
    required this.onShutterDown,
    required this.onShutterUp,
    required this.onShutterCancel,
    required this.onStartVideoRecord,
    required this.onStopVideoRecord,
    required this.onCycleViewPolicy,
    required this.cameraFlipTurns,
    required this.onSwitchCamera,
    required this.onDiscard,
    required this.onUpload,
  });

  final _FlicksMode mode;
  final bool flashOn;
  final bool uploading;
  final bool isScreenFlash;
  final bool isRecordingVideo;
  final FlickViewPolicy viewPolicy;
  final Animation<double> recordProgress;
  final List<Color> gradientColors;
  final Animation<double> shutterContract;
  final GlobalKey deleteButtonKey;
  final GlobalKey uploadButtonKey;
  final VoidCallback onToggleFlash;
  final VoidCallback onCapture;
  final VoidCallback onShutterDown;
  final VoidCallback onShutterUp;
  final VoidCallback onShutterCancel;
  final VoidCallback onStartVideoRecord;
  final VoidCallback onStopVideoRecord;
  final VoidCallback onCycleViewPolicy;
  final double cameraFlipTurns;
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
            key: isPreview ? deleteButtonKey : null,
            icon: isPreview
                ? HugeIcons.strokeRoundedDelete02
                : (flashOn
                    ? HugeIcons.strokeRoundedFlash
                    : HugeIcons.strokeRoundedFlashOff),
            bgColor: sideBg,
            iconColor: isPreview ? const Color(0xFFEF4444) : sideFg,
            tooltip:
                isPreview ? 'Discard' : (flashOn ? 'Flash on' : 'Flash off'),
            onTap: isPreview ? onDiscard : onToggleFlash,
          ),
          const SizedBox(width: 28),
          if (isPreview)
            SizedBox(
              key: uploadButtonKey,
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
              onTapDown: (_) => onShutterDown(),
              onTapUp: (_) => onShutterUp(),
              onTapCancel: onShutterCancel,
              child: SizedBox(
                width: 78,
                height: 78,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    AnimatedBuilder(
                      animation: recordProgress,
                      builder: (context, _) {
                        if (isRecordingVideo) {
                          return CustomPaint(
                            size: const Size(78, 78),
                            painter: _ShutterProgressPainter(
                              progress: recordProgress.value,
                              colors: gradientColors,
                            ),
                          );
                        }
                        return Container(
                          width: 78,
                          height: 78,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: shutterColor,
                              width: 2.5,
                            ),
                          ),
                        );
                      },
                    ),
                    AnimatedBuilder(
                      animation: shutterContract,
                      builder: (context, child) {
                        final scale = 1.0 - (shutterContract.value * 0.22);
                        return Transform.scale(scale: scale, child: child);
                      },
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        width: isRecordingVideo ? 30 : 64,
                        height: isRecordingVideo ? 30 : 64,
                        decoration: BoxDecoration(
                          color: isRecordingVideo
                              ? gradientColors.first
                              : shutterColor,
                          borderRadius:
                              BorderRadius.circular(isRecordingVideo ? 8 : 32),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(width: 28),
          if (isPreview)
            Tooltip(
              message: viewPolicy.label,
              child: Semantics(
                button: true,
                label: viewPolicy.label,
                child: Material(
                  color: sideBg,
                  shape: const CircleBorder(),
                  child: InkWell(
                    onTap: onCycleViewPolicy,
                    customBorder: const CircleBorder(),
                    child: SizedBox(
                      width: 60,
                      height: 60,
                      child: Center(
                        child: viewPolicy == FlickViewPolicy.unlimited
                            ? HugeIcon(
                                icon: HugeIcons.strokeRoundedInfinity01,
                                color: sideFg,
                                size: 28,
                              )
                            : ViewPolicyGlyph(
                                policy: viewPolicy == FlickViewPolicy.once
                                    ? ViewPolicy.once
                                    : ViewPolicy.twice,
                                size: 28,
                                color: sideFg,
                              ),
                      ),
                    ),
                  ),
                ),
              ),
            )
          else
            Tooltip(
              message: 'Switch camera',
              child: Material(
                color: sideBg,
                shape: const CircleBorder(),
                child: InkWell(
                  onTap: onSwitchCamera,
                  customBorder: const CircleBorder(),
                  child: SizedBox(
                    width: 60,
                    height: 60,
                    child: Center(
                      child: AnimatedRotation(
                        turns: cameraFlipTurns,
                        duration: const Duration(milliseconds: 280),
                        curve: Curves.easeOutCubic,
                        child: HugeIcon(
                          icon: HugeIcons.strokeRoundedRefreshCcw,
                          color: sideFg,
                          size: 28,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _FlickMuteButton extends StatelessWidget {
  const _FlickMuteButton({
    required this.muted,
    required this.onTap,
  });

  final bool muted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? Colors.black.withValues(alpha: 0.62)
        : Colors.white.withValues(alpha: 0.82);
    final fg = isDark ? Colors.white : const Color(0xFF0F172A);
    return Tooltip(
      message: muted ? 'Unmute audio' : 'Mute audio',
      child: Material(
        color: bg,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.45),
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: SizedBox(
            width: 38,
            height: 38,
            child: Center(
              child: HugeIcon(
                icon: muted
                    ? HugeIcons.strokeRoundedVolumeOff
                    : HugeIcons.strokeRoundedVolume02,
                color: fg,
                size: 19,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ShutterProgressPainter extends CustomPainter {
  _ShutterProgressPainter({
    required this.progress,
    required this.colors,
  });

  final double progress;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 4.0;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.25)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final gradPaint = Paint()
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: 1.5 * math.pi,
        colors: colors,
        transform: const GradientRotation(-math.pi / 2),
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
        rect, -math.pi / 2, 2 * math.pi * progress, false, gradPaint);
  }

  @override
  bool shouldRepaint(covariant _ShutterProgressPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.colors != colors;
}

class _ActionRowSideButton extends StatelessWidget {
  const _ActionRowSideButton({
    super.key,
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
  const _FriendsAudiencePill({
    required this.scope,
    required this.onTap,
  });

  final FlickAudienceScope scope;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCloseFriends = scope == FlickAudienceScope.closeFriends;
    final accent =
        isCloseFriends ? const Color(0xFF22C55E) : theme.colorScheme.primary;
    final textColor = isDark ? Colors.white : theme.colorScheme.onSurface;
    return Material(
      color: isDark
          ? const Color(0xFF141418)
          : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.85),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.2),
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: HugeIcon(
                    icon: isCloseFriends
                        ? HugeIcons.strokeRoundedStar
                        : HugeIcons.strokeRoundedUserGroup,
                    color: accent,
                    size: 14,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                scope.label,
                style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 4),
              HugeIcon(
                icon: HugeIcons.strokeRoundedArrowDown01,
                color: textColor.withValues(alpha: 0.7),
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrowsingAuthorBar extends StatelessWidget {
  const _BrowsingAuthorBar({
    required this.flick,
    required this.onOpenMenu,
  });

  final FlickItem flick;
  final void Function(BuildContext anchorContext) onOpenMenu;

  String _relativeTime(int createdAtMs) {
    if (createdAtMs <= 0) return 'now';
    final diff = DateTime.now()
        .difference(DateTime.fromMillisecondsSinceEpoch(createdAtMs));
    if (diff.inSeconds < 60) return '${math.max(1, diff.inSeconds)}s';
    if (diff.inMinutes < 60) return '${diff.inMinutes}m';
    if (diff.inHours < 24) return '${diff.inHours}h';
    return '${diff.inDays}d';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final fg = isDark ? Colors.white : theme.colorScheme.onSurface;
    final muted = isDark ? Colors.white60 : theme.colorScheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        mainAxisSize: MainAxisSize.min,
        children: [
          UserAvatar(
            username: flick.username,
            avatarUrl: flick.avatarUrl,
            radius: 14,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              flick.displayName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 14.5,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '• ${_relativeTime(flick.createdAt)}',
            style: TextStyle(
              color: muted,
              fontSize: 13.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 6),
          Builder(
            builder: (btnCtx) => IconButton(
              onPressed: () => onOpenMenu(btnCtx),
              tooltip: 'Options',
              padding: const EdgeInsets.all(6),
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: HugeIcon(
                icon: HugeIcons.strokeRoundedMoreHorizontal,
                color: fg,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BrowsingReactionCluster extends StatelessWidget {
  const _BrowsingReactionCluster({
    required this.selectedEmoji,
    required this.onSelectEmoji,
    required this.onOpenPicker,
  });

  final String? selectedEmoji;
  final ValueChanged<String> onSelectEmoji;
  final VoidCallback onOpenPicker;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final circleBg = isDark
        ? const Color(0xFF1F2229)
        : theme.colorScheme.surfaceContainerHighest;
    final plusColor = isDark ? Colors.white : theme.colorScheme.onSurface;

    Widget emojiBtn(String emoji, {double size = 56, double offsetY = 0}) {
      final isSelected = selectedEmoji == emoji;
      return Transform.translate(
        offset: Offset(0, offsetY),
        child: Material(
          color: isSelected
              ? (isDark
                  ? const Color(0xFF332132)
                  : theme.colorScheme.primaryContainer)
              : circleBg,
          shape: CircleBorder(
            side: isSelected
                ? BorderSide(color: theme.colorScheme.primary, width: 1.5)
                : BorderSide.none,
          ),
          child: InkWell(
            onTap: () => onSelectEmoji(emoji),
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: size,
              height: size,
              child: Center(
                child: Text(emoji, style: const TextStyle(fontSize: 24)),
              ),
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            emojiBtn('😂', offsetY: 12),
            const SizedBox(width: 18),
            emojiBtn('❤️', offsetY: 0),
            const SizedBox(width: 18),
            Transform.translate(
              offset: const Offset(0, 12),
              child: Material(
                color: circleBg,
                shape: const CircleBorder(),
                child: InkWell(
                  onTap: onOpenPicker,
                  customBorder: const CircleBorder(),
                  child: SizedBox(
                    width: 56,
                    height: 56,
                    child: Center(
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedAdd01,
                        color: plusColor,
                        size: 24,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            emojiBtn('😍'),
            const SizedBox(width: 18),
            emojiBtn('✨'),
          ],
        ),
      ],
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
