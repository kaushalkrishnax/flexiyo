import 'package:flexiyo/widgets/flicks/flick_aperture_clipper.dart';
import 'package:flexiyo/widgets/flicks/flicks_ambient_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildFlickAperturePath', () {
    test('produces a 1:1 square, horizontally and vertically symmetric superellipse', () {
      const size = Size(400, 496);
      final bounds = flickSquircleBounds(size);
      final path = buildFlickAperturePath(size);
      final pathBounds = path.getBounds();

      expect(pathBounds.left, closeTo(bounds.left, 0.5));
      expect(pathBounds.right, closeTo(bounds.right, 0.5));
      expect(pathBounds.top, closeTo(bounds.top, 0.5));
      expect(pathBounds.bottom, closeTo(bounds.bottom, 0.5));
      expect(pathBounds.width, closeTo(pathBounds.height, 0.5));

      final centerX = bounds.center.dx;
      final centerY = bounds.center.dy;
      final halfW = bounds.width * 0.5;
      final halfH = bounds.height * 0.5;

      // Top-center area has no notch; fuller corners extend cleanly (~84% at 45deg).
      expect(path.contains(Offset(centerX, bounds.top + 8)), isTrue);
      expect(path.contains(Offset(centerX + halfW * 0.82, centerY - halfH * 0.82)), isTrue);

      // Verify four-way symmetry across sample offsets in the superellipse quadrant.
      for (final fx in [0.15, 0.45, 0.72, 0.88]) {
        for (final fy in [0.15, 0.45, 0.72, 0.88]) {
          final dx = halfW * fx;
          final dy = halfH * fy;
          final br = path.contains(Offset(centerX + dx, centerY + dy));
          final tr = path.contains(Offset(centerX + dx, centerY - dy));
          final bl = path.contains(Offset(centerX - dx, centerY + dy));
          final tl = path.contains(Offset(centerX - dx, centerY - dy));
          expect(tr, br, reason: 'Vertical symmetry mismatch at ($fx, $fy)');
          expect(bl, br, reason: 'Horizontal symmetry mismatch at ($fx, $fy)');
          expect(tl, br, reason: 'Diagonal symmetry mismatch at ($fx, $fy)');
        }
      }
    });

    test('buildFlickBottomCaptionPath follows parallel offset below canvas', () {
      const size = Size(400, 496);
      final bounds = flickSquircleBounds(size);
      final captionPath = buildFlickBottomCaptionPath(size);
      final metric = captionPath.computeMetrics().single;
      final mid = metric.getTangentForOffset(metric.length * 0.5)!;
      final start = metric.getTangentForOffset(0)!;
      final end = metric.getTangentForOffset(metric.length)!;

      expect(mid.position.dx, closeTo(bounds.center.dx, 0.5));
      expect(mid.position.dy - bounds.bottom, closeTo(size.width * 0.044, 0.5));
      expect(start.position.dy, closeTo(end.position.dy, 0.5));
      expect(
        bounds.center.dx - start.position.dx,
        closeTo(end.position.dx - bounds.center.dx, 0.5),
      );
      expect(captionPath.getBounds().bottom, lessThan(size.height));
    });
  });

  group('FlicksBackdropPalette & FlicksAmbientBackdrop', () {
    test('dark and light palettes show vivid gradient bands and converge cleanly on long press', () {
      final dark = FlicksBackdropPalette.forBrightness(Brightness.dark);
      expect(dark.sampleBandColor(0.5), const Color(0xFF000000));
      expect(dark.sampleBandColor(3.0), const Color(0xFF000000));
      expect(dark.sampleBandColor(1.26), dark.pinkBand);
      expect(dark.sampleBandColor(1.88), dark.blueBand);
      expect(dark.sampleBandColor(1.26, longPressProgress: 1.0), const Color(0xFF000000));
      expect(dark.pinkBand.computeLuminance(), greaterThan(0.008));
      expect(dark.pinkBand.computeLuminance(), lessThan(0.08));
      expect(dark.blueBand.computeLuminance(), greaterThan(0.008));
      expect(dark.blueBand.computeLuminance(), lessThan(0.08));

      final light = FlicksBackdropPalette.forBrightness(Brightness.light);
      expect(light.sampleBandColor(0.5), const Color(0xFFFFFFFF));
      expect(light.sampleBandColor(3.0), const Color(0xFFFFFFFF));
      expect(light.sampleBandColor(1.26), light.pinkBand);
      expect(light.sampleBandColor(1.88), light.blueBand);
      expect(light.sampleBandColor(1.26, longPressProgress: 1.0), const Color(0xFFFFFFFF));
      expect(light.pinkBand.computeLuminance(), greaterThan(0.75));
      expect(light.blueBand.computeLuminance(), greaterThan(0.75));
    });

    testWidgets('renders glass BackdropFilter and animates water-ripple controller', (tester) async {
      final controller = FlicksRippleController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: FlicksAmbientBackdrop(
              rippleController: controller,
              squircleCenter: const Offset(200, 300),
              squircleRadius: 150,
              longPressProgress: 0.0,
            ),
          ),
        ),
      );

      expect(find.byType(BackdropFilter), findsOneWidget);

      controller.triggerRipple();
      expect(controller.hasActiveWaves, isTrue);

      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.activeWaveSeconds(const Duration(milliseconds: 450)), isNotEmpty);

      await tester.pump(const Duration(milliseconds: 1000));
      expect(controller.hasActiveWaves, isFalse);
    });
  });
}
