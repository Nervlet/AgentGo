import { mkdtemp, readFile, rm, stat } from 'node:fs/promises';
import { spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const repo = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../..');
const root = await mkdtemp(path.join(tmpdir(), 'nervlet-ssh-data-test-'));
const python = process.env.NERVLET_TEST_PYTHON || path.join(repo, '.ssh-test/venv/bin/python');
const probe = path.join(repo, '.ssh-test/ssh-data-probe-mac');
const server = spawn(python, [path.join(repo, 'tests/ssh/data-fixture.py'), root], { stdio: ['ignore', 'ignore', 'pipe'] });
let failure = ''; server.stderr.on('data', data => { failure += data; });
server.on('error', error => { failure = error.message; });
try {
  let meta;
  for (let attempt = 0; attempt < 100; attempt++) {
    try { meta = JSON.parse(await readFile(path.join(root, 'server.json'), 'utf8')); break; } catch {}
    if (failure) throw new Error(failure);
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  if (!meta) throw new Error('Data fixture startup timed out');
  const result = spawnSync(probe, [String(meta.port), meta.fingerprint, path.join(root, 'password'), root],
    { encoding: 'utf8', timeout: 90000 });
  process.stdout.write(result.stdout || '');
  if (result.status !== 0) throw new Error(result.stderr || result.error?.message || 'Data probe failed');
  const mode = (await stat(path.join(root, 'upload.bin'))).mode & 0o777;
  if (mode !== 0o600) throw new Error('Uploaded file permissions were not 0600');
  console.log('PASS SFTP file mode 0600');
} finally {
  if (server.pid && server.exitCode === null) { const stopped = once(server, 'exit'); server.kill('SIGTERM'); await stopped; }
  await rm(root, { recursive: true, force: true });
}
