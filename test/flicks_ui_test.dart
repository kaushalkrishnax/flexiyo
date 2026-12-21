import 'package:flexiyo/widgets/flicks/flick_aperture_clipper.dart';
import 'package:flexiyo/widgets/flicks/flicks_ambient_backdrop.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildFlickAperturePath', () {
    test('follows top and right blade insets around the lower squircle', () {
      const size = Size(400, 496);
      final bounds = flickSquircleBounds(size);
      final path = buildFlickAperturePath(size);
      final pathBounds = path.getBounds();

      expect(pathBounds.left, closeTo(bounds.left, 0.5));
      expect(pathBounds.right, closeTo(bounds.right, 1.0));
      expect(pathBounds.bottom, closeTo(bounds.bottom, 0.5));
      expect(pathBounds.width, closeTo(bounds.width, 1.0));

      expect(
        path.contains(Offset(size.width * 0.33, size.width * 0.21)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 0.33, size.width * 0.29)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 0.52, size.width * 0.20)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 0.52, size.width * 0.26)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 0.25, size.width * 0.20)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 0.25, size.width * 0.24)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 700 / 1200, size.width * 0.215)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 700 / 1200, size.width * 0.225)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 0.85, size.width * 0.29)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 0.85, size.width * 0.33)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 0.90, size.width * 0.40)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 0.90, size.width * 0.45)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 0.93, size.width * 0.56)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 0.93, size.width * 0.61)),
        isTrue,
      );
      expect(
        path.contains(Offset(size.width * 1120 / 1200, size.width * 0.59)),
        isFalse,
      );
      expect(
        path.contains(Offset(size.width * 1120 / 1200, size.width * 0.63)),
        isTrue,
      );

      final metric = path.computeMetrics().single;
      final startTangent = metric.getTangentForOffset(0)!;
      final endTangent = metric.getTangentForOffset(metric.length - 0.01)!;
      expect(startTangent.vector.dx.abs(), lessThan(0.1));
      expect(endTangent.vector.dx.abs(), lessThan(0.1));
      expect(startTangent.vector.dy.abs(), greaterThan(0.9));
      expect(endTangent.vector.dy.abs(), greaterThan(0.9));

      final centerX = bounds.center.dx;
      final centerY = bounds.center.dy;
      final halfW = bounds.width * 0.5;
      final halfH = bounds.height * 0.5;

      // The blade cuts into the upper edge; the lower half remains symmetric.
      expect(path.contains(Offset(centerX, size.width * 0.20)), isFalse);
      expect(path.contains(Offset(centerX, size.width * 0.32)), isTrue);
      for (final fx in [0.15, 0.45, 0.72, 0.88]) {
        for (final fy in [0.15, 0.45, 0.72]) {
          final dx = halfW * fx;
          final dy = halfH * fy;
          final br = path.contains(Offset(centerX + dx, centerY + dy));
          final bl = path.contains(Offset(centerX - dx, centerY + dy));
          expect(bl, br, reason: 'Bottom symmetry mismatch at ($fx, $fy)');
        }
      }
    });

    test('buildFlickBottomCaptionPath follows parallel offset below canvas',
        () {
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

    test('detail caption track stays inside its single-flick hit area', () {
      const size = Size(400, 460);
      final captionPath = buildFlickBottomCaptionPath(
        size,
        offsetFraction: -0.015,
      );

      expect(captionPath.getBounds().bottom, lessThan(size.height));
    });
  });

  group('FlicksBackdropPalette & FlicksAmbientBackdrop', () {
    test(
        'dark and light palettes show vivid gradient bands and converge cleanly on long press',
        () {
      final dark = FlicksBackdropPalette.forBrightness(Brightness.dark);
      expect(dark.sampleBandColor(0.5), const Color(0xFF000000));
      expect(dark.sampleBandColor(3.0), const Color(0xFF000000));
      expect(dark.sampleBandColor(1.26), dark.pinkBand);
      expect(dark.sampleBandColor(1.88), dark.blueBand);
      expect(dark.sampleBandColor(1.26, longPressProgress: 1.0),
          const Color(0xFF000000));
      expect(dark.pinkBand.computeLuminance(), greaterThan(0.008));
      expect(dark.pinkBand.computeLuminance(), lessThan(0.08));
      expect(dark.blueBand.computeLuminance(), greaterThan(0.008));
      expect(dark.blueBand.computeLuminance(), lessThan(0.08));

      final light = FlicksBackdropPalette.forBrightness(Brightness.light);
      expect(light.sampleBandColor(0.5), const Color(0xFFFFFFFF));
      expect(light.sampleBandColor(3.0), const Color(0xFFFFFFFF));
      expect(light.sampleBandColor(1.26), light.pinkBand);
      expect(light.sampleBandColor(1.88), light.blueBand);
      expect(light.sampleBandColor(1.26, longPressProgress: 1.0),
          const Color(0xFFFFFFFF));
      expect(light.pinkBand.computeLuminance(), greaterThan(0.75));
      expect(light.blueBand.computeLuminance(), greaterThan(0.75));
    });

    testWidgets(
        'renders glass BackdropFilter and animates water-ripple controller',
        (tester) async {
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
      expect(controller.activeWaveSeconds(const Duration(milliseconds: 450)),
          isNotEmpty);

      await tester.pump(const Duration(milliseconds: 1000));
      expect(controller.hasActiveWaves, isFalse);
    });
  });
}
