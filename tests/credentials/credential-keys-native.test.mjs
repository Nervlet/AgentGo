import { test } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const scratch = fs.mkdtempSync(path.join(os.tmpdir(), 'nervlet-key-test-'));
const openssl = process.env.NERVLET_TEST_OPENSSL || '/opt/homebrew/opt/openssl@3';
const bin = path.join(scratch, 'probe');
function run(command, args, input = '') { return spawnSync(command, args, { cwd: root, encoding: 'utf8', input }); }
test('generated Ed25519 and imported RSA/OpenSSH/PEM keys match OpenSSH fingerprints; malformed keys are rejected', () => {
  try {
    const build = run('/usr/bin/clang++', ['-std=c++17', '-fsanitize=address,undefined', '-Ientry/src/main/cpp', '-I' + openssl + '/include',
      'tests/ssh/key-probe.cpp', 'entry/src/main/cpp/credentials/KeyCodec.cpp', '-L' + openssl + '/lib', '-lcrypto', '-o', bin]);
    assert.equal(build.status, 0, build.stderr);
    const generated = path.join(scratch, 'generated'); const output = run(bin, ['generate', generated]); assert.equal(output.status, 0, output.stderr);
    fs.chmodSync(generated, 0o600);
    const pub = run('/usr/bin/ssh-keygen', ['-y', '-f', generated]); assert.equal(pub.status, 0, pub.stderr);
    assert.equal(pub.stdout.trim(), output.stdout.split('\n')[0]);
    const fingerprint = run('/usr/bin/ssh-keygen', ['-lf', generated]); assert.ok(fingerprint.stdout.includes(output.stdout.split('\n')[1]));
    for (const type of ['rsa', 'ed25519']) for (const encrypted of [false, true]) {
      const file = path.join(scratch, type + encrypted); const phrase = encrypted ? 'test-passphrase' : '';
      const made = run('/usr/bin/ssh-keygen', ['-q', '-t', type, '-f', file, '-N', phrase]); assert.equal(made.status, 0, made.stderr);
      const inspected = run(bin, ['inspect', file], phrase); assert.equal(inspected.status, 0, inspected.stderr);
      assert.ok(fs.readFileSync(file + '.pub', 'utf8').startsWith(inspected.stdout.split('\n')[0]));
      const fp = run('/usr/bin/ssh-keygen', ['-lf', file]); assert.ok(fp.stdout.includes(inspected.stdout.split('\n')[1]));
    }
    const rsaPem = path.join(scratch, 'rsaPem');
    assert.equal(run('/usr/bin/ssh-keygen', ['-q', '-t', 'rsa', '-m', 'PEM', '-f', rsaPem, '-N', 'pem-passphrase']).status, 0);
    assert.equal(run(bin, ['inspect', rsaPem], 'pem-passphrase').status, 0);
    assert.notEqual(run(bin, ['inspect', rsaPem], 'wrong').status, 0);
    const broken = path.join(scratch, 'broken'); fs.writeFileSync(broken, 'not-a-key'); assert.notEqual(run(bin, ['inspect', broken]).status, 0);
    fs.writeFileSync(broken, fs.readFileSync(generated, 'utf8').slice(0, -60)); assert.notEqual(run(bin, ['inspect', broken]).status, 0);
  } finally { fs.rmSync(scratch, { recursive: true, force: true }); }
});
