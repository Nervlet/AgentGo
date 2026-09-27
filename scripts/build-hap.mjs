import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validatePreparedRuntime } from './prepare-agent-runtime.mjs';
import { syncAgentProviders } from './sync-agent-providers.mjs';
import { syncBuildVersions } from './sync-build-versions.mjs';
import { validateLocalAssets } from './local-assets.mjs';
import { validateMembershipBuild } from './validate-membership-config.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const studio = process.env.DEVECO_STUDIO_HOME || '/Applications/DevEco-Studio.app/Contents';
const node = path.join(studio, 'tools/node/bin/node');
const hvigor = path.join(studio, 'tools/hvigor/bin/hvigorw.js');
if (!fs.existsSync(node) || !fs.existsSync(hvigor)) {
  console.error('未找到 DevEco Studio。请将 DEVECO_STUDIO_HOME 指向安装目录的 Contents。');
  process.exit(1);
}
const argumentsList = process.argv.slice(2);
await validateMembershipBuild();
await syncAgentProviders(true);
await validateLocalAssets();
if (argumentsList.some(argument => argument !== '--compile-only')) {
  console.error('Usage: node scripts/build-hap.mjs [--compile-only]'); process.exit(1);
}
if (argumentsList.includes('--compile-only')) {
  console.warn('仅编译验证，不含完整Agent运行组件');
} else {
  try { await validatePreparedRuntime(); }
  catch (error) { console.error(error.message); process.exit(1); }
}
await syncBuildVersions();
const mobile = spawnSync(process.execPath, [path.join(root, 'packages/mobile-agent/build.mjs')], { cwd: root, env: process.env, stdio: 'inherit' });
if (mobile.status !== 0) process.exit(mobile.status ?? 1);
const dependencies = spawnSync(node, [path.join(root, 'scripts/prepare-ssh-deps.mjs')], { cwd: root, env: process.env, stdio: 'inherit' });
if (dependencies.status !== 0) process.exit(dependencies.status ?? 1);
const proxyCore = spawnSync(process.execPath, [path.join(root, 'scripts/prepare-mihomo-native.mjs')], { cwd: root, env: process.env, stdio: 'inherit' });
if (proxyCore.status !== 0) process.exit(proxyCore.status ?? 1);
const result = spawnSync(node, [hvigor, '--mode', 'module', '-p', 'product=default',
  '-p', 'module=entry@default', '-p', 'buildMode=debug', 'assembleHap', '--no-daemon'], {
  cwd: root,
  stdio: 'inherit',
  env: {
    ...process.env,
    NODE_HOME: path.join(studio, 'tools/node'),
    DEVECO_SDK_HOME: process.env.DEVECO_SDK_HOME || path.join(studio, 'sdk'),
    JAVA_HOME: process.env.JAVA_HOME || path.join(studio, 'jbr/Contents/Home'),
    PATH: `${path.join(studio, 'tools/node/bin')}:${path.join(studio, 'tools/ohpm/bin')}:${process.env.PATH || ''}`
  }
});
if (result.error) console.error(result.error.message);
process.exit(result.status ?? 1);
