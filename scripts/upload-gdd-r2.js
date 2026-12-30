#!/usr/bin/env node

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');
const RELEASE_DIR = path.join(ROOT, 'workers', 'gdd', 'dist', 'release');
const BUCKET = process.env.GDD_R2_BUCKET || 'flexiyo-media';
const PREFIX = 'gdd';

if (!fs.existsSync(RELEASE_DIR)) {
  console.error(`Missing ${RELEASE_DIR}. Run bun run build:android first.`);
  process.exit(1);
}

const files = fs
  .readdirSync(RELEASE_DIR)
  .filter((f) => f === 'manifest.json' || f.endsWith('.zip'))
  .sort();

if (!files.includes('manifest.json')) {
  console.error(`manifest.json not found in ${RELEASE_DIR}.`);
  process.exit(1);
}

for (const file of files) {
  const localPath = path.join(RELEASE_DIR, file);
  const key = `${BUCKET}/${PREFIX}/${file}`;
  const contentType = file.endsWith('.json')
    ? 'application/json'
    : 'application/zip';
  console.log(`Uploading ${file} -> r2://${key}`);
  const res = spawnSync(
    'bunx',
    [
      'wrangler',
      'r2',
      'object',
      'put',
      key,
      '--file',
      localPath,
      '--content-type',
      contentType,
      '--remote',
    ],
    { cwd: ROOT, stdio: 'inherit' },
  );
  if (res.status !== 0) {
    process.exit(res.status ?? 1);
  }
}

console.log('GDD R2 upload complete.');
