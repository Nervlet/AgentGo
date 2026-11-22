import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { zh } from '../helpers/localization.mjs';
import { compareRuntimeVersions as nodeCompare } from '../../packages/remote/src/runtime-version.mjs';
import { requireImmutableRuntimeRelease, VERSION } from '../../scripts/prepare-agent-runtime.mjs';

const desired = { version: '0.1.37', sha256: 'a'.repeat(64), command: 'verified-bridge' };
const current = { protocolVersion: 3, apiVersion: 1, version: desired.version, runtimeSha256: desired.sha256,
  pid: 43, capabilities: ['sessions.resume', 'maintenance.idle'] };
const older = { ...current, version: '0.1.36', runtimeSha256: 'b'.repeat(64), pid: 42 };
const host = { id: 'host' };
const codeError = code => Object.assign(new Error(code), { code });
function harness(options = {}) {
  const state = { active: true, prepared: 0, discovered: 0, invalidated: 0, deferred: 0, attached: [], requests: [], progress: [], waits: [], released: 0 };
  let hello = options.hello ?? older, busy = options.busy ?? 0, missing = options.missing ?? false;
  const { connectRemoteAgent } = loadEts('entry/src/main/ets/core/agent/RemoteAgentConnection.ets', {}, {
    setTimeout(fn, ms) { state.waits.push(ms); queueMicrotask(fn); return 1; }, clearTimeout() {}
  });
  const bootstrap = {
    async cached() { return options.cached ? { ...desired } : undefined; },
    async discover() { state.discovered++; return options.discovered === false ? undefined : { ...desired, command: 'read-only-probe', probeOnly: true,
      ...options.installation }; },
    async prepare() { state.prepared++; options.onPrepare?.(state); return { ...desired }; },
    invalidate() { state.invalidated++; }
  };
  const driver = {
    async attach(installation) {
      state.attached.push(installation.command);
      if (missing) { missing = false; throw codeError('MISSING'); }
      return options.onAttach?.(state, hello) ?? { ...hello };
    },
    async request(method, params) {
      state.requests.push({ method, params: JSON.parse(JSON.stringify(params)) });
      const override = options.onRequest?.(state, method, params);
      if (override !== undefined) return override;
      if (method === 'server.shutdownIfIdle') {
        if (busy-- > 0) throw codeError('UPGRADE_BUSY');
        hello = { ...current }; return { stopping: true };
      }
      return { ...hello, inspectionOnly: params.inspect === true };
    },
    deferUpdate: options.defer ? compatible => { state.deferred++; state.compatible = compatible; } : undefined,
    release() { state.released++; }, missing(error) { return error.code === 'MISSING'; },
    active() { return state.active; },
    progress(resource) { state.progress.push(resource.id); options.onProgress?.(state, resource.id); }
  };
  return { state, connect: () => connectRemoteAgent(bootstrap, host, driver) };
}

test('client and daemon order numeric runtime releases identically, never lexically', () => {
  const { compareRuntimeVersions } = loadEts('entry/src/main/ets/core/agent/RemoteRuntimePolicy.ets');
  for (const pair of [['0.1.9', '0.1.10'], ['0.2.0', '0.1.99'], ['1.0.0', '0.99.99'], ['0.1.37', '0.1.37']])
    assert.equal(compareRuntimeVersions(...pair), nodeCompare(...pair));
  for (const invalid of ['1.2', '01.2.3', '1.2.3-dev', '../0.1.37', '9007199254740992.0.0']) {
    assert.throws(() => compareRuntimeVersions(invalid, desired.version));
    assert.throws(() => nodeCompare(invalid, desired.version));
  }
});

test('identical and newer compatible services skip preparation even when the App archive is absent remotely', async () => {
  for (const hello of [current, { ...current, version: '0.2.0', runtimeSha256: 'b'.repeat(64) }]) {
    const h = harness({ hello }); const result = await h.connect();
    assert.equal(result.probeOnly, true); assert.equal(h.state.prepared, 0); assert.deepEqual(h.state.requests, []);
  }
});

test('foreground restores a compatible older service immediately and schedules all preparation on a separate updater', async () => {
  const h = harness({ defer: true }); const result = await h.connect();
  assert.equal(result.probeOnly, true); assert.equal(h.state.deferred, 1); assert.equal(h.state.compatible, true);
  assert.equal(h.state.prepared, 0); assert.equal(h.state.released, 0); assert.deepEqual(h.state.requests, []); assert.deepEqual(h.state.waits, []);
});

test('unknown legacy APIs schedule background maintenance but fail foreground promptly with an actionable explanation', async () => {
  const h = harness({ defer: true, hello: { ...older, apiVersion: undefined } });
  await assert.rejects(h.connect(), error => error.message === zh('agent_runtime_legacy_update_pending'));
  assert.equal(h.state.deferred, 1); assert.equal(h.state.compatible, false); assert.equal(h.state.prepared, 0);
  assert.deepEqual(h.state.requests, []); assert.deepEqual(h.state.waits, []);
});

test('same release with conflicting archive content fails without uploading or replacing the service', async () => {
  const h = harness({ hello: { ...current, runtimeSha256: 'b'.repeat(64) } });
  await assert.rejects(h.connect(), error => error.message === zh('agent_remote_build_conflict'));
  assert.equal(h.state.prepared, 0); assert.deepEqual(h.state.requests, []);
});

test('an older running release is prepared once and upgraded automatically after its busy work finishes', async () => {
  const h = harness({ busy: 2 }); await h.connect();
  assert.equal(h.state.prepared, 1);
  assert.deepEqual(h.state.attached, ['read-only-probe', 'verified-bridge', 'verified-bridge']);
  const switches = h.state.requests.filter(call => call.method === 'server.shutdownIfIdle');
  assert.equal(switches.length, 3);
  assert.ok(switches.every(call => call.params.maintenance === true && call.params.expectedPid === 42 && call.params.targetVersion === desired.version));
  assert.equal(h.state.progress.filter(value => value.endsWith('agent_runtime_update_wait')).length, 2);
  assert.deepEqual(h.state.waits, [3000, 3000, 500]);
  assert.ok(h.state.requests.every(call => ['hello', 'session.list', 'server.shutdownIfIdle'].includes(call.method)), 'no prompt, stop-run, or session mutation is sent');
});

test('a verified local installation updates an older service without preparing or uploading again', async () => {
  const h = harness({ cached: true }); await h.connect();
  assert.equal(h.state.prepared, 0); assert.equal(h.state.requests.filter(call => call.method === 'server.shutdownIfIdle').length, 1);
});

test('a transport-v3 legacy service can be inspected and replaced without using its unknown session API', async () => {
  const h = harness({ hello: { ...older, apiVersion: undefined, capabilities: ['upgrade.idle'] } }); await h.connect();
  assert.equal(h.state.prepared, 1); assert.equal(h.state.requests.filter(call => call.method === 'server.shutdownIfIdle').length, 1);
});

test('a stopped compatible installed release starts without transferring the App payload', async () => {
  const h = harness({ missing: true, hello: current, installation: { startCommand: 'installed-compatible-bridge' } });
  await h.connect(); assert.equal(h.state.prepared, 0);
  assert.deepEqual(h.state.attached, ['read-only-probe', 'installed-compatible-bridge']);
});

test('a removed cached bridge rediscovers a newer running service instead of uploading the older App payload', async () => {
  const h = harness({ cached: true, missing: true, hello: { ...current, version: '0.2.0', runtimeSha256: 'b'.repeat(64) } });
  await h.connect(); assert.equal(h.state.prepared, 0); assert.equal(h.state.invalidated, 1); assert.equal(h.state.discovered, 1);
  assert.deepEqual(h.state.attached, ['verified-bridge', 'read-only-probe']); assert.deepEqual(h.state.requests, []);
});

test('a peer stopping the service is rechecked for an eligible installation before any upload', async () => {
  const h = harness({ hello: current, installation: { startCommand: 'installed-current-bridge' }, onAttach(state, hello) {
    if (state.attached.length === 1) throw codeError('SERVER_STOPPING'); return hello;
  } });
  await h.connect(); assert.equal(h.state.prepared, 0); assert.equal(h.state.discovered, 2);
  assert.deepEqual(h.state.attached, ['read-only-probe', 'installed-current-bridge']);
});

test('no service or eligible installation prepares the bundled release once', async () => {
  const h = harness({ discovered: false, hello: current }); await h.connect();
  assert.equal(h.state.prepared, 1); assert.deepEqual(h.state.attached, ['verified-bridge']);
});

test('missing probe transport falls back, but network failures never cause an upload', async () => {
  const missing = harness({ missing: true, hello: current }); await missing.connect(); assert.equal(missing.state.prepared, 1);
  const failed = harness({ onAttach() { throw new Error('SSH network failed'); } });
  await assert.rejects(failed.connect(), /SSH network failed/); assert.equal(failed.state.prepared, 0);
});

test('unusable protocol, identity, maintenance or newer API fails before any preparation or shutdown', async () => {
  for (const patch of [{ protocolVersion: 1 }, { runtimeSha256: undefined }, { pid: undefined }, { capabilities: [] }, { apiVersion: 2 }, { apiVersion: '1' }]) {
    const h = harness({ hello: { ...older, ...patch } }); await assert.rejects(h.connect());
    assert.equal(h.state.prepared, 0); assert.deepEqual(h.state.requests, []);
  }
  const h = harness({ missing: true, installation: { conflictingBuild: true } });
  await assert.rejects(h.connect(), error => error.message === zh('agent_remote_build_conflict'));
  assert.equal(h.state.prepared, 0);
});

test('cancel during staging or busy wait cannot send a later shutdown or launch a replacement', async () => {
  const staging = harness({ onPrepare(state) { state.active = false; } });
  await assert.rejects(staging.connect(), /取消/); assert.equal(staging.state.attached.length, 1); assert.deepEqual(staging.state.requests, []);
  const busy = harness({ busy: 1, onProgress(state, id) { if (id.endsWith('agent_runtime_update_wait')) state.active = false; } });
  await assert.rejects(busy.connect(), /取消/);
  assert.deepEqual(busy.state.requests.map(call => call.method), ['server.shutdownIfIdle', 'session.list']);
  assert.equal(busy.state.attached.length, 2);
  const beforeUpload = harness({ onProgress(state, id) { if (id.endsWith('agent_runtime_update_prepare')) state.active = false; } });
  await assert.rejects(beforeUpload.connect(), /取消/); assert.equal(beforeUpload.state.prepared, 0);
});

test('an unconfirmed shutdown result is never blindly retried', async () => {
  const h = harness({ cached: true, onRequest(_state, method) { if (method === 'server.shutdownIfIdle') throw new Error('RPC timeout'); } });
  await assert.rejects(h.connect(), error => error.message === zh('agent_runtime_update_unconfirmed'));
  assert.equal(h.state.requests.length, 1); assert.equal(h.state.attached.length, 1);
});

test('a peer completing the update during busy wait is probed again instead of repeating its side effect', async () => {
  let moved = false;
  const h = harness({ cached: true, busy: 1, onAttach(_state, hello) { return moved ? current : hello; },
    onRequest(_state, method) { if (method === 'session.list') { moved = true; throw new Error('peer closed the old service'); } } });
  await h.connect(); assert.equal(h.state.prepared, 0);
  assert.equal(h.state.requests.filter(call => call.method === 'server.shutdownIfIdle').length, 1);
});

test('runtime source and archive identities are immutable while App-only rebuilds reuse the release', () => {
  const previous = { version: VERSION, sourceSha256: 'a', targets: [{ platform: 'linux-x64', sha256: 'b' }] };
  assert.doesNotThrow(() => requireImmutableRuntimeRelease(previous, 'a', previous.targets));
  assert.throws(() => requireImmutableRuntimeRelease(previous, 'changed'), /version bump/);
  assert.throws(() => requireImmutableRuntimeRelease(previous, 'a', [{ platform: 'linux-x64', sha256: 'changed' }]), /archive changed/);
  assert.doesNotThrow(() => requireImmutableRuntimeRelease({ ...previous, version: '0.0.1' }, 'changed'));
});
