/**
 * Converts a closed freehand polygon (in 1024x1024 letterboxed space)
 * into SAM/EdgeSAM/EdgeTAM prompt coordinates and labels.
 */

export function pointInPolygon(x, y, poly) {
  let inside = false;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const xi = poly[i].x;
    const yi = poly[i].y;
    const xj = poly[j].x;
    const yj = poly[j].y;
    const intersect =
      yi > y !== yj > y && x < ((xj - xi) * (y - yi)) / (yj - yi + 1e-12) + xi;
    if (intersect) inside = !inside;
  }
  return inside;
}

export function polygonCentroid(poly) {
  let area = 0;
  let cx = 0;
  let cy = 0;
  for (let i = 0, j = poly.length - 1; i < poly.length; j = i++) {
    const cross = poly[j].x * poly[i].y - poly[i].x * poly[j].y;
    area += cross;
    cx += (poly[j].x + poly[i].x) * cross;
    cy += (poly[j].y + poly[i].y) * cross;
  }
  area *= 0.5;
  if (Math.abs(area) < 1e-3) {
    const sum = poly.reduce((acc, p) => ({ x: acc.x + p.x, y: acc.y + p.y }), { x: 0, y: 0 });
    return { x: sum.x / poly.length, y: sum.y / poly.length };
  }
  return { x: cx / (6 * area), y: cy / (6 * area) };
}

function resampleClosedPolygon(poly, count) {
  if (poly.length < 2) return poly.slice();
  const segLengths = [];
  let total = 0;
  for (let i = 0; i < poly.length; i++) {
    const a = poly[i];
    const b = poly[(i + 1) % poly.length];
    const len = Math.hypot(b.x - a.x, b.y - a.y);
    segLengths.push(len);
    total += len;
  }
  if (total < 1e-3) return [poly[0]];

  const step = total / count;
  const out = [];
  let segIdx = 0;
  let segStartDist = 0;

  for (let k = 0; k < count; k++) {
    const target = k * step;
    while (segIdx < poly.length - 1 && segStartDist + segLengths[segIdx] < target) {
      segStartDist += segLengths[segIdx];
      segIdx++;
    }
    const a = poly[segIdx];
    const b = poly[(segIdx + 1) % poly.length];
    const len = segLengths[segIdx] || 1e-6;
    const t = Math.max(0, Math.min(1, (target - segStartDist) / len));
    out.push({
      x: a.x + (b.x - a.x) * t,
      y: a.y + (b.y - a.y) * t,
      tx: (b.x - a.x) / len,
      ty: (b.y - a.y) / len,
    });
  }
  return out;
}

function clamp(v, min, max) {
  return Math.max(min, Math.min(max, v));
}

export function buildSamPrompts(polygon1024, extraPoints1024 = []) {
  if (!polygon1024 || polygon1024.length < 3) {
    throw new Error('Polygon must have at least 3 points');
  }

  let minX = Infinity;
  let minY = Infinity;
  let maxX = -Infinity;
  let maxY = -Infinity;
  for (const p of polygon1024) {
    if (p.x < minX) minX = p.x;
    if (p.y < minY) minY = p.y;
    if (p.x > maxX) maxX = p.x;
    if (p.y > maxY) maxY = p.y;
  }

  const w = Math.max(1, maxX - minX);
  const h = Math.max(1, maxY - minY);
  const padX = Math.max(6, w * 0.05);
  const padY = Math.max(6, h * 0.05);

  const boxMinX = clamp(minX - padX, 0, 1024);
  const boxMinY = clamp(minY - padY, 0, 1024);
  const boxMaxX = clamp(maxX + padX, 0, 1024);
  const boxMaxY = clamp(maxY + padY, 0, 1024);

  // Sample interior grid candidates
  const gridN = 14;
  const interiorCandidates = [];
  for (let gy = 0; gy < gridN; gy++) {
    const y = minY + ((gy + 0.5) / gridN) * h;
    for (let gx = 0; gx < gridN; gx++) {
      const x = minX + ((gx + 0.5) / gridN) * w;
      if (pointInPolygon(x, y, polygon1024)) {
        interiorCandidates.push({ x, y });
      }
    }
  }

  let centroid = polygonCentroid(polygon1024);
  if (!pointInPolygon(centroid.x, centroid.y, polygon1024) && interiorCandidates.length > 0) {
    // Pick candidate closest to raw centroid
    let best = interiorCandidates[0];
    let bestDist = Infinity;
    for (const c of interiorCandidates) {
      const d = Math.hypot(c.x - centroid.x, c.y - centroid.y);
      if (d < bestDist) {
        bestDist = d;
        best = c;
      }
    }
    centroid = best;
  }

  // Farthest-point sampling for 3 evenly spaced interior points
  const positivePoints = [centroid];
  const desiredExtraPositive = 3;
  for (let k = 0; k < desiredExtraPositive && interiorCandidates.length > 0; k++) {
    let bestCandidate = null;
    let bestMinDist = -1;
    for (const cand of interiorCandidates) {
      let minDist = Infinity;
      for (const chosen of positivePoints) {
        const d = Math.hypot(cand.x - chosen.x, cand.y - chosen.y);
        if (d < minDist) minDist = d;
      }
      if (minDist > bestMinDist) {
        bestMinDist = minDist;
        bestCandidate = cand;
      }
    }
    if (bestCandidate && bestMinDist > 2) {
      positivePoints.push(bestCandidate);
    }
  }

  // 8 dilated exterior points (~12px outside perimeter, clamped inside padded box)
  const perimeterSamples = resampleClosedPolygon(polygon1024, 8);
  const negativePoints = [];
  const dilatePx = 12;

  for (const s of perimeterSamples) {
    // Two perpendicular normals: (-ty, tx) and (ty, -tx)
    const n1 = {
      x: clamp(s.x - s.ty * dilatePx, boxMinX, boxMaxX),
      y: clamp(s.y + s.tx * dilatePx, boxMinY, boxMaxY),
    };
    const n2 = {
      x: clamp(s.x + s.ty * dilatePx, boxMinX, boxMaxX),
      y: clamp(s.y - s.tx * dilatePx, boxMinY, boxMaxY),
    };
    const out1 = !pointInPolygon(n1.x, n1.y, polygon1024);
    const out2 = !pointInPolygon(n2.x, n2.y, polygon1024);
    if (out1 && !out2) {
      negativePoints.push(n1);
    } else if (out2 && !out1) {
      negativePoints.push(n2);
    } else if (out1 && out2) {
      const d1 = Math.hypot(n1.x - centroid.x, n1.y - centroid.y);
      const d2 = Math.hypot(n2.x - centroid.x, n2.y - centroid.y);
      negativePoints.push(d1 >= d2 ? n1 : n2);
    }
  }

  const coords = [];
  const labels = [];

  for (const p of positivePoints) {
    coords.push(p.x, p.y);
    labels.push(1);
  }
  for (const p of negativePoints) {
    coords.push(p.x, p.y);
    labels.push(0);
  }
  for (const p of extraPoints1024) {
    coords.push(p.x, p.y);
    labels.push(p.label);
  }

  // Bounding box corners (labels 2, 3)
  coords.push(boxMinX, boxMinY, boxMaxX, boxMaxY);
  labels.push(2, 3);

  return {
    coords: new Float32Array(coords),
    labels: new Float32Array(labels),
    numPoints: labels.length,
    debug: {
      box: { minX: boxMinX, minY: boxMinY, maxX: boxMaxX, maxY: boxMaxY },
      positivePoints,
      negativePoints,
      extraPoints: extraPoints1024,
    },
  };
}
