import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flexiyo/models/flick.dart';
import 'package:flutter/material.dart';

class LocalSavedFlick {
  const LocalSavedFlick({
    required this.item,
    required this.bytes,
  });

  final FlickItem item;
  final Uint8List bytes;
}

class LocalFlickStore {
  LocalFlickStore._();

  static final ValueNotifier<List<LocalSavedFlick>> entries =
      ValueNotifier<List<LocalSavedFlick>>(const []);

  static void add({
    required FlickItem item,
    required Uint8List bytes,
  }) {
    entries.value = [
      LocalSavedFlick(item: item, bytes: bytes),
      ...entries.value,
    ];
  }

  static void remove(String flickId) {
    entries.value =
        entries.value.where((e) => e.item.id != flickId).toList();
  }
}

const double _kFlickSquircleExponent = 4.6;

Rect flickSquircleBounds(Size size) {
  final w = size.width;
  final left = w * 0.0360;
  final right = w * 0.9640;
  final span = right - left;
  final bottom = w * 1.1400;
  final top = bottom - span;
  return Rect.fromLTRB(left, top, right, bottom);
}

Offset _superellipsePoint(
  double cx,
  double cy,
  double a,
  double b,
  double theta,
) {
  const invExp = 2.0 / _kFlickSquircleExponent;
  final cosT = math.cos(theta);
  final sinT = math.sin(theta);
  return Offset(
    cx + a * cosT.sign * math.pow(cosT.abs(), invExp).toDouble(),
    cy + b * sinT.sign * math.pow(sinT.abs(), invExp).toDouble(),
  );
}

Path buildFlickAperturePath(Size size) {
  final w = size.width;
  double ry(double f) => f * w;
  final bounds = flickSquircleBounds(size);
  final cx = bounds.center.dx;
  final cy = bounds.center.dy;
  final a = bounds.width * 0.5;
  final b = bounds.height * 0.5;

  final path = Path();
  // Top blade cutout aligned with the restored Rive locket blades.
  path.moveTo(w * 0.4957, ry(0.2130));
  path.cubicTo(
    w * 0.4855,
    ry(0.2216),
    w * 0.4758,
    ry(0.2305),
    w * 0.4666,
    ry(0.2401),
  );
  path.cubicTo(
    w * 0.4302,
    ry(0.2769),
    w * 0.4293,
    ry(0.3313),
    w * 0.4677,
    ry(0.3659),
  );
  path.cubicTo(
    w * 0.5011,
    ry(0.3960),
    w * 0.5427,
    ry(0.3990),
    w * 0.5843,
    ry(0.3689),
  );
  path.cubicTo(
    w * 0.6551,
    ry(0.3179),
    w * 0.7547,
    ry(0.3228),
    w * 0.8237,
    ry(0.3805),
  );
  path.cubicTo(
    w * 0.8827,
    ry(0.4296),
    w * 0.9267,
    ry(0.5009),
    w * 0.9525,
    ry(0.5753),
  );
  path.cubicTo(
    w * 0.9660,
    ry(0.6400),
    w * 0.9640,
    ry(0.7100),
    w * 0.9640,
    ry(0.7800),
  );

  // Smooth superellipse bottom half (theta from ~0.03 to pi - 0.03) matching
  // the same width/bottom bounds and gentle corner curve.
  const bottomSteps = 64;
  const thetaStart = 0.03;
  const thetaEnd = math.pi - 0.03;
  for (var i = 0; i <= bottomSteps; i++) {
    final theta = thetaStart + (thetaEnd - thetaStart) * (i / bottomSteps);
    final p = _superellipsePoint(cx, cy, a, b, theta);
    path.lineTo(p.dx, p.dy);
  }

  path.lineTo(w * 0.0360, ry(0.6200));
  path.cubicTo(
    w * 0.0360,
    ry(0.4800),
    w * 0.0496,
    ry(0.3848),
    w * 0.0900,
    ry(0.4046),
  );
  path.cubicTo(
    w * 0.1146,
    ry(0.4167),
    w * 0.1430,
    ry(0.4200),
    w * 0.1720,
    ry(0.4118),
  );
  path.cubicTo(
    w * 0.2106,
    ry(0.4012),
    w * 0.2314,
    ry(0.3716),
    w * 0.2339,
    ry(0.3274),
  );
  path.cubicTo(
    w * 0.2373,
    ry(0.2742),
    w * 0.2678,
    ry(0.2304),
    w * 0.3291,
    ry(0.2088),
  );
  path.cubicTo(
    w * 0.3817,
    ry(0.1913),
    w * 0.4453,
    ry(0.1945),
    w * 0.4957,
    ry(0.2130),
  );
  path.close();
  return path;
}

/// Builds the exact parallel outward-normal offset curve along the bottom arc
/// of the superellipse canvas so curved captions match its curvature identically.
Path buildFlickBottomCaptionPath(
  Size size, {
  double offsetFraction = 0.044,
  double angularSpan = 0.62,
}) {
  final bounds = flickSquircleBounds(size);
  final cx = bounds.center.dx;
  final cy = bounds.center.dy;
  final a = bounds.width * 0.5;
  final b = bounds.height * 0.5;
  final offset = size.width * offsetFraction;
  const gradExp = _kFlickSquircleExponent - 1.0;
  const steps = 64;

  final path = Path();
  for (var i = 0; i <= steps; i++) {
    // Sweep left-to-right around bottom center (pi / 2).
    final t = i / steps;
    final theta = (math.pi * 0.5 + angularSpan) - (2.0 * angularSpan * t);
    final pt = _superellipsePoint(cx, cy, a, b, theta);
    final ux = (pt.dx - cx) / a;
    final uy = (pt.dy - cy) / b;
    final gx = (ux.sign * math.pow(ux.abs(), gradExp).toDouble()) / a;
    final gy = (uy.sign * math.pow(uy.abs(), gradExp).toDouble()) / b;
    final len = math.sqrt(gx * gx + gy * gy);
    final ox = len > 0 ? pt.dx + (gx / len) * offset : pt.dx;
    final oy = len > 0 ? pt.dy + (gy / len) * offset : pt.dy + offset;
    if (i == 0) {
      path.moveTo(ox, oy);
    } else {
      path.lineTo(ox, oy);
    }
  }
  return path;
}

class FlickApertureClipper extends CustomClipper<Path> {
  const FlickApertureClipper();

  @override
  Path getClip(Size size) => buildFlickAperturePath(size);

  @override
  bool shouldReclip(covariant CustomClipper<Path> oldClipper) => false;
}

class FlickApertureBorderPainter extends CustomPainter {
  const FlickApertureBorderPainter({
    required this.color,
    this.strokeWidth = 2.8,
  });

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..color = color;
    canvas.drawPath(buildFlickAperturePath(size), paint);
  }

  @override
  bool shouldRepaint(covariant FlickApertureBorderPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.strokeWidth != strokeWidth;
}
