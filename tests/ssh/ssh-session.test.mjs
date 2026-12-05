import { compileEts } from '../helpers/ets-loader.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
const code = compileEts(readFileSync(new URL('../../entry/src/main/ets/core/ssh/SshSessionManager.ets', import.meta.url), 'utf8'));
const host = { id: 'host', hostname: 'dev.example', port: 22, username: 'dev', authentication: 'password' };
test('new terminal connections preserve existing live handles and history', async () => {
  const h = harness(); await h.manager.connect('existing', host, '/'); h.snapshot(1, 'ready', 'SHA256:verified', 'retained');
  await h.manager.connect('new', host, '/'); assert.equal(h.manager.state('new').phase, 'connecting');
  assert.equal(h.handles.size, 2);
  assert.equal(h.closed.length, 0);
  assert.deepEqual(Array.from(h.manager.history('existing')), ['retained']); h.manager.dispose();
});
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
  runEts(code, { exports: module.exports, setInterval(fn) { callbacks.set(++timer, fn); return timer; }, clearInterval(id) { callbacks.delete(id); } });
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
test('the HiShell preset opens a normal PTY with trusted public-key authentication only', async () => {
  const reads = [];
  const h = harness({ async read(id, kind, _unlock, local) { reads.push([id, kind, local]); return { kind, secret: 'key fixture', passphrase: '' }; } });
  await h.manager.connect('tab', { ...host, hostname: '127.0.0.1', port: 8022, username: 'ohos',
    authentication: 'privateKey', localEnvironment: 'hishell' }, '~/');
  h.snapshot(1, 'verify'); assert.equal(reads.length, 0);
  await h.manager.trust('tab'); h.snapshot(1, 'auth');
  assert.equal(h.manager.authenticate('tab', 'password', 'password fixture', ''), false);
  assert.equal(h.manager.selectCredential('tab', 'saved-password', 'password'), false);
  assert.equal(h.manager.selectCredential('tab', 'key', 'privateKey'), true);
  await new Promise(setImmediate);
  assert.deepEqual(reads, [['key', 'privateKey', true]]);
  assert.deepEqual(h.auth, [[1, 'ohos', 'privateKey', 'key fixture', '']]);
  h.snapshot(1, 'ready'); assert.equal(h.manager.write('tab', 'pwd\r'), true);
  h.manager.dispose();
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

test('connection test uses the form password only after trust and never retries it automatically', async () => {
  const h = harness({ read() { throw Error('should not use an old saved password'); } });
  await h.manager.connect('test', { ...host, credentialId: 'old' }, '/', 'from-form');
  h.snapshot(1, 'verify'); assert.deepEqual(h.auth, []);
  await h.manager.trust('test'); h.snapshot(1, 'auth');
  h.snapshot(1, 'auth');
  assert.deepEqual(h.auth, [[1, 'dev', 'password', 'from-form', '']]);
  h.manager.close('test');
  await h.manager.connect('other', host, '/');
  h.snapshot(2, 'verify'); h.snapshot(2, 'auth');
  assert.equal(h.auth.length, 1);
  h.manager.dispose();
});

test('saved credentials are used only after trust, once per connection; failed authentication never loops', async () => {
  let reads = 0;
  const h = harness({ async read(id, kind, unlock) { reads++; assert.equal(id, 'credential-1'); assert.equal(unlock, true); return { kind, secret: 'saved', passphrase: '' }; } });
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
test('automatic vault unlock happens once; cancellation waits for explicit retry', async () => {
  const requests = []; let cancelled = true;
  const h = harness({ async read(id, kind, unlock) {
    requests.push(unlock); if (cancelled) throw Error('未完成身份验证'); return { kind, secret: 'saved', passphrase: '' };
  } }); h.keys.set('[dev.example]:22', 'SHA256:verified');
  const configured = { ...host, credentialId: 'credential-1' };
  await h.manager.ensureConnected('tab', configured, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
  await new Promise(setImmediate); h.manager.tick(); await h.manager.ensureConnected('tab', configured, '/');
  assert.match(h.manager.state('tab').message, /身份验证/); assert.equal(h.auth.length, 0);
  assert.deepEqual(requests, [true]); cancelled = false;
  await h.manager.useSaved('tab', true); assert.deepEqual(requests, [true, true]); assert.equal(h.auth.length, 1); h.manager.dispose();
});

test('selecting a credential immediately authenticates without a second confirmation', async () => {
  const reads = [];
  const h = harness({ async read(id, kind, unlock) {
    reads.push([id, kind, unlock]); return { kind, secret: 'chosen-secret', passphrase: '' };
  } });
  h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
  assert.equal(h.manager.selectCredential('tab', 'key-2', 'privateKey'), true);
  assert.equal(h.manager.state('tab').credentialId, 'key-2');
  assert.equal(h.manager.state('tab').credentialKind, 'privateKey');
  assert.equal(h.manager.state('tab').credentialBusy, true);
  await new Promise(setImmediate);
  assert.deepEqual(reads, [['key-2', 'privateKey', true]]);
  assert.deepEqual(h.auth, [[1, 'dev', 'privateKey', 'chosen-secret', '']]);
  assert.equal(h.manager.state('tab').phase, 'authenticating');
  h.snapshot(1, 'auth'); h.snapshot(1, 'auth'); await new Promise(setImmediate);
  assert.equal(reads.length, 1); h.manager.dispose();
});

test('credential selection is limited to a live authentication page and validates the selected type', async () => {
  const h = harness();
  assert.equal(h.manager.selectCredential('missing', 'key', 'privateKey'), false);
  assert.equal(h.manager.hasSession('missing'), false);
  await h.manager.connect('tab', host, '/');
  assert.equal(h.manager.selectCredential('tab', 'key', 'privateKey'), false);
  h.snapshot(1, 'verify');
  assert.equal(h.manager.selectCredential('tab', 'key', 'privateKey'), false);
  await h.manager.trust('tab'); h.snapshot(1, 'auth');
  for (const [id, kind] of [['', 'password'], ['key', 'unsupported']]) {
    assert.equal(h.manager.selectCredential('tab', id, kind), false);
  }
  assert.equal(h.manager.selectCredential('tab', 'password-1', 'password'), true);
  h.snapshot(1, 'ready');
  assert.equal(h.manager.selectCredential('tab', 'key', 'privateKey'), false);
  h.manager.disconnect('tab');
  assert.equal(h.manager.selectCredential('tab', 'key', 'privateKey'), false);
  h.manager.dispose();
});

test('manual authentication invalidates an explicitly selected credential read and clears its stale secret', async () => {
  let resolve;
  const h = harness({ read() { return new Promise(done => { resolve = done; }); } });
  h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
  assert.equal(h.manager.selectCredential('tab', 'selected-password', 'password'), true);
  const pending = h.manager.useSaved('tab', true);
  assert.equal(h.manager.state('tab').credentialBusy, true);
  assert.equal(h.manager.selectCredential('tab', 'other', 'password'), false);
  assert.equal(h.manager.authenticate('tab', 'password', 'manual-secret', ''), true);
  const stale = { kind: 'password', secret: 'stale-secret', passphrase: 'stale-phrase' };
  resolve(stale); await pending;
  assert.deepEqual(h.auth, [[1, 'dev', 'password', 'manual-secret', '']]);
  assert.equal(stale.secret, ''); assert.equal(stale.passphrase, '');
  assert.equal(h.manager.state('tab').credentialBusy, false);
  h.manager.dispose();
});

test('a failed selected credential read cannot replace manual authentication with its stale error', async () => {
  let reject;
  const h = harness({ read() { return new Promise((_resolve, fail) => { reject = fail; }); } });
  h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
  h.manager.selectCredential('tab', 'selected-password', 'password');
  const pending = h.manager.useSaved('tab', true);
  h.manager.authenticate('tab', 'password', 'manual-secret', '');
  reject(Error('stale vault error')); await pending;
  assert.doesNotMatch(h.manager.state('tab').message, /stale vault error/);
  assert.equal(h.auth.length, 1);
  h.manager.dispose();
});

test('a removed host never looks up trust, opens a native connection or reads credentials', async () => {
  let reads = 0, lookups = 0;
  const h = harness({ async read() { reads++; throw Error('must not read'); } });
  h.trustStore.get = async () => { lookups++; return 'SHA256:verified'; };
  await h.manager.connect('history', { ...host, removed: true, credentialId: 'old-key' }, '~/old');
  assert.equal(lookups, 0); assert.equal(reads, 0); assert.equal(h.handles.size, 0);
  assert.equal(h.callbacks.size, 0); assert.equal(h.auth.length, 0);
  assert.equal(h.manager.state('history').phase, 'removed');
  assert.equal(h.manager.state('history').credentialId, '');
  h.manager.dispose();
});

test('removing a host while its credential is pending preserves history and blocks late authentication', async () => {
  let resolve;
  const h = harness({ read() { return new Promise(done => { resolve = done; }); } });
  h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth', 'SHA256:verified', 'aGlzdG9yeQ==');
  h.manager.selectCredential('tab', 'key', 'privateKey');
  const pending = h.manager.useSaved('tab', true);
  await h.manager.connect('tab', { ...host, removed: true }, '/');
  resolve({ kind: 'privateKey', secret: 'stale-key', passphrase: '' }); await pending;
  assert.equal(h.manager.state('tab').phase, 'removed');
  assert.equal(h.handles.size, 0); assert.equal(h.auth.length, 0);
  assert.deepEqual(Array.from(h.manager.history('tab')), ['aGlzdG9yeQ==']);
  h.manager.tick(); assert.equal(h.callbacks.size, 0);
  h.manager.dispose();
});


test('read-only queries and callbacks for an unknown terminal never initialize a session', async () => {
  let reads = 0, lookups = 0;
  const h = harness({ async read() { reads++; throw Error('must not read'); } });
  h.trustStore.put = async () => { lookups++; };
  assert.equal(h.manager.state('missing').phase, 'idle');
  assert.equal(h.manager.history('missing').length, 0);
  assert.equal(h.manager.hasSession('missing'), false);
  const absent = h.manager.state('missing'); absent.phase = 'changed';
  assert.equal(h.manager.state('another').phase, 'idle');
  assert.equal(h.manager.hasSession('another'), false);
  h.manager.resize('missing', 120, 40);
  assert.equal(h.manager.write('missing', 'late input'), false);
  assert.equal(h.manager.authenticate('missing', 'password', 'late-secret', ''), false);
  assert.equal(h.manager.selectCredential('missing', 'key', 'privateKey'), false);
  await h.manager.trust('missing'); await h.manager.useSaved('missing', true);
  h.manager.disconnect('missing'); h.manager.close('missing');
  assert.equal(h.manager.hasSession('missing'), false);
  assert.equal(h.handles.size, 0); assert.equal(h.callbacks.size, 0);
  assert.deepEqual(h.sizes, []); assert.deepEqual(h.writes, []); assert.deepEqual(h.auth, []);
  assert.equal(reads, 0); assert.equal(lookups, 0);
});

test('queued WebView input and resize after close cannot resurrect a terminal or affect a sibling', async () => {
  const h = harness();
  await h.manager.connect('closed-view', host, '/'); await h.manager.connect('sibling', host, '/');
  h.snapshot(1, 'ready'); h.snapshot(2, 'ready');
  const sizesBefore = h.sizes.length;
  const callbacks = Promise.resolve().then(async () => {
    h.manager.resize('closed-view', 180, 44);
    assert.equal(h.manager.write('closed-view', 'echo late\r'), false);
    assert.equal(h.manager.authenticate('closed-view', 'password', 'late-secret', ''), false);
    await h.manager.trust('closed-view'); await h.manager.useSaved('closed-view', true);
    assert.equal(h.manager.state('closed-view').phase, 'idle');
    assert.equal(h.manager.history('closed-view').length, 0);
  });
  h.manager.close('closed-view'); await callbacks;
  assert.equal(h.manager.hasSession('closed-view'), false);
  assert.equal(h.handles.has(1), false); assert.equal(h.handles.has(2), true);
  assert.equal(h.sizes.length, sizesBefore); assert.deepEqual(h.writes, []); assert.deepEqual(h.auth, []);
  assert.equal(h.manager.write('sibling', 'pwd\r'), true);
  assert.deepEqual(h.writes, [[2, 'pwd\r']]);
  h.manager.dispose();
});

test('close during credential lookup followed by stale callbacks neither revives the id nor sends its secret', async () => {
  let resolve;
  const h = harness({ read() { return new Promise(done => { resolve = done; }); } });
  h.keys.set('[dev.example]:22', 'SHA256:verified');
  await h.manager.connect('tab', host, '/'); h.snapshot(1, 'verify'); h.snapshot(1, 'auth');
  h.manager.selectCredential('tab', 'selected-key', 'privateKey');
  const pending = h.manager.useSaved('tab', true);
  h.manager.close('tab');
  h.manager.resize('tab', 90, 28); h.manager.write('tab', 'late'); h.manager.state('tab'); h.manager.history('tab');
  const stale = { kind: 'privateKey', secret: 'stale-key', passphrase: 'stale-phrase' };
  resolve(stale); await pending;
  assert.equal(h.manager.hasSession('tab'), false);
  assert.equal(h.handles.size, 0); assert.equal(h.auth.length, 0);
  assert.equal(stale.secret, ''); assert.equal(stale.passphrase, '');
  h.manager.tick(); assert.equal(h.callbacks.size, 0);
});

test('subscribe and connect still initialize a fresh terminal and preserve its pre-connect dimensions', async () => {
  const h = harness(); const phases = [];
  assert.equal(h.manager.state('new-view').phase, 'idle');
  assert.equal(h.manager.hasSession('new-view'), false);
  const listener = state => phases.push(state.phase);
  h.manager.subscribe('new-view', listener);
  assert.equal(h.manager.hasSession('new-view'), true); assert.equal(h.handles.size, 0);
  h.manager.resize('new-view', 132, 38);
  await h.manager.connect('new-view', host, '/');
  assert.deepEqual(h.sizes[0], [1, 132, 38]);
  h.snapshot(1, 'ready'); assert.deepEqual(phases, ['connecting', 'ready']);
  h.manager.unsubscribe('new-view', listener);
  assert.equal(h.handles.has(1), true);
  await h.manager.connect('direct', host, '/');
  assert.equal(h.manager.hasSession('direct'), true); assert.equal(h.handles.has(2), true);
  h.manager.dispose();
});


test('view activation auto-connects a configured terminal only once and never retries a closed or failed session', async () => {
  const h = harness(); const configured = { ...host, credentialId: 'key' };
  const first = h.manager.ensureConnected('tab', configured, '/');
  const duplicate = h.manager.ensureConnected('tab', configured, '/');
  await Promise.all([first, duplicate]); assert.equal(h.handles.size, 1); assert.equal(h.closed.length, 0);
  h.snapshot(1, 'ready'); await h.manager.ensureConnected('tab', configured, '/');
  assert.equal(h.handles.size, 1); assert.equal(h.closed.length, 0);
  h.manager.disconnect('tab'); await h.manager.ensureConnected('tab', configured, '/');
  assert.equal(h.handles.size, 0);
  await h.manager.connect('tab', configured, '/'); h.snapshot(2, 'error');
  await h.manager.ensureConnected('tab', configured, '/'); assert.equal(h.handles.size, 0);
  await h.manager.connect('tab', configured, '/'); assert.equal(h.handles.size, 1); h.manager.dispose();
});
test('automatic activation ignores removed, demo and unconfigured hosts without creating dormant sessions', async () => {
  const h = harness();
  for (const candidate of [host, { ...host, credentialId: 'key', removed: true },
    { ...host, credentialId: 'key', authentication: 'other' }]) {
    await h.manager.ensureConnected('tab', candidate, '/');
    assert.equal(h.manager.hasSession('tab'), false);
  }
  assert.equal(h.handles.size, 0); h.manager.dispose();
});


test('saving a credential resumes only matching waiting authentication and registered idle terminals', async () => {
  const reads=[]; const h=harness({async read(id,kind,unlock){reads.push([id,kind,unlock]);return {kind,secret:'saved',passphrase:''};}});
  h.keys.set('[dev.example]:22','SHA256:verified');
  await h.manager.connect('auth',host,'~/auth'); h.snapshot(1,'verify'); h.snapshot(1,'auth');
  h.manager.subscribe('idle',()=>{}); h.manager.setViewVisible('idle',true); await h.manager.ensureConnected('idle',host,'~/idle');
  h.manager.subscribe('hidden',()=>{}); h.manager.setViewVisible('hidden',true); await h.manager.ensureConnected('hidden',host,'~/hidden');
  h.manager.setViewVisible('hidden',false);
  await h.manager.connect('ready',host,'~/ready'); h.snapshot(2,'ready');
  await h.manager.connect('connecting',host,'~/connecting');
  await h.manager.connect('cancelled',host,'~/cancelled'); h.manager.disconnect('cancelled');
  await h.manager.connect('other',{...host,id:'other'},'~/other'); h.snapshot(5,'verify'); h.snapshot(5,'auth');
  h.manager.savedHostUpdated({...host,credentialId:'configured-key',authentication:'privateKey'});
  await new Promise(setImmediate);
  assert.deepEqual(reads,[['configured-key','privateKey',true]]);
  assert.deepEqual(h.auth,[[1,'dev','privateKey','saved','']]);
  assert.equal(h.manager.state('idle').phase,'connecting'); assert.equal(h.handles.size,5);
  assert.equal(h.manager.state('hidden').phase,'idle');
  assert.equal(h.manager.state('ready').phase,'ready'); assert.equal(h.manager.state('connecting').phase,'connecting');
  assert.equal(h.manager.state('cancelled').phase,'closed'); assert.equal(h.manager.state('other').phase,'auth');
  assert.deepEqual(h.closed,[4]); h.manager.dispose();
});
test('saving unbound or identity-mismatched host settings does not authenticate a waiting session', async () => {
  const h=harness({async read(){throw Error('must not read');}}); h.keys.set('[dev.example]:22','SHA256:verified');
  await h.manager.connect('auth',host,'/'); h.snapshot(1,'verify'); h.snapshot(1,'auth');
  for(const saved of [host,{...host,credentialId:'key',hostname:'another.test'},
    {...host,credentialId:'key',username:'another-user'},{...host,credentialId:'key',removed:true}]) h.manager.savedHostUpdated(saved);
  await new Promise(setImmediate); assert.equal(h.auth.length,0); assert.equal(h.closed.length,0);
  assert.equal(h.manager.state('auth').phase,'auth'); h.manager.dispose();
});
