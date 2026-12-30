#!/usr/bin/env node

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

const ROOT = path.resolve(__dirname, '..');
const ANDROID_DIR = path.join(ROOT, 'android');
const BUNDLETOOL_VERSION = process.env.BUNDLETOOL_VERSION || '1.18.3';
const BUNDLETOOL_DIR = path.join(ROOT, 'tools');
const BUNDLETOOL_JAR =
  process.env.BUNDLETOOL_JAR ||
  path.join(BUNDLETOOL_DIR, `bundletool-all-${BUNDLETOOL_VERSION}.jar`);

const ABIS = (process.env.GDD_ABIS || 'arm64-v8a,armeabi-v7a,x86_64')
  .split(',')
  .map((x) => x.trim())
  .filter(Boolean);

const FEATURES = ['ai_pack'];
const VARIANT = (process.env.GDD_VARIANT || 'release').trim();
const SCREEN_DENSITY = Number(process.env.GDD_SCREEN_DENSITY || 420);
const SDK_VERSION = Number(process.env.GDD_SDK_VERSION || 35);
const LOCALES = (process.env.GDD_LOCALES || 'en-US')
  .split(',')
  .map((x) => x.trim())
  .filter(Boolean);

const GDD_OUT_DIR = path.join(ROOT, 'workers', 'gdd', 'dist', VARIANT);
const ANDROID_OUT_DIR = path.join(ROOT, 'dist', 'android');

function fail(msg) {
  console.error(`GDD build error: ${msg}`);
  process.exit(1);
}

function run(cmd, args, opts = {}) {
  const res = spawnSync(cmd, args, {
    cwd: ROOT,
    stdio: opts.capture ? 'pipe' : 'inherit',
    encoding: 'utf8',
  });
  if (res.error) fail(`${cmd}: ${res.error.message}`);
  if (res.status !== 0) {
    if (opts.capture && res.stderr) console.error(res.stderr);
    fail(`${cmd} exited with status ${res.status}`);
  }
  return opts.capture ? (res.stdout || '').trim() : '';
}

function readProps(file) {
  if (!fs.existsSync(file)) return {};
  const result = {};
  for (const rawLine of fs.readFileSync(file, 'utf8').split(/\r?\n/)) {
    const line = rawLine.trim();
    if (!line || line.startsWith('#') || line.startsWith('!')) continue;
    const idx = line.search(/[=:]/);
    if (idx === -1) continue;
    result[line.slice(0, idx).trim()] = line.slice(idx + 1).trim();
  }
  return result;
}

function ensureBundletool() {
  if (fs.existsSync(BUNDLETOOL_JAR)) return;
  fs.mkdirSync(BUNDLETOOL_DIR, { recursive: true });
  const url = `https://github.com/google/bundletool/releases/download/${BUNDLETOOL_VERSION}/bundletool-all-${BUNDLETOOL_VERSION}.jar`;
  console.log(`Downloading bundletool ${BUNDLETOOL_VERSION}...`);
  run('curl', ['-fL', url, '-o', BUNDLETOOL_JAR]);
}

function bundletool(args, capture = false) {
  return run('java', ['-jar', BUNDLETOOL_JAR, ...args], { capture });
}

function findAab() {
  const root = path.join(ROOT, 'build', 'app', 'outputs', 'bundle');
  const candidates = [
    path.join(root, 'productionSideloadRelease', 'app-production-sideload-release.aab'),
    path.join(root, 'productionSideload', 'release', 'app-production-sideload-release.aab'),
    path.join(root, 'productionRelease', 'app-production-release.aab'),
    path.join(root, 'production', 'release', 'app-production-release.aab'),
    path.join(root, 'release', 'app-release.aab'),
  ];
  for (const c of candidates) {
    if (fs.existsSync(c)) return c;
  }
  fail(`Could not find release AAB under ${root}`);
}

function readSigningConfig() {
  const propsPath = path.join(ANDROID_DIR, 'key.properties');
  if (!fs.existsSync(propsPath)) fail('Missing android/key.properties');
  const props = readProps(propsPath);
  const storeFile = path.resolve(path.join(ANDROID_DIR, 'app'), props.storeFile || '');
  if (!fs.existsSync(storeFile)) {
    const alt = path.resolve(ANDROID_DIR, props.storeFile || '');
    if (!fs.existsSync(alt)) fail(`Keystore not found: ${props.storeFile}`);
    return {
      ks: alt,
      ksPass: props.storePassword,
      ksKeyAlias: props.keyAlias,
      keyPass: props.keyPassword,
    };
  }
  return {
    ks: storeFile,
    ksPass: props.storePassword,
    ksKeyAlias: props.keyAlias,
    keyPass: props.keyPassword,
  };
}

function readCertSha1(signing) {
  const out = run(
    'keytool',
    [
      '-list',
      '-v',
      '-keystore',
      signing.ks,
      '-alias',
      signing.ksKeyAlias,
      '-storepass',
      signing.ksPass,
    ],
    { capture: true },
  );
  const match = out.match(/SHA1:\s*([0-9A-Fa-f:]+)/);
  return match ? match[1].replaceAll(':', '').toUpperCase() : null;
}

function findBuildTool(name) {
  const sdkRoot =
    process.env.ANDROID_HOME ||
    process.env.ANDROID_SDK_ROOT ||
    path.join(os.homedir(), 'Library', 'Android', 'sdk');
  const buildToolsDir = path.join(sdkRoot, 'build-tools');
  if (fs.existsSync(buildToolsDir)) {
    const versions = fs.readdirSync(buildToolsDir).sort();
    for (let i = versions.length - 1; i >= 0; i--) {
      const candidate = path.join(buildToolsDir, versions[i], name);
      if (fs.existsSync(candidate)) return candidate;
    }
  }
  return name;
}

function buildSingleAbiApk({ universalApk, targetAbi, allAbis, outApk, signing, tmpDir }) {
  const stripped = path.join(tmpDir, `stripped-${targetAbi}.apk`);
  const aligned = path.join(tmpDir, `aligned-${targetAbi}.apk`);
  fs.copyFileSync(universalApk, stripped);

  const removeGlobs = ['META-INF/*.SF', 'META-INF/*.RSA', 'META-INF/*.DSA', 'META-INF/MANIFEST.MF'];
  for (const abi of allAbis) {
    if (abi !== targetAbi) removeGlobs.push(`lib/${abi}/*`);
  }
  spawnSync('zip', ['-q', '-d', stripped, ...removeGlobs], { cwd: ROOT });

  const zipalign = findBuildTool('zipalign');
  const apksigner = findBuildTool('apksigner');
  run(zipalign, ['-p', '-f', '4', stripped, aligned]);
  run(apksigner, [
    'sign',
    '--ks',
    signing.ks,
    '--ks-pass',
    `pass:${signing.ksPass}`,
    '--ks-key-alias',
    signing.ksKeyAlias,
    '--key-pass',
    `pass:${signing.keyPass}`,
    '--out',
    outApk,
    aligned,
  ]);
}

function main() {
  ensureBundletool();
  const aabPath = findAab();
  const signing = readSigningConfig();

  const applicationId = bundletool(
    ['dump', 'manifest', `--bundle=${aabPath}`, '--xpath=/manifest/@package'],
    true,
  );
  const versionCode = Number(
    bundletool(
      ['dump', 'manifest', `--bundle=${aabPath}`, '--xpath=/manifest/@android:versionCode'],
      true,
    ),
  );
  const versionName = bundletool(
    ['dump', 'manifest', `--bundle=${aabPath}`, '--xpath=/manifest/@android:versionName'],
    true,
  );
  const signature = readCertSha1(signing);

  const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), 'flexiyo-gdd-'));
  try {
    const apksPath = path.join(tmpDir, 'splits.apks');
    bundletool([
      'build-apks',
      `--bundle=${aabPath}`,
      `--output=${apksPath}`,
      `--ks=${signing.ks}`,
      `--ks-pass=pass:${signing.ksPass}`,
      `--ks-key-alias=${signing.ksKeyAlias}`,
      `--key-pass=pass:${signing.keyPass}`,
      '--overwrite',
    ]);

    const universalApksPath = path.join(tmpDir, 'universal.apks');
    bundletool([
      'build-apks',
      `--bundle=${aabPath}`,
      `--output=${universalApksPath}`,
      '--mode=universal',
      `--ks=${signing.ks}`,
      `--ks-pass=pass:${signing.ksPass}`,
      `--ks-key-alias=${signing.ksKeyAlias}`,
      `--key-pass=pass:${signing.keyPass}`,
      '--overwrite',
    ]);

    fs.rmSync(GDD_OUT_DIR, { recursive: true, force: true });
    fs.mkdirSync(GDD_OUT_DIR, { recursive: true });
    fs.rmSync(ANDROID_OUT_DIR, { recursive: true, force: true });
    fs.mkdirSync(ANDROID_OUT_DIR, { recursive: true });

    const assets = [];
    for (const abi of ABIS) {
      const specPath = path.join(tmpDir, `device-${abi}.json`);
      fs.writeFileSync(
        specPath,
        JSON.stringify(
          {
            supportedAbis: [abi],
            supportedLocales: LOCALES,
            screenDensity: SCREEN_DENSITY,
            sdkVersion: SDK_VERSION,
          },
          null,
          2,
        ),
      );

      const featureDir = path.join(tmpDir, `feature-${abi}`);
      fs.mkdirSync(featureDir, { recursive: true });
      bundletool([
        'extract-apks',
        `--apks=${apksPath}`,
        `--device-spec=${specPath}`,
        `--output-dir=${featureDir}`,
        `--modules=${FEATURES.join(',')}`,
      ]);

      const zipName = `ai_pack-${abi}.zip`;
      const zipPath = path.join(GDD_OUT_DIR, zipName);
      const apkFiles = fs
        .readdirSync(featureDir)
        .filter((f) => f.endsWith('.apk'))
        .sort();
      if (!apkFiles.length) {
        fail(`No ai_pack split APKs extracted for ${abi}`);
      }
      run('zip', ['-j', '-q', zipPath, ...apkFiles.map((f) => path.join(featureDir, f))]);
      assets.push({ abi, features: FEATURES, file: zipName });
    }

    const manifest = {
      applicationId,
      versionCode,
      versionName,
      variant: VARIANT,
      ...(signature ? { signature } : {}),
      features: FEATURES,
      abis: ABIS,
      assets,
    };
    fs.writeFileSync(
      path.join(GDD_OUT_DIR, 'manifest.json'),
      JSON.stringify(manifest, null, 2) + '\n',
    );

    const universalDir = path.join(tmpDir, 'universal');
    fs.mkdirSync(universalDir, { recursive: true });
    run('unzip', ['-q', universalApksPath, '-d', universalDir]);
    const universalApk = path.join(universalDir, 'universal.apk');
    if (!fs.existsSync(universalApk)) fail('universal.apk missing from bundletool output');

    const archived = [];
    for (const abi of ABIS) {
      const targetName = `Flexiyo-${versionName}-${abi}-RELEASE.apk`;
      const dest = path.join(ANDROID_OUT_DIR, targetName);
      buildSingleAbiApk({
        universalApk,
        targetAbi: abi,
        allAbis: ABIS,
        outApk: dest,
        signing,
        tmpDir,
      });
      archived.push(path.relative(ROOT, dest));
    }

    console.log('\nRelease APKs:');
    for (const p of archived) console.log(p);
    console.log(`\nGDD artifacts written to ${path.relative(ROOT, GDD_OUT_DIR)}:`);
    for (const a of assets) console.log(`  ${a.file}`);
    console.log('  manifest.json');
  } finally {
    fs.rmSync(tmpDir, { recursive: true, force: true });
  }
}

main();
