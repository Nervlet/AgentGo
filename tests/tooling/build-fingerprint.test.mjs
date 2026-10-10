import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import test from 'node:test';
import { appSourceFingerprint } from '../../scripts/sync-build-versions.mjs';

test('app fingerprint is deterministic, tracks authored code/versions and excludes generated output, local secrets and tests', async t => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-build-fingerprint-'));
  t.after(() => fs.rm(directory, { recursive: true, force: true }));
  const put = async (relative, content) => { await fs.mkdir(path.dirname(path.join(directory, relative)), { recursive: true }); await fs.writeFile(path.join(directory, relative), content); };
  await put('entry/src/main/ets/example.ets', 'export class Example {}');
  await put('AppScope/app.json5', '{"app":{"versionName":"1.0.0"}}');
  await put('entry/src/main/ets/features/settings/model/BuildVersions.ets', 'generated');
  const first = await appSourceFingerprint(directory); assert.match(first, /^[0-9a-f]{64}$/);
  assert.equal(await appSourceFingerprint(directory), first);
  await put('entry/src/main/ets/features/settings/model/BuildVersions.ets', 'a different generated hash');
  await put('build-profile.json5', 'signing secrets'); await put('entry/build/cache/example.ets', 'compiled'); await put('tests/example.test.mjs', 'test');
  assert.equal(await appSourceFingerprint(directory), first);
  await put('entry/src/main/ets/example.ets', 'export class Example { changed = true; }');
  const second = await appSourceFingerprint(directory); assert.notEqual(second, first);
  await put('AppScope/app.json5', '{"app":{"versionName":"1.0.1"}}');
  const third = await appSourceFingerprint(directory); assert.notEqual(third, second);
  await put('entry/src/main/resources/rawfile/remote/manifest.json', '{"runtime":{"sha256":"new runtime"}}');
  assert.notEqual(await appSourceFingerprint(directory), third);
});
