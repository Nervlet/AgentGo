import { validateLocalization } from './check-localization.mjs';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';
import { validatePreparedRuntime, writeClientRuntimeManifest } from './prepare-agent-runtime.mjs';
import { syncAgentProviders } from './sync-agent-providers.mjs';
import { syncBuildVersions } from './sync-build-versions.mjs';
import { validateLocalAssets } from './local-assets.mjs';
import { validateMembershipBuild, validateMembershipProvision, validateMembershipArtifact } from './validate-membership-config.cjs';
import { resolveToolchain } from './harmony-toolchain.mjs';
import { parseBuildArguments, validateDevProduct, validateDevProvision } from './build-products.mjs';
import { createRequire } from 'node:module';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

validateLocalization();
const toolchain = resolveToolchain();
const { node, hvigor } = toolchain;
const { product, target, compileOnly, buildMode } = parseBuildArguments(process.argv.slice(2));
const { config: membership } = validateMembershipBuild(product, buildMode);
{
  const JSON5 = createRequire(path.resolve(path.dirname(hvigor), '../hvigor-ohos-plugin/package.json'))('json5');
  const profile = JSON5.parse(fs.readFileSync(path.join(root, 'build-profile.json5'), 'utf8'));
  if (product === 'dev') validateDevProduct(profile);
  const signingName = profile.app.products.find(item => item.name === product).signingConfig;
  if (signingName) {
    const signing = profile.app.signingConfigs?.find(item => item.name === signingName);
    if (!signing?.material?.profile) throw new Error('signingConfig 缺少签名 Profile。');
    const decoded = spawnSync('openssl', ['cms', '-verify', '-inform', 'DER', '-in',
      path.resolve(root, signing.material.profile), '-noverify'], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
    if (decoded.status !== 0) throw new Error('无法解析签名 Profile。');
    const provision = JSON.parse(decoded.stdout);
    if (product === 'dev') validateDevProvision(provision);
    validateMembershipProvision(membership, provision);
  }
}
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
if (result.status === 0) {
  const hap = path.join(root, `entry/build/${product}/outputs/${target}/entry-${target}-unsigned.hap`);
  const readEntry = name => {
    const entry = spawnSync('/usr/bin/unzip', ['-p', hap, name], { encoding: 'utf8', maxBuffer: 2 * 1024 * 1024 });
    if (entry.status !== 0) throw new Error('Cannot inspect packaged ' + name);
    return JSON.parse(entry.stdout);
  };
  validateMembershipArtifact(readEntry('module.json'), readEntry('resources/rawfile/membership.json'), membership, product, buildMode);
  console.log(`Verified ${product} membership identity and ${membership.sandboxOnly ? 'sandbox' : 'production'} payment configuration`);
}
process.exit(result.status ?? 1);
