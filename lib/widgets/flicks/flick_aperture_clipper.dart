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

  static void updateCaption(String flickId, String? caption) {
    final normalized =
        caption != null && caption.trim().isNotEmpty ? caption.trim() : null;
    entries.value = [
      for (final entry in entries.value)
        if (entry.item.id == flickId)
          LocalSavedFlick(
            item: entry.item.copyWith(
              caption: normalized,
              clearCaption: normalized == null,
            ),
            bytes: entry.bytes,
          )
        else
          entry,
    ];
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
  // Top blade cutout derived from FlickBoard blade geometry at resting pose.
  path.moveTo(w * 0.4854, ry(0.1743));
  path.cubicTo(
    w * 0.4876,
    ry(0.1799),
    w * 0.4906,
    ry(0.1854),
    w * 0.4942,
    ry(0.1908),
  );
  path.cubicTo(
    w * 0.5193,
    ry(0.2281),
    w * 0.5589,
    ry(0.2411),
    w * 0.6065,
    ry(0.2220),
  );
  path.cubicTo(
    w * 0.6877,
    ry(0.1897),
    w * 0.7831,
    ry(0.2186),
    w * 0.8360,
    ry(0.2914),
  );
  path.cubicTo(
    w * 0.8813,
    ry(0.3533),
    w * 0.9066,
    ry(0.4332),
    w * 0.9137,
    ry(0.5116),
  );
  path.cubicTo(
    w * 0.9460,
    ry(0.5620),
    bounds.right,
    ry(0.6180),
    bounds.right,
    cy,
  );

  // Smooth superellipse bottom half from right tangent to left tangent.
  const bottomSteps = 64;
  const thetaStart = 0.0;
  const thetaEnd = math.pi;
  for (var i = 0; i <= bottomSteps; i++) {
    final theta = thetaStart + (thetaEnd - thetaStart) * (i / bottomSteps);
    final p = _superellipsePoint(cx, cy, a, b, theta);
    path.lineTo(p.dx, p.dy);
  }

  path.cubicTo(
    bounds.left,
    ry(0.5400),
    w * 0.0362,
    ry(0.4300),
    w * 0.0368,
    ry(0.3657),
  );
  path.cubicTo(
    w * 0.0712,
    ry(0.4342),
    w * 0.1446,
    ry(0.4661),
    w * 0.2084,
    ry(0.4333),
  );
  path.cubicTo(
    w * 0.2441,
    ry(0.4153),
    w * 0.2587,
    ry(0.3822),
    w * 0.2524,
    ry(0.3383),
  );
  path.cubicTo(
    w * 0.2453,
    ry(0.2856),
    w * 0.2665,
    ry(0.2366),
    w * 0.3224,
    ry(0.2033),
  );
  path.cubicTo(
    w * 0.3701,
    ry(0.1760),
    w * 0.4325,
    ry(0.1665),
    w * 0.4853,
    ry(0.1744),
  );
  path.close();
  return path;
}

/// Parallel outward normal offset curve along the bottom superellipse arc.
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
