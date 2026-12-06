import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { createHash } from 'node:crypto';
import { manifestFor, VERSION, NODE_VERSION, writeClientRuntimeManifest, pruneRuntime, packDirectory } from '../../scripts/prepare-agent-runtime.mjs';
const sha = bytes => createHash('sha256').update(bytes).digest('hex');
function temporary(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-runtime-release-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return root;
}
function fixture(t, revision = '') {
  const root = temporary(t), directory = path.join(root, 'runtime'); fs.mkdirSync(directory);
  const targets = ['darwin-arm64', 'linux-x64', 'linux-arm64', 'openharmony-arm64'].map(platform => {
    // Isolated non-runnable fixture.
    const bytes = Buffer.from('runtime fixture ' + platform + revision), digest = sha(bytes);
    const name = `nervlet-remote-${VERSION}-${platform}-${digest.slice(0, 12)}.tar.xz`; fs.writeFileSync(path.join(directory, name), bytes);
    return { platform, asset: 'remote/' + name, sha256: digest, size: bytes.length };
  });
  const manifest = { ...manifestFor(targets), nodeVersion: NODE_VERSION, sdkVersion: '0.87.0', sourceSha256: 'a'.repeat(64) };
  fs.writeFileSync(path.join(directory, 'manifest.json'), JSON.stringify(manifest));
  return { root, directory, manifest };
}
test('runtime manifests accept only content-addressed xz archives of supported platforms', () => {
  const target = { platform: 'linux-x64', sha256: 'a'.repeat(64), size: 1 };
  assert.deepEqual(manifestFor([{ ...target, asset: `remote/nervlet-remote-${VERSION}-linux-x64-${'a'.repeat(12)}.tar.xz` }]).format, 3);
  for (const asset of [`remote/nervlet-remote-${VERSION}-linux-x64-${'a'.repeat(12)}.tar.gz`, 'remote/../escape.tar.xz', 'other.tar.xz'])
    assert.throws(() => manifestFor([{ ...target, asset }]));
  assert.throws(() => manifestFor([{ ...target, platform: 'linux-riscv64', asset: `remote/nervlet-remote-${VERSION}-x-${'a'.repeat(12)}.tar.xz` }]));
});
test('HAP resources receive the archives and a manifest without build provenance or download sources', async t => {
  const h = fixture(t), resources = path.join(h.root, 'rawfile');
  fs.mkdirSync(resources); fs.writeFileSync(path.join(resources, `nervlet-remote-0.0.1-linux-x64-${'b'.repeat(12)}.tar.gz`), 'retired');
  const descriptor = await writeClientRuntimeManifest(h.manifest, h.directory, resources);
  assert.deepEqual(fs.readdirSync(resources).sort(), ['manifest.json', ...h.manifest.targets.map(target => target.asset.slice(7))].sort());
  assert.deepEqual(JSON.parse(fs.readFileSync(path.join(resources, 'manifest.json'))), descriptor);
  assert.deepEqual(Object.keys(descriptor).sort(), ['format', 'targets', 'version']);
  assert.deepEqual(Object.keys(descriptor.targets[0]).sort(), ['asset', 'platform', 'sha256', 'size']);
  const next = fixture(t, ' next'); await writeClientRuntimeManifest(next.manifest, next.directory, resources);
  assert.equal(fs.readdirSync(resources).length, 5);
});
test('runtime pruning drops declarations, maps and dependency docs but keeps Pi documentation and licenses', async t => {
  const root = temporary(t), modules = path.join(root, 'packages/remote/node_modules');
  const files = ['a/index.js', 'a/index.js.map', 'a/index.d.ts', 'a/README.md', 'a/LICENSE.md', 'openai/src/client.ts', 'npm/man/npm.1',
    '@earendil-works/pi-coding-agent/README.md', '@earendil-works/pi-coding-agent/docs/extensions.md'];
  for (const file of files) { fs.mkdirSync(path.dirname(path.join(modules, file)), { recursive: true }); fs.writeFileSync(path.join(modules, file), file); }
  fs.mkdirSync(path.join(root, 'plugins/packages/web-access'), { recursive: true }); fs.writeFileSync(path.join(root, 'plugins/packages/web-access/SKILL.md'), 'skill');
  await pruneRuntime(root);
  const exists = file => fs.existsSync(path.join(modules, file));
  assert.deepEqual(files.filter(exists), ['a/index.js', 'a/LICENSE.md', '@earendil-works/pi-coding-agent/README.md', '@earendil-works/pi-coding-agent/docs/extensions.md']);
  assert.ok(fs.existsSync(path.join(root, 'plugins/packages/web-access/SKILL.md')));
});
test('identical runtime trees pack to identical archives', { skip: process.platform !== 'darwin' && 'requires bsdtar' }, async t => {
  const root = temporary(t);
  const build = name => {
    const directory = path.join(root, name);
    fs.mkdirSync(path.join(directory, 'bin'), { recursive: true }); fs.mkdirSync(path.join(directory, 'packages/remote/src'), { recursive: true });
    fs.writeFileSync(path.join(directory, 'bin/node'), '#!/bin/sh\n', { mode: 0o700 }); fs.writeFileSync(path.join(directory, 'packages/remote/src/cli.mjs'), 'cli');
    fs.symlinkSync('../src/cli.mjs', path.join(directory, 'packages/remote/cli'));
    return directory;
  };
  const first = await packDirectory(build('one'), path.join(root, 'one.tar.xz'));
  await new Promise(resolve => setTimeout(resolve, 1100));
  const second = await packDirectory(build('two'), path.join(root, 'two.tar.xz'));
  assert.deepEqual(second, first);
  const listing = (await import('node:child_process')).spawnSync('/usr/bin/tar', ['-tvJf', path.join(root, 'one.tar.xz')], { encoding: 'utf8' }).stdout;
  assert.match(listing, /-rwxr-xr-x .*root .*bin\/node/);
});
