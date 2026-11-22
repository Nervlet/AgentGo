import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import net from 'node:net';
import { EventEmitter } from 'node:events';
import { RuntimeUpdateGate } from '../src/runtime-update.mjs';
import { startDaemon } from '../src/daemon.mjs';
import { JsonLineDecoder } from '../src/jsonl.mjs';

const maintenance = { maintenance: true, expectedPid: process.pid, targetVersion: '9.0.0' };
const model = { provider: 'deepseek', modelId: 'deepseek-flash' };
const credential = { apiKey: 'synthetic-test-key' };
class Child extends EventEmitter {
  sent = [];
  send(message, done) { this.sent.push(message); done?.(); }
  kill() { this.emit('exit', 0); }
}
async function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-runtime-drain-')), children = [], clients = [];
  const daemon = await startDaemon({ dataDir: root, runOptions: { sdkReady: () => true, workerFactory: () => {
    const child = new Child(); children.push(child); return child;
  } } });
  t.after(async () => {
    for (const child of children) { child.emit('message', { type: 'end' }); child.emit('exit', 0); }
    for (const client of clients) client.socket.destroy();
    await daemon.close(); fs.rmSync(root, { recursive: true, force: true });
  });
  async function client(inspect = false) {
    const socket = net.createConnection(daemon.paths.socket), pending = new Map(), events = []; let next = 0;
    await new Promise((resolve, reject) => { socket.once('connect', resolve); socket.once('error', reject); });
    const decoder = new JsonLineDecoder(frame => {
      if (frame.event) { events.push(frame.event); return; }
      const item = pending.get(frame.id); if (!item) return;
      pending.delete(frame.id); clearTimeout(item.timer);
      frame.error ? item.reject(Object.assign(new Error(frame.error.message), frame.error)) : item.resolve(frame.result);
    }, () => {});
    socket.on('data', data => decoder.push(data)); socket.on('error', () => {});
    const value = { socket, events, call(method, params = {}) { return new Promise((resolve, reject) => {
      const id = String(++next), timer = setTimeout(() => reject(new Error('RPC timeout: ' + method)), 3000);
      pending.set(id, { resolve, reject, timer }); socket.write(JSON.stringify({ v: 3, id, method, params }) + '\n');
    }); } };
    clients.push(value); await value.call('hello', { protocolVersion: 3, apiVersion: inspect ? 999 : 1, inspect }); return value;
  }
  return { root, daemon, children, client };
}

test('drain leases expire, release on owner loss, and select the newest prepared target without downgrade', () => {
  let now = 0;
  const gate = new RuntimeUpdateGate('0.1.38', { now: () => now, leaseMs: 100 });
  gate.begin('one', { ...maintenance, targetVersion: '0.1.39' });
  assert.throws(() => gate.admit(), { code: 'SERVER_UPDATING' });
  gate.begin('two', { ...maintenance, targetVersion: '0.1.40' });
  assert.equal(gate.target(), '0.1.40');
  assert.throws(() => gate.checkHandover('0.1.39'), { code: 'UPGRADE_NOT_NEWER' });
  gate.release('two'); assert.equal(gate.target(), '0.1.39');
  now = 100; assert.doesNotThrow(() => gate.admit()); assert.equal(gate.target(), undefined);
  for (const params of [{}, { ...maintenance, expectedPid: 0 }, { ...maintenance, targetVersion: '0.1.38' }])
    assert.throws(() => gate.begin('bad', params));
  assert.equal(gate.target(), undefined);
});

test('draining preserves live events, reads, accepted requests and stop controls while rejecting only new work', async t => {
  const f = await fixture(t), chat = await f.client(), updater = await f.client(true);
  await chat.call('session.resume', { sessionId: 'active', cwd: f.root, title: 'Keep visible' });
  const params = { sessionId: 'active', requestId: 'one', prompt: 'Inspect', model, credential };
  const accepted = await chat.call('run.start', params);
  const state = (await updater.call('server.prepareUpdate', maintenance)).runtimeUpdate;
  assert.equal(state.blockedSessions[0].title, 'Keep visible');
  await assert.rejects(updater.call('session.list'), { code: 'HANDSHAKE_REQUIRED' });
  f.children[0].emit('message', { type: 'event', eventType: 'message.delta', data: {
    messageId: 'live', delta: 'Still streaming', contentIndex: 0, contentType: 'text'
  } });
  assert.equal((await chat.call('session.read', { sessionId: 'active' })).activeRunId, accepted.runId);
  assert.ok(chat.events.some(event => event.data.delta === 'Still streaming'));
  assert.equal((await chat.call('run.start', params)).duplicate, true);
  await assert.rejects(chat.call('run.start', { ...params, requestId: 'new' }), { code: 'SERVER_UPDATING' });
  await assert.rejects(chat.call('command.start', { jobId: 'new-command', sourceSessionId: 'global', cwd: f.root, command: 'printf no' }), { code: 'SERVER_UPDATING' });
  assert.equal(f.children.length, 1);
  await assert.rejects(updater.call('server.shutdownIfIdle', maintenance), { code: 'UPGRADE_BUSY' });
  assert.equal((await chat.call('run.stop', { sessionId: 'active', runId: accepted.runId })).requested, true);
  f.children[0].emit('message', { type: 'end' }); f.children[0].emit('exit', 0);
  assert.deepEqual((await updater.call('server.updateStatus')).runtimeUpdate.blockedSessions, []);
  assert.equal((await updater.call('server.shutdownIfIdle', maintenance)).stopping, true);
});

test('terminal queue dismissal stays available while draining, notifies other clients and leaves the live run alone',async t=>{
 const f=await fixture(t),chat=await f.client(),peer=await f.client(),updater=await f.client(true);
 const hello=await chat.call('hello',{protocolVersion:3,apiVersion:1});assert.ok(hello.capabilities.includes('runs.queue.dismiss'));
 await chat.call('session.resume',{sessionId:'reviewed',cwd:f.root});
 await peer.call('session.resume',{sessionId:'reviewed',cwd:f.root});
 f.daemon.store.append('reviewed','old-run','session.queue',{queue:[{requestId:'old-q',runId:'old-run',mode:'followUp',prompt:'Check later',status:'interrupted'}]});
 const active=await chat.call('run.start',{sessionId:'reviewed',requestId:'new',prompt:'New work',model,credential});
 await updater.call('server.prepareUpdate',maintenance);
 const sent=f.children[0].sent.length;
 const removed=await chat.call('run.queueDismiss',{sessionId:'reviewed',runId:'old-run',requestId:'old-q'});
 assert.equal(removed.removed,true);const snapshot=await chat.call('session.read',{sessionId:'reviewed'});
 assert.deepEqual(snapshot.queue,[]);assert.equal(snapshot.activeRunId,active.runId);assert.equal(f.children[0].sent.length,sent);
 await new Promise(setImmediate);assert.ok(peer.events.some(event=>event.type==='session.queue'&&event.data.queue.length===0));
 await assert.rejects(updater.call('run.queueDismiss',{sessionId:'reviewed',runId:'old-run',requestId:'old-q'}),{code:'HANDSHAKE_REQUIRED'});
});
test('closing the updater immediately reopens admission and does not disconnect another device', async t => {
  const f = await fixture(t), chat = await f.client(), updater = await f.client(true);
  await updater.call('server.prepareUpdate', maintenance);
  updater.socket.destroy(); await new Promise(resolve => setTimeout(resolve, 20));
  assert.equal((await chat.call('server.updateStatus')).runtimeUpdate.targetVersion, undefined);
  await chat.call('session.resume', { sessionId: 'after-close', cwd: f.root });
  assert.equal((await chat.call('run.start', { sessionId: 'after-close', requestId: 'one', prompt: 'Inspect', model, credential })).accepted, true);
});

test('an admission already preparing when drain begins must finish safely before idle handover', async t => {
  const f = await fixture(t), chat = await f.client(), updater = await f.client(true);
  await chat.call('session.resume', { sessionId: 'preparing', cwd: f.root });
  let release; const gate = new Promise(resolve => { release = resolve; });
  f.daemon.plugins.prepare = () => gate;
  const started = chat.call('run.start', { sessionId: 'preparing', requestId: 'one', prompt: 'Inspect', model, credential });
  await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal((await updater.call('server.prepareUpdate', maintenance)).runtimeUpdate.admissions, 1);
  await assert.rejects(updater.call('server.shutdownIfIdle', maintenance), { code: 'UPGRADE_BUSY' });
  release(); assert.equal((await started).accepted, true); assert.equal(f.children.length, 1);
});
