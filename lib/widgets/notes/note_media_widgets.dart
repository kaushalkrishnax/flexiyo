import 'dart:math' as math;

import 'package:hugeicons/hugeicons.dart';
import 'package:material_ui/material_ui.dart';

class NoteMarqueeText extends StatefulWidget {
  const NoteMarqueeText({
    super.key,
    required this.text,
    required this.style,
    this.textAlign = TextAlign.left,
  });

  final String text;
  final TextStyle style;
  final TextAlign textAlign;

  @override
  State<NoteMarqueeText> createState() => _NoteMarqueeTextState();
}

class _NoteMarqueeTextState extends State<NoteMarqueeText> {
  final ScrollController _scrollController = ScrollController();
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startIfNeeded());
  }

  @override
  void didUpdateWidget(covariant NoteMarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _startIfNeeded());
    }
  }

  Future<void> _startIfNeeded() async {
    if (_running || !mounted || !_scrollController.hasClients) return;
    final maxExtent = _scrollController.position.maxScrollExtent;
    if (maxExtent <= 2) return;
    _running = true;
    try {
      while (mounted && _scrollController.hasClients) {
        final currentMax = _scrollController.position.maxScrollExtent;
        if (currentMax <= 2) break;
        await Future<void>.delayed(const Duration(milliseconds: 900));
        if (!mounted || !_scrollController.hasClients) break;
        final durationMs = (currentMax * 35).clamp(1600, 12000).round();
        await _scrollController.animateTo(
          currentMax,
          duration: Duration(milliseconds: durationMs),
          curve: Curves.linear,
        );
        if (!mounted || !_scrollController.hasClients) break;
        await Future<void>.delayed(const Duration(milliseconds: 800));
        if (!mounted || !_scrollController.hasClients) break;
        _scrollController.jumpTo(0);
      }
    } catch (_) {
    } finally {
      _running = false;
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _scrollController,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(
        widget.text,
        style: widget.style,
        maxLines: 1,
        softWrap: false,
        textAlign: widget.textAlign,
      ),
    );
  }
}

class NoteProgressPlayButton extends StatelessWidget {
  const NoteProgressPlayButton({
    super.key,
    required this.isPlaying,
    required this.progress,
    required this.onTap,
    this.size = 20,
    this.iconColor = Colors.white,
  });

  final bool isPlaying;
  final double progress;
  final VoidCallback onTap;
  final double size;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    final pink = Theme.of(context).colorScheme.primary;
    const blue = Color(0xFF1572DB);

    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: const EdgeInsets.all(2),
        child: SizedBox(
          width: size,
          height: size,
          child: CustomPaint(
            painter: _GradientRingPainter(
              progress: progress.clamp(0.0, 1.0),
              pink: pink,
              blue: blue,
            ),
            child: Center(
              child: HugeIcon(
                icon: isPlaying
                    ? HugeIcons.strokeRoundedStop
                    : HugeIcons.strokeRoundedPlay,
                size: size * 0.5,
                color: iconColor,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _GradientRingPainter extends CustomPainter {
  const _GradientRingPainter({
    required this.progress,
    required this.pink,
    required this.blue,
  });

  final double progress;
  final Color pink;
  final Color blue;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.0;
    final rect = Rect.fromLTWH(
      strokeWidth / 2,
      strokeWidth / 2,
      size.width - strokeWidth,
      size.height - strokeWidth,
    );
    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.28)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawArc(rect, 0, math.pi * 2, false, trackPaint);

    if (progress <= 0.001) return;
    final sweep = math.pi * 2 * progress;
    final gradientPaint = Paint()
      ..shader = SweepGradient(
        startAngle: -math.pi / 2,
        endAngle: math.pi * 1.5,
        colors: [pink, blue, pink],
        stops: const [0.0, 0.5, 1.0],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -math.pi / 2, sweep, false, gradientPaint);
  }

  @override
  bool shouldRepaint(covariant _GradientRingPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.pink != pink ||
        oldDelegate.blue != blue;
  }
}

class ThoughtBubbleTail extends StatelessWidget {
  const ThoughtBubbleTail({
    super.key,
    required this.color,
    this.lumpSize = 12,
    this.dotSize = 6,
    this.gap = 3,
    this.offsetX = -18,
  });

  final Color color;
  final double lumpSize;
  final double dotSize;
  final double gap;
  final double offsetX;

  @override
  Widget build(BuildContext context) {
    return Transform.translate(
      offset: Offset(offsetX, -lumpSize * 0.45),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: lumpSize,
            height: lumpSize,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
            ),
          ),
          SizedBox(height: gap),
          Transform.translate(
            offset: Offset(lumpSize * 0.65, 0),
            child: Container(
              width: dotSize,
              height: dotSize,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class NoteSheetHandle extends StatelessWidget {
  const NoteSheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 4,
      decoration: BoxDecoration(
        color: Colors.white24,
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

class NoteMusicHeader extends StatelessWidget {
  const NoteMusicHeader({
    super.key,
    required this.title,
    this.artist = '',
    required this.color,
    this.iconBackgroundColor,
    this.iconSize = 15,
    this.titleSize = 13,
    this.artistSize = 12,
    this.centered = false,
  });

  final String title;
  final String artist;
  final Color color;
  final Color? iconBackgroundColor;
  final double iconSize;
  final double titleSize;
  final double artistSize;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final artistColor = color.withValues(alpha: 0.62);
    final titleStyle = TextStyle(
      color: color,
      fontSize: titleSize,
      fontWeight: FontWeight.w700,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        if (centered)
          SizedBox(
            width: double.infinity,
            child: Stack(
              alignment: Alignment.center,
              children: [
                Center(
                  child: NoteMarqueeText(
                    text: title,
                    textAlign: TextAlign.center,
                    style: titleStyle,
                  ),
                ),
                Positioned(
                  left: 0,
                  child: Container(
                    color: iconBackgroundColor,
                    padding: const EdgeInsets.only(right: 4),
                    child: HugeIcon(
                      icon: HugeIcons.strokeRoundedAudioWave01,
                      size: iconSize,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          )
        else
          Row(
            children: [
              HugeIcon(
                icon: HugeIcons.strokeRoundedAudioWave01,
                size: iconSize,
                color: color,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: NoteMarqueeText(
                  text: title,
                  style: titleStyle,
                ),
              ),
            ],
          ),
        if (artist.isNotEmpty) ...[
          const SizedBox(height: 1.5),
          Text(
            artist,
            textAlign: centered ? TextAlign.center : TextAlign.left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: artistColor,
              fontSize: artistSize,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ],
    );
  }
}
