import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';
import { newestInstalledRuntime } from '../src/runtime-version.mjs';

function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-runtime-order-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  function release(version, letter = 'a', platform = 'darwin-arm64') {
    const directory = path.join(root, '.agentgo-dev/remote/versions', version + '-' + platform + '-' + letter.repeat(12));
    fs.mkdirSync(path.join(directory, 'bin'), { recursive: true });
    fs.mkdirSync(path.join(directory, 'packages/remote/src'), { recursive: true });
    fs.writeFileSync(path.join(directory, '.ready'), letter.repeat(64));
    fs.writeFileSync(path.join(directory, 'bin/node'), 'fixture only');
    const cli = path.join(directory, 'packages/remote/src/cli.mjs'); fs.writeFileSync(cli, '// fixture only');
    return { directory, cli, node: path.join(directory, 'bin/node'), version };
  }
  const own = release('0.1.9');
  return { root, own, release, select: () => newestInstalledRuntime(pathToFileURL(own.cli), own.version) };
}

test('older App bridge bootstraps the newest verified installation, including numeric patch ordering', t => {
  const f = fixture(t); f.release('0.1.8', 'b'); const newer = f.release('0.1.10', 'c');
  assert.deepEqual(f.select(), { node: newer.node, cli: newer.cli, version: newer.version });
});

test('selection stays in its environment and platform and ignores unverified stages and directory symlinks', t => {
  const f = fixture(t); f.release('9.0.0', 'b', 'linux-x64');
  const stage = f.release('3.0.0', 'c'); fs.unlinkSync(path.join(stage.directory, '.ready'));
  const stable = path.join(f.root, '.agentgo/remote/versions/4.0.0-darwin-arm64-' + 'd'.repeat(12));
  fs.mkdirSync(stable, { recursive: true }); fs.writeFileSync(path.join(stable, '.ready'), 'd'.repeat(64));
  fs.symlinkSync(stable, path.join(path.dirname(f.own.directory), path.basename(stable)), 'dir');
  assert.equal(f.select().cli, f.own.cli);
});

test('a damaged marked newer installation fails closed instead of silently starting an older release', t => {
  const f = fixture(t); const newest = f.release('0.2.0', 'c'); fs.unlinkSync(newest.node);
  assert.throws(() => f.select());
});

test('conflicting content for the selected release is refused; a genuinely newer release can supersede it', t => {
  const f = fixture(t); f.release(f.own.version, 'b'); assert.throws(() => f.select(), /Conflicting runtime builds/);
  const newest = f.release('0.2.0', 'c'); assert.equal(f.select().cli, newest.cli);
});

test('running from source does not search neighboring directories or use another environment runtime', () => {
  const cli = new URL('../src/cli.mjs', import.meta.url);
  assert.equal(newestInstalledRuntime(cli, '0.1.37').node, process.execPath);
});
