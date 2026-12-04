import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MODEL_MANIFEST } from './models-manifest.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MODELS_DIR = path.join(__dirname, 'models');
const PORT = Number(process.env.PORT || 4173);

const MIME_TYPES = {
  '.html': 'text/html; charset=utf-8',
  '.js': 'application/javascript; charset=utf-8',
  '.mjs': 'application/javascript; charset=utf-8',
  '.css': 'text/css; charset=utf-8',
  '.json': 'application/json; charset=utf-8',
  '.svg': 'image/svg+xml',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.jpeg': 'image/jpeg',
  '.webp': 'image/webp',
  '.wasm': 'application/wasm',
  '.onnx': 'application/octet-stream',
};

const COOP_COEP_HEADERS = {
  'Cross-Origin-Opener-Policy': 'same-origin',
  'Cross-Origin-Embedder-Policy': 'require-corp',
  'Cross-Origin-Resource-Policy': 'same-origin',
  'Cache-Control': 'no-cache',
};

function getModelStatus() {
  return MODEL_MANIFEST.map((m) => {
    const encPath = path.join(MODELS_DIR, m.encoder.filename);
    const decPath = path.join(MODELS_DIR, m.decoder.filename);
    const encSize = fs.existsSync(encPath) ? fs.statSync(encPath).size : 0;
    const decSize = fs.existsSync(decPath) ? fs.statSync(decPath).size : 0;
    return {
      ...m,
      localReady: encSize > 0 && decSize > 0,
      encoderBytes: encSize,
      decoderBytes: decSize,
      totalBytes: encSize + decSize,
    };
  });
}

function resolveStaticPath(urlPathname) {
  const clean = decodeURIComponent(urlPathname.split('?')[0]);
  const rel = clean === '/' ? 'index.html' : clean.replace(/^\/+/, '');
  const full = path.resolve(__dirname, rel);
  if (!full.startsWith(__dirname + path.sep) && full !== __dirname) {
    return null;
  }
  return full;
}

if (typeof Bun !== 'undefined') {
  Bun.serve({
    port: PORT,
    async fetch(req) {
      const url = new URL(req.url);
      if (url.pathname === '/api/models') {
        return new Response(JSON.stringify(getModelStatus()), {
          headers: {
            'Content-Type': 'application/json; charset=utf-8',
            ...COOP_COEP_HEADERS,
          },
        });
      }

      const filePath = resolveStaticPath(url.pathname);
      if (!filePath || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
        return new Response('Not found', { status: 404, headers: COOP_COEP_HEADERS });
      }

      const ext = path.extname(filePath).toLowerCase();
      const mime = MIME_TYPES[ext] || 'application/octet-stream';
      const file = Bun.file(filePath);
      return new Response(file, {
        headers: {
          'Content-Type': mime,
          'Content-Length': String(file.size),
          ...COOP_COEP_HEADERS,
        },
      });
    },
  });
  console.log(`Cutout tester running at http://localhost:${PORT} (Bun, COOP/COEP enabled)`);
} else {
  const server = http.createServer((req, res) => {
    const url = new URL(req.url, `http://localhost:${PORT}`);
    if (url.pathname === '/api/models') {
      res.writeHead(200, {
        'Content-Type': 'application/json; charset=utf-8',
        ...COOP_COEP_HEADERS,
      });
      res.end(JSON.stringify(getModelStatus()));
      return;
    }

    const filePath = resolveStaticPath(url.pathname);
    if (!filePath || !fs.existsSync(filePath) || fs.statSync(filePath).isDirectory()) {
      res.writeHead(404, COOP_COEP_HEADERS);
      res.end('Not found');
      return;
    }

    const ext = path.extname(filePath).toLowerCase();
    const stat = fs.statSync(filePath);
    res.writeHead(200, {
      'Content-Type': MIME_TYPES[ext] || 'application/octet-stream',
      'Content-Length': String(stat.size),
      ...COOP_COEP_HEADERS,
    });
    fs.createReadStream(filePath).pipe(res);
  });

  server.listen(PORT, () => {
    console.log(`Cutout tester running at http://localhost:${PORT} (Node, COOP/COEP enabled)`);
  });
}
