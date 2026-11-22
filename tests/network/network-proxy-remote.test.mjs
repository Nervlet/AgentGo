import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const host = { id: 'host-a', name: 'Server', hostname: 'example.test', port: 22, username: 'me', authentication: 'privateKey', credentialId: 'key-1' };
function harness({ cached = true, installed = true, plans = [{ kind: 'ready' }] } = {}) {
  const channels = [], progress = [], methods = [];
  let prepared = 0, invalidated = 0, remembered = 0;
  const installation = { version: '0.1.2', sha256: 'a'.repeat(64), command: 'agentgo bridge' };
  class Channel {
    constructor(_transport, _trust, _credentials, listener) { this.listener = listener; this.closed = false; channels.push(this); }
    async open() {
      this.plan = plans.shift() ?? { kind: 'ready' };
      this.ready = new Promise((resolve, reject) => { this.readyResolve = resolve; this.readyReject = reject; });
      this.done = new Promise((resolve, reject) => { this.doneResolve = resolve; this.doneReject = reject; });
      this.ready.catch(() => {}); this.done.catch(() => {});
      setImmediate(() => {
        if (this.plan.kind === 'missing') {
          // Match SshExecChannel.tick: publishes closed before resolving ready/done.
          this.listener({ phase: 'closed', requiresInteraction: false });
          this.readyResolve(); this.doneResolve({ exitCode: 97, stderr: 'MISSING', stdout: '' });
        } else if (this.plan.kind === 'trust') {
          this.listener({ phase: 'verify', requiresInteraction: true });
        } else {
          this.listener({ phase: 'ready', requiresInteraction: false }); this.readyResolve();
        }
      });
    }
    close() {
      if (this.closed) return;
      this.closed = true;
      this.listener({ phase: 'error', requiresInteraction: false });
      this.readyReject?.(new Error('connection closed')); this.doneReject?.(new Error('connection closed'));
    }
  }
  class Rpc {
    constructor(channel, _events, onClosed) { this.channel = channel; this.onClosed = onClosed; this.closed = false; }
    async request(method) {
      methods.push(method);
      if (this.closed) throw new Error('rpc closed');
      if (method === 'hello' && this.channel.plan.kind === 'missing') return new Promise((_resolve, reject) => { this.rejectHello = reject; });
      if (method === 'hello') return { protocolVersion: 3, apiVersion: 1, version: this.channel.plan.version ?? '0.1.2', runtimeSha256: installation.sha256, capabilities: ['plugins.configure','plugins.network-proxy.revisions'] };
      return { status: 'ready', selectedNode: 'node-a' };
    }
    receive() {}
    close() { if (this.closed) return; this.closed = true; this.rejectHello?.(new Error('rpc closed')); this.onClosed(); }
  }
  class Bootstrap {
    async discover() { return installed ? { ...installation, probeOnly: true } : undefined; }
    async cached() { return cached ? installation : undefined; }
    async prepare() { prepared++; return installation; }
    invalidate() { invalidated++; }
    remember() { remembered++; }
  }
  const { NetworkProxyRemote } = loadEts('entry/src/main/ets/core/network/NetworkProxyRemote.ets', {
    '../ssh/SshExecChannel': { SshExecChannel: Channel }, '../ssh/SshCore': { nativeSshDataTransport: () => ({}) },
    '../ssh/KnownHostsStore': { KnownHostsStore: class {} },
    '../credentials/CredentialRuntime': { CredentialRuntime: { connections: () => ({}) } },
    '../agent/AgentRpcClient': { AgentRpcClient: Rpc },
    '../agent/RemoteBootstrap': { RemoteBootstrap: Bootstrap, REMOTE_INSTALLATION_MISSING_EXIT_CODE: 97, REMOTE_INSTALLATION_MISSING_SENTINEL: 'MISSING' },
    '../agent/RemoteInstallationCache': { RemoteInstallationCache: class {} }
  }, { setTimeout, clearTimeout });
  return { remote: new NetworkProxyRemote({}, (target, message) => progress.push([target, message])),
    channels, progress, methods, get prepared() { return prepared; }, get invalidated() { return invalidated; }, get remembered() { return remembered; } };
}

test('remote plugin management reuses authenticated channel and reconnects when saved connection changes', async () => {
  const h = harness();
  assert.equal((await h.remote.request(host, 'plugins.status', {})).status, 'ready');
  await h.remote.request(host, 'plugins.status', {}); assert.equal(h.channels.length, 1);
  await h.remote.request({ ...host, hostname: 'new.example.test' }, 'plugins.status', {});
  assert.equal(h.channels.length, 2); assert.equal(h.channels[0].closed, true);
  h.remote.dispose(); assert.equal(h.channels[1].closed, true);
  await assert.rejects(h.remote.request(host, 'plugins.status', {}), /可用/);
});

test('a read-only status probe never repairs or uploads an absent runtime', async () => {
  const h = harness({ plans: [{ kind: 'missing' }, { kind: 'ready' }] });
  await assert.rejects(h.remote.request(host, 'plugins.status', {}), { code: 'REMOTE_NOT_RUNNING' });
  assert.equal(h.invalidated, 0); assert.equal(h.prepared, 0); assert.equal(h.remembered, 0);
  assert.equal(h.methods.filter(method => method === 'plugins.status').length, 0);
  h.remote.dispose();
});

test('remote management refuses missing credentials and never accepts a host fingerprint automatically', async () => {
  const h = harness({ plans: [{ kind: 'trust' }] });
  await assert.rejects(h.remote.request({ ...host, credentialId: '' }, 'plugins.status', {}), /凭据/);
  assert.equal(h.channels.length, 0);
  await assert.rejects(h.remote.request(host, 'plugins.status', {}), /确认指纹/);
  assert.equal(h.channels[0].closed, true);
  assert.ok(h.progress.some(([, text]) => text.includes('确认指纹')));
  assert.equal(h.methods.includes('plugins.status'), false); h.remote.dispose();
});

test('an explicit proxy write may prepare a missing runtime before its revision read; browsing cannot',async()=>{
 const h=harness({cached:false,installed:false});
 await assert.rejects(h.remote.request(host,'plugins.status',{}),{code:'REMOTE_NOT_RUNNING'});
 assert.equal(h.prepared,0);assert.equal(h.channels.length,0);
 assert.equal((await h.remote.request(host,'plugins.status',{},true)).status,'ready');
 assert.equal(h.prepared,1);assert.equal(h.channels.length,1);h.remote.dispose();
});
