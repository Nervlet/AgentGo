import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { startDaemon, VERSION } from '../src/daemon.mjs';
import { JsonLineDecoder } from '../src/jsonl.mjs';

async function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-upgrade-guard-'));
  const daemon = await startDaemon({ dataDir: root });
  const socket = net.createConnection(daemon.paths.socket), pending = new Map(), events = []; let next = 0;
  t.after(async () => { socket.destroy(); await daemon.close(); fs.rmSync(root, { recursive: true, force: true }); });
  await new Promise((resolve, reject) => { socket.once('connect', resolve); socket.once('error', reject); });
  const decoder = new JsonLineDecoder(frame => {
    if (frame.event) { events.push(frame.event); return; }
    const item = pending.get(frame.id); if (!item) return;
    pending.delete(frame.id); clearTimeout(item.timer);
    frame.error ? item.reject(Object.assign(new Error(frame.error.message), frame.error)) : item.resolve(frame.result);
  }, error => { throw error; });
  socket.on('data', data => decoder.push(data));
  return { root, daemon, events, call(method, params = {}) { return new Promise((resolve, reject) => {
    const id = String(++next), timer = setTimeout(() => reject(new Error('RPC timeout: ' + method)), 3000);
    pending.set(id, { resolve, reject, timer }); socket.write(JSON.stringify({ v: 3, id, method, params }) + '\n');
  }); } };
}

test('inspection works across an API mismatch but cannot read, create, subscribe to or mutate a session', async t => {
  const f = await fixture(t);
  const hello = await f.call('hello', { protocolVersion: 3, apiVersion: 999, inspect: true });
  assert.equal(hello.apiVersion, 1); assert.equal(hello.inspectionOnly, true); assert.ok(hello.capabilities.includes('upgrade.monotonic'));
  for (const method of ['session.list', 'session.resume', 'session.subscribe', 'run.start', 'plugins.configure'])
    await assert.rejects(f.call(method, { sessionId: 'not-created', cwd: f.root }), { code: 'HANDSHAKE_REQUIRED' });
  assert.deepEqual(f.daemon.store.list(), []);
  await assert.rejects(f.call('server.shutdownIfIdle', { maintenance: true, expectedPid: hello.pid, targetVersion: VERSION }), { code: 'UPGRADE_NOT_NEWER' });
  assert.equal((await f.call('hello', { protocolVersion: 3, apiVersion: 1 })).inspectionOnly, false);
  assert.deepEqual((await f.call('session.list')).sessions, []);
});

test('inspection drops only its own event subscriptions and a failed hello also revokes maintenance access', async t => {
  const f = await fixture(t);
  await f.call('hello', { protocolVersion: 3, apiVersion: 1 });
  await f.call('session.resume', { sessionId: 'preserved', cwd: f.root });
  await f.call('hello', { protocolVersion: 3, inspect: true });
  f.daemon.store.append('preserved', null, 'message.delta', { messageId: 'x', delta: 'retained', contentIndex: 0, contentType: 'text' });
  await new Promise(resolve => setTimeout(resolve, 10)); assert.deepEqual(f.events, []);
  await assert.rejects(f.call('hello', { protocolVersion: 3, apiVersion: 2 }), { code: 'CLIENT_API_MISMATCH' });
  await assert.rejects(f.call('server.shutdownIfIdle', { maintenance: true, expectedPid: process.pid }), { code: 'HANDSHAKE_REQUIRED' });
  await f.call('hello', { protocolVersion: 3, apiVersion: 1 });
  assert.equal((await f.call('session.list')).sessions[0].sessionId, 'preserved');
});

test('automatic handover rejects same-version and downgrade targets and still requires maintenance intent plus PID', async t => {
  const f = await fixture(t); const hello = await f.call('hello', { protocolVersion: 3, inspect: true });
  for (const targetVersion of [VERSION, '0.0.1'])
    await assert.rejects(f.call('server.shutdownIfIdle', { maintenance: true, expectedPid: hello.pid, targetVersion }), { code: 'UPGRADE_NOT_NEWER' });
  for (const targetVersion of ['0.1.38-dev', '01.1.38', '9007199254740992.0.0'])
    await assert.rejects(f.call('server.shutdownIfIdle', { maintenance: true, expectedPid: hello.pid, targetVersion }), { code: 'INVALID_ARGUMENT' });
  for (const params of [{ targetVersion: '1.0.0' }, { maintenance: true, expectedPid: 0, targetVersion: '1.0.0' }])
    await assert.rejects(f.call('server.shutdownIfIdle', params), { code: 'MAINTENANCE_REQUIRED' });
  assert.equal((await f.call('hello', { protocolVersion: 3, inspect: true })).pid, hello.pid);
  assert.equal((await f.call('server.shutdownIfIdle', { maintenance: true, expectedPid: hello.pid, targetVersion: '1.0.0' })).stopping, true);
});
