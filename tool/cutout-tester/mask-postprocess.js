/**
 * Smooth anti-aliased mask post-processing:
 * 1. Bilinearly upsample low-res logits (e.g. 256x256) to full WxH image space.
 * 2. Map logits through a soft sigmoid alpha ramp over [-1.5, +1.5] -> 0..255.
 * 3. Apply separable Gaussian alpha feathering (0..4 px).
 * 4. Render cutout, overlay, or 6px white die-cut sticker border.
 */

export function upsampleLogitsBilinear(logits, maskW, maskH, origW, origH, scaledW, scaledH) {
  const out = new Float32Array(origW * origH);
  const validMaskW = (scaledW / 1024) * maskW;
  const validMaskH = (scaledH / 1024) * maskH;
  const scaleX = validMaskW / origW;
  const scaleY = validMaskH / origH;

  for (let y = 0; y < origH; y++) {
    const fy = (y + 0.5) * scaleY - 0.5;
    const y0 = Math.max(0, Math.min(maskH - 1, Math.floor(fy)));
    const y1 = Math.min(maskH - 1, y0 + 1);
    const wy = Math.max(0, Math.min(1, fy - y0));
    const row0 = y0 * maskW;
    const row1 = y1 * maskW;
    const outRow = y * origW;

    for (let x = 0; x < origW; x++) {
      const fx = (x + 0.5) * scaleX - 0.5;
      const x0 = Math.max(0, Math.min(maskW - 1, Math.floor(fx)));
      const x1 = Math.min(maskW - 1, x0 + 1);
      const wx = Math.max(0, Math.min(1, fx - x0));

      const v00 = logits[row0 + x0];
      const v10 = logits[row0 + x1];
      const v01 = logits[row1 + x0];
      const v11 = logits[row1 + x1];

      const top = v00 + (v10 - v00) * wx;
      const bot = v01 + (v11 - v01) * wx;
      out[outRow + x] = top + (bot - top) * wy;
    }
  }
  return out;
}

const SIGMOID_K = 2.5;
const SIG_MIN = 1 / (1 + Math.exp(SIGMOID_K * 1.5));
const SIG_MAX = 1 / (1 + Math.exp(-SIGMOID_K * 1.5));
const SIG_SPAN = SIG_MAX - SIG_MIN;

export function logitsToSoftAlpha(upsampledLogits, threshold = 0.0) {
  const alpha = new Uint8ClampedArray(upsampledLogits.length);
  for (let i = 0; i < upsampledLogits.length; i++) {
    const shifted = upsampledLogits[i] - threshold;
    if (shifted <= -1.5) {
      alpha[i] = 0;
    } else if (shifted >= 1.5) {
      alpha[i] = 255;
    } else {
      const s = 1 / (1 + Math.exp(-SIGMOID_K * shifted));
      alpha[i] = Math.round(((s - SIG_MIN) / SIG_SPAN) * 255);
    }
  }
  return alpha;
}

function buildGaussianKernel(sigma) {
  const radius = Math.max(1, Math.ceil(sigma * 2.5));
  const size = radius * 2 + 1;
  const kernel = new Float32Array(size);
  const twoSigmaSq = 2 * sigma * sigma;
  let sum = 0;
  for (let i = -radius; i <= radius; i++) {
    const w = Math.exp(-(i * i) / twoSigmaSq);
    kernel[i + radius] = w;
    sum += w;
  }
  for (let i = 0; i < size; i++) kernel[i] /= sum;
  return { kernel, radius };
}

export function gaussianFeatherAlpha(alpha, width, height, featherPx) {
  if (featherPx <= 0.05) return alpha;
  const { kernel, radius } = buildGaussianKernel(featherPx);
  const temp = new Float32Array(width * height);
  const out = new Uint8ClampedArray(width * height);

  // Horizontal pass
  for (let y = 0; y < height; y++) {
    const row = y * width;
    for (let x = 0; x < width; x++) {
      let acc = 0;
      for (let k = -radius; k <= radius; k++) {
        const sx = Math.max(0, Math.min(width - 1, x + k));
        acc += alpha[row + sx] * kernel[k + radius];
      }
      temp[row + x] = acc;
    }
  }

  // Vertical pass
  for (let y = 0; y < height; y++) {
    const row = y * width;
    for (let x = 0; x < width; x++) {
      let acc = 0;
      for (let k = -radius; k <= radius; k++) {
        const sy = Math.max(0, Math.min(height - 1, y + k));
        acc += temp[sy * width + x] * kernel[k + radius];
      }
      out[row + x] = Math.round(acc);
    }
  }

  return out;
}

/**
 * Dilates an alpha mask by `borderPx` using a Euclidean distance transform
 * (Meijster / 2-pass squared distance) for a smooth 6px die-cut sticker outline.
 */
function dilateAlphaForSticker(alpha, width, height, borderPx) {
  const n = width * height;
  const INF = 1e9;
  const g = new Float32Array(n);

  // Column-wise 1D distance transform for foreground (alpha >= 128)
  for (let x = 0; x < width; x++) {
    let dist = INF;
    for (let y = 0; y < height; y++) {
      const idx = y * width + x;
      if (alpha[idx] >= 128) dist = 0;
      else dist += 1;
      g[idx] = dist * dist;
    }
    dist = INF;
    for (let y = height - 1; y >= 0; y--) {
      const idx = y * width + x;
      if (alpha[idx] >= 128) dist = 0;
      else dist += 1;
      const d2 = dist * dist;
      if (d2 < g[idx]) g[idx] = d2;
    }
  }

  // Row-wise distance check using parabola envelope (exact 2D EDT)
  const out = new Uint8ClampedArray(n);
  const v = new Int32Array(width);
  const z = new Float32Array(width + 1);
  const rInner = borderPx - 0.75;
  const rOuter = borderPx + 0.75;

  for (let y = 0; y < height; y++) {
    const row = y * width;
    let k = 0;
    v[0] = 0;
    z[0] = -INF;
    z[1] = INF;

    for (let q = 1; q < width; q++) {
      let s;
      while (true) {
        const r = v[k];
        s = (g[row + q] + q * q - (g[row + r] + r * r)) / (2 * q - 2 * r);
        if (s > z[k]) break;
        k--;
      }
      k++;
      v[k] = q;
      z[k] = s;
      z[k + 1] = INF;
    }

    k = 0;
    for (let q = 0; q < width; q++) {
      while (z[k + 1] < q) k++;
      const r = v[k];
      const dx = q - r;
      const dist = Math.sqrt(dx * dx + g[row + r]);
      if (dist <= rInner) {
        out[row + q] = 255;
      } else if (dist >= rOuter) {
        out[row + q] = 0;
      } else {
        const t = 1 - (dist - rInner) / (rOuter - rInner);
        out[row + q] = Math.round(t * 255);
      }
    }
  }
  return out;
}

export function renderCutoutImageData(srcImageData, featheredAlpha, mode = 'cutout', stickerPx = 6) {
  const { width, height, data: src } = srcImageData;
  const out = new ImageData(width, height);
  const dst = out.data;

  if (mode === 'cutout') {
    for (let i = 0, p = 0; i < featheredAlpha.length; i++, p += 4) {
      dst[p] = src[p];
      dst[p + 1] = src[p + 1];
      dst[p + 2] = src[p + 2];
      dst[p + 3] = featheredAlpha[i];
    }
    return out;
  }

  if (mode === 'overlay') {
    // Keep foreground crisp; tint background dark-magenta so mask boundary is obvious
    for (let i = 0, p = 0; i < featheredAlpha.length; i++, p += 4) {
      const a = featheredAlpha[i] / 255;
      const bgWeight = (1 - a) * 0.65;
      dst[p] = Math.round(src[p] * (1 - bgWeight) + 18 * bgWeight);
      dst[p + 1] = Math.round(src[p + 1] * (1 - bgWeight) + 12 * bgWeight);
      dst[p + 2] = Math.round(src[p + 2] * (1 - bgWeight) + 36 * bgWeight);
      dst[p + 3] = 255;
    }
    return out;
  }

  if (mode === 'sticker') {
    const borderAlpha = dilateAlphaForSticker(featheredAlpha, width, height, stickerPx);
    for (let i = 0, p = 0; i < featheredAlpha.length; i++, p += 4) {
      const fgA = featheredAlpha[i] / 255;
      const bgA = borderAlpha[i] / 255;
      const outA = fgA + bgA * (1 - fgA);
      if (outA < 1e-4) {
        dst[p] = 0;
        dst[p + 1] = 0;
        dst[p + 2] = 0;
        dst[p + 3] = 0;
      } else {
        dst[p] = Math.round((src[p] * fgA + 255 * bgA * (1 - fgA)) / outA);
        dst[p + 1] = Math.round((src[p + 1] * fgA + 255 * bgA * (1 - fgA)) / outA);
        dst[p + 2] = Math.round((src[p + 2] * fgA + 255 * bgA * (1 - fgA)) / outA);
        dst[p + 3] = Math.round(outA * 255);
      }
    }
    return out;
  }

  return out;
}
