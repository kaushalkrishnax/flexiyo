import 'dart:async';
import 'dart:ui';

import 'package:flexiyo/core/back_handler.dart';
import 'package:flexiyo/core/theme/flexiyo_tokens.dart';
import 'package:flexiyo/models/calls/call_models.dart';
import 'package:flexiyo/providers/calls/call_provider.dart';
import 'package:flexiyo/services/calls/call_avatar_gradient.dart';
import 'package:flexiyo/services/calls/call_webrtc_service.dart';
import 'package:flexiyo/widgets/calls/group_call_grid.dart';
import 'package:flexiyo/widgets/calls/invite_to_call_sheet.dart';
import 'package:flexiyo/widgets/chat/avatar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class CallOverlayHost extends ConsumerStatefulWidget {
  const CallOverlayHost({super.key});

  @override
  ConsumerState<CallOverlayHost> createState() => _CallOverlayHostState();
}

class _CallOverlayHostState extends ConsumerState<CallOverlayHost>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPopRoute() async {
    if (BackDismissRegistry.instance.tryDismissTop()) {
      return true;
    }
    final session = ref.read(callProvider);
    if (session != null && session.isActive && !session.isMinimized) {
      ref.read(callProvider.notifier).minimizeCall();
      CallController.onOpenChatRequested?.call(session.chatId);
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(callProvider);
    if (session == null || session.phase == CallPhase.idle) {
      return const SizedBox.shrink();
    }
    if (session.isMinimized && session.isPipDismissed) {
      return const SizedBox.shrink();
    }
    if (session.isMinimized) {
      return _MinimizedCallPip(session: session);
    }
    return Positioned.fill(
      child: CallScreen(session: session),
    );
  }
}

class _MinimizedCallPip extends ConsumerStatefulWidget {
  const _MinimizedCallPip({required this.session});

  final CallSession session;

  @override
  ConsumerState<_MinimizedCallPip> createState() => _MinimizedCallPipState();
}

class _MinimizedCallPipState extends ConsumerState<_MinimizedCallPip> {
  List<Color> _gradient = CallAvatarGradient.fallbackFor('remote');
  String? _loadedKey;
  Offset? _offset;
  bool _isDragging = false;

  @override
  void initState() {
    super.initState();
    _loadGradient();
  }

  @override
  void didUpdateWidget(covariant _MinimizedCallPip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.remote.username != widget.session.remote.username ||
        oldWidget.session.remote.avatarUrl != widget.session.remote.avatarUrl) {
      _loadGradient();
    }
  }

  Future<void> _loadGradient() async {
    final remote = widget.session.remote;
    final key = '${remote.avatarUrl ?? ''}|${remote.username}';
    if (_loadedKey == key) return;
    _loadedKey = key;
    final colors = await CallAvatarGradient.resolve(
      seed: remote.username,
      avatarUrl: remote.avatarUrl,
    );
    if (mounted && _loadedKey == key) {
      setState(() => _gradient = colors);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final controller = ref.read(callProvider.notifier);
    final rtc = controller.rtc;
    const double pipWidth = 108;
    const double pipHeight = 192;

    final defaultLeft = size.width - pipWidth - 16;
    final defaultTop = size.height - pipHeight - padding.bottom - 92;
    final current = _offset ?? Offset(defaultLeft, defaultTop);

    final showVideo = widget.session.isConnected &&
        rtc != null &&
        (widget.session.remote.cameraOn || widget.session.remote.screenSharing);

    return AnimatedPositioned(
      duration: _isDragging ? Duration.zero : const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      left: current.dx.clamp(8.0, size.width - pipWidth - 8.0),
      top: current.dy.clamp(
          padding.top + 8.0, size.height - pipHeight - padding.bottom - 8.0),
      child: GestureDetector(
        onTap: controller.maximizeCall,
        onPanStart: (_) {
          setState(() => _isDragging = true);
        },
        onPanUpdate: (details) {
          setState(() {
            _offset = current + details.delta;
          });
        },
        onPanEnd: (_) {
          final pos = _offset ?? current;
          if (pos.dx < -16 || pos.dx > size.width - pipWidth + 16) {
            setState(() => _isDragging = false);
            controller.dismissPip();
            return;
          }
          final leftEdge = 8.0;
          final rightEdge =
              (size.width - pipWidth - 8.0).clamp(8.0, double.infinity);
          final topCorner = padding.top + 8.0;
          final bottomCorner = (size.height - pipHeight - padding.bottom - 12.0)
              .clamp(topCorner, double.infinity);
          final snappedX =
              (pos.dx + pipWidth / 2) < size.width / 2 ? leftEdge : rightEdge;
          final snappedY = (pos.dy + pipHeight / 2) < size.height / 2
              ? topCorner
              : bottomCorner;
          setState(() {
            _isDragging = false;
            _offset = Offset(snappedX, snappedY);
          });
        },
        child: Material(
          color: Colors.transparent,
          elevation: 10,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: Container(
            width: pipWidth,
            height: pipHeight,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.22),
                width: 1,
              ),
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _gradient,
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                showVideo
                    ? RTCVideoView(
                        rtc.remoteRenderer,
                        key: const ValueKey('pip_remote_rtc_view'),
                        mirror: false,
                        objectFit:
                            RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                      )
                    : Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _RoundedParticipantAvatar(
                              username: widget.session.remote.username,
                              avatarUrl: widget.session.remote.avatarUrl,
                              size: 48,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              widget.session.isConnected
                                  ? 'In call'
                                  : 'Calling...',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                if (!widget.session.remote.micOn)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.56),
                        shape: BoxShape.circle,
                      ),
                      child: const HugeIcon(
                        icon: HugeIcons.strokeRoundedMicOff01,
                        color: Colors.white,
                        size: 13,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class CallScreen extends ConsumerStatefulWidget {
  const CallScreen({super.key, required this.session});

  final CallSession session;

  @override
  ConsumerState<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends ConsumerState<CallScreen> {
  List<Color> _localGradient = CallAvatarGradient.fallbackFor('local');
  List<Color> _remoteGradient = CallAvatarGradient.fallbackFor('remote');
  bool _inviteSheetOpen = false;
  String? _loadedLocalKey;
  String? _loadedRemoteKey;
  Timer? _durationTimer;
  Duration _elapsed = Duration.zero;
  final GlobalKey _localVideoKey = GlobalKey(debugLabel: 'local_rtc_view');
  final GlobalKey _remoteVideoKey = GlobalKey(debugLabel: 'remote_rtc_view');
  bool _controlsVisible = true;
  Timer? _controlsTimer;
  static const Duration _controlsHideAfter = Duration(seconds: 5);

  @override
  void initState() {
    super.initState();
    _loadGradients();
    _syncTimer();
    _startControlsTimer();
  }

  @override
  void didUpdateWidget(covariant CallScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session.local.username != widget.session.local.username ||
        oldWidget.session.local.avatarUrl != widget.session.local.avatarUrl ||
        oldWidget.session.remote.username != widget.session.remote.username ||
        oldWidget.session.remote.avatarUrl != widget.session.remote.avatarUrl) {
      _loadGradients();
    }
    if (oldWidget.session.connectedAt != widget.session.connectedAt ||
        oldWidget.session.phase != widget.session.phase) {
      _syncTimer();
    }
  }

  @override
  void dispose() {
    _durationTimer?.cancel();
    _controlsTimer?.cancel();
    super.dispose();
  }

  void _syncTimer() {
    _durationTimer?.cancel();
    final connectedAt = widget.session.connectedAt;
    if (widget.session.phase == CallPhase.connected && connectedAt != null) {
      _elapsed = DateTime.now().difference(connectedAt);
      _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!mounted) return;
        setState(() {
          _elapsed = DateTime.now().difference(connectedAt);
        });
      });
    } else {
      _elapsed = Duration.zero;
    }
  }

  void _startControlsTimer() {
    _controlsTimer?.cancel();
    _controlsTimer = Timer(_controlsHideAfter, () {
      if (!mounted) return;
      setState(() => _controlsVisible = false);
    });
  }

  void _showControls() {
    if (_controlsVisible) {
      _startControlsTimer();
      return;
    }
    setState(() => _controlsVisible = true);
    _startControlsTimer();
  }

  Future<void> _loadGradients() async {
    final local = widget.session.local;
    final remote = widget.session.remote;
    final localKey = '${local.avatarUrl ?? ''}|${local.username}';
    final remoteKey = '${remote.avatarUrl ?? ''}|${remote.username}';

    if (_loadedLocalKey != localKey) {
      _loadedLocalKey = localKey;
      final colors = await CallAvatarGradient.resolve(
        seed: local.username,
        avatarUrl: local.avatarUrl,
      );
      if (mounted && _loadedLocalKey == localKey) {
        setState(() => _localGradient = colors);
      }
    }

    if (_loadedRemoteKey != remoteKey) {
      _loadedRemoteKey = remoteKey;
      final colors = await CallAvatarGradient.resolve(
        seed: remote.username,
        avatarUrl: remote.avatarUrl,
      );
      if (mounted && _loadedRemoteKey == remoteKey) {
        setState(() => _remoteGradient = colors);
      }
    }
  }

  String _formatDuration(Duration d) {
    final mins = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$mins:$secs';
    }
    return '$mins:$secs';
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final isNoAnswer = session.phase == CallPhase.ended &&
        session.isOutgoing &&
        session.endReason == 'timeout' &&
        session.connectedAt == null;
    if (isNoAnswer) {
      return _buildNoAnswerView(context, session);
    }
    if (session.phase == CallPhase.incomingRinging) {
      return _buildIncomingView(context, session);
    }
    return PopScope(
      canPop: !session.isActive,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && session.isActive) {
          ref.read(callProvider.notifier).minimizeCall();
          CallController.onOpenChatRequested?.call(session.chatId);
        }
      },
      child: _buildActiveOrOutgoingView(context, session),
    );
  }

  Widget _buildNoAnswerView(BuildContext context, CallSession session) {
    final cs = Theme.of(context).colorScheme;
    final media = MediaQuery.paddingOf(context);
    final controller = ref.read(callProvider.notifier);
    final avatarUrl = session.remote.avatarUrl?.trim();
    final hasAvatar = avatarUrl != null && avatarUrl.isNotEmpty;

    return Material(
      color: cs.surface,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _remoteGradient,
              ),
            ),
          ),
          if (hasAvatar)
            Image.network(
              avatarUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: ColoredBox(
              color: Colors.black.withValues(alpha: hasAvatar ? 0.34 : 0.14),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                36,
                56,
                36,
                media.bottom > 0 ? 32 : 48,
              ),
              child: Column(
                children: [
                  _RoundedParticipantAvatar(
                    username: session.remote.username,
                    avatarUrl: session.remote.avatarUrl,
                    size: 112,
                  ),
                  const SizedBox(height: 18),
                  const Text(
                    'No one joined',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _IncomingCircleButton(
                        color: cs.surface,
                        iconWidget: Icon(
                          Icons.close_rounded,
                          color: cs.onSurface,
                          size: 32,
                        ),
                        label: 'Close',
                        onTap: controller.dismissEndedCall,
                      ),
                      _IncomingCircleButton(
                        color: cs.primary,
                        iconWidget: HugeIcon(
                          icon: session.initialType == CallMediaType.video
                              ? HugeIcons.strokeRoundedVideo01
                              : HugeIcons.strokeRoundedCall02,
                          color: cs.onPrimary,
                          size: 30,
                        ),
                        label: 'Call again',
                        onTap: controller.callAgain,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildIncomingView(BuildContext context, CallSession session) {
    final media = MediaQuery.paddingOf(context);
    final controller = ref.read(callProvider.notifier);
    final avatarUrl = session.remote.avatarUrl?.trim();
    final hasAvatar = avatarUrl != null && avatarUrl.isNotEmpty;

    return Material(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _remoteGradient,
              ),
            ),
          ),
          if (hasAvatar)
            Image.network(
              avatarUrl,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
            child: ColoredBox(
              color: Colors.black.withValues(alpha: hasAvatar ? 0.34 : 0.14),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                36,
                28,
                36,
                media.bottom > 0 ? 32 : 48,
              ),
              child: Column(
                children: [
                  if (!session.isGroupCall)
                    Text(
                      session.initialType == CallMediaType.video
                          ? 'Video call'
                          : 'Audio call',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                      ),
                    ),
                  const SizedBox(height: 36),
                  _RoundedParticipantAvatar(
                    username: session.remote.username,
                    avatarUrl: session.remote.avatarUrl,
                    size: 112,
                  ),
                  if (session.isGroupCall) ...[
                    const SizedBox(height: 18),
                    Text(
                      session.initialType == CallMediaType.video
                          ? 'Group Video Call'
                          : 'Group Audio Call',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.9),
                        fontSize: 15,
                        fontWeight: FontWeight.w500,
                        letterSpacing: -0.2,
                      ),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Text(
                    session.remote.label,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 28,
                      fontWeight: FontWeight.w600,
                      letterSpacing: -0.4,
                    ),
                  ),
                  if (session.isGroupCall) ...[
                    const SizedBox(height: 6),
                    Text(
                      '${session.joinedCount} participants joined',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.78),
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ],
                  const Spacer(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _IncomingCircleButton(
                        color: const Color(0xFFFF3B30),
                        icon: Icons.close_rounded,
                        label: 'Decline',
                        onTap: controller.declineIncomingCall,
                      ),
                      _IncomingCircleButton(
                        color: const Color(0xFF34C759),
                        iconWidget: HugeIcon(
                          icon: session.initialType == CallMediaType.video
                              ? HugeIcons.strokeRoundedVideo01
                              : HugeIcons.strokeRoundedCall02,
                          color: Colors.white,
                          size: 30,
                        ),
                        label: 'Answer',
                        onTap: controller.acceptIncomingCall,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActiveOrOutgoingView(BuildContext context, CallSession session) {
    final size = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    final controller = ref.read(callProvider.notifier);
    final rtc = controller.rtc;

    final isConnected = session.isConnected;
    final isSwapped = isConnected && session.isSwapped;

    const double pipWidth = 108;
    const double pipHeight = 192; // 9:16 vertical floating PiP card.
    final pipLeft = size.width - pipWidth - 16;
    final pipTop = size.height - pipHeight - padding.bottom - 108;

    final localSurface = !isConnected && !session.local.cameraOn
        ? DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: _remoteGradient,
              ),
            ),
          )
        : _ParticipantSurface(
            participant: session.local,
            gradient: _localGradient,
            renderer: rtc?.localRenderer,
            videoKey: _localVideoKey,
            mirror: session.isFrontCamera && !session.local.screenSharing,
            isLocal: true,
            isCompact: isConnected && !isSwapped,
            onStopSharing: controller.toggleScreenShare,
            rtc: rtc,
          );

    Widget remoteSurface = _ParticipantSurface(
      participant: session.remote,
      gradient: _remoteGradient,
      renderer: rtc?.remoteRenderer,
      videoKey: _remoteVideoKey,
      mirror: false,
      isLocal: false,
      isCompact: isSwapped,
    );

    final remotes = session.remoteParticipants;
    final localPresenterFocused = session.local.screenSharing &&
        (session.maximizedProfileId == null ||
            session.maximizedProfileId == session.local.profileId);
    final showGroupGrid = isConnected &&
        !localPresenterFocused &&
        (remotes.length > 1 || session.maximizedProfileId != null);
    final renderersByProfile = <String, RTCVideoRenderer>{
      for (final participant in remotes)
        if (controller.rtcFor(participant.profileId) != null)
          participant.profileId:
              controller.rtcFor(participant.profileId)!.remoteRenderer,
      if (rtc != null) session.local.profileId: rtc.localRenderer,
    };

    final mainSurface = isConnected
        ? (localPresenterFocused
            ? localSurface
            : showGroupGrid
                ? Padding(
                    padding: EdgeInsets.only(
                      top: padding.top + 64,
                      bottom: padding.bottom + 104,
                    ),
                    child: GroupCallGrid(
                      participants: remotes,
                      maximizedProfileId: session.maximizedProfileId,
                      onDoubleTapParticipant:
                          controller.toggleMaximizeParticipant,
                      onTapStripParticipant: (pid) =>
                          controller.toggleMaximizeParticipant(pid),
                      renderersByProfile: renderersByProfile,
                    ),
                  )
                : (isSwapped ? localSurface : remoteSurface))
        : const SizedBox.shrink();

    final pipSurface =
        (isSwapped || localPresenterFocused) ? remoteSurface : localSurface;

    return Material(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isConnected) Positioned.fill(child: mainSurface),

          // Tap anywhere on the call surface to fade the controls back in and
          // reset the auto hide timer.
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _showControls,
              child: const SizedBox.expand(),
            ),
          ),

          // Local preview starts full screen while outgoing ringing and shrinks smoothly to bottom right 9:16 PiP when connected.
          AnimatedPositioned(
            duration: const Duration(milliseconds: 420),
            curve: Curves.easeOutCubic,
            left: isConnected ? pipLeft : 0,
            top: isConnected ? pipTop : 0,
            width: isConnected ? pipWidth : size.width,
            height: isConnected ? pipHeight : size.height,
            child: GestureDetector(
              onTap: isConnected ? controller.toggleSwap : null,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 420),
                curve: Curves.easeOutCubic,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(isConnected ? 18 : 0),
                  border: isConnected
                      ? Border.all(
                          color: Colors.white.withValues(alpha: 0.24),
                          width: 1,
                        )
                      : null,
                  boxShadow: isConnected
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 18,
                            offset: const Offset(0, 8),
                          ),
                        ]
                      : null,
                ),
                clipBehavior: Clip.antiAlias,
                child: isConnected ? pipSurface : localSurface,
              ),
            ),
          ),

          Positioned(
            top: session.phase == CallPhase.outgoingRinging
                ? padding.top + 88
                : padding.top + 16,
            left: 20,
            right: 20,
            child: AnimatedOpacity(
              opacity: _controlsVisible ? 1.0 : 0.0,
              duration: FlexiyoMotion.popup,
              child: IgnorePointer(
                ignoring: !_controlsVisible,
                child: _TopCallHeader(
                  session: session,
                  durationLabel: session.phase == CallPhase.connected
                      ? _formatDuration(_elapsed)
                      : session.phase == CallPhase.connecting
                          ? 'Connecting...'
                          : session.phase == CallPhase.ended
                              ? (session.errorMessage?.isNotEmpty == true
                                  ? session.errorMessage!
                                  : _endReasonLabel(session.endReason))
                              : 'Ringing...',
                ),
              ),
            ),
          ),

          if (session.isActive)
            Positioned(
              top: padding.top + 8,
              left: 12,
              right: 12,
              child: AnimatedOpacity(
                opacity: _controlsVisible ? 1.0 : 0.0,
                duration: FlexiyoMotion.popup,
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          controller.minimizeCall();
                          CallController.onOpenChatRequested
                              ?.call(session.chatId);
                        },
                        child: const SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedArrowDown01,
                              color: Colors.white,
                              size: 26,
                            ),
                          ),
                        ),
                      ),
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _inviteSheetOpen = true),
                        child: const SizedBox(
                          width: 44,
                          height: 44,
                          child: Center(
                            child: HugeIcon(
                              icon: HugeIcons.strokeRoundedUserGroup,
                              color: Colors.white,
                              size: 24,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          Positioned(
            left: 16,
            right: 16,
            bottom: padding.bottom > 0 ? padding.bottom + 12 : 20,
            child: Center(
              child: AnimatedOpacity(
                opacity: _controlsVisible ? 1.0 : 0.0,
                duration: FlexiyoMotion.popup,
                child: IgnorePointer(
                  ignoring: !_controlsVisible,
                  child: _CallGlassPillControls(
                    session: session,
                    onToggleMute: controller.toggleMute,
                    onToggleCamera: controller.toggleCamera,
                    onFlipCamera: controller.flipCamera,
                    onCycleAudioRoute: controller.cycleAudioRoute,
                    onToggleScreenShare: () {
                      if (session.someoneElseSharing) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content:
                                Text('Someone is already sharing their screen'),
                          ),
                        );
                        return;
                      }
                      controller.toggleScreenShare();
                    },
                    onEndCall: () => controller.endCall(reason: 'hangup'),
                  ),
                ),
              ),
            ),
          ),

          if (_inviteSheetOpen)
            Positioned.fill(
              child: Stack(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _inviteSheetOpen = false),
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.45),
                      child: const SizedBox.expand(),
                    ),
                  ),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: InviteToCallSheet(
                      onClose: () {
                        if (mounted) setState(() => _inviteSheetOpen = false);
                      },
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  String _endReasonLabel(String? reason) {
    return switch (reason) {
      'declined' => 'Declined',
      'timeout' => 'No answer',
      'connection_failed' => 'Connection failed',
      _ => 'Call ended',
    };
  }
}

class _ParticipantSurface extends StatelessWidget {
  const _ParticipantSurface({
    required this.participant,
    required this.gradient,
    required this.renderer,
    required this.videoKey,
    required this.mirror,
    required this.isLocal,
    required this.isCompact,
    this.onStopSharing,
    this.rtc,
  });

  final CallParticipant participant;
  final List<Color> gradient;
  final RTCVideoRenderer? renderer;
  final Key videoKey;
  final bool mirror;
  final bool isLocal;
  final bool isCompact;
  final VoidCallback? onStopSharing;
  final CallWebRtcService? rtc;

  @override
  Widget build(BuildContext context) {
    final hasTrack = renderer != null &&
        renderer!.srcObject != null &&
        renderer!.srcObject!.getVideoTracks().any((t) => t.enabled);
    final showVideo =
        hasTrack && (participant.cameraOn || participant.screenSharing);

    // Local screen share: render the shared screen video (zoomable) with a
    // stop sharing overlay when a track is available.
    if (isLocal && participant.screenSharing) {
      final stopOverlay = Positioned.fill(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.only(bottom: 24),
            child: FilledButton.icon(
              onPressed: onStopSharing,
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFFF3B30),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 12,
                ),
              ),
              icon: const Icon(Icons.stop_rounded, size: 20),
              label: const Text('Stop Sharing'),
            ),
          ),
        ),
      );
      if (!showVideo) {
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: gradient,
            ),
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const HugeIcon(
                  icon: HugeIcons.strokeRoundedScreenShare,
                  color: Colors.white,
                  size: 46,
                ),
                const SizedBox(height: 12),
                const Text(
                  'You are sharing your screen',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        );
      }
      final rawVideo = ColoredBox(
        color: Colors.black,
        child: RTCVideoView(
          renderer!,
          key: videoKey,
          mirror: mirror,
          objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
        ),
      );
      return Stack(
        fit: StackFit.expand,
        children: [
          InteractiveViewer(
            minScale: 1.0,
            maxScale: 4.0,
            child: rawVideo,
          ),
          stopOverlay,
        ],
      );
    }

    final Widget rawVideo = ColoredBox(
      color: Colors.black,
      child: RTCVideoView(
        renderer!,
        key: videoKey,
        mirror: mirror,
        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
      ),
    );

    final Widget videoContent;
    if (!isLocal && participant.screenSharing) {
      videoContent = InteractiveViewer(
        minScale: 1.0,
        maxScale: 4.0,
        child: rawVideo,
      );
    } else if (isLocal &&
        participant.cameraOn &&
        !participant.screenSharing &&
        rtc != null) {
      videoContent = _LocalCameraZoomDetector(
        rtc: rtc!,
        child: rawVideo,
      );
    } else {
      videoContent = rawVideo;
    }

    final Widget baseContent = showVideo
        ? videoContent
        : DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: gradient,
              ),
            ),
            child: Center(
              child: _RoundedParticipantAvatar(
                username: participant.username,
                avatarUrl: participant.avatarUrl,
                size: isCompact ? 54 : 118,
              ),
            ),
          );

    if (participant.micOn) return baseContent;

    return Stack(
      fit: StackFit.expand,
      children: [
        baseContent,
        Positioned(
          top: isCompact ? 8 : 96,
          right: isCompact ? 8 : 16,
          child: Container(
            padding: EdgeInsets.all(isCompact ? 5 : 7),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.56),
              shape: BoxShape.circle,
            ),
            child: HugeIcon(
              icon: HugeIcons.strokeRoundedMicOff01,
              color: Colors.white,
              size: isCompact ? 14 : 18,
            ),
          ),
        ),
      ],
    );
  }
}

class _LocalCameraZoomDetector extends StatefulWidget {
  const _LocalCameraZoomDetector({
    required this.rtc,
    required this.child,
  });

  final CallWebRtcService rtc;
  final Widget child;

  @override
  State<_LocalCameraZoomDetector> createState() =>
      _LocalCameraZoomDetectorState();
}

class _LocalCameraZoomDetectorState extends State<_LocalCameraZoomDetector> {
  double _baseZoom = 1.0;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onScaleStart: (_) {
        _baseZoom = widget.rtc.cameraZoom;
      },
      onScaleUpdate: (details) {
        if (details.pointerCount < 2) return;
        unawaited(widget.rtc.setCameraZoom(_baseZoom * details.scale));
      },
      child: widget.child,
    );
  }
}

class _RoundedParticipantAvatar extends StatelessWidget {
  const _RoundedParticipantAvatar({
    required this.username,
    required this.avatarUrl,
    required this.size,
  });

  final String username;
  final String? avatarUrl;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.24),
          width: 2,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.3),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipOval(
        child: UserAvatar(
          username: username,
          avatarUrl: avatarUrl,
          radius: size / 2,
        ),
      ),
    );
  }
}

class _TopCallHeader extends StatelessWidget {
  const _TopCallHeader({
    required this.session,
    required this.durationLabel,
  });

  final CallSession session;
  final String durationLabel;

  @override
  Widget build(BuildContext context) {
    final showRecipientChip = session.phase == CallPhase.outgoingRinging;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showRecipientChip) ...[
          _PulsingAvatar(
            username: session.remote.username,
            avatarUrl: session.remote.avatarUrl,
            size: 112,
          ),
          const SizedBox(height: 18),
        ],
        Text(
          session.remote.label,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: Colors.white,
            fontSize: showRecipientChip ? 24 : 20,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.3,
            shadows: const [
              Shadow(color: Colors.black45, blurRadius: 10),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Text(
          durationLabel,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: showRecipientChip ? 14.5 : 13.5,
            fontWeight: FontWeight.w500,
            shadows: const [
              Shadow(color: Colors.black45, blurRadius: 8),
            ],
          ),
        ),
      ],
    );
  }
}

class _PulsingAvatar extends StatefulWidget {
  const _PulsingAvatar({
    required this.username,
    required this.avatarUrl,
    required this.size,
  });

  final String username;
  final String? avatarUrl;
  final double size;

  @override
  State<_PulsingAvatar> createState() => _PulsingAvatarState();
}

class _PulsingAvatarState extends State<_PulsingAvatar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final outerSize = widget.size * 1.55;
    return SizedBox(
      width: outerSize,
      height: outerSize,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, child) {
          final t1 = _controller.value;
          final t2 = (_controller.value + 0.5) % 1.0;
          return Stack(
            alignment: Alignment.center,
            children: [
              _pulseRing(t1),
              _pulseRing(t2),
              child!,
            ],
          );
        },
        child: _RoundedParticipantAvatar(
          username: widget.username,
          avatarUrl: widget.avatarUrl,
          size: widget.size,
        ),
      ),
    );
  }

  Widget _pulseRing(double progress) {
    final diameter = widget.size + (widget.size * 0.52 * progress);
    final opacity = (1.0 - progress).clamp(0.0, 1.0) * 0.34;
    return Container(
      width: diameter,
      height: diameter,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: opacity),
          width: 2,
        ),
        color: Colors.white.withValues(alpha: opacity * 0.25),
      ),
    );
  }
}

class _IncomingCircleButton extends StatelessWidget {
  const _IncomingCircleButton({
    required this.color,
    this.icon,
    this.iconWidget,
    required this.label,
    required this.onTap,
  });

  final Color color;
  final IconData? icon;
  final Widget? iconWidget;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: color,
          shape: const CircleBorder(),
          elevation: 6,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: SizedBox(
              width: 72,
              height: 72,
              child: Center(
                child: iconWidget ?? Icon(icon, color: Colors.white, size: 34),
              ),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.9),
            fontSize: 13,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _CallGlassPillControls extends StatelessWidget {
  const _CallGlassPillControls({
    required this.session,
    required this.onToggleMute,
    required this.onToggleCamera,
    required this.onFlipCamera,
    required this.onCycleAudioRoute,
    required this.onToggleScreenShare,
    required this.onEndCall,
  });

  final CallSession session;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleCamera;
  final VoidCallback onFlipCamera;
  final VoidCallback onCycleAudioRoute;
  final VoidCallback onToggleScreenShare;
  final VoidCallback onEndCall;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const double height = 72;
    final radius = BorderRadius.circular(height / 2);
    final isCameraOn = session.local.cameraOn;
    final isMobile = !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    final glassBg = isDark
        ? cs.surfaceContainerHighest.withValues(alpha: 0.62)
        : cs.surface.withValues(alpha: 0.72);
    final glassBorder = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : Colors.black.withValues(alpha: 0.10);
    final pillWidth = MediaQuery.sizeOf(context).width * 0.92;
    final audioIcon = switch (session.audioRoute) {
      AudioRoute.bluetooth => HugeIcons.strokeRoundedAirpod03,
      AudioRoute.speaker => HugeIcons.strokeRoundedVolume02,
      AudioRoute.earpiece => HugeIcons.strokeRoundedVolumeOff,
      AudioRoute.muted => HugeIcons.strokeRoundedVolumeOff,
    };
    final audioTooltip = switch (session.audioRoute) {
      AudioRoute.bluetooth => 'Bluetooth audio',
      AudioRoute.speaker => 'Speaker',
      AudioRoute.earpiece => 'Ear Speaker',
      AudioRoute.muted => 'Muted speaker',
    };

    return Container(
      width: pillWidth,
      height: height,
      decoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(
          color: Colors.black.withValues(alpha: 0.35),
          width: 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.42),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: glassBg,
              borderRadius: radius,
              border: Border.all(
                color: glassBorder,
                width: 1,
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _PillIconButton(
                    tooltip: session.local.micOn ? 'Mute' : 'Unmute',
                    active: !session.local.micOn,
                    activeColor: isDark ? Colors.white : Colors.black,
                    onTap: onToggleMute,
                    child: HugeIcon(
                      icon: session.local.micOn
                          ? HugeIcons.strokeRoundedMic01
                          : HugeIcons.strokeRoundedMicOff01,
                      size: 25,
                      color: !session.local.micOn
                          ? (isDark ? Colors.black : Colors.white)
                          : (isDark ? Colors.white : Colors.black),
                    ),
                  ),
                  _PillIconButton(
                    tooltip: session.local.cameraOn
                        ? 'Turn off camera'
                        : 'Turn on camera',
                    active: false,
                    onTap: onToggleCamera,
                    child: HugeIcon(
                      icon: session.local.cameraOn
                          ? HugeIcons.strokeRoundedVideo01
                          : HugeIcons.strokeRoundedVideoOff,
                      size: 25,
                      color: isDark ? Colors.white : Colors.black,
                    ),
                  ),
                  if (isCameraOn && isMobile)
                    _PillIconButton(
                      tooltip: 'Switch camera',
                      active: false,
                      onTap: onFlipCamera,
                      child: HugeIcon(
                        icon: HugeIcons.strokeRoundedRefreshCcw,
                        size: 24,
                        color: isDark ? Colors.white : Colors.black,
                      ),
                    )
                  else
                    _PillIconButton(
                      tooltip: audioTooltip,
                      active: session.audioRoute == AudioRoute.speaker ||
                          session.audioRoute == AudioRoute.bluetooth,
                      activeColor: isDark ? Colors.white : Colors.black,
                      onTap: onCycleAudioRoute,
                      child: HugeIcon(
                        icon: audioIcon,
                        size: 25,
                        color: (session.audioRoute == AudioRoute.speaker ||
                                session.audioRoute == AudioRoute.bluetooth)
                            ? (isDark ? Colors.black : Colors.white)
                            : (isDark ? Colors.white : Colors.black),
                      ),
                    ),
                  _PillIconButton(
                    tooltip: session.local.screenSharing
                        ? 'Stop sharing'
                        : 'Share screen',
                    active: session.local.screenSharing,
                    activeColor: const Color(0xFF34C759),
                    onTap: session.isConnected ? onToggleScreenShare : null,
                    child: HugeIcon(
                      icon: session.local.screenSharing
                          ? HugeIcons.strokeRoundedScreenShareOff
                          : HugeIcons.strokeRoundedScreenShare,
                      size: 24,
                      color: session.local.screenSharing
                          ? Colors.white
                          : session.someoneElseSharing
                              ? (isDark ? Colors.white : Colors.black)
                                  .withValues(alpha: 0.35)
                              : (isDark ? Colors.white : Colors.black),
                    ),
                  ),
                  _PillIconButton(
                    tooltip: 'End call',
                    active: true,
                    activeColor: cs.error,
                    activeIconColor: cs.onError,
                    onTap: onEndCall,
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedCallEnd04,
                      size: 26,
                      color: cs.onError,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillIconButton extends StatefulWidget {
  const _PillIconButton({
    required this.tooltip,
    required this.active,
    this.activeColor,
    this.activeIconColor,
    required this.onTap,
    required this.child,
  });

  final String tooltip;
  final bool active;
  final Color? activeColor;
  final Color? activeIconColor;
  final VoidCallback? onTap;
  final Widget child;

  @override
  State<_PillIconButton> createState() => _PillIconButtonState();
}

class _PillIconButtonState extends State<_PillIconButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bgColor = widget.active
        ? (widget.activeColor ?? (isDark ? Colors.white : Colors.black))
        : (_pressed || _hovered)
            ? (isDark ? Colors.white : Colors.black).withValues(alpha: 0.12)
            : Colors.transparent;

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.onTap == null
            ? null
            : (_) => setState(() => _pressed = true),
        onTapUp: widget.onTap == null
            ? null
            : (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: bgColor,
            shape: BoxShape.circle,
          ),
          child: Center(child: widget.child),
        ),
      ),
    );
  }
}
