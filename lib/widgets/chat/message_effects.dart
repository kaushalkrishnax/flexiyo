import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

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
  State<MessageEffectDecorator> createState() => _MessageEffectDecoratorState();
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
                  alpha: effect == MessageEffectType.petFur ? 0.5 : 0.42,
                ),
                width: effect == MessageEffectType.petFur ? 1.8 : 1.3,
              ),
              boxShadow: [
                BoxShadow(
                  color: effect.accentColor.withValues(
                    alpha:
                        0.14 + 0.06 * math.sin(_controller.value * 2 * math.pi),
                  ),
                  blurRadius: 14,
                  spreadRadius: 0.5,
                ),
              ],
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  effect.accentColor.withValues(alpha: 0.16),
                  effect.accentColor.withValues(alpha: 0.04),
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

  ({Offset pos, Offset normal}) _sampleRoundedRect(Size size, double t) {
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(borderRadius),
    );
    final path = Path()..addRRect(rrect);
    final metrics = path.computeMetrics().toList();
    if (metrics.isEmpty) {
      return (pos: Offset.zero, normal: const Offset(0, -1));
    }
    final m = metrics.first;
    final dist = (t % 1.0) * m.length;
    final tangent = m.getTangentForOffset(dist);
    if (tangent == null) {
      return (pos: Offset.zero, normal: const Offset(0, -1));
    }
    // Outward normal for clockwise rounded rect
    final tx = tangent.vector.dx;
    final ty = tangent.vector.dy;
    return (pos: tangent.position, normal: Offset(ty, -tx));
  }

  @override
  void paint(Canvas canvas, Size size) {
    final t = progress;
    switch (effect) {
      case MessageEffectType.hearts:
        const count = 8;
        for (var i = 0; i < count; i++) {
          final life = (t + i / count) % 1.0;
          final ease = math.sin(life * math.pi);
          final sample = _sampleRoundedRect(size, (i / count + 0.07) % 1.0);
          final driftY = -life * 14.0;
          final swayX = math.sin(life * 2 * math.pi + i) * 3.5;
          final center = sample.pos +
              sample.normal * (2.5 + life * 4.0) +
              Offset(swayX, driftY);
          final color = Color.lerp(
            const Color(0xFFEC4899),
            const Color(0xFFF472B6),
            (i % 3) / 2,
          )!
              .withValues(alpha: (ease * 0.92).clamp(0.0, 1.0));
          _drawHeart(
            canvas,
            center,
            4.2 + ease * 2.8,
            math.sin(i * 1.7 + life * 3.0) * 0.25,
            color,
          );
        }
      case MessageEffectType.fire:
        // Soft warm rim glow
        final rimPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4
          ..color = const Color(0xFFF97316).withValues(
            alpha: 0.25 + 0.15 * math.sin(t * 4 * math.pi),
          )
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Offset.zero & size,
            Radius.circular(borderRadius),
          ),
          rimPaint,
        );

        const flames = 10;
        for (var i = 0; i < flames; i++) {
          final life = (t * 1.5 + i / flames) % 1.0;
          final sample = _sampleRoundedRect(
            size,
            (i / flames + t * 0.15) % 1.0,
          );
          final flick = math.sin(life * math.pi);
          final center = sample.pos + Offset(0, -life * 8.0);
          final outerColor = Color.lerp(
            const Color(0xFFEF4444),
            const Color(0xFFF97316),
            life,
          )!
              .withValues(alpha: (flick * 0.85).clamp(0.0, 1.0));
          final coreColor = const Color(0xFFFEF08A)
              .withValues(alpha: (flick * 0.9).clamp(0.0, 1.0));
          final h = 6.5 * (0.6 + 0.5 * flick);
          final w = 3.8 * (0.7 + 0.3 * flick);
          final path = Path()
            ..moveTo(center.dx, center.dy - h)
            ..quadraticBezierTo(
                center.dx + w, center.dy, center.dx, center.dy + h * 0.45)
            ..quadraticBezierTo(
                center.dx - w, center.dy, center.dx, center.dy - h);
          canvas.drawPath(path, Paint()..color = outerColor);
          canvas.drawCircle(
            center.translate(0, -h * 0.15),
            w * 0.38,
            Paint()..color = coreColor,
          );
        }
      case MessageEffectType.water:
        for (var i = 0; i < 3; i++) {
          final phase = (t + i / 3) % 1.0;
          final ease = Curves.easeOut.transform(phase);
          final spread = ease * 7.5;
          final alpha = (1.0 - ease) * 0.65;
          final wavePaint = Paint()
            ..color = Color.lerp(
              const Color(0xFF38BDF8),
              const Color(0xFFBAE6FD),
              ease,
            )!
                .withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8 - ease * 0.8;
          final rrect = RRect.fromRectAndRadius(
            Rect.fromLTWH(
              -spread,
              -spread,
              size.width + spread * 2,
              size.height + spread * 2,
            ),
            Radius.circular(borderRadius + spread),
          );
          canvas.drawRRect(rrect, wavePaint);
        }
        // Specular droplets
        for (var i = 0; i < 6; i++) {
          final phase = (t + i / 6) % 1.0;
          final sample = _sampleRoundedRect(size, (i / 6 + 0.12) % 1.0);
          final dropPos = sample.pos + sample.normal * (phase * 5.0);
          final alpha = math.sin(phase * math.pi) * 0.85;
          canvas.drawCircle(
            dropPos,
            1.8,
            Paint()..color = const Color(0xFFE0F2FE).withValues(alpha: alpha),
          );
        }
      case MessageEffectType.petFur:
        const tufts = 28;
        for (var i = 0; i < tufts; i++) {
          final sample = _sampleRoundedRect(size, i / tufts);
          final wave = math.sin(t * 2 * math.pi + i * 0.65) * 2.2;
          final len = 3.2 + (i % 3) * 1.1;
          final tip = sample.pos +
              sample.normal * len +
              Offset(wave, -wave.abs() * 0.3);
          final furPaint = Paint()
            ..color = Color.lerp(
              const Color(0xFFD97706),
              const Color(0xFFFBBF24),
              (i % 2 == 0) ? 0.25 : 0.7,
            )!
                .withValues(alpha: 0.72)
            ..strokeWidth = 1.5
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(sample.pos, tip, furPaint);
        }
      case MessageEffectType.sparkle:
        const count = 10;
        for (var i = 0; i < count; i++) {
          final phase = (t + i / count) % 1.0;
          final sample = _sampleRoundedRect(size, (i / count + t * 0.08) % 1.0);
          final pulse = math.sin(phase * math.pi);
          final r = 2.0 + 4.2 * pulse;
          final center = sample.pos + sample.normal * (1.5 + pulse * 2.5);
          final color = Color.lerp(
            const Color(0xFFC084FC),
            const Color(0xFFFEF08A),
            pulse,
          )!
              .withValues(alpha: (pulse * 0.95).clamp(0.0, 1.0));
          final glowPaint = Paint()
            ..color = color.withValues(alpha: pulse * 0.35)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
          canvas.drawCircle(center, r * 0.8, glowPaint);

          final path = Path()
            ..moveTo(center.dx, center.dy - r)
            ..lineTo(center.dx + r * 0.26, center.dy - r * 0.26)
            ..lineTo(center.dx + r, center.dy)
            ..lineTo(center.dx + r * 0.26, center.dy + r * 0.26)
            ..lineTo(center.dx, center.dy + r)
            ..lineTo(center.dx - r * 0.26, center.dy + r * 0.26)
            ..lineTo(center.dx - r, center.dy)
            ..lineTo(center.dx - r * 0.26, center.dy - r * 0.26)
            ..close();
          canvas.drawPath(path, Paint()..color = color);
        }
    }
  }

  void _drawHeart(
    Canvas canvas,
    Offset center,
    double size,
    double angle,
    Color color,
  ) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(angle);
    final paint = Paint()..color = color;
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
