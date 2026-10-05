import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { DEV_BUNDLE, parseBuildArguments, validateDevManifest, validateDevProduct, validateDevProvision } from '../../scripts/build-products.mjs';
import { parseDeviceArguments, readDevHap } from '../../scripts/dev-device.mjs';
import { resolveToolchain } from '../../scripts/harmony-toolchain.mjs';
import { spawnSync } from 'node:child_process';

test('build defaults to stable and only explicitly selects supported products', () => {
  assert.deepEqual(parseBuildArguments([]), { product: 'default', target: 'default', compileOnly: false, buildMode: 'debug' });
  assert.deepEqual(parseBuildArguments(['--product', 'dev', '--compile-only']), { product: 'dev', target: 'dev', compileOnly: true, buildMode: 'debug' });
  assert.throws(() => parseBuildArguments(['--product', 'release']));
  assert.throws(() => parseBuildArguments(['--product']));
  assert.equal(parseBuildArguments(['--build-mode', 'release']).buildMode, 'release');
  assert.throws(() => parseBuildArguments(['--build-mode', 'invalid']));
  assert.throws(() => parseBuildArguments(['--product', 'dev', '--build-mode', 'release']));
});

test('dev configuration cannot alias the stable package or the default module target', () => {
  const fixture = JSON.parse(fs.readFileSync(new URL('../../build-profile.example.json5', import.meta.url)));
  assert.doesNotThrow(() => validateDevProduct(fixture));
  fixture.app.products.find(p => p.name === 'dev').bundleName = 'com.nervlet.agentgo';
  assert.throws(() => validateDevProduct(fixture));
  fixture.app.products.find(p => p.name === 'dev').bundleName = DEV_BUNDLE;
  fixture.modules[0].targets = [{ name: 'default', applyToProducts: ['dev'] }];
  assert.throws(() => validateDevProduct(fixture));
});

test('device commands require an explicit remote loopback target and fixed actions', () => {
  assert.equal(parseDeviceArguments(['--target', '127.0.0.1:13379', 'install', 'dev.hap']).action, 'install');
  for (const args of [[], ['--target', '0.0.0.0:13379', 'connect'], ['--target', '127.0.0.1:99999', 'connect'],
    ['--target', '127.0.0.1:13379', 'install'], ['--target', '127.0.0.1:13379', 'shell', 'rm']]) {
    assert.throws(() => parseDeviceArguments(args));
  }
});

test('dev signing refuses stable profiles even when reusing the same certificate', () => {
  assert.doesNotThrow(() => validateDevProvision({ type: 'debug', 'bundle-info': { 'bundle-name': DEV_BUNDLE } }));
  assert.throws(() => validateDevProvision({ type: 'debug', 'bundle-info': { 'bundle-name': 'com.nervlet.agentgo' } }));
  assert.throws(() => validateDevProvision({ type: 'release', 'bundle-info': { 'bundle-name': DEV_BUNDLE } }));
  assert.throws(() => validateDevProvision({}));
});

test('installer reads the embedded identity, refusing renamed stable packages and release builds', t => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-dev-hap-'));
  t.after(() => fs.rmSync(temp, { recursive: true, force: true }));
  const hap = path.join(temp, 'dev-signed.hap');
  for (const [bundleName, debug, valid] of [[DEV_BUNDLE, true, true], ['com.nervlet.agentgo', true, false], [DEV_BUNDLE, false, false]]) {
    fs.writeFileSync(path.join(temp, 'module.json'), JSON.stringify({ app: { bundleName, debug }, module: { name: 'entry' } }));
    assert.equal(spawnSync('/usr/bin/zip', ['-q', hap, 'module.json'], { cwd: temp }).status, 0);
    if (valid) assert.equal(readDevHap(hap).app.bundleName, DEV_BUNDLE);
    else assert.throws(() => readDevHap(hap), /只允许安装/);
  }
  assert.throws(() => validateDevManifest({}));
});

test('standalone SDK is propagated to all native dependency builds', t => {
  const temp = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-toolchain-'));
  t.after(() => fs.rmSync(temp, { recursive: true, force: true }));
  for (const file of ['tool/node/bin/node', 'hvigor/bin/hvigorw.js']) {
    fs.mkdirSync(path.dirname(path.join(temp, file)), { recursive: true });
    fs.writeFileSync(path.join(temp, file), '');
  }
  const result = resolveToolchain({ DEVECO_CLI_CLT_PATH: temp, PATH: '/usr/bin' });
  assert.equal(result.env.OHOS_NDK_HOME, path.join(temp, 'sdk/default/openharmony/native'));
  assert.equal(result.env.NODE_HOME, path.join(temp, 'tool/node'));
  assert.equal(resolveToolchain({ DEVECO_CLI_CLT_PATH: temp, OHOS_NDK_HOME: '/custom/native' }).env.OHOS_NDK_HOME, '/custom/native');
});

test('cached 26.0.0.x toolchains are discovered newest first without pinning a patch version', t => {
  const home = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-toolchain-cache-'));
  t.after(() => fs.rmSync(home, { recursive: true, force: true }));
  for (const version of ['6.1.0.860', '26.0.0.821', '26.0.0.851']) {
    for (const file of ['tool/node/bin/node', 'hvigor/bin/hvigorw.js']) {
      const target = path.join(home, 'Library/Caches/AgentGo/toolchains', version, 'command-line-tools', file);
      fs.mkdirSync(path.dirname(target), { recursive: true }); fs.writeFileSync(target, '');
    }
  }
  const newest = resolveToolchain({ PATH: '/usr/bin' }, home);
  assert.match(newest.hvigor, /26\.0\.0\.851\/command-line-tools\/hvigor\/bin\/hvigorw\.js$/);
  assert.equal(newest.env.OHOS_NDK_HOME,
    path.join(home, 'Library/Caches/AgentGo/toolchains/26.0.0.851/command-line-tools/sdk/default/openharmony/native'));
  fs.rmSync(path.join(home, 'Library/Caches/AgentGo/toolchains/26.0.0.851'), { recursive: true, force: true });
  const fallback = resolveToolchain({ PATH: '/usr/bin' }, home);
  assert.match(fallback.hvigor, /26\.0\.0\.821\/command-line-tools\/hvigor\/bin\/hvigorw\.js$/);
  const overridden = resolveToolchain({ DEVECO_CLI_CLT_PATH: path.join(home, 'Library/Caches/AgentGo/toolchains/6.1.0.860/command-line-tools'), PATH: '/usr/bin' }, home);
  assert.match(overridden.hvigor, /6\.1\.0\.860\/command-line-tools\/hvigor\/bin\/hvigorw\.js$/);
});
