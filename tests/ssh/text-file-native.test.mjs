import test from 'node:test';
import assert from 'node:assert/strict';
import { existsSync } from 'node:fs';
import { mkdtemp, readFile, writeFile, mkdir, rm, symlink, chmod, stat, readdir, link, utimes } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
const root = path.resolve(import.meta.dirname, '../..'), python = process.env.NERVLET_TEST_PYTHON || path.join(root, '.ssh-test/venv/bin/python');
const openssl = process.env.NERVLET_TEST_OPENSSL || '/opt/homebrew/opt/openssl@3';
const source = path.join(root, '.native-deps/libssh2-8e181e7a8e2ded832be63d2e0749d8ff8dc26cd6/include');
const library = path.join(root, '.ssh-test/libssh2-mac/src/libssh2.a');
const available = process.platform === 'darwin' && existsSync(python) && existsSync(library);
const options = { skip: !available ? 'requires native probes and test-host asyncssh' : false, timeout: 60000 };
let compiled;
async function probe() {
  if (!compiled) compiled = (async () => {
    const dir = await mkdtemp(path.join(tmpdir(), 'agentgo-edit-probe-')), file = path.join(dir, 'probe');
    const files = ['tests/ssh/text-file-probe.cpp', ...['Session', 'Download', 'TextFile', 'Forwarding'].map(n => 'entry/src/main/cpp/ssh/' + n + '.cpp')];
    const r = spawnSync('/usr/bin/clang++', ['-std=c++17', '-pthread', '-fsanitize=address,undefined', '-fno-omit-frame-pointer', '-Ientry/src/main/cpp', '-I' + source, '-I' + openssl + '/include', ...files, library, '-L' + openssl + '/lib', '-lcrypto', '-o', file], { cwd: root, encoding: 'utf8' });
    assert.equal(r.status, 0, r.stderr); return { dir, file };
  })();
  return compiled;
}
test.after(async () => { if (compiled) await rm((await compiled).dir, { recursive: true, force: true }); });
async function fixture(t, mode = 'normal') {
  const dir = await mkdtemp(path.join(tmpdir(), 'agentgo-sftp-edit-')); let child;
  t.after(async () => { if (child?.exitCode === null) { const ended = once(child, 'exit'); child.kill(); await ended; } await rm(dir, { recursive: true, force: true }); });
  await writeFile(path.join(dir, 'file'), 'old');
  child = spawn(python, [path.join(root, 'tests/ssh/text-file-fixture.py'), dir, mode], { stdio: ['ignore', 'ignore', 'pipe'] });
  let errors = ''; child.stderr.on('data', b => errors += b);
  let meta; for (let i = 0; i < 100; i++) { try { meta = JSON.parse(await readFile(path.join(dir, 'server.json'), 'utf8')); break; } catch {} if (child.exitCode !== null) throw Error(errors); await new Promise(r => setTimeout(r, 30)); }
  assert.ok(meta, errors || 'fixture startup timed out');
  let serial = 0;
  async function request(name = 'file', revision = '', text = '', expected = 'ok', directory = '/') {
    const p = await probe(), id = ++serial, input = path.join(dir, 'request-' + id), output = path.join(dir, 'response-' + id);
    await writeFile(input, revision + '\n' + Buffer.byteLength(name) + '\n' + name + text);
    const process = spawn(p.file, [String(meta.port), meta.fingerprint, path.join(dir, 'password'), directory, input, output, expected], {
      env: { ...globalThis.process.env, ASAN_OPTIONS: 'detect_leaks=0' }, stdio: ['ignore', 'pipe', 'pipe'] });
    let stdout = '', stderr = ''; process.stdout.on('data', b => stdout += b); process.stderr.on('data', b => stderr += b);
    const [code, signal] = await once(process, 'exit'); assert.equal(code, 0, stdout + stderr + String(signal)); assert.doesNotMatch(stderr, /AddressSanitizer|runtime error:/);
    if (expected !== 'ok') return stderr;
    const response = await readFile(output, 'utf8'), split = response.indexOf('\n');
    assert.equal(split, 64); assert.match(response.slice(0, split), /^[a-f0-9]{64}$/);
    return { revision: response.slice(0, split), bytes: Buffer.from(response.slice(split + 1), 'base64') };
  }
  return { dir, request };
}

test('native SFTP-only editor preserves literal Unicode paths, empty content, BOM, CRLF and ordinary permissions', options, async t => {
  const f = await fixture(t), name = "中文 '\n$(touch BAD).txt";
  await writeFile(path.join(f.dir, name), '\ufefffirst\r\nsecond'); await chmod(path.join(f.dir, name), 0o750);
  const original = await f.request(name), saved = await f.request(name, original.revision, 'new\nline');
  assert.equal(saved.bytes.toString(), '\ufeffnew\r\nline'); assert.notEqual(saved.revision, original.revision);
  assert.equal((await stat(path.join(f.dir, name))).mode & 0o777, 0o750);
  const empty = await f.request('file'); const cleared = await f.request('file', empty.revision, ''); assert.equal(cleared.bytes.length, 0);
  const filled = await f.request('file', cleared.revision, 'back'); assert.equal(filled.bytes.toString(), 'back');
  assert.equal(existsSync(path.join(f.dir, 'BAD')), false); assert.equal((await readdir(f.dir)).some(n => n.startsWith('.agentgo-edit-')), false);
  assert.equal((await f.request('file', '', '', 'ok', '~')).bytes.toString(), 'back');
});

test('native SFTP editor rejects invalid UTF-8, binary, oversized and too-many-line input without truncating anything', options, async t => {
  const f = await fixture(t);
  for (const [name, bytes] of [['big', 'a'.repeat(65537)], ['lines', '\n'.repeat(4000)], ['bad', Buffer.from([0xc0, 0x80])],
    ['surrogate', Buffer.from([0xed, 0xa0, 0x80])], ['nul', Buffer.from([0])], ['mixed', 'a\r\nb\n'], ['cr', 'a\rb']]) {
    await writeFile(path.join(f.dir, name), bytes); await f.request(name, '', '', 'error');
  }
  await writeFile(path.join(f.dir, 'boundary'), 'a'.repeat(65536)); const old = await f.request('boundary');
  assert.equal(old.bytes.length, 65536); const saved = await f.request('boundary', old.revision, 'b'.repeat(65536)); assert.equal(saved.bytes.length, 65536);
  await f.request('boundary', saved.revision, 'x'.repeat(65537), 'error'); assert.equal((await readFile(path.join(f.dir, 'boundary'))).length, 65536);
});

test('native SFTP editor refuses symlink paths, special files, traversal and readonly saves', options, async t => {
  const f = await fixture(t); await mkdir(path.join(f.dir, 'dir')); await writeFile(path.join(f.dir, 'dir/target'), 'keep');
  await symlink('dir', path.join(f.dir, 'linkdir')); await symlink('file', path.join(f.dir, 'link'));
  for (const name of ['link', 'linkdir/target', 'dir', 'missing', '../file', '/file', 'dir/../file']) await f.request(name, '', '', 'error');
  for (const mode of [0o444, 0o464]) {
    await chmod(path.join(f.dir, 'file'), mode); const old = await f.request('file'); await f.request('file', old.revision, 'new', 'error');
  }
  assert.equal(await readFile(path.join(f.dir, 'file'), 'utf8'), 'old');
});

test('native SFTP version check detects content and ordinary permission changes, including same-size same-mtime edits', options, async t => {
  const f = await fixture(t), old = await f.request(), before = await stat(path.join(f.dir, 'file'));
  await writeFile(path.join(f.dir, 'file'), 'NEW'); await utimes(path.join(f.dir, 'file'), before.atime, before.mtime); assert.match(await f.request('file', old.revision, 'mine', 'error'), /\[AGENTGO_NATIVE:workspace_native_remote_content_or_regular_attributes_changed_verify_and\]/);
  const changed = await f.request(); await chmod(path.join(f.dir, 'file'), (before.mode & 0o777) ^ 0o100);
  assert.match(await f.request('file', changed.revision, 'mine', 'error'), /\[AGENTGO_NATIVE:workspace_native_remote_content_or_regular_attributes_changed_verify_and\]/);
  assert.equal(await readFile(path.join(f.dir, 'file'), 'utf8'), 'NEW');
});

for (const mode of ['no-fsync', 'no-rename', 'write-fail', 'corrupt', 'conflict']) test('native SFTP save fails closed and cleans staging: ' + mode, options, async t => {
  const f = await fixture(t, mode), old = await f.request();
  await f.request('file', old.revision, 'new text', 'error');
  assert.equal(await readFile(path.join(f.dir, 'file'), 'utf8'), mode === 'conflict' ? 'external change' : 'old');
  assert.equal(existsSync(path.join(f.dir, 'UNSAFE_RENAME')), false);
  assert.equal((await readdir(f.dir)).some(n => n.startsWith('.agentgo-edit-')), false);
});

for (const mode of ['cancel', 'disconnect', 'lost-ack']) test('native SFTP interrupted save can be inspected without replay: ' + mode, options, async t => {
  const f = await fixture(t, mode), old = await f.request();
  await f.request('file', old.revision, 'new text', mode === 'cancel' ? 'cancel' : 'error');
  const current = await f.request(); assert.equal(current.bytes.toString(), mode === 'lost-ack' ? 'new text' : 'old');
  assert.equal(existsSync(path.join(f.dir, 'UNSAFE_RENAME')), false);
});

test('SFTP v3 limitation is explicit: ordinary atomic replacement separates hard links rather than modifying their other names', options, async t => {
  const f = await fixture(t); await link(path.join(f.dir, 'file'), path.join(f.dir, 'other-name'));
  const old = await f.request(); await f.request('file', old.revision, 'new');
  assert.equal(await readFile(path.join(f.dir, 'other-name'), 'utf8'), 'old'); assert.equal(await readFile(path.join(f.dir, 'file'), 'utf8'), 'new');
});
