import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
const require = createRequire(import.meta.url);
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const code = ts.transpileModule(readFileSync(new URL('../entry/src/main/ets/service/ssh/SshSessionManager.ets', import.meta.url), 'utf8'),
  { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;
const host = { id: 'host', hostname: 'dev.example', port: 22, username: 'dev', authentication: 'password' };
function harness(credentials) {
  const callbacks = new Map(); let timer = 0, nextHandle = 0;
  const handles = new Map(), closed = [], writes = [], auth = [], trusts = [], sizes = [], keys = new Map();
  const transport = {
    create() { const id = ++nextHandle; handles.set(id, { phase: 'connecting', message: 'connecting', fingerprint: '', keyType: '', output: '' }); return id; },
    poll(id) { const snap = { ...handles.get(id) }; handles.get(id).output = ''; return snap; },
    trust(id, fingerprint) { trusts.push([id, fingerprint]); return true; },
    authenticate(...args) { auth.push(args); return true; },
    write(...args) { writes.push(args); return true; }, resize(...args) { sizes.push(args); return true; },
    close(id) { closed.push(id); handles.delete(id); return true; }
  };
  const trustStore = { async get(endpoint) { return keys.get(endpoint) || ''; }, async put(endpoint, fingerprint) { keys.set(endpoint, fingerprint); } };
  const module = { exports: {} };
  runInNewContext(code, { exports: module.exports, setInterval(fn) { callbacks.set(++timer, fn); return timer; }, clearInterval(id) { callbacks.delete(id); } });
  const manager = new module.exports.SshSessionManager(transport, trustStore, credentials);
  function snapshot(id, phase, fingerprint = 'SHA256:verified', output = '') { handles.set(id, { phase, message: phase, fingerprint, keyType: 'Ed25519', output }); manager.tick(); }
  return { manager, snapshot, handles, closed, writes, auth, trusts, keys, trustStore, sizes, callbacks };
}
test('unknown host cannot authenticate before explicit trust on the negotiated session', async () => {
  const h = harness(); await h.manager.connect('tab', host, '~/project');
  h.snapshot(1, 'verify'); assert.equal(h.trusts.length, 0);
  assert.equal(h.manager.authenticate('tab', 'password', 'secret', ''), false);
  await h.manager.trust('tab'); assert.deepEqual(h.trusts[0], [1, 'SHA256:verified']);
  h.snapshot(1, 'auth'); assert.equal(h.manager.authenticate('tab', 'password', 'secret', ''), true);
  assert.equal(h.keys.get('[dev.example]:22'), 'SHA256:verified'); h.manager.dispose();
});
test('known matching fingerprint auto trusts, changed key requires a new explicit decision', async () => {
  const h = harness(); h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('one', host, '/'); h.snapshot(1, 'verify'); assert.equal(h.trusts.length, 1);
  await h.manager.connect('two', host, '/'); h.snapshot(2, 'verify', 'SHA256:changed');
  assert.equal(h.trusts.length, 1); assert.equal(h.manager.state('two').previousFingerprint, 'SHA256:verified');
  assert.equal(h.manager.authenticate('two', 'password', 'secret', ''), false); h.manager.dispose();
});
test('same hostname on another port never reuses host trust', async () => {
  const h = harness(); h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', { ...host, port: 2222 }, '/'); h.snapshot(1, 'verify');
  assert.equal(h.trusts.length, 0); h.manager.dispose();
});
test('cancel during trust lookup cannot create a late native connection', async () => {
  const h = harness(); let resolve;
  h.trustStore.get = () => new Promise(done => { resolve = done; });
  const pending = h.manager.connect('tab', host, '/'); h.manager.close('tab'); resolve(''); await pending;
  assert.equal(h.handles.size, 0); assert.equal(h.callbacks.size, 0);
});
test('unmounting a view leaves its terminal alive and output replay is byte-preserving', async () => {
  const h = harness(); await h.manager.connect('one', host, '/'); await h.manager.connect('two', host, '/');
  const received = []; const listener = (state, data) => received.push(data);
  h.manager.subscribe('one', listener); h.snapshot(1, 'ready', 'SHA256:a', '5L2g');
  h.manager.unsubscribe('one', listener); h.snapshot(1, 'ready', 'SHA256:a', '5aW9');
  assert.equal(h.closed.length, 0); assert.deepEqual(Array.from(h.manager.history('one')), ['5L2g', '5aW9']);
  assert.equal(h.manager.history('two').length, 0);
  h.manager.write('one', '\x03'); assert.deepEqual(h.writes, [[1, '\x03']]);
  h.manager.close('one'); assert.equal(h.handles.has(2), true); h.manager.dispose();
});
test('disconnect, EOF and reconnect release native handles and preserve independent sessions', async () => {
  const h = harness(); await h.manager.connect('one', host, '/'); await h.manager.connect('two', host, '/');
  h.snapshot(1, 'closed', '', 'bGFzdA=='); assert.equal(h.handles.has(1), false);
  assert.equal(h.manager.history('one')[0], 'bGFzdA==');
  await h.manager.connect('one', host, '/'); assert.equal(h.manager.history('one').length, 0);
  h.manager.resize('one', 120, 36); assert.deepEqual(h.sizes.at(-1), [3, 120, 36]);
  h.manager.disconnect('one'); assert.equal(h.manager.write('one', 'ls'), false);
  assert.equal(h.handles.has(2), true); h.manager.dispose(); assert.equal(h.callbacks.size, 0);
});
test('failed trust persistence does not authorize credential transmission', async () => {
  const h = harness(); h.trustStore.put = async () => { throw Error('disk full'); };
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify'); await h.manager.trust('tab');
  assert.equal(h.trusts.length, 0); assert.equal(h.manager.authenticate('tab', 'password', 'secret', ''), false); h.manager.dispose();
});

test('a failed trust write from an old connection cannot overwrite the reconnected terminal', async () => {
  const h = harness(); let reject;
  h.trustStore.put = () => new Promise((_, fail) => { reject = fail; });
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify');
  const old = h.manager.trust('tab'); await h.manager.connect('tab', host, '/');
  reject(Error('disk full')); await old;
  assert.equal(h.manager.state('tab').phase, 'connecting'); assert.equal(h.trusts.length, 0);
  h.manager.dispose();
});

test('saved credentials are used only after trust, once per connection; failed authentication never loops', async () => {
  let reads = 0;
  const h = harness({ async read(id, kind, unlock) { reads++; assert.equal(id, 'credential-1'); assert.equal(unlock, false); return { kind, secret: 'saved', passphrase: '' }; } });
  await h.manager.connect('tab', { ...host, credentialId: 'credential-1' }, '/'); h.snapshot(1, 'verify');
  assert.equal(reads, 0); await h.manager.trust('tab'); h.snapshot(1, 'auth'); await new Promise(setImmediate);
  assert.deepEqual(h.auth, [[1, 'dev', 'password', 'saved', '']]);
  h.snapshot(1, 'auth'); h.snapshot(1, 'auth'); await new Promise(setImmediate); assert.equal(reads, 1); h.manager.dispose();
});
test('disconnect/reconnect and manual authentication invalidate a pending saved credential lookup', async () => {
  for (const manual of [false, true]) {
    let resolve;
    const h = harness({ read() { return new Promise(r => { resolve = r; }); } }); h.keys.set('[dev.example]:22', 'SHA256:verified');
    await h.manager.connect('tab', { ...host, credentialId: 'credential-1' }, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
    if (manual) h.manager.authenticate('tab', 'password', 'manual', ''); else await h.manager.connect('tab', host, '/');
    resolve({ kind: 'password', secret: 'stale', passphrase: '' }); await new Promise(setImmediate);
    assert.equal(h.auth.some(args => args[3] === 'stale'), false);
    assert.equal(h.auth.length, manual ? 1 : 0); h.manager.dispose();
  }
});
test('locked vault stops automatic use and exposes an explicit unlock retry', async () => {
  const requests = []; const h = harness({ async read(id, kind, unlock) {
    requests.push(unlock); if (!unlock) throw Error('凭据库已锁定'); return { kind, secret: 'saved', passphrase: '' };
  } }); h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', { ...host, credentialId: 'credential-1' }, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
  await new Promise(setImmediate); h.manager.tick(); assert.match(h.manager.state('tab').message, /锁定/); assert.equal(h.auth.length, 0);
  await h.manager.useSaved('tab', true); assert.deepEqual(requests, [false, true]); assert.equal(h.auth.length, 1); h.manager.dispose();
});
