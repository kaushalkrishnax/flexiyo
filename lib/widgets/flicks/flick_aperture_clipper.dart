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
const double _kFlickArtboardSize = 1200;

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
  double rive(double coordinate) => coordinate / _kFlickArtboardSize * w;
  final bounds = flickSquircleBounds(size);
  final cx = bounds.center.dx;
  final cy = bounds.center.dy;
  final a = bounds.width * 0.5;
  final b = bounds.height * 0.5;

  final path = Path();
  path.moveTo(rive(154.547), rive(448.132));
  path.cubicTo(
    rive(202.544),
    rive(447.018),
    rive(235.323),
    rive(418.547),
    rive(251.104),
    rive(367.803),
  );
  path.cubicTo(
    rive(270.442),
    rive(306.893),
    rive(318.632),
    rive(264.731),
    rive(396.381),
    rive(257.301),
  );
  path.cubicTo(
    rive(460.000),
    rive(251.221),
    rive(590.000),
    rive(266.447),
    rive(650.000),
    rive(276.478),
  );
  path.cubicTo(
    rive(890.698),
    rive(316.716),
    rive(1156.800),
    rive(440.778),
    bounds.right,
    cy,
  );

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
    cy - w * 0.16,
    rive(106.550),
    rive(449.246),
    rive(154.547),
    rive(448.132),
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
