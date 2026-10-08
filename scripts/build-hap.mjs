import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validatePreparedRuntime, writeClientRuntimeManifest } from './prepare-agent-runtime.mjs';
import { syncAgentProviders } from './sync-agent-providers.mjs';
import { syncBuildVersions } from './sync-build-versions.mjs';
import { validateLocalAssets } from './local-assets.mjs';
import { validateMembershipBuild } from './validate-membership-config.mjs';
import { resolveToolchain } from './harmony-toolchain.mjs';
import { parseBuildArguments, validateDevProduct, validateDevProvision } from './build-products.mjs';
import { createRequire } from 'node:module';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

const toolchain = resolveToolchain();
if (!fs.existsSync(path.join(toolchain.sdk, 'default/openharmony/ets/api/@ohos.window.floatView.d.ts'))) {
  throw new Error('此工程需要 HarmonyOS API 26 工具链。请升级 DevEco Studio 或设置 DEVECO_CLI_CLT_PATH；最低兼容版本仍为 API 12。');
}
const { node, hvigor } = toolchain;
const { product, target, compileOnly, buildMode } = parseBuildArguments(process.argv.slice(2));
if (product === 'dev') {
  const JSON5 = createRequire(path.resolve(path.dirname(hvigor), '../hvigor-ohos-plugin/package.json'))('json5');
  const profile = JSON5.parse(fs.readFileSync(path.join(root, 'build-profile.json5'), 'utf8'));
  validateDevProduct(profile);
  const signingName = profile.app.products.find(item => item.name === 'dev').signingConfig;
  if (signingName) {
    const signing = profile.app.signingConfigs?.find(item => item.name === signingName);
    if (!signing?.material?.profile) throw new Error('Dev signingConfig 缺少签名 Profile。');
    const decoded = spawnSync('openssl', ['cms', '-verify', '-inform', 'DER', '-in',
      path.resolve(root, signing.material.profile), '-noverify'], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
    if (decoded.status !== 0) throw new Error('无法解析 Dev 签名 Profile。');
    validateDevProvision(JSON.parse(decoded.stdout));
  }
}
await validateMembershipBuild(product, buildMode);
await syncAgentProviders(true);
await validateLocalAssets();
if (compileOnly) {
  console.warn('仅编译验证，不含完整Agent运行组件');
} else {
  try {
    const manifest = await validatePreparedRuntime();
    const JSON5 = createRequire(path.resolve(path.dirname(hvigor), '../hvigor-ohos-plugin/package.json'))('json5');
    const app = JSON5.parse(fs.readFileSync(path.join(root, 'AppScope/app.json5'), 'utf8')).app;
    await writeClientRuntimeManifest(manifest, product === 'default' ? 'v' + app.versionName : undefined);
  } catch (error) { console.error(error.message); process.exit(1); }
}
await syncBuildVersions();
const mobile = spawnSync(process.execPath, [path.join(root, 'packages/mobile-agent/build.mjs')], { cwd: root, env: toolchain.env, stdio: 'inherit' });
if (mobile.status !== 0) process.exit(mobile.status ?? 1);
const dependencies = spawnSync(node, [path.join(root, 'scripts/prepare-ssh-deps.mjs')], { cwd: root, env: toolchain.env, stdio: 'inherit' });
if (dependencies.status !== 0) process.exit(dependencies.status ?? 1);
const proxyCore = spawnSync(node, [path.join(root, 'scripts/prepare-mihomo-native.mjs')], { cwd: root, env: toolchain.env, stdio: 'inherit' });
if (proxyCore.status !== 0) process.exit(proxyCore.status ?? 1);
const linuxCore = spawnSync(node, [path.join(root, 'scripts/prepare-linux-native.mjs')], { cwd: root, env: toolchain.env, stdio: 'inherit' });
if (linuxCore.status !== 0) process.exit(linuxCore.status ?? 1);
const result = spawnSync(node, [hvigor, '--mode', 'module', '-p', `product=${product}`,
  '-p', `module=entry@${target}`, '-p', `buildMode=${buildMode}`, 'assembleHap', '--no-daemon'], {
  cwd: root,
  stdio: 'inherit',
  env: toolchain.env
});
if (result.error) console.error(result.error.message);
process.exit(result.status ?? 1);
