import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const host = { id: 'one', name: 'Server', hostname: 'host.test', port: 22, username: 'dev', authentication: 'privateKey', credentialId: 'key' };
const flush = async () => { for (let i = 0; i < 15; i++) await Promise.resolve(); };
const cache = loadEts('entry/src/main/ets/core/agent/RemoteInstallationCache.ets', {
  '@kit.CoreFileKit': { fileIo: {} }, '@kit.ArkTS': { util: {} }
});
function fixture(factoryHook) {
  const { RemoteRuntimeUpdates: service } = loadEts('entry/src/main/ets/core/agent/RemoteRuntimeUpdates.ets', { './RemoteInstallationCache': cache });
  const clients = [], events = [];
  service.configure(progress => {
    let resolve, reject;
    const promise = new Promise((a, b) => { resolve = a; reject = b; });
    const client = { progress, resolve, reject, disposed: 0, requested: 0,
      request() { this.requested++; return promise; }, dispose() { this.disposed++; } };
    clients.push(client); factoryHook?.(service, client); return client;
  });
  service.subscribe((key, completed) => events.push({ key, completed }));
  return { service, clients, events };
}

test('update preparation is deferred, deduplicated across profiles and independent of any conversation transport', async () => {
  const h = fixture(); h.service.request(host); h.service.request({ ...host, id: 'alias', name: 'Other label' });
  assert.equal(h.clients.length, 0); await flush(); assert.equal(h.clients.length, 1);
  h.clients[0].progress('waiting', { blockedSessions: [{ sessionId: 'run', title: '我的长任务' }], commandJobs: 2, pluginBusy: true, admissions: 0 });
  const view = h.service.view({ ...host, id: 'alias' });
  assert.equal(view.phase, 'waiting'); assert.equal(view.blockedTitles[0], '我的长任务'); assert.equal(view.commandJobs, 2);
  view.blockedTitles[0] = 'changed'; assert.equal(h.service.view(host).blockedTitles[0], '我的长任务');
  h.clients[0].resolve({}); await flush();
  assert.equal(h.service.view(host), undefined); assert.equal(h.events.filter(event => event.completed).length, 1);
  assert.equal(h.clients[0].disposed, 1); h.service.dispose();
});

test('backgrounding releases the updater and its drain lease; foreground resumes without accepting stale callbacks', async () => {
  const h = fixture(); h.service.request(host); await flush();
  h.service.foreground(false); assert.equal(h.clients[0].disposed, 1); assert.equal(h.service.view(host).phase, 'paused');
  h.clients[0].progress('switching'); h.clients[0].reject(new Error('late close')); await flush();
  assert.equal(h.service.view(host).phase, 'paused');
  h.service.foreground(true); await flush(); assert.equal(h.clients.length, 2);
  h.clients[0].progress('error'); assert.equal(h.service.view(host).phase, 'preparing');
  h.clients[1].resolve({}); await flush(); assert.equal(h.service.view(host), undefined); h.service.dispose();
});

test('failures stay inline and explicit retry creates a fresh inspection instead of replaying a shutdown', async () => {
  const h = fixture(); h.service.request(host); await flush();
  h.clients[0].reject(new Error('network unavailable')); await flush();
  assert.equal(h.service.view(host).phase, 'error'); assert.equal(h.service.view(host).error, 'network unavailable');
  h.service.request(host); await flush(); assert.equal(h.clients.length, 1);
  h.service.request(host, true); await flush(); assert.equal(h.clients.length, 2);
  h.clients[1].resolve({}); await flush(); assert.equal(h.service.view(host), undefined); h.service.dispose();
});

test('host removal or identity change disposes old work and cannot publish into the replacement host', async () => {
  const h = fixture(); h.service.request(host); await flush();
  const changed = { ...host, hostname: 'different.test' }; h.service.setHosts([changed]);
  assert.equal(h.clients[0].disposed, 1); assert.equal(h.service.view(host), undefined);
  h.clients[0].resolve({}); await flush(); assert.equal(h.events.filter(event => event.completed).length, 0);
  h.service.request(changed); await flush(); assert.equal(h.clients.length, 2); h.service.dispose();
});

test('synchronous cancellation during factory progress never opens a stale SSH connection', async () => {
  const h = fixture((service, client) => { client.progress('waiting'); service.foreground(false); });
  h.service.request(host); await flush(); assert.equal(h.clients[0].requested, 0); assert.equal(h.clients[0].disposed, 1);
  assert.equal(h.service.view(host).phase, 'paused'); h.service.dispose();
});

test('a factory failure is reported rather than leaving a permanent preparing spinner', async () => {
  const { RemoteRuntimeUpdates: service } = loadEts('entry/src/main/ets/core/agent/RemoteRuntimeUpdates.ets', { './RemoteInstallationCache': cache });
  service.configure(() => { throw new Error('cannot initialize transport'); });
  service.request(host); await flush(); assert.equal(service.view(host).phase, 'error'); service.dispose();
});
