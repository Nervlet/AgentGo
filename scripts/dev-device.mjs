import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { DEV_BUNDLE, validateDevManifest } from './build-products.mjs';
import { resolveToolchain } from './harmony-toolchain.mjs';

export function readDevHap(file) {
  const result = spawnSync('/usr/bin/unzip', ['-p', file, 'module.json'], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
  if (result.status !== 0) throw new Error('无法读取 HAP 的 module.json');
  return validateDevManifest(JSON.parse(result.stdout));
}

export function parseDeviceArguments(args) {
  const [flag, target, action, file, ...extra] = args;
  if (flag !== '--target' || !/^127\.0\.0\.1:[0-9]{1,5}$/.test(target || '') ||
      Number(target.split(':')[1]) < 1 || Number(target.split(':')[1]) > 65535 ||
      !['connect', 'install', 'start', 'logs'].includes(action) || extra.length ||
      (action === 'install' ? !file : file !== undefined)) {
    throw new Error('Usage: node scripts/dev-device.mjs --target 127.0.0.1:13379 connect|install <hap>|start|logs');
  }
  return { target, action, file };
}

function runDevice() {
  const { target, action, file } = parseDeviceArguments(process.argv.slice(2));
  // Validate the actual package before opening any device connection.
  if (action === 'install') readDevHap(path.resolve(file));
  const { sdk } = resolveToolchain();
  const hdc = process.env.HDC || path.join(sdk, 'default/openharmony/toolchains/hdc');
  const command = args => {
    const result = spawnSync(hdc, args, { encoding: 'utf8', timeout: args.includes('install') ? 900_000 : 60_000, maxBuffer: 8 * 1024 * 1024 });
    const output = (result.stdout || '') + (result.stderr || '');
    if (result.error || result.status !== 0 || /(?:^|\n)(?:\[Fail\]|error:|device not found|not match target)|\[CODE:\s*-\d+\]/i.test(output)) {
      throw new Error(output.trim() || 'HDC 操作失败或超时。请核对手机授权和端口映射状态。');
    }
    return output;
  };
  if (action === 'connect') {
    console.log(command(['tconn', target]).trim());
    const targets = command(['list', 'targets', '-v']);
    if (!targets.split('\n').some(line => line.split(/\s+/)[0] === target && /\bConnected\b/.test(line))) {
      throw new Error('设备尚未授权连接，请在手机上确认 mac-mini 的调试授权。');
    }
    console.log('HDC 已连接手机（通过 AgentGo SSH 远程转发）。');
  } else if (action === 'install') {
    const output = command(['-t', target, 'install', '-r', path.resolve(file)]);
    if (!/successfully|success/i.test(output)) throw new Error('HDC 未返回安装成功结果，请核对设备。');
    console.log(output.trim());
  } else if (action === 'start') {
    console.log(command(['-t', target, 'shell', 'aa', 'start', '-b', DEV_BUNDLE, '-a', 'EntryAbility']).trim());
  } else {
    const pid = command(['-t', target, 'shell', 'pidof', DEV_BUNDLE]).trim();
    if (!/^[0-9]+$/.test(pid)) throw new Error('AgentGo Dev 尚未运行，请先 start。');
    console.log(command(['-t', target, 'shell', 'hilog', '-x', '-P', pid]).trim());
  }
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try { runDevice(); } catch (error) { console.error(error.message); process.exitCode = 1; }
}
