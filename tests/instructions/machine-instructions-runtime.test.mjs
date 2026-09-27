import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const models = loadEts('entry/src/main/ets/core/instructions/MachineInstructionsModels.ets');
const protocol = loadEts('entry/src/main/ets/core/instructions/MachineInstructionsProtocol.ets', { './MachineInstructionsModels': models });
const revision = 'sha256:' + 'a'.repeat(64);
const document = (content = 'rules') => ({ path: '/home/me/.pi/agent/AGENTS.md', content, revision, exists: true });
const target = { targetId: 'host-a', targetName: 'Host', host: {
  id: 'host-a', name: 'Host', hostname: 'example.test', port: 22, username: 'me', authentication: 'privateKey', credentialId: 'key' } };
function harness(plans = [], timeout = false) {
  const channels = [], requests = []; let configured = 0, credentialAccess = 0;
  class Channel {
    constructor(transport, trust, credentials, listener) {
      assert.equal(transport.kind, 'secure-native-ssh'); assert.equal(trust.kind, 'known-hosts'); assert.equal(credentials.kind, 'saved-credentials');
      this.listener = listener; this.closed = false; channels.push(this);
    }
    async open(host, command) {
      this.host = host; this.command = command; this.plan = plans.shift() ?? {};
      this.ready = new Promise((resolve, reject) => { this.resolveReady = resolve; this.rejectReady = reject; });
      this.done = new Promise((resolve, reject) => { this.resolveDone = resolve; this.rejectDone = reject; });
      this.ready.catch(() => {}); this.done.catch(() => {});
      if (this.plan.auth) { queueMicrotask(() => this.listener({ phase: 'verify', requiresInteraction: true })); return; }
      this.resolveReady();
      if (this.plan.missing) this.resolveDone({ exitCode: 127, stdout: '', stderr: 'python3: command not found' });
    }
    async send(text) {
      if (this.plan.missing) throw Error('stdin closed');
      requests.push(JSON.parse(text)); this.plan.onSend?.();
    }
    async finishInput() {
      if (this.plan.gate) await this.plan.gate;
      if (this.plan.timeout) return new Promise(() => {});
      this.resolveDone({ exitCode: 0, stderr: '', stdout: this.plan.output ??
        protocol.INSTRUCTIONS_RESPONSE_PREFIX + JSON.stringify(this.plan.error ? { error: this.plan.error } : { document: this.plan.document ?? document() }) });
    }
    close() { if (this.closed) return; this.closed = true; this.rejectReady?.(Error('closed')); this.rejectDone?.(Error('closed')); }
  }
  const { MachineInstructionsRuntime: runtime } = loadEts('entry/src/main/ets/core/instructions/MachineInstructionsRuntime.ets', {
    '../ssh/SshExecChannel': { SshExecChannel: Channel }, '../ssh/SshCore': { nativeSshDataTransport: () => ({ kind: 'secure-native-ssh' }) },
    '../ssh/KnownHostsStore': { KnownHostsStore: class { kind = 'known-hosts'; } },
    '../credentials/CredentialRuntime': { CredentialRuntime: { configure() { configured++; }, connections() { credentialAccess++; return { kind: 'saved-credentials' }; } } },
    './MachineInstructionsModels': models, './MachineInstructionsProtocol': protocol,
    '../../shared/model/RuntimeEnvironment': {REMOTE_ENVIRONMENT:'stable'},
    './LocalInstructionsStore': {LocalInstructionsStore: class {async read(){return {...document('local rules'),path:'/app/AGENTS.md'};} async write(content){return {...document(content),path:'/app/AGENTS.md'};}}}
  }, { setTimeout: timeout ? (callback => setTimeout(callback, 1)) : setTimeout, clearTimeout });
  runtime.configure({ filesDir: '/app' });
  return { runtime, channels, requests, get configured() { return configured; }, get credentialAccess() { return credentialAccess; } };
}

test('shared runtime uses saved credentials and known-host verification, sending content only over SSH stdin', async () => {
  const h = harness(); const content = 'private machine instructions $HOME and quotes';
  await h.runtime.read(target); await h.runtime.write(target, content, revision);
  assert.equal(h.configured, 1); assert.equal(h.credentialAccess, 2);
  assert.equal(h.requests[1].content, content); assert.equal(h.requests[1].expectedRevision, revision);
  assert.ok(!h.channels[1].command.includes(content)); assert.ok(h.channels.every(channel => channel.closed));
  await assert.rejects(h.runtime.read({ ...target, host: { ...target.host, credentialId: '' } }), error => error.code === 'AUTH_REQUIRED');
  assert.equal(h.channels.length, 2); h.runtime.dispose();
});

test('untrusted hosts get explicit guidance and never receive file content or bypass trust', async () => {
  const h = harness([{ auth: true }]);
  await assert.rejects(h.runtime.write(target, 'secret draft', revision), error => error.code === 'AUTH_REQUIRED' && error.message.includes('确认指纹'));
  assert.equal(h.requests.length, 0); assert.equal(h.channels[0].closed, true); h.runtime.dispose();
});

test('early interpreter exit and malformed responses remain failures, never empty documents', async () => {
  const h = harness([{ missing: true }, { output: 'broken' }, { error: { code: 'CONFLICT', message: 'external change' } }]);
  await assert.rejects(h.runtime.read(target), error => error.code === 'PYTHON_REQUIRED');
  await assert.rejects(h.runtime.read(target), error => error.code === 'INVALID_RESPONSE');
  await assert.rejects(h.runtime.write(target, 'draft', revision), error => error.code === 'CONFLICT');
  assert.ok(h.channels.every(channel => channel.closed)); h.runtime.dispose();
});

test('read and write notifications are isolated snapshots; unsubscribe and failed operations do not publish', async () => {
  const h = harness([{}, {}, { error: { code: 'IO_FAILED', message: 'failed' } }]); const observed = [];
  const off = h.runtime.subscribe((selected, doc) => { observed.push([selected.host.hostname, doc.content]); selected.host.hostname = 'changed'; doc.content = 'mutated'; });
  const read = await h.runtime.read(target); assert.equal(read.content, 'rules'); assert.equal(target.host.hostname, 'example.test');
  off(); await h.runtime.read(target); await assert.rejects(h.runtime.read(target)); assert.equal(observed.length, 1); h.runtime.dispose();
});

test('operations on the same SSH login are serialized and recover after errors', async () => {
  let enter, release; const entered = new Promise(resolve => { enter = resolve; }); const gate = new Promise(resolve => { release = resolve; });
  const h = harness([{ gate, onSend: enter }, { error: { code: 'CONFLICT', message: 'new revision' } }, {}]);
  const first = h.runtime.read(target); await entered;
  const second = h.runtime.write({ ...target, targetId: 'alias-host', host: {...target.host,id:'alias-host'} }, 'draft', revision); const rejected = assert.rejects(second, error => error.code === 'CONFLICT');
  await Promise.resolve(); assert.equal(h.channels.length, 1); release(); await first; await rejected;
  assert.equal(h.channels.length, 2); await h.runtime.read(target); assert.equal(h.channels.length, 3); h.runtime.dispose();
});

test('timeout and disposal close channels; queued operations cannot reconnect after disposal', async () => {
  const timed = harness([{ timeout: true }], true);
  await assert.rejects(timed.runtime.write(target, 'draft', revision), error => error.code === 'TIMEOUT' && error.message.includes('确认'));
  assert.equal(timed.channels[0].closed, true); timed.runtime.dispose();
  let enter, release; const entered = new Promise(resolve => { enter = resolve; }); const gate = new Promise(resolve => { release = resolve; });
  const h = harness([{ gate, onSend: enter }]); const first = h.runtime.read(target); const failedFirst = assert.rejects(first); await entered;
  const queued = h.runtime.read(target); const failedQueued = assert.rejects(queued, error => error.code === 'CLOSED');
  h.runtime.dispose(); release(); await failedFirst; await failedQueued; assert.equal(h.channels.length, 1);
  assert.throws(() => h.runtime.read(target), error => error.code === 'NOT_READY');
});

test('local instructions use app storage and the same notifications without opening SSH', async()=>{
 const h=harness();const local=models.resolveInstructionsTarget([], 'local');const observed=[];
 h.runtime.subscribe((target,doc)=>observed.push([target.targetId,doc.content]));
 assert.equal((await h.runtime.read(local)).content,'local rules');
 assert.equal((await h.runtime.write(local,'new local rules',revision)).path,'/app/AGENTS.md');
 assert.deepEqual(observed,[['local','local rules'],['local','new local rules']]);
 assert.equal(h.channels.length,0);assert.equal(h.credentialAccess,0);h.runtime.dispose();
});


test('cancelling one active SSH read releases its queue and never closes another reader or queued write', async()=>{
 let enter;const started=new Promise(resolve=>{enter=resolve;});const h=harness([{timeout:true,onSend:enter},{document:document('other host')},{document:document('saved')}]);
 const observed=[];h.runtime.subscribe((target,doc)=>observed.push([target.targetId,doc.content]));
 const token=new models.InstructionsReadCancellation();const first=h.runtime.read(target,token);const failed=assert.rejects(first,e=>e.code==='CANCELLED');await started;
 const otherTarget={...target,targetId:'other',host:{...target.host,id:'other',hostname:'other.test'}};
 const other=h.runtime.read(otherTarget);const writing=h.runtime.write(target,'saved',revision);
 await other;token.cancel();await failed;await writing;
 assert.equal(h.requests.filter(r=>r.action==='write').length,1);assert.ok(h.channels.every(c=>c.closed));
 assert.deepEqual(observed,[['other','other host'],['host-a','saved']]);h.runtime.dispose();
});
test('cancelled queued reads never open a channel and do not prevent the next operation',async()=>{
 let enter,release;const started=new Promise(resolve=>{enter=resolve;});const gate=new Promise(resolve=>{release=resolve;});
 const h=harness([{gate,onSend:enter},{}]);const writing=h.runtime.write(target,'saved',revision);await started;
 const token=new models.InstructionsReadCancellation();const queued=h.runtime.read(target,token);const failed=assert.rejects(queued,e=>e.code==='CANCELLED');
 token.cancel();assert.equal(h.channels.length,1);assert.equal(h.channels[0].closed,false,'read cancellation cannot stop the writer');
 release();await writing;await failed;await h.runtime.read(target);assert.equal(h.channels.length,2);h.runtime.dispose();
});
