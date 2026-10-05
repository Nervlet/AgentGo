import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const timers = new Map(); let nextTimerId = 0;
const { PortForwarding, validateForwardRule } = loadEts('entry/src/main/ets/core/forwarding/PortForwarding.ets', {}, {
  setTimeout: (fn, _ms) => { const id = ++nextTimerId; timers.set(id, fn); return id; },
  clearTimeout: (id) => { timers.delete(id); }
});
const pendingTimers = () => timers.size;
const runTimers = () => { const pending = Array.from(timers.entries()); pending.forEach(([id]) => timers.delete(id)); pending.forEach(([, fn]) => fn()); };
const ticks = async (count = 8) => { for (let i = 0; i < count; i++) await Promise.resolve(); };
const host = { id: 'one', name: 'Server', hostname: 'server', port: 22, username: 'user', authentication: 'password' };
const rule = (id = 'a', fields = {}) => ({ id, name: 'Development', hostId: 'one', direction: 'local',
  bindAddress: '127.0.0.1', listenPort: 8080, targetHost: '127.0.0.1', targetPort: 3000, ...fields });
const state = (phase, fields = {}) => ({ phase, message: phase, fingerprint: '', previousFingerprint: '', keyType: '', generation: 1, ...fields });
const plain = value => JSON.parse(JSON.stringify(value));
function harness(initial = []) {
  const connections = []; let stored = initial, saveError = false, allowed = true;
  const manager = new PortForwarding({ load: () => stored, save: value => {
    if (saveError) throw Error('disk full'); stored = plain(value);
  } }, (config, notify) => {
    const connection = { config, notify, opens: 0, closes: 0,
      async open(profile) { this.opens++; this.host = profile; notify(state('connecting')); },
      close() { this.closes++; notify(state('error', { message: 'closed by user' })); }
    };
    connections.push(connection); return connection;
  }, () => { if (!allowed) throw Error('membership required'); });
  manager.setHosts([host]);
  return { manager, connections, stored: () => stored, failSave: () => { saveError = true; }, deny: () => { allowed = false; } };
}

test('rules validate ports and endpoints without accepting URLs or unsafe bind addresses', () => {
  assert.equal(validateForwardRule(rule('a', { name: ' Dev ', targetHost: ' localhost ' })).name, 'Dev');
  for (const invalid of [{ listenPort: 0 }, { listenPort: 65536 }, { targetPort: 2.5 }, { targetPort: NaN },
    { targetHost: 'https://server' }, { targetHost: 'a\0b' }, { targetHost: 'two hosts' },
    { bindAddress: '8.8.8.8' }, { direction: 'socks' }]) assert.throws(() => validateForwardRule(rule('a', invalid)));
});

test('saved rules start stopped after reopening; list snapshots cannot mutate live settings or auth state', async () => {
  const h = harness(); h.manager.save(rule()); await h.manager.start('a');
  const incoming = state('verify', { fingerprint: 'trusted?', requiresInteraction: true });
  h.connections[0].notify(incoming); incoming.phase = 'ready';
  const snapshot = h.manager.list(); snapshot[0].rule.targetPort = 1; snapshot[0].state.phase = 'ready';
  assert.equal(h.manager.list()[0].state.phase, 'verify'); assert.equal(h.manager.list()[0].rule.targetPort, 3000);
  assert.equal(harness(h.stored()).manager.list()[0].state.phase, 'idle');
  assert.equal(h.stored()[0].fingerprint, undefined);
});

test('start is idempotent; late authentication/errors cannot replace a restarted connection', async () => {
  const h = harness([rule()]); await Promise.all([h.manager.start('a'), h.manager.start('a')]);
  assert.equal(h.connections.length, 1); assert.equal(h.connections[0].opens, 1);
  h.manager.stop('a'); assert.equal(h.connections[0].closes, 1); assert.equal(h.manager.list()[0].state.phase, 'idle');
  await h.manager.start('a'); h.connections[0].notify(state('ready'));
  h.connections[0].notify(state('error')); assert.equal(h.manager.connection('a'), h.connections[1]);
  assert.equal(h.manager.list()[0].state.phase, 'connecting');
  h.connections[1].notify(state('ready')); assert.equal(h.manager.list()[0].state.phase, 'ready');
});

test('persist failure preserves running mappings and saved rule; active rule cannot be edited', async () => {
  const h = harness([rule()]); await h.manager.start('a');
  assert.throws(() => h.manager.save(rule('a', { targetPort: 4000 })), /先停止/);
  h.failSave(); assert.throws(() => h.manager.remove('a'), /disk full/);
  assert.equal(h.connections[0].closes, 0); assert.equal(h.manager.list().length, 1);
  h.manager.stop('a'); assert.throws(() => h.manager.save(rule('a', { targetPort: 4000 })), /disk full/);
  assert.equal(h.manager.list()[0].rule.targetPort, 3000);
});

test('port conflicts apply to the actual listening side, independently of project or SSH profile', async () => {
  const h = harness(); h.manager.setHosts([host, { ...host, id: 'two', hostname: 'other' }, { ...host, id: 'alias' }]);
  h.manager.save(rule()); h.manager.save(rule('b', { hostId: 'two' })); await h.manager.start('a');
  await assert.rejects(h.manager.start('b'), /监听端口/);
  h.manager.save(rule('c', { direction: 'remote' })); h.manager.save(rule('d', { direction: 'remote', hostId: 'two' }));
  h.manager.save(rule('e', { direction: 'remote', hostId: 'alias' }));
  await h.manager.start('c'); await h.manager.start('d'); await assert.rejects(h.manager.start('e'), /监听端口/);
});

test('host renaming preserves live mappings; address changes/removal close them; disposal releases all', async () => {
  const h = harness([rule()]); await h.manager.start('a');
  h.manager.setHosts([{ ...host, name: 'Renamed' }]); assert.equal(h.connections[0].closes, 0);
  h.manager.setHosts([{ ...host, hostname: 'replacement' }]); assert.equal(h.connections[0].closes, 1);
  await h.manager.start('a'); h.manager.setHosts([{ ...host, removed: true }]); assert.equal(h.connections[1].closes, 1);
  await assert.rejects(h.manager.start('a'), /不可用/);
  h.manager.setHosts([host]); await h.manager.start('a'); h.manager.dispose(); assert.equal(h.connections[2].closes, 1);
});

test('invalid saved configurations are not overwritten and access denial creates no SSH connection', async () => {
  const broken = harness([rule('a', { listenPort: 0 })]); assert.match(broken.manager.loadError, /原配置已保留/);
  assert.throws(() => broken.manager.save(rule()), /原配置已保留/);
  assert.throws(() => broken.manager.remove('a'), /原配置已保留/);
  const h = harness([rule()]); h.deny(); await assert.rejects(h.manager.start('a'), /membership/);
  assert.equal(h.connections.length, 0);
});

test('failed open releases the connection and allows an explicit retry', async () => {
  const manager = new PortForwarding({ load: () => [rule()], save() {} }, () => ({
    open() { throw Error('cannot connect'); }, close() {}
  }));
  manager.setHosts([host]); await manager.start('a'); assert.equal(manager.connection('a'), undefined);
  assert.equal(manager.list()[0].state.phase, 'error'); assert.equal(manager.list()[0].state.message, 'cannot connect');
});

test('returning to the foreground restarts mappings that dropped in the background', async () => {
  timers.clear();
  const h = harness([rule()]); await h.manager.start('a'); h.connections[0].notify(state('ready'));
  h.manager.foreground(false);
  h.connections[0].notify(state('error', { message: 'socket closed' }));
  assert.equal(pendingTimers(), 0); assert.equal(h.connections.length, 1);
  h.manager.foreground(true); await ticks();
  assert.equal(h.connections.length, 2); assert.equal(h.connections[1].opens, 1);
  h.connections[1].notify(state('ready')); assert.equal(h.manager.list()[0].state.phase, 'ready');
});

test('foreground drops retry a bounded number of times and never revive a stopped mapping', async () => {
  timers.clear();
  const h = harness([rule()]); await h.manager.start('a'); h.connections[0].notify(state('ready'));
  for (let attempt = 0; attempt < 4; attempt++) {
    h.connections.at(-1).notify(state('error', { message: 'drop' }));
    assert.equal(pendingTimers(), 1);
    runTimers(); await ticks();
    assert.equal(h.connections.length, attempt + 2);
  }
  h.connections.at(-1).notify(state('error', { message: 'drop' }));
  assert.equal(pendingTimers(), 0); assert.equal(h.connections.length, 5);
  h.connections.at(-1).notify(state('ready'));
  h.manager.stop('a');
  h.connections.at(-1).notify(state('error', { message: 'late drop' }));
  assert.equal(pendingTimers(), 0);
  h.manager.foreground(true); await ticks();
  assert.equal(h.connections.length, 5);
});

test('disposal and manual stop clear pending automatic retries', async () => {
  timers.clear();
  const h = harness([rule()]); await h.manager.start('a'); h.connections[0].notify(state('ready'));
  h.connections[0].notify(state('error', { message: 'drop' }));
  assert.equal(pendingTimers(), 1);
  h.manager.stop('a'); assert.equal(pendingTimers(), 0);
  h.manager.foreground(true); await ticks(); assert.equal(h.connections.length, 1);
  await h.manager.start('a'); h.connections[1].notify(state('error', { message: 'drop' }));
  assert.equal(pendingTimers(), 1);
  h.manager.dispose(); assert.equal(pendingTimers(), 0);
  runTimers(); await ticks(); assert.equal(h.connections.length, 2);
});
