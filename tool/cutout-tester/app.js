import { MODEL_MANIFEST } from './models-manifest.js';
import { SamModelRunner, preprocessImage1024 } from './onnx-engine.js';
import { buildSamPrompts } from './prompt-geometry.js';
import {
  upsampleLogitsBilinear,
  logitsToSoftAlpha,
  gaussianFeatherAlpha,
  renderCutoutImageData,
} from './mask-postprocess.js';
import { generatePresetDataUrl } from './presets.js';

const runner = new SamModelRunner();

const state = {
  models: MODEL_MANIFEST,
  activeModelId: 'edgesam',
  preferredBackend: 'auto',
  loadedSession: null,

  image: null,
  origImageData: null,
  preprocessed: null,
  encoderResult: null, // { modelKey, outputs, encoderMs }
  encoderPromise: null,

  // Drawing in original image pixel coordinates [0..origW, 0..origH]
  polygonOrig: [],
  loopClosed: false,
  isDrawing: false,
  activePointerId: null,
  drawMode: 'loop', // 'loop' | 'plus' | 'minus'
  extraPointsOrig: [], // { x, y, label }
  lastPromptsDebug: null,
  hintShownOnce: false,

  // Post-processing cache
  upsampledLogits: null,
  decoderMs: 0,
  previewMode: 'cutout', // 'cutout' | 'overlay' | 'sticker'
  featherPx: 1.5,
  threshold: 0.0,
  lastCutoutImageData: null,
};

// DOM elements
const drawCanvas = document.getElementById('drawCanvas');
const drawCtx = drawCanvas.getContext('2d');
const previewCanvas = document.getElementById('previewCanvas');
const previewCtx = previewCanvas.getContext('2d');

const dropZone = document.getElementById('dropZone');
const emptyPrompt = document.getElementById('emptyPrompt');
const hintOverlay = document.getElementById('hintOverlay');
const previewBox = document.getElementById('previewBox');
const previewPlaceholder = document.getElementById('previewPlaceholder');

const statusText = document.getElementById('statusText');
const metricSize = document.getElementById('metricSize');
const metricEncoder = document.getElementById('metricEncoder');
const metricDecoder = document.getElementById('metricDecoder');
const metricBackend = document.getElementById('metricBackend');
const metricRes = document.getElementById('metricRes');
const ioInspect = document.getElementById('ioInspect');

const fileInput = document.getElementById('fileInput');
const backendSelect = document.getElementById('backendSelect');
const downloadBtn = document.getElementById('downloadBtn');
const createCutoutBtn = document.getElementById('createCutoutBtn');
const clearLoopBtn = document.getElementById('clearLoopBtn');
const modeLoopBtn = document.getElementById('modeLoopBtn');
const modePlusBtn = document.getElementById('modePlusBtn');
const modeMinusBtn = document.getElementById('modeMinusBtn');
const showPromptsChk = document.getElementById('showPromptsChk');

const featherSlider = document.getElementById('featherSlider');
const featherVal = document.getElementById('featherVal');
const thresholdSlider = document.getElementById('thresholdSlider');
const thresholdVal = document.getElementById('thresholdVal');

function setStatus(text, kind = 'ready') {
  statusText.textContent = text;
  statusText.classList.remove('error', 'busy');
  if (kind === 'error') statusText.classList.add('error');
  if (kind === 'busy') statusText.classList.add('busy');
}

function getActiveModelMeta() {
  return state.models.find((m) => m.id === state.activeModelId) || state.models[0];
}

function updateButtons() {
  const hasImg = Boolean(state.image);
  const hasClosed = state.loopClosed && state.polygonOrig.length >= 3;
  clearLoopBtn.disabled = !hasImg || (state.polygonOrig.length === 0 && state.extraPointsOrig.length === 0);
  createCutoutBtn.disabled = !hasImg || !hasClosed;
  modePlusBtn.disabled = !hasImg || !hasClosed;
  modeMinusBtn.disabled = !hasImg || !hasClosed;
  downloadBtn.disabled = !state.lastCutoutImageData;

  modeLoopBtn.classList.toggle('active', state.drawMode === 'loop');
  modePlusBtn.classList.toggle('active', state.drawMode === 'plus');
  modeMinusBtn.classList.toggle('active', state.drawMode === 'minus');
}

function showOneTimeHint() {
  if (state.hintShownOnce) return;
  state.hintShownOnce = true;
  hintOverlay.classList.remove('hidden');
  setTimeout(() => {
    hintOverlay.classList.add('hidden');
  }, 4200);
}

function to1024(ptOrig) {
  const s = state.preprocessed.scale;
  return { x: ptOrig.x * s, y: ptOrig.y * s };
}

function from1024(pt1024) {
  const s = state.preprocessed.scale;
  return { x: pt1024.x / s, y: pt1024.y / s };
}

function getCanvasPoint(evt) {
  const rect = drawCanvas.getBoundingClientRect();
  const scaleX = drawCanvas.width / rect.width;
  const scaleY = drawCanvas.height / rect.height;
  return {
    x: Math.max(0, Math.min(drawCanvas.width, (evt.clientX - rect.left) * scaleX)),
    y: Math.max(0, Math.min(drawCanvas.height, (evt.clientY - rect.top) * scaleY)),
  };
}

function redrawCanvas() {
  if (!state.image) return;
  drawCtx.clearRect(0, 0, drawCanvas.width, drawCanvas.height);
  drawCtx.drawImage(state.image, 0, 0, drawCanvas.width, drawCanvas.height);

  if (state.polygonOrig.length > 0) {
    drawCtx.save();
    drawCtx.lineWidth = Math.max(2.5, drawCanvas.width * 0.0032);
    drawCtx.lineJoin = 'round';
    drawCtx.lineCap = 'round';
    drawCtx.strokeStyle = state.loopClosed ? '#38bdf8' : '#facc15';
    drawCtx.fillStyle = 'rgba(56, 189, 248, 0.14)';

    drawCtx.beginPath();
    drawCtx.moveTo(state.polygonOrig[0].x, state.polygonOrig[0].y);
    for (let i = 1; i < state.polygonOrig.length; i++) {
      drawCtx.lineTo(state.polygonOrig[i].x, state.polygonOrig[i].y);
    }
    if (state.loopClosed) {
      drawCtx.closePath();
      drawCtx.fill();
    }
    drawCtx.stroke();
    drawCtx.restore();
  }

  if (showPromptsChk.checked && state.lastPromptsDebug && state.preprocessed) {
    const dbg = state.lastPromptsDebug;
    const minPt = from1024({ x: dbg.box.minX, y: dbg.box.minY });
    const maxPt = from1024({ x: dbg.box.maxX, y: dbg.box.maxY });
    const r = Math.max(4, drawCanvas.width * 0.0055);

    drawCtx.save();
    drawCtx.strokeStyle = 'rgba(250, 204, 21, 0.85)';
    drawCtx.setLineDash([6, 4]);
    drawCtx.lineWidth = Math.max(1.5, drawCanvas.width * 0.002);
    drawCtx.strokeRect(minPt.x, minPt.y, maxPt.x - minPt.x, maxPt.y - minPt.y);
    drawCtx.setLineDash([]);

    for (const p of dbg.positivePoints) {
      const q = from1024(p);
      drawCtx.fillStyle = '#22c55e';
      drawCtx.beginPath();
      drawCtx.arc(q.x, q.y, r, 0, Math.PI * 2);
      drawCtx.fill();
    }
    for (const p of dbg.negativePoints) {
      const q = from1024(p);
      drawCtx.fillStyle = '#ef4444';
      drawCtx.beginPath();
      drawCtx.arc(q.x, q.y, r, 0, Math.PI * 2);
      drawCtx.fill();
    }
    drawCtx.restore();
  }

  // User refinement points
  for (const p of state.extraPointsOrig) {
    const r = Math.max(5.5, drawCanvas.width * 0.007);
    drawCtx.save();
    drawCtx.fillStyle = p.label === 1 ? '#10b981' : '#f43f5e';
    drawCtx.strokeStyle = '#ffffff';
    drawCtx.lineWidth = 2;
    drawCtx.beginPath();
    drawCtx.arc(p.x, p.y, r, 0, Math.PI * 2);
    drawCtx.fill();
    drawCtx.stroke();
    drawCtx.restore();
  }
}

async function ensureModelLoaded() {
  const meta = getActiveModelMeta();
  const key = `${meta.id}:${state.preferredBackend}`;
  if (state.loadedSession && state.loadedSession._key === key) {
    return state.loadedSession;
  }

  setStatus(`Loading ${meta.name}…`, 'busy');
  const loaded = await runner.loadModel(meta, state.preferredBackend, (msg) => setStatus(msg, 'busy'));
  loaded._key = key;
  state.loadedSession = loaded;

  metricSize.textContent = `${(loaded.bundleBytes / (1024 * 1024)).toFixed(1)} MB`;
  metricBackend.textContent = loaded.backend.toUpperCase();
  ioInspect.textContent = [
    `Model: ${meta.name} (${meta.variant})`,
    `Encoder inputs : ${loaded.encoderInputs.join(', ')}`,
    `Encoder outputs: ${loaded.encoderOutputs.join(', ')}`,
    `Decoder inputs : ${loaded.decoderInputs.join(', ')}`,
    `Decoder outputs: ${loaded.decoderOutputs.join(', ')}`,
  ].join('\n');

  return loaded;
}

async function ensureEncodedForActiveModel() {
  if (!state.preprocessed) return null;
  const loaded = await ensureModelLoaded();
  const encKey = `${loaded._key}:${state.preprocessed.origW}x${state.preprocessed.origH}:${state.image.src.slice(0, 64)}`;

  if (state.encoderResult && state.encoderResult.encKey === encKey) {
    return state.encoderResult;
  }

  if (state.encoderPromise && state.encoderPromise.encKey === encKey) {
    return state.encoderPromise.promise;
  }

  setStatus(`Encoding image (${loaded.modelMeta.name})…`, 'busy');
  const promise = (async () => {
    const res = await runner.runEncoder(loaded, state.preprocessed);
    const result = { encKey, ...res };
    state.encoderResult = result;
    metricEncoder.textContent = `${res.encoderMs.toFixed(1)} ms`;
    setStatus('Embedding ready — draw loop or click Create Cutout');
    return result;
  })();

  state.encoderPromise = { encKey, promise };
  try {
    return await promise;
  } finally {
    if (state.encoderPromise?.encKey === encKey) {
      state.encoderPromise = null;
    }
  }
}

function applyPostProcessingAndRender() {
  if (!state.upsampledLogits || !state.origImageData) return;

  const t0 = performance.now();
  const { width, height } = state.origImageData;
  const softAlpha = logitsToSoftAlpha(state.upsampledLogits, state.threshold);
  const feathered = gaussianFeatherAlpha(softAlpha, width, height, state.featherPx);
  const outImageData = renderCutoutImageData(state.origImageData, feathered, state.previewMode, 6);
  const postMs = performance.now() - t0;

  previewCanvas.width = width;
  previewCanvas.height = height;
  previewCtx.putImageData(outImageData, 0, 0);
  previewPlaceholder.classList.add('hidden');

  previewBox.classList.toggle('checkerboard', state.previewMode !== 'overlay');
  state.lastCutoutImageData = outImageData;
  metricDecoder.textContent = `${(state.decoderMs + postMs).toFixed(1)} ms`;
  updateButtons();
}

async function runCutoutSegmentation() {
  if (!state.image || !state.loopClosed || state.polygonOrig.length < 3) return;

  try {
    const loaded = await ensureModelLoaded();
    const enc = await ensureEncodedForActiveModel();
    setStatus(`Running ${loaded.modelMeta.name} decoder…`, 'busy');

    const poly1024 = state.polygonOrig.map(to1024);
    const extra1024 = state.extraPointsOrig.map((p) => ({ ...to1024(p), label: p.label }));
    const prompts = buildSamPrompts(poly1024, extra1024);
    state.lastPromptsDebug = prompts.debug;
    redrawCanvas();

    const dec = await runner.runDecoder(
      loaded,
      enc.outputs,
      prompts.coords,
      prompts.labels,
      prompts.numPoints
    );

    const tPost0 = performance.now();
    state.upsampledLogits = upsampleLogitsBilinear(
      dec.logits,
      dec.maskW,
      dec.maskH,
      state.preprocessed.origW,
      state.preprocessed.origH,
      state.preprocessed.scaledW,
      state.preprocessed.scaledH
    );
    state.decoderMs = dec.decoderMs;
    applyPostProcessingAndRender();
    const totalPostMs = performance.now() - tPost0;
    metricDecoder.textContent = `${(dec.decoderMs + totalPostMs).toFixed(1)} ms`;
    setStatus(`Cutout ready (${loaded.modelMeta.name})`);
  } catch (err) {
    console.error(err);
    setStatus(err.message || 'Segmentation failed', 'error');
  }
}

function loadImageSource(src) {
  const img = new Image();
  img.onload = () => {
    state.image = img;
    state.polygonOrig = [];
    state.extraPointsOrig = [];
    state.loopClosed = false;
    state.drawMode = 'loop';
    state.lastPromptsDebug = null;
    state.upsampledLogits = null;
    state.lastCutoutImageData = null;
    state.encoderResult = null;
    state.encoderPromise = null;

    const w = img.naturalWidth || img.width;
    const h = img.naturalHeight || img.height;
    drawCanvas.width = w;
    drawCanvas.height = h;
    metricRes.textContent = `${w} × ${h}`;

    // Extract original ImageData once for fast real-time slider updates
    const off = document.createElement('canvas');
    off.width = w;
    off.height = h;
    const offCtx = off.getContext('2d', { willReadFrequently: true });
    offCtx.drawImage(img, 0, 0, w, h);
    state.origImageData = offCtx.getImageData(0, 0, w, h);
    state.preprocessed = preprocessImage1024(img);

    emptyPrompt.classList.add('hidden');
    previewPlaceholder.classList.remove('hidden');
    previewCtx.clearRect(0, 0, previewCanvas.width, previewCanvas.height);

    redrawCanvas();
    updateButtons();
    showOneTimeHint();

    // Start running the active model's Image Encoder immediately
    ensureEncodedForActiveModel().catch((err) => {
      console.error(err);
      setStatus(err.message || 'Encoder failed', 'error');
    });
  };
  img.src = src;
}

// PointerEvents unified drawing (mouse + touch)
drawCanvas.addEventListener('pointerdown', (evt) => {
  if (!state.image) return;
  evt.preventDefault();
  const pt = getCanvasPoint(evt);

  if (state.drawMode === 'plus' || state.drawMode === 'minus') {
    state.extraPointsOrig.push({
      x: pt.x,
      y: pt.y,
      label: state.drawMode === 'plus' ? 1 : 0,
    });
    redrawCanvas();
    runCutoutSegmentation();
    return;
  }

  drawCanvas.setPointerCapture(evt.pointerId);
  state.activePointerId = evt.pointerId;
  state.isDrawing = true;
  state.loopClosed = false;
  state.polygonOrig = [pt];
  state.extraPointsOrig = [];
  state.lastPromptsDebug = null;
  redrawCanvas();
  updateButtons();
});

drawCanvas.addEventListener('pointermove', (evt) => {
  if (!state.isDrawing || evt.pointerId !== state.activePointerId) return;
  evt.preventDefault();
  const pt = getCanvasPoint(evt);
  const last = state.polygonOrig[state.polygonOrig.length - 1];
  if (!last || Math.hypot(pt.x - last.x, pt.y - last.y) >= 4) {
    state.polygonOrig.push(pt);
    redrawCanvas();
  }
});

function finishStroke(evt) {
  if (!state.isDrawing || evt.pointerId !== state.activePointerId) return;
  state.isDrawing = false;
  state.activePointerId = null;
  if (drawCanvas.hasPointerCapture(evt.pointerId)) {
    drawCanvas.releasePointerCapture(evt.pointerId);
  }

  if (state.polygonOrig.length >= 3) {
    state.loopClosed = true;
  } else {
    state.polygonOrig = [];
    state.loopClosed = false;
  }
  redrawCanvas();
  updateButtons();
}

drawCanvas.addEventListener('pointerup', finishStroke);
drawCanvas.addEventListener('pointercancel', finishStroke);

// File upload & Drag-and-drop
fileInput.addEventListener('change', (evt) => {
  const file = evt.target.files?.[0];
  if (!file) return;
  const url = URL.createObjectURL(file);
  loadImageSource(url);
});

dropZone.addEventListener('dragover', (evt) => {
  evt.preventDefault();
  dropZone.classList.add('drag-over');
});
dropZone.addEventListener('dragleave', () => {
  dropZone.classList.remove('drag-over');
});
dropZone.addEventListener('drop', (evt) => {
  evt.preventDefault();
  dropZone.classList.remove('drag-over');
  const file = evt.dataTransfer?.files?.[0];
  if (file && /^image\/(png|jpeg|webp)/.test(file.type)) {
    loadImageSource(URL.createObjectURL(file));
  }
});

document.querySelectorAll('[data-preset]').forEach((btn) => {
  btn.addEventListener('click', () => {
    loadImageSource(generatePresetDataUrl(btn.dataset.preset));
  });
});

// Toolbar actions
createCutoutBtn.addEventListener('click', () => runCutoutSegmentation());

clearLoopBtn.addEventListener('click', () => {
  state.polygonOrig = [];
  state.extraPointsOrig = [];
  state.loopClosed = false;
  state.drawMode = 'loop';
  state.lastPromptsDebug = null;
  state.upsampledLogits = null;
  state.lastCutoutImageData = null;
  previewPlaceholder.classList.remove('hidden');
  previewCtx.clearRect(0, 0, previewCanvas.width, previewCanvas.height);
  redrawCanvas();
  updateButtons();
});

modeLoopBtn.addEventListener('click', () => {
  state.drawMode = 'loop';
  updateButtons();
});
modePlusBtn.addEventListener('click', () => {
  state.drawMode = 'plus';
  updateButtons();
});
modeMinusBtn.addEventListener('click', () => {
  state.drawMode = 'minus';
  updateButtons();
});
showPromptsChk.addEventListener('change', () => redrawCanvas());

// Preview controls & real-time sliders
document.querySelectorAll('.mode-btn').forEach((btn) => {
  btn.addEventListener('click', () => {
    document.querySelectorAll('.mode-btn').forEach((b) => b.classList.remove('active'));
    btn.classList.add('active');
    state.previewMode = btn.dataset.preview;
    applyPostProcessingAndRender();
  });
});

featherSlider.addEventListener('input', () => {
  state.featherPx = Number(featherSlider.value);
  featherVal.textContent = `${state.featherPx.toFixed(1)} px`;
  applyPostProcessingAndRender();
});

thresholdSlider.addEventListener('input', () => {
  state.threshold = Number(thresholdSlider.value);
  thresholdVal.textContent = state.threshold.toFixed(2);
  applyPostProcessingAndRender();
});

// Model switcher (preserves drawn polygon & refinement points)
document.querySelectorAll('.model-btn').forEach((btn) => {
  btn.addEventListener('click', async () => {
    const nextId = btn.dataset.model;
    if (nextId === state.activeModelId) return;
    document.querySelectorAll('.model-btn').forEach((b) => b.classList.remove('active'));
    btn.classList.add('active');
    state.activeModelId = nextId;
    state.encoderResult = null;
    state.encoderPromise = null;

    try {
      await ensureModelLoaded();
      if (state.image) {
        await ensureEncodedForActiveModel();
        if (state.loopClosed && state.polygonOrig.length >= 3) {
          await runCutoutSegmentation();
        }
      } else {
        setStatus(`Ready (${getActiveModelMeta().name})`);
      }
    } catch (err) {
      console.error(err);
      setStatus(err.message || 'Model switch failed', 'error');
    }
  });
});

backendSelect.addEventListener('change', async () => {
  state.preferredBackend = backendSelect.value;
  state.loadedSession = null;
  state.encoderResult = null;
  state.encoderPromise = null;
  try {
    await ensureModelLoaded();
    if (state.image) {
      await ensureEncodedForActiveModel();
      if (state.loopClosed && state.polygonOrig.length >= 3) {
        await runCutoutSegmentation();
      }
    }
  } catch (err) {
    console.error(err);
    setStatus(err.message || 'Backend switch failed', 'error');
  }
});

// Download full-res transparent PNG
downloadBtn.addEventListener('click', () => {
  if (!state.lastCutoutImageData) return;
  const exportCanvas = document.createElement('canvas');
  exportCanvas.width = state.lastCutoutImageData.width;
  exportCanvas.height = state.lastCutoutImageData.height;
  exportCanvas.getContext('2d').putImageData(state.lastCutoutImageData, 0, 0);
  exportCanvas.toBlob((blob) => {
    if (!blob) return;
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `cutout-${state.activeModelId}-${state.previewMode}.png`;
    a.click();
    setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  }, 'image/png');
});

async function init() {
  try {
    const res = await fetch('/api/models');
    if (res.ok) {
      state.models = await res.json();
    }
  } catch {
    // Fallback to static manifest
  }

  try {
    await ensureModelLoaded();
    setStatus(`Ready (${getActiveModelMeta().name}) — upload or choose a preset`);
  } catch (err) {
    setStatus(err.message, 'error');
  }
}

init();
