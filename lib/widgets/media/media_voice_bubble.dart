import 'dart:async';
import 'dart:math' as math;

import 'package:flexiyo/models/message.dart';
import 'package:flexiyo/services/media/media_service.dart';
import 'package:flexiyo/services/voice_note_playback_controller.dart';
import 'package:flexiyo/widgets/common/flexiyo_spinner.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class MediaVoiceBubble extends ConsumerStatefulWidget {
  const MediaVoiceBubble({
    super.key,
    required this.message,
    required this.isMine,
    this.speakerName,
    this.speakerAvatarUrl,
  });

  final Message message;
  final bool isMine;
  final String? speakerName;
  final String? speakerAvatarUrl;

  @override
  ConsumerState<MediaVoiceBubble> createState() => _MediaVoiceBubbleState();
}

class _MediaVoiceBubbleState extends ConsumerState<MediaVoiceBubble> {
  static const Color _outgoingPurple = Color(0xFF7C3AED);
  static const int _barCount = 44;

  final _controller = VoiceNotePlaybackController.instance;
  bool _expired = false;
  bool _viewPingSent = false;
  double? _dragFraction;

  MediaRef get _ref => widget.message.mediaRef!;
  bool get _isViewLimited => _ref.policy != ViewPolicy.unlimited;

  Future<void> _toggle() async {
    if (_expired) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('This voice note is no longer available')),
      );
      return;
    }
    final service = ref.read(mediaServiceProvider);
    if (!widget.isMine && _isViewLimited && !_viewPingSent) {
      _viewPingSent = true;
      unawaited(service.markViewed(_ref.id));
    }
    await _controller.toggle(
      message: widget.message,
      mediaService: service,
      isMine: widget.isMine,
      speakerName: widget.speakerName,
      speakerAvatarUrl: widget.speakerAvatarUrl,
      onLimitedComplete: () {
        if (!widget.isMine && _isViewLimited && mounted) {
          setState(() => _expired = true);
        }
      },
    );
  }

  String _format(Duration d) {
    final mins = d.inMinutes;
    final secs = d.inSeconds % 60;
    return '$mins:${secs.toString().padLeft(2, '0')}';
  }

  String _speedLabel(double speed) {
    if (speed == 1.5) return '1.5x';
    if (speed == 2.0) return '2x';
    return '1x';
  }

  List<double> _bars() {
    final seed = _ref.id.codeUnits.fold<int>(7, (a, b) => a * 31 + b);
    final rnd = math.Random(seed);
    return List.generate(_barCount, (_) => 0.14 + rnd.nextDouble() * 0.86);
  }

  void _updateDrag(Offset localPosition, double width) {
    if (width <= 0) return;
    final frac = (localPosition.dx / width).clamp(0.0, 1.0);
    setState(() => _dragFraction = frac);
  }

  Future<void> _finishDrag(Duration duration) async {
    final frac = _dragFraction;
    setState(() => _dragFraction = null);
    if (frac == null || duration <= Duration.zero) return;
    final target = Duration(
      milliseconds: (duration.inMilliseconds * frac).round(),
    );
    await _controller.seek(widget.message.id, target);
  }

  @override
  Widget build(BuildContext context) {
    final bubbleColor =
        widget.isMine ? _outgoingPurple : const Color(0xFF26282F);
    final bars = _bars();
    final fallbackDuration = Duration(milliseconds: _ref.durationMs ?? 0);

    return ValueListenableBuilder<VoiceNotePlaybackState>(
      valueListenable: _controller.state,
      builder: (context, pb, _) {
        final isActive = pb.messageId == widget.message.id;
        final isPreparing = isActive && pb.isPreparing;
        final isPlaying = isActive && pb.isPlaying;
        final isPaused = isActive && pb.isPaused;
        final canSeek = isPlaying || isPaused;
        final duration = isActive && pb.duration > Duration.zero
            ? pb.duration
            : fallbackDuration;
        final position = isActive ? pb.position : Duration.zero;
        final playbackProgress = duration.inMilliseconds == 0
            ? 0.0
            : (position.inMilliseconds / duration.inMilliseconds)
                .clamp(0.0, 1.0);
        final visualProgress = _dragFraction ?? playbackProgress;
        final label = isPlaying || isPaused || position > Duration.zero
            ? _format(
                _dragFraction != null
                    ? Duration(
                        milliseconds:
                            (duration.inMilliseconds * _dragFraction!).round(),
                      )
                    : position,
              )
            : _format(duration);

        return GestureDetector(
          onTap: _toggle,
          child: Container(
            width: 296,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            decoration: BoxDecoration(
              color: bubbleColor,
              borderRadius: BorderRadius.circular(22),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 32,
                      child: Center(
                        child: isPreparing
                            ? const FlexiyoSpinner(
                                size: 18,
                                strokeWidth: 2,
                                color: Colors.white,
                              )
                            : _expired
                                ? const HugeIcon(
                                    icon: HugeIcons.strokeRoundedEyeOff,
                                    color: Colors.white,
                                    size: 20,
                                  )
                                : Icon(
                                    isPlaying
                                        ? Icons.pause_rounded
                                        : Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 30,
                                  ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 162,
                      height: 46,
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onLongPress: () {},
                        onLongPressStart: (_) {},
                        onHorizontalDragStart: canSeek
                            ? (d) => _updateDrag(d.localPosition, 162)
                            : (_) {},
                        onHorizontalDragUpdate: canSeek
                            ? (d) => _updateDrag(d.localPosition, 162)
                            : (_) {},
                        onHorizontalDragEnd:
                            canSeek ? (_) => _finishDrag(duration) : (_) {},
                        onHorizontalDragCancel: canSeek
                            ? () => setState(() => _dragFraction = null)
                            : () {},
                        child: Stack(
                          alignment: Alignment.centerLeft,
                          children: [
                            _waveform(
                              bars,
                              Colors.white.withValues(alpha: 0.42),
                            ),
                            ClipRect(
                              clipper: _FractionClipper(visualProgress),
                              child: _waveform(bars, Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 54,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Text(
                            _expired ? '—' : label,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 4),
                          SizedBox(
                            height: 24,
                            child: isPlaying
                                ? GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () =>
                                        unawaited(_controller.cycleSpeed()),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 3,
                                      ),
                                      alignment: Alignment.center,
                                      decoration: BoxDecoration(
                                        color: Colors.white
                                            .withValues(alpha: 0.22),
                                        borderRadius:
                                            BorderRadius.circular(999),
                                      ),
                                      child: Text(
                                        _speedLabel(pb.speed),
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          height: 1.1,
                                          fontFeatures: [
                                            FontFeature.tabularFigures()
                                          ],
                                        ),
                                      ),
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'View transcription',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (isActive && pb.error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      pb.error!,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.72),
                        fontSize: 11,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _waveform(List<double> bars, Color color) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (var i = 0; i < bars.length; i++)
          Expanded(
            child: Center(
              child: Container(
                width: 2.5,
                height: math.max(3.0, 40 * bars[i]),
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(2.5),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _FractionClipper extends CustomClipper<Rect> {
  _FractionClipper(this.fraction);

  final double fraction;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * fraction, size.height);

  @override
  bool shouldReclip(covariant _FractionClipper old) => old.fraction != fraction;
}
