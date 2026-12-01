import 'dart:math' as math;

import 'package:flutter/material.dart';

enum MessageEffectType {
  hearts('hearts', 'Hearts', Color(0xFFEC4899)),
  fire('fire', 'Fire', Color(0xFFF97316)),
  water('water', 'Water', Color(0xFF0EA5E9)),
  petFur('pet_fur', 'Pet Fur', Color(0xFFD97706)),
  sparkle('sparkle', 'Sparkle', Color(0xFFA855F7));

  const MessageEffectType(this.id, this.label, this.accentColor);

  final String id;
  final String label;
  final Color accentColor;

  static MessageEffectType? fromId(String? id) {
    if (id == null) return null;
    for (final value in values) {
      if (value.id == id) return value;
    }
    return null;
  }
}

class MessageEffectDecorator extends StatefulWidget {
  const MessageEffectDecorator({
    super.key,
    required this.effectId,
    required this.child,
    this.borderRadius = 18,
  });

  final String? effectId;
  final Widget child;
  final double borderRadius;

  @override
  State<MessageEffectDecorator> createState() =>
      _MessageEffectDecoratorState();
}

class _MessageEffectDecoratorState extends State<MessageEffectDecorator>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2400),
    );
    if (widget.effectId != null) {
      _controller.repeat();
    }
  }

  @override
  void didUpdateWidget(covariant MessageEffectDecorator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.effectId != null && !_controller.isAnimating) {
      _controller.repeat();
    } else if (widget.effectId == null && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effect = MessageEffectType.fromId(widget.effectId);
    if (effect == null) return widget.child;

    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return CustomPaint(
          foregroundPainter: _EffectBorderPainter(
            effect: effect,
            progress: _controller.value,
            borderRadius: widget.borderRadius,
          ),
          painter: effect == MessageEffectType.petFur
              ? _PawBackgroundPainter(
                  color: effect.accentColor.withValues(alpha: 0.14),
                )
              : null,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(
                color: effect.accentColor.withValues(
                  alpha: effect == MessageEffectType.petFur ? 0.55 : 0.45,
                ),
                width: effect == MessageEffectType.petFur ? 2.2 : 1.5,
              ),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  effect.accentColor.withValues(alpha: 0.16),
                  effect.accentColor.withValues(alpha: 0.05),
                ],
              ),
            ),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

class _PawBackgroundPainter extends CustomPainter {
  const _PawBackgroundPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    final spots = [
      Offset(size.width * 0.2, size.height * 0.3),
      Offset(size.width * 0.78, size.height * 0.68),
    ];
    for (final c in spots) {
      canvas.drawOval(
        Rect.fromCenter(center: c, width: 10, height: 8),
        paint,
      );
      for (final dx in [-5.0, -1.7, 1.7, 5.0]) {
        canvas.drawCircle(
          Offset(c.dx + dx, c.dy - 6.5 + dx.abs() * 0.25),
          2.1,
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _PawBackgroundPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _EffectBorderPainter extends CustomPainter {
  const _EffectBorderPainter({
    required this.effect,
    required this.progress,
    required this.borderRadius,
  });

  final MessageEffectType effect;
  final double progress;
  final double borderRadius;

  Offset _pointOnPerimeter(Size size, double t) {
    final w = size.width;
    final h = size.height;
    final perim = 2 * (w + h);
    var d = (t % 1.0) * perim;
    if (d < w) return Offset(d, 0);
    d -= w;
    if (d < h) return Offset(w, d);
    d -= h;
    if (d < w) return Offset(w - d, h);
    d -= w;
    return Offset(0, h - d);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress;
    switch (effect) {
      case MessageEffectType.hearts:
        const positions = [0.08, 0.24, 0.42, 0.62, 0.84];
        const angles = [-0.35, 0.28, -0.22, 0.4, -0.18];
        for (var i = 0; i < positions.length; i++) {
          final p = _pointOnPerimeter(size, positions[i]);
          final pulse = 0.8 + 0.35 * math.sin((t * 2 * math.pi) + i * 1.3);
          _drawHeart(canvas, p, 5.5 * pulse, angles[i]);
        }
      case MessageEffectType.fire:
        for (var i = 0; i < 6; i++) {
          final p = _pointOnPerimeter(size, (t + i / 6) % 1.0);
          final flick = 0.85 + 0.3 * math.sin(t * 6 * math.pi + i);
          final paint = Paint()
            ..color = Color.lerp(
              const Color(0xFFEF4444),
              const Color(0xFFFACC15),
              (i % 2 == 0) ? 0.3 : 0.75,
            )!
                .withValues(alpha: 0.9);
          final path = Path()
            ..moveTo(p.dx, p.dy - 6 * flick)
            ..quadraticBezierTo(
                p.dx + 4.5, p.dy, p.dx, p.dy + 4 * flick)
            ..quadraticBezierTo(
                p.dx - 4.5, p.dy, p.dx, p.dy - 6 * flick);
          canvas.drawPath(path, paint);
        }
      case MessageEffectType.water:
        final wavePaint = Paint()
          ..color = const Color(0xFF38BDF8).withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6;
        for (var i = 0; i < 3; i++) {
          final phase = (t + i * 0.33) % 1.0;
          final spread = phase * 6.0;
          final alpha = (1.0 - phase) * 0.7;
          wavePaint.color = const Color(0xFF38BDF8).withValues(alpha: alpha);
          final rrect = RRect.fromRectAndRadius(
            Rect.fromLTWH(-spread, -spread, size.width + spread * 2,
                size.height + spread * 2),
            Radius.circular(borderRadius + spread),
          );
          canvas.drawRRect(rrect, wavePaint);
        }
      case MessageEffectType.petFur:
        final furPaint = Paint()
          ..color = const Color(0xFFD97706).withValues(alpha: 0.65)
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round;
        for (var i = 0; i < 16; i++) {
          final p = _pointOnPerimeter(size, i / 16);
          final sway = math.sin(t * 2 * math.pi + i) * 1.5;
          canvas.drawLine(
            p,
            Offset(p.dx + sway, p.dy - 3.5),
            furPaint,
          );
        }
      case MessageEffectType.sparkle:
        for (var i = 0; i < 8; i++) {
          final p = _pointOnPerimeter(size, (i / 8 + t * 0.2) % 1.0);
          final pulse = 0.5 + 0.5 * math.sin(t * 2 * math.pi + i * 0.9);
          final r = 4.5 * pulse;
          final paint = Paint()
            ..color = Color.lerp(
              const Color(0xFFC084FC),
              const Color(0xFFFDE047),
              pulse,
            )!
                .withValues(alpha: 0.95);
          final path = Path()
            ..moveTo(p.dx, p.dy - r)
            ..lineTo(p.dx + r * 0.3, p.dy - r * 0.3)
            ..lineTo(p.dx + r, p.dy)
            ..lineTo(p.dx + r * 0.3, p.dy + r * 0.3)
            ..lineTo(p.dx, p.dy + r)
            ..lineTo(p.dx - r * 0.3, p.dy + r * 0.3)
            ..lineTo(p.dx - r, p.dy)
            ..lineTo(p.dx - r * 0.3, p.dy - r * 0.3)
            ..close();
          canvas.drawPath(path, paint);
        }
    }
  }

  void _drawHeart(Canvas canvas, Offset center, double size, double angle) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    final paint = Paint()..color = const Color(0xFFEC4899);
    final path = Path()
      ..moveTo(0, size * 0.35)
      ..cubicTo(-size, -size * 0.35, -size * 0.5, -size, 0, -size * 0.4)
      ..cubicTo(size * 0.5, -size, size, -size * 0.35, 0, size * 0.35);
    canvas.drawPath(path, paint);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _EffectBorderPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.effect != effect;
}

class MessageEffectsPickerSheet extends StatelessWidget {
  const MessageEffectsPickerSheet({
    super.key,
    required this.previewText,
    required this.selectedEffectId,
  });

  final String previewText;
  final String? selectedEffectId;

  static Future<String?> show(
    BuildContext context, {
    required String previewText,
    required String? selectedEffectId,
  }) {
    return showModalBottomSheet<String?>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => MessageEffectsPickerSheet(
        previewText: previewText,
        selectedEffectId: selectedEffectId,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final text = previewText.trim().isEmpty ? 'Hello!' : previewText.trim();

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(
                  'Message Effects',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                ),
                const Spacer(),
                if (selectedEffectId != null)
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(''),
                    child: const Text('Clear'),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            ...MessageEffectType.values.map((effect) {
              final isSelected = selectedEffectId == effect.id;
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(16),
                  onTap: () => Navigator.of(context).pop(effect.id),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(16),
                      color: isSelected
                          ? cs.primaryContainer.withValues(alpha: 0.35)
                          : cs.surfaceContainerHighest.withValues(alpha: 0.35),
                    ),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 72,
                          child: Text(
                            effect.label,
                            style: Theme.of(context)
                                .textTheme
                                .labelLarge
                                ?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: MessageEffectDecorator(
                              effectId: effect.id,
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 8),
                                child: Text(
                                  text,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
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
            }),
          ],
        ),
      ),
    );
  }
}
