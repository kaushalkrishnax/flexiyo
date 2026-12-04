import { getCachedBuffer, putCachedBuffer } from './idb-cache.js';

const ORT_CDN_BASE = 'https://cdn.jsdelivr.net/npm/onnxruntime-web@1.21.0/dist/';

let ortPromise = null;
let webgpuSupported = null;

async function getOrt() {
  if (!ortPromise) {
    ortPromise = import(`${ORT_CDN_BASE}ort.all.min.mjs`).then((mod) => {
      const ort = mod.default || mod;
      ort.env.wasm.wasmPaths = ORT_CDN_BASE;
      ort.env.wasm.numThreads = Math.min(4, navigator.hardwareConcurrency || 2);
      return ort;
    });
  }
  return ortPromise;
}

export async function detectWebGPU() {
  if (webgpuSupported !== null) return webgpuSupported;
  try {
    if (!navigator.gpu) {
      webgpuSupported = false;
      return false;
    }
    const adapter = await navigator.gpu.requestAdapter();
    webgpuSupported = Boolean(adapter);
  } catch {
    webgpuSupported = false;
  }
  return webgpuSupported;
}

async function fetchModelBuffer(filename, onStatus) {
  const cacheKey = `v1:${filename}`;
  const cached = await getCachedBuffer(cacheKey);
  if (cached && cached.byteLength > 0) {
    return { buffer: cached, fromCache: true };
  }

  onStatus?.(`Fetching ${filename}…`);
  const res = await fetch(`/models/${encodeURIComponent(filename)}`);
  if (!res.ok) {
    throw new Error(
      `Model "${filename}" not found locally (HTTP ${res.status}). Run: bun run tool/cutout-tester/download-models.js`
    );
  }
  const buffer = await res.arrayBuffer();
  await putCachedBuffer(cacheKey, buffer);
  return { buffer, fromCache: false };
}

async function createSessionWithFallback(ort, buffer, preferredBackend) {
  const hasWebGPU = await detectWebGPU();
  const tryWebGPU = preferredBackend === 'webgpu' || (preferredBackend === 'auto' && hasWebGPU);

  if (tryWebGPU) {
    try {
      const session = await ort.InferenceSession.create(buffer, {
        executionProviders: ['webgpu'],
        graphOptimizationLevel: 'all',
      });
      return { session, backend: 'webgpu' };
    } catch (err) {
      console.warn('WebGPU session creation failed, falling back to WASM:', err);
    }
  }

  const session = await ort.InferenceSession.create(buffer, {
    executionProviders: ['wasm'],
    graphOptimizationLevel: 'all',
  });
  return { session, backend: 'wasm' };
}

/**
 * Preprocesses an HTMLImageElement into a 1024x1024 letterboxed Float32Array
 * (NCHW [1, 3, 1024, 1024] with ImageNet mean/std normalization).
 */
export function preprocessImage1024(img) {
  const origW = img.naturalWidth || img.width;
  const origH = img.naturalHeight || img.height;
  const scale = 1024 / Math.max(origW, origH);
  const scaledW = Math.round(origW * scale);
  const scaledH = Math.round(origH * scale);

  const canvas = document.createElement('canvas');
  canvas.width = 1024;
  canvas.height = 1024;
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  ctx.fillStyle = '#000000';
  ctx.fillRect(0, 0, 1024, 1024);
  ctx.drawImage(img, 0, 0, scaledW, scaledH);

  const { data } = ctx.getImageData(0, 0, 1024, 1024);
  const planeSize = 1024 * 1024;
  const float32 = new Float32Array(3 * planeSize);
  const hwcFloat32 = new Float32Array(3 * planeSize);

  const meanR = 123.675;
  const meanG = 116.28;
  const meanB = 103.53;
  const stdR = 58.395;
  const stdG = 57.12;
  const stdB = 57.375;

  for (let i = 0, p = 0, h = 0; i < planeSize; i++, p += 4, h += 3) {
    const r = data[p];
    const g = data[p + 1];
    const b = data[p + 2];
    float32[i] = (r - meanR) / stdR;
    float32[planeSize + i] = (g - meanG) / stdG;
    float32[2 * planeSize + i] = (b - meanB) / stdB;
    hwcFloat32[h] = r;
    hwcFloat32[h + 1] = g;
    hwcFloat32[h + 2] = b;
  }

  return {
    tensorData: float32,
    hwcTensorData: hwcFloat32,
    origW,
    origH,
    scaledW,
    scaledH,
    scale,
  };
}

export class SamModelRunner {
  constructor() {
    this.loadedModels = new Map();
  }

  async loadModel(modelMeta, preferredBackend = 'auto', onStatus) {
    const cacheKey = `${modelMeta.id}:${preferredBackend}`;
    if (this.loadedModels.has(cacheKey)) {
      return this.loadedModels.get(cacheKey);
    }

    const ort = await getOrt();
    onStatus?.(`Loading ${modelMeta.name} encoder…`);
    const encData = await fetchModelBuffer(modelMeta.encoder.filename, onStatus);
    onStatus?.(`Loading ${modelMeta.name} decoder…`);
    const decData = await fetchModelBuffer(modelMeta.decoder.filename, onStatus);

    onStatus?.(`Initializing ${modelMeta.name} ONNX sessions…`);
    const enc = await createSessionWithFallback(ort, encData.buffer, preferredBackend);
    const dec = await createSessionWithFallback(ort, decData.buffer, preferredBackend);

    const bundleBytes = encData.buffer.byteLength + decData.buffer.byteLength;
    const entry = {
      modelMeta,
      ort,
      encoder: enc.session,
      decoder: dec.session,
      backend: enc.backend === 'webgpu' && dec.backend === 'webgpu' ? 'webgpu' : 'wasm',
      encoderBackend: enc.backend,
      decoderBackend: dec.backend,
      bundleBytes,
      encoderInputs: [...enc.session.inputNames],
      encoderOutputs: [...enc.session.outputNames],
      decoderInputs: [...dec.session.inputNames],
      decoderOutputs: [...dec.session.outputNames],
    };

    console.info(`[${modelMeta.name}] Loaded (${entry.backend})`, {
      encoderInputs: entry.encoderInputs,
      encoderOutputs: entry.encoderOutputs,
      decoderInputs: entry.decoderInputs,
      decoderOutputs: entry.decoderOutputs,
    });

    this.loadedModels.set(cacheKey, entry);
    return entry;
  }

  async runEncoder(loaded, preprocessed) {
    const { ort, encoder, encoderInputs, modelMeta } = loaded;
    const inputName = encoderInputs[0];
    const expectsRank3 =
      modelMeta.id === 'mobilesam' || inputName === 'input_image';

    const feeds = {
      [inputName]: expectsRank3
        ? new ort.Tensor('float32', preprocessed.hwcTensorData, [1024, 1024, 3])
        : new ort.Tensor('float32', preprocessed.tensorData, [1, 3, 1024, 1024]),
    };

    const t0 = performance.now();
    const outputs = await encoder.run(feeds);
    const encoderMs = performance.now() - t0;

    return { outputs, encoderMs };
  }

  async runDecoder(loaded, encoderOutputs, coords, labels, numPoints) {
    const { ort, decoder, decoderInputs, decoderOutputs } = loaded;
    const feeds = {};

    const primaryEmbedName =
      Object.keys(encoderOutputs).find((k) => /embed/i.test(k)) ||
      Object.keys(encoderOutputs)[0];

    for (const name of decoderInputs) {
      if (encoderOutputs[name]) {
        feeds[name] = encoderOutputs[name];
      } else if (/embed/i.test(name)) {
        feeds[name] = encoderOutputs[primaryEmbedName];
      } else if (name === 'point_coords') {
        feeds[name] = new ort.Tensor('float32', coords, [1, numPoints, 2]);
      } else if (name === 'point_labels') {
        feeds[name] = new ort.Tensor('float32', labels, [1, numPoints]);
      } else if (name === 'mask_input') {
        feeds[name] = new ort.Tensor(
          'float32',
          new Float32Array(1 * 1 * 256 * 256),
          [1, 1, 256, 256]
        );
      } else if (name === 'has_mask_input') {
        feeds[name] = new ort.Tensor('float32', new Float32Array([0]), [1]);
      } else if (name === 'orig_im_size') {
        feeds[name] = new ort.Tensor('float32', new Float32Array([1024, 1024]), [2]);
      } else {
        throw new Error(`Unhandled decoder input "${name}" in ${loaded.modelMeta.name}`);
      }
    }

    const t0 = performance.now();
    const outputs = await decoder.run(feeds);
    const decoderMs = performance.now() - t0;

    // Prefer low_res_masks (256x256) so our bilinear upsampler always gets raw logits
    const maskName =
      decoderOutputs.find((n) => /low_res_masks/i.test(n)) ||
      decoderOutputs.find((n) => /masks?/i.test(n)) ||
      decoderOutputs[0];
    const maskTensor = outputs[maskName];

    const iouName = decoderOutputs.find((n) => /iou|score/i.test(n));
    const iouTensor = iouName ? outputs[iouName] : null;

    const dims = maskTensor.dims; // [1, M, H, W] or [1, H, W]
    const numMasks = dims.length === 4 ? dims[1] : 1;
    const maskH = dims[dims.length - 2];
    const maskW = dims[dims.length - 1];

    let bestIdx = 0;
    if (iouTensor && numMasks > 1) {
      let bestScore = -Infinity;
      for (let i = 0; i < numMasks; i++) {
        if (iouTensor.data[i] > bestScore) {
          bestScore = iouTensor.data[i];
          bestIdx = i;
        }
      }
    }

    const stride = maskH * maskW;
    const offset = bestIdx * stride;
    const logits = maskTensor.data.slice(offset, offset + stride);

    return {
      logits,
      maskW,
      maskH,
      decoderMs,
      iouScore: iouTensor ? iouTensor.data[bestIdx] : null,
    };
  }
}
