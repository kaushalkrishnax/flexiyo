#!/usr/bin/env node

// Builds release artifacts for a target platform and archives them to dist/.
//
//   node scripts/build-release.js --platform android        # prod per-ABI APKs
//   node scripts/build-release.js --platform android --dev  # dev (.dev) release APK
//   node scripts/build-release.js --platform aab            # universal Android App Bundle
//   node scripts/build-release.js --platform play           # production Play Store AAB
//   node scripts/build-release.js --platform ios            # unsigned iOS .app
//   node scripts/build-release.js --platform app            # signed iOS IPA
//   node scripts/build-release.js --platform macos          # universal macOS .app (arm64 + x86_64)

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');

const platformArg = process.argv[2];
const platform = process.argv[3];
const rawExtraArgs = process.argv.slice(4);
const isDev = rawExtraArgs.includes('--dev');
const extraFlutterArgs = rawExtraArgs.filter((arg) => arg !== '--dev');
const supported = new Set(['android', 'aab', 'play', 'ios', 'app', 'macos']);

if (platformArg !== '--platform' || !supported.has(platform)) {
  console.error(
    'Usage: node scripts/build-release.js --platform <android|aab|play|ios|app|macos>',
  );
  process.exit(1);
}

const flutter = process.platform === 'win32' ? 'flutter.bat' : 'flutter';

function runCommand(cmd, args, { shell = process.platform === 'win32' } = {}) {
  const result = spawnSync(cmd, args, {
    cwd: ROOT,
    env: process.env,
    stdio: 'inherit',
    shell,
  });

  if (result.error) {
    console.error(`Failed to start ${cmd}: ${result.error.message}`);
    process.exit(1);
  }
  if (result.status !== 0) {
    console.error(`Release build failed for ${platform}.`);
    process.exit(result.status ?? 1);
  }
}

function runFlutter(args) {
  runCommand(flutter, args);
}

function getCurrentVersion() {
  const pubspecPath = path.join(ROOT, 'pubspec.yaml');
  const pubspec = fs.readFileSync(pubspecPath, 'utf8');
  const match = pubspec.match(/^version:\s*(.+)$/m);
  if (!match) throw new Error('Could not find version in pubspec.yaml');
  return match[1].trim().split('+')[0];
}

function hasDefine(args, key) {
  return args.some((arg) => arg.startsWith(`--dart-define=${key}=`));
}

function dartDefines(version) {
  const defines = [`--dart-define=APP_VERSION=${version}`, ...extraFlutterArgs];
  if (!hasDefine(extraFlutterArgs, 'APP_ENV')) {
    defines.push(`--dart-define=APP_ENV=${isDev ? 'dev' : 'prod'}`);
  }
  if (!hasDefine(extraFlutterArgs, 'API_BASE_URL')) {
    defines.push(
      `--dart-define=API_BASE_URL=${isDev ? 'https://api-dev.flexiyo.kkrx.dev' : 'https://api.flexiyo.kkrx.dev'}`,
    );
  }
  if (!hasDefine(extraFlutterArgs, 'APP_BASE_URL')) {
    defines.push(
      `--dart-define=APP_BASE_URL=${isDev ? 'https://main.flexiyo.pages.dev' : 'https://flexiyo.kkrx.dev'}`,
    );
  }
  if (process.env.KLIPY_API_KEY) {
    defines.push(`--dart-define=KLIPY_API_KEY=${process.env.KLIPY_API_KEY}`);
  }
  return defines;
}

const version = getCurrentVersion();

if (platform === 'android' && isDev) {
  const outputDir = path.join(ROOT, 'dist', 'android');
  const apkOutputRoot = path.join(ROOT, 'build', 'app', 'outputs', 'flutter-apk');
  const sourceCandidates = [
    path.join(apkOutputRoot, 'app-developmentsideload-release.apk'),
    path.join(apkOutputRoot, `Flexiyo-${version}-DEV-RELEASE.apk`),
  ];

  fs.rmSync(apkOutputRoot, { recursive: true, force: true });

  runFlutter([
    'build',
    'apk',
    '--release',
    '--flavor',
    'developmentSideload',
    '--obfuscate',
    '--split-debug-info=dist/symbols/android-dev',
    ...dartDefines(version),
  ]);

  const sourceApk =
    sourceCandidates.find((candidate) => fs.existsSync(candidate)) ||
    (fs.existsSync(apkOutputRoot)
      ? fs
          .readdirSync(apkOutputRoot)
          .filter((name) => name.endsWith('.apk') && !name.includes('androidTest'))
          .map((name) => path.join(apkOutputRoot, name))[0]
      : undefined);

  if (!sourceApk) {
    console.error(`Expected dev APK not found in ${apkOutputRoot}`);
    process.exit(1);
  }

  fs.mkdirSync(outputDir, { recursive: true });
  const targetApk = path.join(outputDir, `Flexiyo-${version}-DEV-RELEASE.apk`);
  fs.copyFileSync(sourceApk, targetApk);
  console.log(`\nDev Release APK:\n${path.relative(ROOT, targetApk)}`);
} else if (platform === 'android') {
  const bundleOutputRoot = path.join(ROOT, 'build', 'app', 'outputs', 'bundle');
  fs.rmSync(bundleOutputRoot, { recursive: true, force: true });

  runFlutter([
    'build',
    'appbundle',
    '--release',
    '--flavor',
    'productionSideload',
    '--obfuscate',
    '--split-debug-info=dist/symbols/android',
    ...dartDefines(version),
  ]);

  runCommand(process.execPath, [path.join(ROOT, 'scripts', 'build-gdd-artifacts.js')]);
} else if (platform === 'aab') {
  const outputDir = path.join(ROOT, 'dist', 'android');
  const bundleOutputRoot = path.join(ROOT, 'build', 'app', 'outputs', 'bundle');
  const sourceCandidates = [
    path.join(bundleOutputRoot, 'productionPlayRelease', 'app-production-play-release.aab'),
    path.join(bundleOutputRoot, 'productionPlay', 'release', 'app-production-play-release.aab'),
    path.join(bundleOutputRoot, 'productionRelease', 'app-production-release.aab'),
    path.join(bundleOutputRoot, 'production', 'release', 'app-production-release.aab'),
    path.join(bundleOutputRoot, 'release', 'app-release.aab'),
  ];

  // Same stale-output guard as APKs; flavors write to bundle/productionPlayRelease/.
  fs.rmSync(bundleOutputRoot, { recursive: true, force: true });

  runFlutter([
    'build',
    'appbundle',
    '--release',
    '--flavor',
    'productionPlay',
    ...dartDefines(version),
  ]);

  const sourceAab = sourceCandidates.find((candidate) => fs.existsSync(candidate));
  if (!sourceAab) {
    console.error(`Expected AAB not found; looked in:\n${sourceCandidates.join('\n')}`);
    process.exit(1);
  }

  fs.rmSync(outputDir, { recursive: true, force: true });
  fs.mkdirSync(outputDir, { recursive: true });
  const targetAab = path.join(outputDir, `Flexiyo-${version}-universal-RELEASE.aab`);
  fs.copyFileSync(sourceAab, targetAab);
  console.log(`\nRelease AAB:\n${path.relative(ROOT, targetAab)}`);
} else if (platform === 'play') {
  const outputDir = path.join(ROOT, 'dist', 'android');
  const bundleOutputRoot = path.join(ROOT, 'build', 'app', 'outputs', 'bundle');
  const sourceCandidates = [
    path.join(bundleOutputRoot, 'productionPlayRelease', 'app-production-play-release.aab'),
    path.join(bundleOutputRoot, 'productionPlay', 'release', 'app-production-play-release.aab'),
    path.join(bundleOutputRoot, 'productionRelease', 'app-production-release.aab'),
    path.join(bundleOutputRoot, 'production', 'release', 'app-production-release.aab'),
    path.join(bundleOutputRoot, 'release', 'app-release.aab'),
  ];

  fs.rmSync(bundleOutputRoot, { recursive: true, force: true });

  runFlutter([
    'build',
    'appbundle',
    '--release',
    '--flavor',
    'productionPlay',
    '--obfuscate',
    '--split-debug-info=dist/symbols/android',
    ...dartDefines(version),
  ]);

  const sourceAab = sourceCandidates.find((candidate) => fs.existsSync(candidate));
  if (!sourceAab) {
    console.error(`Expected AAB not found; looked in:\n${sourceCandidates.join('\n')}`);
    process.exit(1);
  }

  fs.mkdirSync(outputDir, { recursive: true });
  const targetAab = path.join(outputDir, `Flexiyo-${version}-prod.aab`);
  fs.copyFileSync(sourceAab, targetAab);
  console.log(`\nPlay Store AAB:\n${path.relative(ROOT, targetAab)}`);
} else if (platform === 'ios') {
  const outputDir = path.join(ROOT, 'dist', 'ios');
  const deviceApp = path.join(ROOT, 'build', 'ios', 'iphoneos', 'Runner.app');

  runFlutter(['build', 'ios', '--release', '--no-codesign', ...dartDefines(version)]);

  if (!fs.existsSync(deviceApp)) {
    console.error(`Expected iOS app bundle not found: ${deviceApp}`);
    process.exit(1);
  }

  fs.rmSync(outputDir, { recursive: true, force: true });
  fs.mkdirSync(outputDir, { recursive: true });
  const targetApp = path.join(outputDir, `Flexiyo-${version}-arm64-RELEASE.app`);
  fs.cpSync(deviceApp, targetApp, { recursive: true });
  console.log(`\nRelease iOS app:\n${path.relative(ROOT, targetApp)}`);
} else if (platform === 'app') {
  const outputDir = path.join(ROOT, 'dist', 'ios');
  const ipaOutputDir = path.join(ROOT, 'build', 'ios', 'ipa');

  runFlutter(['build', 'ipa', '--release', ...dartDefines(version)]);

  if (!fs.existsSync(ipaOutputDir)) {
    console.error(`Expected IPA output directory is missing: ${ipaOutputDir}`);
    process.exit(1);
  }

  const ipaFiles = fs
    .readdirSync(ipaOutputDir)
    .filter((name) => name.endsWith('.ipa'));
  if (ipaFiles.length === 0) {
    console.error(`No .ipa was generated in ${ipaOutputDir}`);
    process.exit(1);
  }

  fs.rmSync(outputDir, { recursive: true, force: true });
  fs.mkdirSync(outputDir, { recursive: true });
  for (const ipaFile of ipaFiles) {
    const targetIpa = path.join(outputDir, ipaFile);
    fs.copyFileSync(path.join(ipaOutputDir, ipaFile), targetIpa);
    console.log(path.relative(ROOT, targetIpa));
  }
} else if (platform === 'macos') {
  if (process.platform !== 'darwin') {
    console.error('macOS universal builds must run on macOS.');
    process.exit(1);
  }

  runFlutter(['build', 'macos', '--release', '--config-only', ...dartDefines(version)]);

  const buildDirectory = path.join(ROOT, 'build', 'macos');
  runCommand(
    'xcodebuild',
    [
      '-workspace',
      'macos/Runner.xcworkspace',
      '-scheme',
      'Runner',
      '-configuration',
      'Release',
      '-derivedDataPath',
      buildDirectory,
      '-destination',
      'platform=macOS',
      'ARCHS=arm64 x86_64',
      'ONLY_ACTIVE_ARCH=NO',
      `OBJROOT=${path.join(buildDirectory, 'Build', 'Intermediates.noindex')}`,
      `SYMROOT=${path.join(buildDirectory, 'Build', 'Products')}`,
      'COMPILER_INDEX_STORE_ENABLE=NO',
    ],
    { shell: false },
  );

  const productsDir = path.join(buildDirectory, 'Build', 'Products', 'Release');
  const appName = fs.existsSync(productsDir)
    ? fs.readdirSync(productsDir).find((name) => name.endsWith('.app'))
    : null;
  if (!appName) {
    console.error(`No .app bundle found in ${productsDir}`);
    process.exit(1);
  }

  const builtApp = path.join(productsDir, appName);
  const execName = appName.replace(/\.app$/, '');
  const binaryPath = path.join(builtApp, 'Contents', 'MacOS', execName);
  const lipo = spawnSync('lipo', ['-info', binaryPath], { encoding: 'utf8' });
  const lipoOut = `${lipo.stdout}\n${lipo.stderr}`;
  if (lipo.status !== 0 || !lipoOut.includes('arm64') || !lipoOut.includes('x86_64')) {
    console.error(
      `Expected universal macOS binary (arm64 + x86_64) at ${binaryPath}; lipo reported:\n${lipoOut}`,
    );
    process.exit(1);
  }

  const outputDir = path.join(ROOT, 'dist', 'macos');
  fs.rmSync(outputDir, { recursive: true, force: true });
  fs.mkdirSync(outputDir, { recursive: true });
  const targetApp = path.join(outputDir, `Flexiyo-${version}-universal-RELEASE.app`);
  fs.cpSync(builtApp, targetApp, { recursive: true });
  console.log(`\nRelease macOS universal app:\n${path.relative(ROOT, targetApp)}`);
}
