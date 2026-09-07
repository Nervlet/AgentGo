import { mkdtemp, readFile, rm, chmod } from 'node:fs/promises';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const root = await mkdtemp(path.join(tmpdir(), 'nervlet-ssh-test-'));
const python = process.env.NERVLET_TEST_PYTHON || path.join(repo, '.ssh-test/venv/bin/python');
const probe = process.env.NERVLET_SSH_PROBE || path.join(repo, '.ssh-test/ssh-probe-mac');
const generated = spawnSync(path.join(repo, '.ssh-test/key-probe-mac'), ['generate', path.join(root, 'generated_key')], { encoding: 'utf8' });
if (generated.status !== 0) { await rm(root, { recursive: true, force: true }); throw new Error('Build the native key probe before running the fixture'); }
await chmod(path.join(root, 'generated_key'), 0o600);
const server = spawn(python, [path.join(repo, 'tests/ssh/fixture.py'), root, '127.0.0.1'], { stdio: ['ignore', 'ignore', 'pipe'] });
let failure = ''; server.stderr.on('data', data => { failure += data; });
server.on('error', error => { failure = error.message; });
try {
  let meta;
  for (let attempt = 0; attempt < 100; attempt++) {
    try { meta = JSON.parse(await readFile(path.join(root, 'server.json'), 'utf8')); break; } catch {}
    if (failure) throw new Error(failure);
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  if (!meta) throw new Error('Fixture startup timed out');
  for (const [kind, key, phrase] of [['password', 'password', 'empty'], ['privateKey', 'client_key', 'empty'], ['privateKey', 'client_key_encrypted', 'passphrase'], ['privateKey', 'generated_key', 'empty']]) {
    const result = spawnSync(probe, ['127.0.0.1', String(meta.port), kind, meta.fingerprint, path.join(root, key), path.join(root, phrase)], { encoding: 'utf8', timeout: 45000 });
    process.stdout.write('[' + key + '] ' + (result.stdout || ''));
    if (result.status !== 0) throw new Error(result.stderr || result.error?.message || 'Probe failed');
  }
} finally {
  if (server.pid && server.exitCode === null) { const stopped = once(server, 'exit'); server.kill('SIGTERM'); await stopped; }
  await rm(root, { recursive: true, force: true });
}
