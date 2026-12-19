import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flexiyo/models/flick.dart';
import 'package:material_ui/material_ui.dart';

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
    entries.value = entries.value.where((e) => e.item.id != flickId).toList();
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

  const topLeftEndTheta = 4.562;
  const topRightStartTheta = 3.0 * math.pi - topLeftEndTheta;
  final topLeftEnd = _superellipsePoint(cx, cy, a, b, topLeftEndTheta);
  final topRightStart = _superellipsePoint(cx, cy, a, b, topRightStartTheta);

  path.moveTo(topLeftEnd.dx, topLeftEnd.dy);
  path.cubicTo(
    w * 0.3600,
    topLeftEnd.dy,
    w * 0.4350,
    ry(0.1500),
    w * 0.5000,
    ry(0.1500),
  );
  path.cubicTo(
    w * 0.5650,
    ry(0.1500),
    w * 0.6400,
    topRightStart.dy,
    topRightStart.dx,
    topRightStart.dy,
  );

  const arcSteps = 112;
  const sweep = (2.0 * math.pi - topRightStartTheta) + topLeftEndTheta;
  for (var i = 1; i <= arcSteps; i++) {
    final theta = topRightStartTheta + sweep * (i / arcSteps);
    final p = _superellipsePoint(cx, cy, a, b, theta);
    path.lineTo(p.dx, p.dy);
  }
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
