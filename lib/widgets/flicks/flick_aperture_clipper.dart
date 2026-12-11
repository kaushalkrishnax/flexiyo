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
}

Path buildFlickAperturePath(Size size) {
  final w = size.width;
  double ry(double f) => f * w;

  final path = Path();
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
  path.cubicTo(
    w * 0.9640,
    ry(1.0300),
    w * 0.8000,
    ry(1.1400),
    w * 0.5000,
    ry(1.1400),
  );
  path.cubicTo(
    w * 0.2000,
    ry(1.1400),
    w * 0.0360,
    ry(1.0300),
    w * 0.0360,
    ry(0.7800),
  );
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
