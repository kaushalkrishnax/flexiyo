#!/usr/bin/env node

// Launches Flutter in debug mode for a target platform.
//
//   node scripts/debug-run.js --platform android  # development flavor (.dev)
//   node scripts/debug-run.js --platform ios
//   node scripts/debug-run.js --platform macos

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '..');

const platformArg = process.argv[2];
const platform = process.argv[3];
const extraFlutterArgs = process.argv.slice(4);
const supported = new Set(['android', 'ios', 'macos']);

if (platformArg !== '--platform' || !supported.has(platform)) {
  console.error('Usage: node scripts/debug-run.js --platform <android|ios|macos>');
  process.exit(1);
}

const flutter = process.platform === 'win32' ? 'flutter.bat' : 'flutter';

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

function dartDefines(version, { defaultDev = false } = {}) {
  const defines = [`--dart-define=APP_VERSION=${version}`, ...extraFlutterArgs];
  if (defaultDev) {
    if (!hasDefine(extraFlutterArgs, 'APP_ENV')) {
      defines.push('--dart-define=APP_ENV=dev');
    }
    if (!hasDefine(extraFlutterArgs, 'API_BASE_URL')) {
      defines.push('--dart-define=API_BASE_URL=https://api-dev.flexiyo.kkrx.dev');
    }
    if (!hasDefine(extraFlutterArgs, 'APP_BASE_URL')) {
      defines.push('--dart-define=APP_BASE_URL=https://main.flexiyo.pages.dev');
    }
  }
  if (process.env.KLIPY_API_KEY) {
    defines.push(`--dart-define=KLIPY_API_KEY=${process.env.KLIPY_API_KEY}`);
  }
  return defines;
}

function resolveDeviceId(platformPrefix) {
  const result = spawnSync(flutter, ['devices', '--machine'], {
    cwd: ROOT,
    env: process.env,
    encoding: 'utf8',
    shell: process.platform === 'win32',
  });

  if (result.status !== 0 || !result.stdout) return null;

  try {
    const devices = JSON.parse(result.stdout);
    const match = devices.find(
      (d) => typeof d?.targetPlatform === 'string' && d.targetPlatform.startsWith(platformPrefix),
    );
    return match?.id ?? null;
  } catch {
    return null;
  }
}

function runFlutter(args) {
  const result = spawnSync(flutter, args, {
    cwd: ROOT,
    env: process.env,
    stdio: 'inherit',
    shell: process.platform === 'win32',
  });

  if (result.error) {
    console.error(`Failed to start ${flutter}: ${result.error.message}`);
    process.exit(1);
  }
  process.exit(result.status ?? 0);
}

const version = getCurrentVersion();
const hasDeviceArg = extraFlutterArgs.some(
  (arg) => arg === '-d' || arg === '--device-id' || arg.startsWith('--device-id='),
);

if (platform === 'android') {
  const hasFlavorArg = extraFlutterArgs.some(
    (arg) => arg === '--flavor' || arg.startsWith('--flavor='),
  );
  const args = hasFlavorArg
    ? ['run', '--debug']
    : ['run', '--debug', '--flavor', 'developmentSideload'];
  if (!hasDeviceArg) {
    const deviceId = resolveDeviceId('android');
    if (!deviceId) {
      console.error('No connected Android device found. Connect a device or pass -d <device_id>.');
      process.exit(1);
    }
    args.push('-d', deviceId);
  }
  args.push(...dartDefines(version, { defaultDev: true }));
  runFlutter(args);
} else if (platform === 'ios') {
  if (process.platform !== 'darwin') {
    console.error('iOS debug runs require macOS.');
    process.exit(1);
  }
  const args = ['run', '--debug'];
  if (!hasDeviceArg) {
    const deviceId = resolveDeviceId('ios');
    if (!deviceId) {
      console.error('No connected iOS device or simulator found. Start one or pass -d <device_id>.');
      process.exit(1);
    }
    args.push('-d', deviceId);
  }
  args.push(...dartDefines(version));
  runFlutter(args);
} else if (platform === 'macos') {
  if (process.platform !== 'darwin') {
    console.error('macOS debug runs require macOS.');
    process.exit(1);
  }
  const args = ['run', '--debug'];
  if (!hasDeviceArg) args.push('-d', 'macos');
  args.push(...dartDefines(version));
  runFlutter(args);
}
