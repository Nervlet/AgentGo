import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { EventEmitter } from 'node:events';
import { execFile } from 'node:child_process';
import { promisify } from 'node:util';
import { fileURLToPath } from 'node:url';
import { startDaemon } from '../src/daemon.mjs';
import { stopDaemon } from '../src/maintenance.mjs';

const exec = promisify(execFile);
const cli = fileURLToPath(new URL('../src/cli.mjs', import.meta.url));
function directory(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-maintenance-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return root;
}

test('CLI stop explicitly requests idle maintenance without changing or deleting session data', { timeout: 15000 }, async t => {
  const root = directory(t);
  const daemon = await startDaemon({ dataDir: root }); t.after(() => daemon.close());
  daemon.store.ensure({ sessionId: 'retained', cwd: root, title: 'Keep this chat' });
  const { stdout } = await exec(process.execPath, [cli, 'stop', '--data-dir', root], { timeout: 10000 });
  assert.match(stdout, /Idle shutdown acknowledged/);
  await daemon.close();
  assert.equal(fs.existsSync(daemon.paths.socket), false);
  assert.equal(fs.existsSync(path.join(root, 'control.sqlite3')), true);
  assert.equal(fs.existsSync(path.join(root, 'sessions', 'retained')), true);
});

test('explicit stop refuses a running task without stopping its worker or clearing its accepted request', { timeout: 10000 }, async t => {
  const root = directory(t);
  class Child extends EventEmitter {
    sent = [];
    send(message, done) { this.sent.push(message); done?.(); }
    kill() { this.emit('exit', 0); }
  }
  const child = new Child();
  const daemon = await startDaemon({ dataDir: root, runOptions: { sdkReady: () => true, workerFactory: () => child } });
  t.after(async () => { child.emit('message', { type: 'end' }); child.emit('exit', 0); await daemon.close(); });
  daemon.store.ensure({ sessionId: 'running', cwd: root });
  const accepted = daemon.runs.start({ sessionId: 'running', requestId: 'one', prompt: 'Inspect',
    model: { provider: 'deepseek', modelId: 'deepseek-flash' }, credential: { apiKey: 'synthetic-test-key' } });
  await assert.rejects(stopDaemon(daemon.paths.socket), { code: 'UPGRADE_BUSY' });
  assert.equal(daemon.runs.active.size, 1);
  assert.equal(daemon.store.snapshot('running').activeRunId, accepted.runId);
  assert.equal(daemon.runs.lookup({ sessionId: 'running', requestId: 'one' }).runId, accepted.runId);
  assert.deepEqual(child.sent.map(message => message.type), ['start']);
  assert.equal(fs.existsSync(daemon.paths.socket), true);
});

test('stop against a missing socket never starts a daemon or creates service data', async t => {
  const root = directory(t);
  await assert.rejects(stopDaemon(path.join(root, 'absent.sock')), { code: 'ENOENT' });
  assert.deepEqual(fs.readdirSync(root), []);
});

test('maintenance timeouts close their connection instead of leaving a pending shutdown or retrying', async t => {
  const root = directory(t); const sockets = new Set(); let frames = 0;
  const server = net.createServer(socket => {
    sockets.add(socket); socket.on('data', () => frames++); socket.on('close', () => sockets.delete(socket));
  });
  t.after(async () => { for (const socket of sockets) socket.destroy(); await new Promise(resolve => server.close(resolve)); });
  const address = path.join(root, 'silent.sock');
  await new Promise(resolve => server.listen(address, resolve));
  await assert.rejects(stopDaemon(address, { timeoutMs: 50 }), /timed out/);
  await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal(frames, 1, 'only the hello probe is sent, never a speculative shutdown');
  assert.equal(sockets.size, 0);
});
