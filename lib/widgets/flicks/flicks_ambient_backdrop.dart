import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

class FlicksRippleController extends ChangeNotifier {
  final List<Duration> _waveStarts = [];
  Duration _lastElapsed = Duration.zero;

  static const Duration totalWaveDuration = Duration(milliseconds: 1320);

  bool get hasActiveWaves => _waveStarts.isNotEmpty;

  void triggerRipple() {
    _waveStarts.add(_lastElapsed);
    if (_waveStarts.length > 4) {
      _waveStarts.removeAt(0);
    }
    notifyListeners();
  }

  void syncElapsed(Duration elapsed) {
    _lastElapsed = elapsed;
    _waveStarts.removeWhere((start) => (elapsed - start) >= totalWaveDuration);
  }

  List<double> activeWaveSeconds(Duration elapsed) {
    final result = <double>[];
    for (final start in _waveStarts) {
      final dt = (elapsed - start).inMicroseconds / 1000000.0;
      if (dt >= 0 && dt < totalWaveDuration.inMicroseconds / 1000000.0) {
        result.add(dt);
      }
    }
    return result;
  }
}

class FlicksBackdropPalette {
  const FlicksBackdropPalette({
    required this.base,
    required this.pinkBand,
    required this.blueBand,
    required this.pinkGlowOrb,
    required this.blueGlowOrb,
    required this.pinkRippleHighlight,
    required this.blueRippleHighlight,
    required this.troughColor,
  });

  factory FlicksBackdropPalette.forBrightness(Brightness brightness) {
    if (brightness == Brightness.dark) {
      return const FlicksBackdropPalette(
        base: Color(0xFF000000),
        pinkBand: Color(0xFF320D24),
        blueBand: Color(0xFF0C1E3B),
        pinkGlowOrb: Color(0xFF6B1549),
        blueGlowOrb: Color(0xFF143F80),
        pinkRippleHighlight: Color(0xFFC23288),
        blueRippleHighlight: Color(0xFF3378DB),
        troughColor: Color(0xFF020408),
      );
    }
    return const FlicksBackdropPalette(
      base: Color(0xFFFFFFFF),
      pinkBand: Color(0xFFFCE3F0),
      blueBand: Color(0xFFE1EEFE),
      pinkGlowOrb: Color(0xFFF6B2D6),
      blueGlowOrb: Color(0xFFA5CAFA),
      pinkRippleHighlight: Color(0xFFEA6BB2),
      blueRippleHighlight: Color(0xFF60A3F8),
      troughColor: Color(0xFFFFFFFF),
    );
  }

  final Color base;
  final Color pinkBand;
  final Color blueBand;
  final Color pinkGlowOrb;
  final Color blueGlowOrb;
  final Color pinkRippleHighlight;
  final Color blueRippleHighlight;
  final Color troughColor;

  /// Resolves the ambient radial band color at normalized radius [rFactor]
  /// (in units of squircle radius) and [longPressProgress] (`0.0` .. `1.0`).
  Color sampleBandColor(
    double rFactor, {
    double longPressProgress = 0.0,
    double waveBoost = 0.0,
  }) {
    final tPress = longPressProgress.clamp(0.0, 1.0);
    if (tPress >= 1.0) return base;

    final raw = _sampleUnpressedColor(rFactor, waveBoost: waveBoost);
    return Color.lerp(raw, base, tPress)!;
  }

  Color _sampleUnpressedColor(double rFactor, {double waveBoost = 0.0}) {
    if (rFactor <= 0.78) return base;
    if (rFactor >= 2.75) return base;

    final pink = Color.lerp(
      pinkBand,
      pinkRippleHighlight,
      waveBoost.clamp(0.0, 0.55),
    )!;
    final blue = Color.lerp(
      blueBand,
      blueRippleHighlight,
      waveBoost.clamp(0.0, 0.55),
    )!;

    if (rFactor < 1.26) {
      final t = _smoothstep((rFactor - 0.78) / (1.26 - 0.78));
      return Color.lerp(base, pink, t)!;
    }
    if (rFactor < 1.88) {
      final t = _smoothstep((rFactor - 1.26) / (1.88 - 1.26));
      return Color.lerp(pink, blue, t)!;
    }
    final t = _smoothstep((rFactor - 1.88) / (2.75 - 1.88));
    return Color.lerp(blue, base, t)!;
  }

  static double _smoothstep(double x) {
    final c = x.clamp(0.0, 1.0);
    return c * c * (3.0 - 2.0 * c);
  }
}

class FlicksAmbientBackdrop extends StatefulWidget {
  const FlicksAmbientBackdrop({
    super.key,
    required this.rippleController,
    required this.squircleCenter,
    required this.squircleRadius,
    required this.longPressProgress,
    this.isScreenFlash = false,
  });

  final FlicksRippleController rippleController;
  final Offset? squircleCenter;
  final double? squircleRadius;
  final double longPressProgress;
  final bool isScreenFlash;

  @override
  State<FlicksAmbientBackdrop> createState() => _FlicksAmbientBackdropState();
}

class _FlicksAmbientBackdropState extends State<FlicksAmbientBackdrop>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final ValueNotifier<Duration> _elapsedNotifier =
      ValueNotifier<Duration>(Duration.zero);

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick);
    widget.rippleController.addListener(_onRippleStateChanged);
    if (widget.rippleController.hasActiveWaves) {
      _ticker.start();
    }
  }

  @override
  void didUpdateWidget(covariant FlicksAmbientBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rippleController != widget.rippleController) {
      oldWidget.rippleController.removeListener(_onRippleStateChanged);
      widget.rippleController.addListener(_onRippleStateChanged);
      if (widget.rippleController.hasActiveWaves && !_ticker.isActive) {
        _ticker.start();
      }
    }
  }

  void _onRippleStateChanged() {
    if (widget.rippleController.hasActiveWaves && !_ticker.isActive) {
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    widget.rippleController.syncElapsed(elapsed);
    _elapsedNotifier.value = elapsed;
    if (!widget.rippleController.hasActiveWaves && _ticker.isActive) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    widget.rippleController.removeListener(_onRippleStateChanged);
    _ticker.dispose();
    _elapsedNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final press = widget.longPressProgress.clamp(0.0, 1.0);
    final glassStrength = widget.isScreenFlash ? 0.0 : (1.0 - press);
    final isDark = brightness == Brightness.dark;

    return RepaintBoundary(
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              painter: _FlicksAmbientBackdropPainter(
                brightness: brightness,
                squircleCenter: widget.squircleCenter,
                squircleRadius: widget.squircleRadius,
                longPressProgress: press,
                isScreenFlash: widget.isScreenFlash,
                rippleController: widget.rippleController,
                repaintNotifier: _elapsedNotifier,
              ),
              child: const SizedBox.expand(),
            ),
            if (glassStrength > 0.01)
              BackdropFilter(
                filter: ui.ImageFilter.blur(
                  sigmaX: 34.0 * glassStrength,
                  sigmaY: 34.0 * glassStrength,
                ),
                child: ColoredBox(
                  color: (isDark ? Colors.white : Colors.white).withValues(
                    alpha: (isDark ? 0.025 : 0.14) * glassStrength,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _FlicksAmbientBackdropPainter extends CustomPainter {
  _FlicksAmbientBackdropPainter({
    required this.brightness,
    required this.squircleCenter,
    required this.squircleRadius,
    required this.longPressProgress,
    required this.isScreenFlash,
    required this.rippleController,
    required ValueNotifier<Duration> repaintNotifier,
  }) : super(repaint: Listenable.merge([rippleController, repaintNotifier])) {
    _repaintNotifier = repaintNotifier;
  }

  final Brightness brightness;
  final Offset? squircleCenter;
  final double? squircleRadius;
  final double longPressProgress;
  final bool isScreenFlash;
  final FlicksRippleController rippleController;
  late final ValueNotifier<Duration> _repaintNotifier;

  static const List<double> _ringDelaysSec = [0.0, 0.14, 0.28, 0.42];
  static const List<double> _ringAttenuations = [1.0, 0.84, 0.66, 0.48];
  static const double _ringDurationSec = 0.92;

  @override
  void paint(Canvas canvas, Size size) {
    if (isScreenFlash) {
      canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
      return;
    }

    final palette = FlicksBackdropPalette.forBrightness(brightness);
    final press = longPressProgress.clamp(0.0, 1.0);
    final isDark = brightness == Brightness.dark;

    if (press >= 1.0) {
      canvas.drawRect(Offset.zero & size, Paint()..color = palette.base);
      return;
    }

    final center =
        squircleCenter ?? Offset(size.width * 0.5, size.height * 0.46);
    final rSq = (squircleRadius ?? math.min(size.width, size.height) * 0.40)
        .clamp(80.0, 320.0);

    final activeWaves =
        rippleController.activeWaveSeconds(_repaintNotifier.value);
    final rings = <_RippleRingSample>[];
    var bandEnergy = 0.0;
    var radialModulation = 0.0;

    if (press < 0.99 && activeWaves.isNotEmpty) {
      for (final waveSec in activeWaves) {
        for (var i = 0; i < _ringDelaysSec.length; i++) {
          final local = (waveSec - _ringDelaysSec[i]) / _ringDurationSec;
          if (local <= 0.0 || local >= 1.0) continue;

          final eased = 1.0 - math.pow(1.0 - local, 2.2).toDouble();
          final rFactor = 0.88 + eased * 1.78;
          final envelope =
              math.sin(math.pi * math.pow(local, 0.72)) * (1.0 - local * 0.24);
          final strength = (envelope * _ringAttenuations[i] * (1.0 - press))
              .clamp(0.0, 1.0);

          if (strength > 0.005) {
            rings.add(
              _RippleRingSample(
                rFactor: rFactor,
                radius: rFactor * rSq,
                strength: strength,
                strokeWidth: rSq * (0.065 + eased * 0.05),
              ),
            );
            bandEnergy = math.max(bandEnergy, strength * 0.55);
            radialModulation += strength * 0.05 * (i.isEven ? 1.0 : -0.6);
          }
        }
      }
    }

    final outerRadius = rSq * (2.78 + radialModulation);
    const stopFactors = [0.0, 0.78, 1.02, 1.26, 1.56, 1.88, 2.30, 2.75];
    final colors = <Color>[];
    final stops = <double>[];
    for (final factor in stopFactors) {
      final modulatedFactor = factor == 0.0 ? 0.0 : factor + radialModulation;
      colors.add(
        palette.sampleBandColor(
          modulatedFactor,
          longPressProgress: press,
          waveBoost: bandEnergy,
        ),
      );
      stops.add((factor / 2.75).clamp(0.0, 1.0));
    }

    final backdropPaint = Paint()
      ..shader = ui.Gradient.radial(
        center,
        outerRadius,
        colors,
        stops,
      );
    canvas.drawRect(Offset.zero & size, backdropPaint);

    // Soft blurred ambient light lobes behind the squircle for diffused
    // frosted-glass depth once smoothed by BackdropFilter.
    final visibility = 1.0 - press;
    final lobeSigma = rSq * 0.42;
    final pinkLobeAlpha = (isDark ? 0.24 : 0.26) * visibility;
    final blueLobeAlpha = (isDark ? 0.22 : 0.26) * visibility;

    void drawGlowLobe(Offset offset, double radius, Color color, double alpha) {
      if (alpha <= 0.004) return;
      canvas.drawCircle(
        center + offset,
        radius,
        Paint()
          ..color = color.withValues(alpha: alpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, lobeSigma),
      );
    }

    drawGlowLobe(
      Offset(-rSq * 0.62, -rSq * 0.72),
      rSq * 0.82,
      palette.pinkGlowOrb,
      pinkLobeAlpha,
    );
    drawGlowLobe(
      Offset(rSq * 0.66, rSq * 0.64),
      rSq * 0.86,
      palette.blueGlowOrb,
      blueLobeAlpha,
    );
    drawGlowLobe(
      Offset(rSq * 0.58, -rSq * 0.68),
      rSq * 0.72,
      palette.blueGlowOrb,
      blueLobeAlpha * 0.72,
    );
    drawGlowLobe(
      Offset(-rSq * 0.56, rSq * 0.74),
      rSq * 0.74,
      palette.pinkGlowOrb,
      pinkLobeAlpha * 0.72,
    );

    // Translucent frosted-glass halo framing the squircle perimeter.
    final haloAlpha = (isDark ? 0.12 : 0.15) * visibility;
    if (haloAlpha > 0.004) {
      canvas.drawCircle(
        center,
        rSq * 1.12,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = rSq * 0.28
          ..color = Color.lerp(palette.pinkGlowOrb, palette.blueGlowOrb, 0.45)!
              .withValues(alpha: haloAlpha)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, rSq * 0.24),
      );
    }

    if (rings.isNotEmpty) {
      for (final ring in rings) {
        final zoneT = ((ring.rFactor - 0.92) / (2.10 - 0.92)).clamp(0.0, 1.0);
        final crestHue = Color.lerp(
          palette.pinkRippleHighlight,
          palette.blueRippleHighlight,
          zoneT,
        )!;
        final crestOpacity =
            (ring.strength * (isDark ? 0.58 : 0.72)).clamp(0.0, 1.0);
        final troughOpacity =
            (ring.strength * (isDark ? 0.30 : 0.34)).clamp(0.0, 1.0);

        final troughPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ring.strokeWidth * 0.85
          ..color = palette.troughColor.withValues(alpha: troughOpacity)
          ..maskFilter =
              MaskFilter.blur(BlurStyle.normal, ring.strokeWidth * 0.65);
        canvas.drawCircle(
          center,
          math.max(1.0, ring.radius - ring.strokeWidth * 0.55),
          troughPaint,
        );

        final crestPaint = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ring.strokeWidth
          ..color = crestHue.withValues(alpha: crestOpacity)
          ..maskFilter =
              MaskFilter.blur(BlurStyle.normal, ring.strokeWidth * 0.55);
        canvas.drawCircle(center, ring.radius, crestPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _FlicksAmbientBackdropPainter oldDelegate) {
    return oldDelegate.brightness != brightness ||
        oldDelegate.squircleCenter != squircleCenter ||
        oldDelegate.squircleRadius != squircleRadius ||
        oldDelegate.longPressProgress != longPressProgress ||
        oldDelegate.isScreenFlash != isScreenFlash ||
        oldDelegate.rippleController != rippleController;
  }
}

class _RippleRingSample {
  const _RippleRingSample({
    required this.rFactor,
    required this.radius,
    required this.strength,
    required this.strokeWidth,
  });

  final double rFactor;
  final double radius;
  final double strength;
  final double strokeWidth;
}
