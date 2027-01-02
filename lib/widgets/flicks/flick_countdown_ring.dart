import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// Low-opacity circular timer placed top-right inside the Flick aperture.
/// Drains anticlockwise from 100% (`progress = 1.0`) to 0% (`progress = 0.0`).
class FlickCountdownRing extends StatelessWidget {
  const FlickCountdownRing({
    super.key,
    required this.progress,
    this.size = 34,
    this.secondsLeft,
  });

  final double progress;
  final double size;
  final int? secondsLeft;

  @override
  Widget build(BuildContext context) {
    final clamped = progress.clamp(0.0, 1.0);
    return Opacity(
      opacity: 0.72,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.36),
          shape: BoxShape.circle,
        ),
        child: CustomPaint(
          painter: _AnticlockwiseRingPainter(progress: clamped),
          child: secondsLeft != null
              ? Center(
                  child: Text(
                    '$secondsLeft',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      height: 1.0,
                    ),
                  ),
                )
              : null,
        ),
      ),
    );
  }
}

class _AnticlockwiseRingPainter extends CustomPainter {
  _AnticlockwiseRingPainter({required this.progress});

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    const strokeWidth = 2.6;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) - strokeWidth) / 2;

    final trackPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.24)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth;
    canvas.drawCircle(center, radius, trackPaint);

    if (progress <= 0) return;

    final arcPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.92)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;

    // Negative sweep drains anticlockwise from 12 o'clock.
    final sweep = -2 * math.pi * progress;
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      sweep,
      false,
      arcPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _AnticlockwiseRingPainter oldDelegate) =>
      oldDelegate.progress != progress;
}
