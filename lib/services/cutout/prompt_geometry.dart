import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

class SamPrompts {
  const SamPrompts({
    required this.coords,
    required this.labels,
    required this.numPoints,
  });

  final Float32List coords;
  final Float32List labels;
  final int numPoints;
}

class SamPointPrompt {
  const SamPointPrompt({
    required this.x,
    required this.y,
    required this.label,
  });

  final double x;
  final double y;
  final int label; // 1 = positive, 0 = negative
}

class PromptGeometry {
  PromptGeometry._();

  static bool pointInPolygon(double x, double y, List<Offset> poly) {
    var inside = false;
    for (int i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final xi = poly[i].dx;
      final yi = poly[i].dy;
      final xj = poly[j].dx;
      final yj = poly[j].dy;
      final intersect = (yi > y) != (yj > y) &&
          x < ((xj - xi) * (y - yi)) / (yj - yi + 1e-12) + xi;
      if (intersect) inside = !inside;
    }
    return inside;
  }

  static Offset polygonCentroid(List<Offset> poly) {
    double area = 0;
    double cx = 0;
    double cy = 0;
    for (int i = 0, j = poly.length - 1; i < poly.length; j = i++) {
      final cross = poly[j].dx * poly[i].dy - poly[i].dx * poly[j].dy;
      area += cross;
      cx += (poly[j].dx + poly[i].dx) * cross;
      cy += (poly[j].dy + poly[i].dy) * cross;
    }
    area *= 0.5;
    if (area.abs() < 1e-3) {
      double sx = 0;
      double sy = 0;
      for (final p in poly) {
        sx += p.dx;
        sy += p.dy;
      }
      return Offset(sx / poly.length, sy / poly.length);
    }
    return Offset(cx / (6 * area), cy / (6 * area));
  }

  static List<({double x, double y, double tx, double ty})>
      _resampleClosedPolygon(List<Offset> poly, int count) {
    if (poly.length < 2) {
      return poly.map((p) => (x: p.dx, y: p.dy, tx: 1.0, ty: 0.0)).toList();
    }
    final segLengths = <double>[];
    double total = 0;
    for (int i = 0; i < poly.length; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final len = math.sqrt(
        (b.dx - a.dx) * (b.dx - a.dx) + (b.dy - a.dy) * (b.dy - a.dy),
      );
      segLengths.add(len);
      total += len;
    }
    if (total < 1e-3) {
      return [(x: poly[0].dx, y: poly[0].dy, tx: 1.0, ty: 0.0)];
    }

    final step = total / count;
    final out = <({double x, double y, double tx, double ty})>[];
    var segIdx = 0;
    var segStartDist = 0.0;

    for (int k = 0; k < count; k++) {
      final target = k * step;
      while (segIdx < poly.length - 1 &&
          segStartDist + segLengths[segIdx] < target) {
        segStartDist += segLengths[segIdx];
        segIdx++;
      }
      final a = poly[segIdx];
      final b = poly[(segIdx + 1) % poly.length];
      final len = segLengths[segIdx] > 0 ? segLengths[segIdx] : 1e-6;
      final t = ((target - segStartDist) / len).clamp(0.0, 1.0);
      out.add((
        x: a.dx + (b.dx - a.dx) * t,
        y: a.dy + (b.dy - a.dy) * t,
        tx: (b.dx - a.dx) / len,
        ty: (b.dy - a.dy) / len,
      ));
    }
    return out;
  }

  static SamPrompts buildSamPrompts(
    List<Offset> polygon1024, {
    List<SamPointPrompt> extraPoints1024 = const [],
  }) {
    if (polygon1024.length < 3) {
      throw ArgumentError('Polygon must have at least 3 points');
    }

    double minX = double.infinity;
    double minY = double.infinity;
    double maxX = double.negativeInfinity;
    double maxY = double.negativeInfinity;
    for (final p in polygon1024) {
      if (p.dx < minX) minX = p.dx;
      if (p.dy < minY) minY = p.dy;
      if (p.dx > maxX) maxX = p.dx;
      if (p.dy > maxY) maxY = p.dy;
    }

    final w = math.max(1.0, maxX - minX);
    final h = math.max(1.0, maxY - minY);
    final padX = math.max(6.0, w * 0.05);
    final padY = math.max(6.0, h * 0.05);

    final boxMinX = (minX - padX).clamp(0.0, 1024.0);
    final boxMinY = (minY - padY).clamp(0.0, 1024.0);
    final boxMaxX = (maxX + padX).clamp(0.0, 1024.0);
    final boxMaxY = (maxY + padY).clamp(0.0, 1024.0);

    const gridN = 14;
    final interiorCandidates = <Offset>[];
    for (int gy = 0; gy < gridN; gy++) {
      final y = minY + ((gy + 0.5) / gridN) * h;
      for (int gx = 0; gx < gridN; gx++) {
        final x = minX + ((gx + 0.5) / gridN) * w;
        if (pointInPolygon(x, y, polygon1024)) {
          interiorCandidates.add(Offset(x, y));
        }
      }
    }

    var centroid = polygonCentroid(polygon1024);
    if (!pointInPolygon(centroid.dx, centroid.dy, polygon1024) &&
        interiorCandidates.isNotEmpty) {
      var best = interiorCandidates.first;
      var bestDist = double.infinity;
      for (final c in interiorCandidates) {
        final d = (c - centroid).distance;
        if (d < bestDist) {
          bestDist = d;
          best = c;
        }
      }
      centroid = best;
    }

    final positivePoints = <Offset>[centroid];
    const desiredExtraPositive = 3;
    for (int k = 0;
        k < desiredExtraPositive && interiorCandidates.isNotEmpty;
        k++) {
      Offset? bestCandidate;
      var bestMinDist = -1.0;
      for (final cand in interiorCandidates) {
        var minDist = double.infinity;
        for (final chosen in positivePoints) {
          final d = (cand - chosen).distance;
          if (d < minDist) minDist = d;
        }
        if (minDist > bestMinDist) {
          bestMinDist = minDist;
          bestCandidate = cand;
        }
      }
      if (bestCandidate != null && bestMinDist > 2.0) {
        positivePoints.add(bestCandidate);
      }
    }

    final perimeterSamples = _resampleClosedPolygon(polygon1024, 8);
    final negativePoints = <Offset>[];
    const dilatePx = 12.0;

    for (final s in perimeterSamples) {
      final n1 = Offset(
        (s.x - s.ty * dilatePx).clamp(boxMinX, boxMaxX),
        (s.y + s.tx * dilatePx).clamp(boxMinY, boxMaxY),
      );
      final n2 = Offset(
        (s.x + s.ty * dilatePx).clamp(boxMinX, boxMaxX),
        (s.y - s.tx * dilatePx).clamp(boxMinY, boxMaxY),
      );
      final out1 = !pointInPolygon(n1.dx, n1.dy, polygon1024);
      final out2 = !pointInPolygon(n2.dx, n2.dy, polygon1024);
      if (out1 && !out2) {
        negativePoints.add(n1);
      } else if (out2 && !out1) {
        negativePoints.add(n2);
      } else if (out1 && out2) {
        final d1 = (n1 - centroid).distance;
        final d2 = (n2 - centroid).distance;
        negativePoints.add(d1 >= d2 ? n1 : n2);
      }
    }

    final coords = <double>[];
    final labels = <double>[];

    for (final p in positivePoints) {
      coords.add(p.dx);
      coords.add(p.dy);
      labels.add(1.0);
    }
    for (final p in negativePoints) {
      coords.add(p.dx);
      coords.add(p.dy);
      labels.add(0.0);
    }
    for (final p in extraPoints1024) {
      coords.add(p.x);
      coords.add(p.y);
      labels.add(p.label.toDouble());
    }

    coords.addAll([boxMinX, boxMinY, boxMaxX, boxMaxY]);
    labels.addAll([2.0, 3.0]);

    return SamPrompts(
      coords: Float32List.fromList(coords),
      labels: Float32List.fromList(labels),
      numPoints: labels.length,
    );
  }
}
