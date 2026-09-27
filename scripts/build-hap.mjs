import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validatePreparedRuntime } from './prepare-agent-runtime.mjs';
import { syncAgentProviders } from './sync-agent-providers.mjs';
import { syncBuildVersions } from './sync-build-versions.mjs';
import { validateLocalAssets } from './local-assets.mjs';
import { validateMembershipBuild } from './validate-membership-config.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

/** DevEco Studio keeps node/hvigor/ohpm under Contents/tools plus a bundled jbr; Command Line Tools uses tool/node and hvigor/ with no JDK. */
function resolveToolchain() {
  const candidates = [process.env.DEVECO_STUDIO_HOME, process.env.DEVECO_CLI_CLT_PATH, process.env.DEVECO_CLI_STUDIO_PATH,
    process.env.DEVECO_HOME, '/Applications/DevEco-Studio.app/Contents',
    path.join(os.homedir(), 'Applications/DevEco-Studio.app/Contents')].filter(Boolean);
  for (const candidate of candidates) {
    for (const base of [candidate, path.join(candidate, 'Contents')]) {
      for (const tools of [path.join(base, 'tools'), base]) {
        const node = [path.join(tools, 'node/bin/node'), path.join(tools, 'tool/node/bin/node')].find(candidate => fs.existsSync(candidate));
        const hvigor = path.join(tools, 'hvigor/bin/hvigorw.js');
        if (!node || !fs.existsSync(hvigor)) continue;
        return { node, hvigor, nodeHome: path.dirname(path.dirname(node)), ohpmBin: path.join(tools, 'ohpm/bin'),
          sdk: path.join(base, 'sdk'), javaHome: path.join(base, 'jbr/Contents/Home') };
      }
    }
  }
  return null;
}

const toolchain = resolveToolchain();
if (!toolchain) {
  console.error('未找到 HarmonyOS 工具链。请将 DEVECO_STUDIO_HOME 指向 DevEco Studio 的 Contents，'
    + '或将 DEVECO_CLI_CLT_PATH 指向 Command Line Tools 根目录。');
  process.exit(1);
}
const { node, hvigor } = toolchain;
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
const hvigorEnv = {
  ...process.env,
  NODE_HOME: toolchain.nodeHome,
  DEVECO_SDK_HOME: process.env.DEVECO_SDK_HOME || toolchain.sdk,
  PATH: `${path.dirname(node)}:${toolchain.ohpmBin}:${process.env.PATH || ''}`
};
if (!hvigorEnv.JAVA_HOME && fs.existsSync(toolchain.javaHome)) hvigorEnv.JAVA_HOME = toolchain.javaHome;
const result = spawnSync(node, [hvigor, '--mode', 'module', '-p', 'product=default',
  '-p', 'module=entry@default', '-p', 'buildMode=debug', 'assembleHap', '--no-daemon'], {
  cwd: root,
  stdio: 'inherit',
  env: hvigorEnv
});
if (result.error) console.error(result.error.message);
process.exit(result.status ?? 1);
