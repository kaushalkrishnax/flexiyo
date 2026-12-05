const PNG_SIG = new Uint8Array([137, 80, 78, 71, 13, 10, 26, 10]);

export function isPng(bytes: Uint8Array): boolean {
  if (bytes.byteLength < 24) return false;
  for (let i = 0; i < 8; i++) {
    if (bytes[i] !== PNG_SIG[i]) return false;
  }
  return true;
}

export function readPngDimensions(bytes: Uint8Array): { width: number; height: number; bitDepth: number; colorType: number } {
  if (!isPng(bytes)) throw new Error('Invalid PNG signature');
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const ihdrType = String.fromCharCode(bytes[12], bytes[13], bytes[14], bytes[15]);
  if (ihdrType !== 'IHDR') throw new Error('Missing IHDR chunk');
  return {
    width: view.getUint32(16, false),
    height: view.getUint32(20, false),
    bitDepth: bytes[24],
    colorType: bytes[25],
  };
}

async function zlibInflate(compressed: Uint8Array): Promise<Uint8Array> {
  const ds = new DecompressionStream('deflate');
  const writer = ds.writable.getWriter();
  writer.write(compressed);
  writer.close();
  return new Uint8Array(await new Response(ds.readable).arrayBuffer());
}

async function zlibDeflate(raw: Uint8Array): Promise<Uint8Array> {
  const cs = new CompressionStream('deflate');
  const writer = cs.writable.getWriter();
  writer.write(raw);
  writer.close();
  return new Uint8Array(await new Response(cs.readable).arrayBuffer());
}

function paethPredictor(a: number, b: number, c: number): number {
  const p = a + b - c;
  const pa = Math.abs(p - a);
  const pb = Math.abs(p - b);
  const pc = Math.abs(p - c);
  if (pa <= pb && pa <= pc) return a;
  if (pb <= pc) return b;
  return c;
}

const CRC_TABLE = (() => {
  const table = new Uint32Array(256);
  for (let n = 0; n < 256; n++) {
    let c = n;
    for (let k = 0; k < 8; k++) {
      c = (c & 1) ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
    }
    table[n] = c >>> 0;
  }
  return table;
})();

function crc32(bytes: Uint8Array): number {
  let c = 0xffffffff;
  for (let i = 0; i < bytes.length; i++) {
    c = CRC_TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

function makeChunk(type: string, data: Uint8Array): Uint8Array {
  const out = new Uint8Array(12 + data.length);
  const view = new DataView(out.buffer);
  view.setUint32(0, data.length, false);
  out[4] = type.charCodeAt(0);
  out[5] = type.charCodeAt(1);
  out[6] = type.charCodeAt(2);
  out[7] = type.charCodeAt(3);
  out.set(data, 8);
  const crc = crc32(out.subarray(4, 8 + data.length));
  view.setUint32(8 + data.length, crc, false);
  return out;
}

/**
 * Resizes a PNG preserving aspect ratio so max(width, height) <= maxDim.
 * Returns original bytes untouched if already within bounds.
 */
export async function resizePngIfNeeded(bytes: Uint8Array, maxDim = 512): Promise<Uint8Array> {
  const { width, height, bitDepth, colorType } = readPngDimensions(bytes);
  if (width <= 0 || height <= 0) throw new Error('Invalid PNG dimensions');
  if (width <= maxDim && height <= maxDim) {
    return bytes;
  }
  if (bitDepth !== 8 || (colorType !== 6 && colorType !== 2)) {
    throw new Error('Unsupported PNG format for server resize; expected 8-bit RGB/RGBA');
  }

  // Extract concatenated IDAT chunks
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const idatChunks: Uint8Array[] = [];
  let offset = 8;
  while (offset + 12 <= bytes.length) {
    const len = view.getUint32(offset, false);
    const type = String.fromCharCode(
      bytes[offset + 4],
      bytes[offset + 5],
      bytes[offset + 6],
      bytes[offset + 7],
    );
    if (type === 'IDAT') {
      idatChunks.push(bytes.subarray(offset + 8, offset + 8 + len));
    } else if (type === 'IEND') {
      break;
    }
    offset += 12 + len;
  }

  const totalIdat = idatChunks.reduce((sum, c) => sum + c.length, 0);
  const compressed = new Uint8Array(totalIdat);
  let pos = 0;
  for (const c of idatChunks) {
    compressed.set(c, pos);
    pos += c.length;
  }

  const raw = await zlibInflate(compressed);
  const bpp = colorType === 6 ? 4 : 3;
  const stride = width * bpp;
  const rgba = new Uint8Array(width * height * 4);
  const prevRow = new Uint8Array(stride);
  const currRow = new Uint8Array(stride);

  for (let y = 0; y < height; y++) {
    const rowStart = y * (stride + 1);
    const filter = raw[rowStart];
    for (let x = 0; x < stride; x++) {
      const val = raw[rowStart + 1 + x];
      const a = x >= bpp ? currRow[x - bpp] : 0;
      const b = prevRow[x];
      const c = x >= bpp ? prevRow[x - bpp] : 0;
      let recon = val;
      if (filter === 1) recon = (val + a) & 0xff;
      else if (filter === 2) recon = (val + b) & 0xff;
      else if (filter === 3) recon = (val + ((a + b) >> 1)) & 0xff;
      else if (filter === 4) recon = (val + paethPredictor(a, b, c)) & 0xff;
      currRow[x] = recon;
    }
    for (let x = 0; x < width; x++) {
      const dst = (y * width + x) * 4;
      const src = x * bpp;
      rgba[dst] = currRow[src];
      rgba[dst + 1] = currRow[src + 1];
      rgba[dst + 2] = currRow[src + 2];
      rgba[dst + 3] = bpp === 4 ? currRow[src + 3] : 255;
    }
    prevRow.set(currRow);
  }

  const scale = maxDim / Math.max(width, height);
  const dstW = Math.max(1, Math.round(width * scale));
  const dstH = Math.max(1, Math.round(height * scale));
  const dstRaw = new Uint8Array(dstH * (dstW * 4 + 1));

  for (let y = 0; y < dstH; y++) {
    const sy = ((y + 0.5) * height) / dstH - 0.5;
    const y0 = Math.max(0, Math.min(height - 1, Math.floor(sy)));
    const y1 = Math.min(height - 1, y0 + 1);
    const wy = Math.max(0, Math.min(1, sy - y0));
    const dstRowStart = y * (dstW * 4 + 1);
    dstRaw[dstRowStart] = 0; // filter None

    for (let x = 0; x < dstW; x++) {
      const sx = ((x + 0.5) * width) / dstW - 0.5;
      const x0 = Math.max(0, Math.min(width - 1, Math.floor(sx)));
      const x1 = Math.min(width - 1, x0 + 1);
      const wx = Math.max(0, Math.min(1, sx - x0));

      const p00 = (y0 * width + x0) * 4;
      const p10 = (y0 * width + x1) * 4;
      const p01 = (y1 * width + x0) * 4;
      const p11 = (y1 * width + x1) * 4;
      const outP = dstRowStart + 1 + x * 4;

      for (let ch = 0; ch < 4; ch++) {
        const top = rgba[p00 + ch] + (rgba[p10 + ch] - rgba[p00 + ch]) * wx;
        const bot = rgba[p01 + ch] + (rgba[p11 + ch] - rgba[p01 + ch]) * wx;
        dstRaw[outP + ch] = Math.round(top + (bot - top) * wy);
      }
    }
  }

  const ihdr = new Uint8Array(13);
  const ihdrView = new DataView(ihdr.buffer);
  ihdrView.setUint32(0, dstW, false);
  ihdrView.setUint32(4, dstH, false);
  ihdr[8] = 8; // bit depth
  ihdr[9] = 6; // RGBA
  ihdr[10] = 0;
  ihdr[11] = 0;
  ihdr[12] = 0;

  const compressedOut = await zlibDeflate(dstRaw);
  const ihdrChunk = makeChunk('IHDR', ihdr);
  const idatChunk = makeChunk('IDAT', compressedOut);
  const iendChunk = makeChunk('IEND', new Uint8Array(0));

  const finalPng = new Uint8Array(
    PNG_SIG.length + ihdrChunk.length + idatChunk.length + iendChunk.length,
  );
  let fPos = 0;
  finalPng.set(PNG_SIG, fPos);
  fPos += PNG_SIG.length;
  finalPng.set(ihdrChunk, fPos);
  fPos += ihdrChunk.length;
  finalPng.set(idatChunk, fPos);
  fPos += idatChunk.length;
  finalPng.set(iendChunk, fPos);
  return finalPng;
}
