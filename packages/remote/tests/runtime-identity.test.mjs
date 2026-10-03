import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { runtimeArchiveSha256 } from '../src/paths.mjs';

test('installed runtime identity requires the full archive digest and never falls back to a release version', t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-runtime-identity-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const marker = path.join(root, '.ready');
  assert.equal(runtimeArchiveSha256(marker), undefined);
  fs.writeFileSync(marker, 'a'.repeat(64) + '\n');
  assert.equal(runtimeArchiveSha256(marker), 'a'.repeat(64));
  fs.writeFileSync(marker, 'b'.repeat(64));
  assert.equal(runtimeArchiveSha256(marker), 'b'.repeat(64));
  for (const invalid of ['', '0.1.25', 'a'.repeat(12), 'g'.repeat(64)]) {
    fs.writeFileSync(marker, invalid);
    assert.throws(() => runtimeArchiveSha256(marker), { code: 'RUNTIME_IDENTITY' });
  }
});
