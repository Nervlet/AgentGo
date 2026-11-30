import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import { prepareCuratedCatalog } from '../../scripts/prepare-curated-catalog.mjs';
import { embeddedCatalog, digest, releaseKey, validateCatalog } from '../../packages/remote/src/curated-catalog.mjs';

test('bundled plugin manifest is reproducible and fixes every source file without an integration release version', async () => {
  const catalog = await embeddedCatalog();
  assert.deepEqual(await prepareCuratedCatalog(), catalog);
  for (const entry of catalog.plugins) {
    assert.ok(!Object.hasOwn(entry, 'version')); assert.ok(!Object.hasOwn(entry, 'minRuntime'));
    assert.match(entry.upstreamVersion, /^\d+\.\d+\.\d+$/);
    assert.match(releaseKey(entry), /^[a-f0-9]{16}$/);
    for (const [name, file] of Object.entries(entry.files)) {
      const bytes = await fs.readFile(new URL('../../plugins/packages/' + entry.id + '/' + name, import.meta.url));
      assert.equal(digest(bytes), file.sha256); assert.equal(bytes.length, file.size);
      assert.ok(!Object.hasOwn(file, 'url'));
    }
    const changed = structuredClone(entry); Object.values(changed.files)[0].sha256 = digest('changed adapter');
    assert.notEqual(releaseKey(changed), releaseKey(entry));
  }
  const pkg = JSON.parse(await fs.readFile(new URL('../../plugins/packages/web-access/package.json', import.meta.url)));
  const lock = JSON.parse(await fs.readFile(new URL('../../plugins/packages/web-access/package-lock.json', import.meta.url)));
  assert.ok(!Object.hasOwn(pkg, 'version')); assert.ok(!Object.hasOwn(lock, 'version')); assert.ok(!Object.hasOwn(lock.packages[''], 'version'));
  assert.equal(lock.packages['node_modules/pi-web-access'].version, pkg.dependencies['pi-web-access']);
  const browser = catalog.plugins.find(entry => entry.id === 'agent-browser');
  assert.equal(browser.upstreamVersion, '0.45.0');
  assert.deepEqual(Object.keys(browser.files).sort(), ['package-lock.json','package.json']);
  const nativeLock = JSON.parse(await fs.readFile(new URL('../../plugins/packages/agent-browser/package-lock.json', import.meta.url)));
  for (const suffix of ['darwin-arm64','linux-x64-gnu','linux-arm64-gnu']) {
    const binary = nativeLock.packages['node_modules/@agent-browser/cli-' + suffix];
    assert.equal(binary.version,browser.upstreamVersion);
    assert.match(binary.integrity,/^sha512-/);
  }
});

test('bundled manifest rejects independent source URLs and unsupported adapter formats', async () => {
  const catalog = await embeddedCatalog();
  assert.throws(() => validateCatalog({ ...catalog, adapter: 2 }), /不兼容/);
  const external = structuredClone(catalog);
  external.plugins[0].files['package.json'].url = 'https://github.com/Nervlet/AgentGo-runtime/releases/download/plugins-old/package.json';
  assert.throws(() => validateCatalog(external), /文件校验/);
});
