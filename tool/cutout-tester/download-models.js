import { execFileSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { MODEL_MANIFEST } from './models-manifest.js';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const MODELS_DIR = path.join(__dirname, 'models');
const force = process.argv.includes('--force');

async function downloadFile(url, destPath, label) {
  if (!force && fs.existsSync(destPath)) {
    const stat = fs.statSync(destPath);
    if (stat.size > 0) {
      const mb = (stat.size / (1024 * 1024)).toFixed(1);
      console.log(`  [skip] ${label} (${mb} MB already exists)`);
      return;
    }
  }

  console.log(`  [get]  ${label} <- ${url}`);
  const tmpPath = `${destPath}.tmp`;

  try {
    execFileSync('curl', ['-fL', '--retry', '3', '--progress-bar', '-o', tmpPath, url], {
      stdio: 'inherit',
    });
    fs.renameSync(tmpPath, destPath);
    const finalMb = (fs.statSync(destPath).size / (1024 * 1024)).toFixed(1);
    console.log(`  [done] ${label} (${finalMb} MB)`);
    return;
  } catch (err) {
    if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
    console.warn(`  [warn] curl failed (${err.message}), trying fetch...`);
  }

  for (let attempt = 1; attempt <= 2; attempt++) {
    let writer = null;
    try {
      const res = await fetch(url, { redirect: 'follow' });
      if (!res.ok) {
        throw new Error(`HTTP ${res.status} ${res.statusText} for ${url}`);
      }

      const totalBytes = Number(res.headers.get('content-length') || 0);
      writer = fs.createWriteStream(tmpPath);
      const reader = res.body.getReader();
      let downloaded = 0;
      let lastLog = 0;

      while (true) {
        const { done, value } = await reader.read();
        if (done) break;
        writer.write(value);
        downloaded += value.byteLength;
        const now = Date.now();
        if (now - lastLog > 500) {
          const mb = (downloaded / (1024 * 1024)).toFixed(1);
          const pct = totalBytes ? ` (${Math.round((downloaded / totalBytes) * 100)}%)` : '';
          process.stdout.write(`\r         ${mb} MB${pct}   `);
          lastLog = now;
        }
      }
      await new Promise((resolve, reject) => {
        writer.end((err) => (err ? reject(err) : resolve()));
      });
      fs.renameSync(tmpPath, destPath);
      const finalMb = (downloaded / (1024 * 1024)).toFixed(1);
      process.stdout.write(`\r  [done] ${label} (${finalMb} MB)          \n`);
      return;
    } catch (err) {
      if (writer) writer.destroy();
      if (fs.existsSync(tmpPath)) fs.unlinkSync(tmpPath);
      if (attempt < 2) {
        console.warn(`\n  [retry ${attempt}/2] ${label}: ${err.message}`);
        await new Promise((r) => setTimeout(r, 1000 * attempt));
        continue;
      }
      throw err;
    }
  }
}

async function main() {
  fs.mkdirSync(MODELS_DIR, { recursive: true });
  console.log(`Downloading ONNX models into ${MODELS_DIR}\n`);

  for (const model of MODEL_MANIFEST) {
    console.log(`${model.name} (${model.variant}, ~${model.approxMb} MB):`);
    await downloadFile(
      model.encoder.url,
      path.join(MODELS_DIR, model.encoder.filename),
      model.encoder.filename
    );
    await downloadFile(
      model.decoder.url,
      path.join(MODELS_DIR, model.decoder.filename),
      model.decoder.filename
    );
    console.log('');
  }

  console.log('All models ready.');
}

main().catch((err) => {
  console.error('\nDownload failed:', err.message);
  process.exit(1);
});
