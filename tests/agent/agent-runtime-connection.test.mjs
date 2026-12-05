import { zh } from '../helpers/localization.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { task, host, account, secret, runtimeHash, target, AgentRemoteError, normalize, harness, oauthRejectedError, signInRequiredError } from '../helpers/agent-runtime-harness.mjs';

test('model failures stay in the snapshot while transport errors appear separately across reconnect', async () => {
  const h = harness(); await h.runtime.connect(task, host);
  h.emit({ sessionId: task.id, runId: 'run', seq: 1, type: 'run.started', time: '2026-09-28', data: { prompt: 'Work' } });
  h.emit({ sessionId: task.id, runId: 'run', seq: 2, type: 'run.failed', time: '2026-09-28', data: { code: 'MODEL_ERROR', message: 'HTTP 503' } });
  const failed = normalize(h.runtime.view(task.id).snapshot);
  assert.equal(h.runtime.view(task.id).error, 'HTTP 503'); assert.equal(h.runtime.view(task.id).connectionError, '');
  h.closed('SSH connection lost');
  assert.equal(h.runtime.view(task.id).connectionError, 'SSH connection lost');
  assert.equal(h.runtime.view(task.id).snapshot.lastError.message, 'HTTP 503');
  h.patchSnapshot(failed); await h.runtime.connect(task, host);
  assert.equal(h.runtime.view(task.id).error, 'HTTP 503'); assert.equal(h.runtime.view(task.id).connectionError, '');
});

test('an idle peer handover reconnects once and restores history without replaying a model request', async () => {
  const h = harness({ cachedInstallation: true }); const configured = { ...host, credentialId: 'saved' };
  await h.runtime.connect(task, configured); const before = normalize(h.runtime.view(task.id).snapshot);
  h.closed('Runtime handover'); assert.deepEqual(normalize(h.runtime.view(task.id).snapshot), before);
  await new Promise(resolve => setTimeout(resolve, 650));
  assert.equal(h.runtime.view(task.id).connected, true);
  assert.equal(h.calls.filter(call => call.method === 'session.resume').length, 2);
  assert.equal(h.calls.some(call => call.method === 'run.start' || call.method === 'server.shutdownIfIdle'), false);
  assert.equal(h.prepareCount(), 0);
});

test('scheduled peer reconnect cannot override explicit disconnect or an App background transition', async () => {
  for (const cancel of [h => h.runtime.disconnect(task.id), h => h.foreground(false)]) {
    const h = harness({ cachedInstallation: true }); await h.runtime.connect(task, { ...host, credentialId: 'saved' });
    h.closed('Runtime handover'); cancel(h); await new Promise(resolve => setTimeout(resolve, 650));
    assert.equal(h.runtime.view(task.id).connected, false);
    assert.equal(h.calls.filter(call => call.method === 'hello').length, 1);
  }
});

test('identical and compatible newer daemons are reused without uploading or downgrading them', async () => {
  for (const version of ['0.1.2', '0.1.99']) {
    const h = harness({ cachedInstallation: true, featureRequest(method, params) {
      if (method === 'hello') {
        assert.equal(params.apiVersion, 1);
        return { protocolVersion: 3, apiVersion: 1, version, runtimeSha256: version === '0.1.2' ? runtimeHash : 'b'.repeat(64), capabilities: ['sessions.resume'] };
      }
    } });
    await h.runtime.connect(task, host);
    assert.equal(h.bridgeOpens(), 1);
    assert.deepEqual(h.calls.map(call => call.method), ['hello', 'session.resume']);
    assert.equal(h.remembered.length, 1); assert.equal(h.remembered[0].installation.sha256, runtimeHash);
    assert.equal(h.runtime.view(task.id).connected, true);
  }
});

test('an older compatible runtime restores the active run and its stop control without waiting for the background update', async () => {
  const h = harness({ cachedInstallation: true, snapshotPatch: { status: 'running', activeRunId: 'live-run' },
    capabilities: ['sessions.resume', 'runs.stop'], featureRequest(method) {
      if (method === 'hello') return { protocolVersion: 3, apiVersion: 1, version: '0.1.1', runtimeSha256: 'b'.repeat(64),
        capabilities: ['sessions.resume', 'runs.stop'], pid: 42 };
    } });
  await h.runtime.connect(task, { ...host, credentialId: 'saved' });
  assert.equal(h.runtime.view(task.id).connected, true); assert.equal(h.runtime.view(task.id).busy, false);
  assert.equal(h.runtime.view(task.id).remoteSetup, false); assert.equal(h.runtime.view(task.id).snapshot.activeRunId, 'live-run');
  assert.equal(h.updateRequests.length, 1); assert.equal(h.prepareCount(), 0);
  await h.runtime.stop(task.id);
  assert.equal(h.calls.filter(call => call.method === 'run.stop').length, 1);
  assert.equal(h.calls.some(call => call.method === 'server.shutdownIfIdle' || call.method === 'run.start'), false);
});

test('unknown or incompatible application APIs fail before session mutation and never ask the existing service to stop', async () => {
  for (const apiVersion of [undefined, 0, 2, '1']) {
    const h = harness({ featureRequest(method) {
      if (method === 'hello') return { protocolVersion: 3, apiVersion, version: '0.1.2', runtimeSha256: runtimeHash, capabilities: ['sessions.resume'] };
    } });
    await assert.rejects(h.runtime.connect(task, host), error => error.message === zh('agent_remote_api_incompatible'));
    assert.equal(h.bridgeOpens(), 1); assert.equal(h.remembered.length, 0);
    assert.deepEqual(h.calls.map(call => call.method), ['hello']);
    assert.equal(h.runtime.view(task.id).connected, false);
  }
});

test('an API mismatch allows metadata inspection but never session access, upload or downgrade', async () => {
  const h = harness({ cachedInstallation: true, featureRequest(method, params) {
    if (method !== 'hello') throw Error('Unexpected data operation');
    if (!params.inspect) throw new AgentRemoteError('CLIENT_API_MISMATCH', 'API mismatch');
    return { protocolVersion: 3, apiVersion: 2, inspectionOnly: true, version: '0.2.0', runtimeSha256: 'b'.repeat(64),
      capabilities: ['sessions.resume', 'maintenance.idle'], pid: 100 };
  } });
  await assert.rejects(h.runtime.connect(task, host), error => error.message === zh('agent_remote_api_incompatible'));
  assert.deepEqual(h.calls.map(call => call.method), ['hello', 'hello']);
  assert.equal(h.calls[1].params.inspect, true); assert.equal(h.prepareCount(), 0); assert.equal(h.remembered.length, 0);
});

test('cached compatibility errors are resolved again after a language change', async () => {
  const locale = { language: 'zh-CN' };
  const h = harness({ locale, cachedInstallation: true, featureRequest(method) {
    if (method === 'hello') return { protocolVersion: 3, version: '0.1.2', runtimeSha256: runtimeHash, capabilities: ['sessions.resume'] };
  } });
  await assert.rejects(h.runtime.connect(task, host));
  assert.equal(h.runtime.view(task.id).connectionError, zh('agent_remote_api_incompatible'));
  locale.language = 'en-US';
  assert.match(h.runtime.view(task.id).connectionError, /incompatible with the running remote Agent API/);
  assert.equal(h.calls.some(call => call.method === 'server.shutdownIfIdle'), false);
});

test('a daemon without archive identity is rejected without a restart loop', async () => {
  const h = harness({ featureRequest(method) {
    if (method === 'hello') return { protocolVersion: 3, apiVersion: 1, version: '0.1.2', capabilities: ['sessions.resume'] };
  } });
  await assert.rejects(h.runtime.connect(task, host), error => error.message === zh('agent_remote_identity_invalid'));
  assert.equal(h.bridgeOpens(), 1); assert.equal(h.remembered.length, 0);
  assert.deepEqual(h.calls.map(call => call.method), ['hello']);
});

test('a changed API on a foreground probe cannot stop the service or replay a retained conversation', async () => {
  let hellos = 0;
  const h = harness({ featureRequest(method) {
    if (method === 'hello') return { protocolVersion: 3, apiVersion: ++hellos === 1 ? 1 : 2,
      version: '0.1.2', runtimeSha256: runtimeHash, capabilities: ['sessions.resume'] };
  } });
  const configured = { ...host, credentialId: 'saved' };
  await h.runtime.connect(task, configured);
  const before = normalize(h.runtime.view(task.id).snapshot);
  await assert.rejects(h.runtime.ensureConnected(task, configured, true), error => error.message === zh('agent_remote_api_incompatible'));
  assert.deepEqual(normalize(h.runtime.view(task.id).snapshot), before);
  assert.equal(h.calls.filter(call => call.method === 'session.resume').length, 1);
  assert.equal(h.calls.some(call => call.method === 'server.shutdownIfIdle' || call.method === 'run.start'), false);
});

test('event gaps expose uncertainty immediately and clear it only after a current authoritative snapshot', async () => {
  let release; const h = harness({ featureRequest: async method => {
    if (method === 'session.subscribe') return new Promise(resolve => { release = resolve; });
  } });
  await h.runtime.connect(task, host); assert.equal(h.runtime.view(task.id).synchronizing, false);
  h.emit({ sessionId: task.id, runId: 'run', seq: 1, type: 'run.started', time: '2026-09-28', data: { requestId: 'request', prompt: 'Work' } });
  h.emit({ sessionId: task.id, runId: 'run', seq: 3, type: 'run.completed', time: '2026-09-28', data: {} });
  assert.equal(h.runtime.view(task.id).synchronizing, true);
  assert.equal(h.views.at(-1).synchronizing, true, 'other sessions must receive a transition even while resync is blocked');
  release({ snapshot: { ...h.runtime.view(task.id).snapshot, status: 'idle', activeRunId: null, latestSeq: 3 } });
  await new Promise(setImmediate);
  assert.equal(h.runtime.view(task.id).synchronizing, false); assert.equal(h.runtime.view(task.id).snapshot.status, 'idle');
});

test('a stale synchronization reply cannot replace the state of a reconnected session', async () => {
  let release; const h = harness({ featureRequest: async method => {
    if (method === 'session.subscribe') return new Promise(resolve => { release = resolve; });
  } });
  await h.runtime.connect(task, host);
  h.emit({ sessionId: task.id, runId: 'run', seq: 2, type: 'run.started', time: '2026-09-28', data: { requestId: 'request', prompt: 'Work' } });
  const stale = { ...h.runtime.view(task.id).snapshot, status: 'running', activeRunId: 'old', latestSeq: 3 };
  h.runtime.disconnect(task.id); h.patchSnapshot({ latestSeq: 4 }); await h.runtime.connect(task, host);
  const fresh = h.runtime.view(task.id).snapshot; release({ snapshot: stale }); await new Promise(setImmediate);
  assert.equal(h.runtime.view(task.id).snapshot, fresh); assert.equal(h.runtime.view(task.id).synchronizing, false);
});

test('failed resync stays uncertain until recovery, and durable unconfirmed operations are explicitly exposed', async () => {
  let failed = true; const configured = { ...host, credentialId: 'saved' };
  const h = harness({ featureRequest: async method => { if (method === 'session.subscribe' && failed) throw Error('sync unavailable'); } });
  await h.runtime.connect(task, configured);
  h.emit({ sessionId: task.id, runId: 'run', seq: 2, type: 'run.started', time: '2026-09-28', data: { requestId: 'request', prompt: 'Work' } });
  await new Promise(setImmediate); assert.equal(h.runtime.view(task.id).synchronizing, true);
  h.records.get(task.id).pending = { requestId: 'pending', prompt: 'Unconfirmed' };
  assert.equal(h.runtime.view(task.id).pendingOperation, true);
  h.records.get(task.id).pending = undefined; assert.equal(h.runtime.view(task.id).pendingOperation, false);
  failed = false; h.patchSnapshot({ latestSeq: 2 });
  await h.runtime.ensureConnected(task, configured, true);
  assert.equal(h.runtime.view(task.id).synchronizing, false);
});

test('an idle protocol failure updates connection state without a pending request',async()=>{
  const h=harness();await h.runtime.connect(task,host);h.closed('Invalid frame');
  assert.equal(h.runtime.view(task.id).connected,false);
  assert.equal(h.runtime.view(task.id).error,'Invalid frame');
});

test('a changed endpoint never reuses the previous Agent connection',async()=>{
  const h=harness();await h.runtime.connect(task,host);await h.runtime.connect(task,{...host,hostname:'new-machine'});
  assert.equal(h.calls.filter(c=>c.method==='hello').length,2);
  await assert.rejects(h.runtime.send(task,{...host,removed:true}),/真实 SSH/);
  assert.equal(h.calls.some(c=>c.method==='run.start'),false);
});

test('entering a saved-credential task prepares Agent once and reuses its connecting and connected session', async () => {
  const h=harness({pauseBootstrap:true}); const configured={...host,credentialId:'key'};
  const first=h.runtime.ensureConnected(task,configured); const again=h.runtime.ensureConnected(task,configured);
  h.release(); await Promise.all([first,again]);
  assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  await h.runtime.ensureConnected(task,configured); assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  h.runtime.disconnect(task.id); await h.runtime.ensureConnected(task,configured);
  assert.equal(h.runtime.view(task.id).connected,false); assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  await h.runtime.ensureConnected(task,configured,true); assert.equal(h.calls.filter(c=>c.method==='hello').length,2);
});

test('automatic Agent preparation throttles refresh failures, but changed credentials permit a new attempt', async () => {
  const h=harness({snapshotPatch:{sessionId:'invalid'}}); const configured={...host,credentialId:'key'};
  await assert.rejects(h.runtime.ensureConnected(task,configured),/数据无效/);
  const count=h.calls.filter(c=>c.method==='hello').length;
  await h.runtime.ensureConnected(task,configured); assert.equal(h.calls.filter(c=>c.method==='hello').length,count);
  await assert.rejects(h.runtime.ensureConnected(task,{...configured,credentialId:'replacement'}),/数据无效/);
  assert.equal(h.calls.filter(c=>c.method==='hello').length,count+1);
});

test('automatic Agent preparation excludes unconfigured and removed hosts', async () => {
  const h=harness();
  for(const candidate of [host,{...host,credentialId:'key',removed:true}])
    await h.runtime.ensureConnected(task,candidate);
  assert.equal(h.calls.length,0); assert.equal(h.runtime.isEnabled(task.id),false);
});

test('automatic navigation to a changed target replaces the connection and fences an older bootstrap', async () => {
  const h=harness({pauseBootstrap:true}); const configured={...host,credentialId:'key'};
  const original=h.runtime.ensureConnected(task,configured); original.catch(()=>{});
  const replacement=h.runtime.ensureConnected(task,{...configured,hostname:'replacement'});
  h.release(); await assert.rejects(original,/取消/); await replacement;
  assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  assert.equal(h.runtime.view(task.id).connected,true);
  await h.runtime.ensureConnected(task,{...configured,hostname:'third'});
  assert.equal(h.calls.filter(c=>c.method==='hello').length,2);
});

test('saving credentials leaves idle Agent tasks dormant until opened and does not restart attached sessions', async () => {
  const h=harness(); await h.runtime.ensureConnected(task,host); assert.equal(h.calls.length,0);
  const configured={...host,credentialId:'saved'}; h.runtime.savedHostUpdated(configured); h.runtime.savedHostUpdated(configured);
  await new Promise(setImmediate); assert.equal(h.calls.length,0);
  await h.runtime.ensureConnected(task,configured); assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  h.runtime.savedHostUpdated({...configured,credentialId:'replacement'}); await new Promise(setImmediate);
  assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  h.runtime.disconnect(task.id); h.runtime.savedHostUpdated(configured); await new Promise(setImmediate);
  assert.equal(h.runtime.view(task.id).connected,false); assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
});

test('saving credentials resumes Agent authentication and updates later bootstrap channels without mutating host input', async () => {
  const h=harness({pauseAuthentication:true}); const connecting=h.runtime.connect(task,host);
  await new Promise(setImmediate); assert.equal(h.runtime.view(task.id).sshState.phase,'auth');
  h.runtime.savedHostUpdated({...host,credentialId:'saved-password',authentication:'password'});
  h.runtime.savedHostUpdated({...host,credentialId:'saved-password',authentication:'password'});
  await connecting;
  assert.equal(h.calls.filter(c=>c.method==='ssh.selectCredential').length,1);
  assert.deepEqual(h.calls.find(c=>c.method==='ssh.selectCredential').params,{id:'saved-password',kind:'password'});
  assert.equal(h.preparingHost().credentialId,'saved-password'); assert.equal(h.preparingHost().authentication,'password');
  assert.equal(host.credentialId,undefined); assert.equal(host.authentication,'privateKey');
  assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
});

test('saving configuration cannot send Agent credentials to another identity or interrupt a connecting channel', async () => {
  const h=harness({pauseAuthentication:true}); const connecting=h.runtime.connect(task,host); connecting.catch(()=>{});
  await new Promise(setImmediate);
  for(const saved of [host,{...host,credentialId:'saved',hostname:'other'},{...host,credentialId:'saved',username:'other'},
    {...host,credentialId:'saved',removed:true}]) h.runtime.savedHostUpdated(saved);
  h.authenticationState({phase:'connecting'}); h.runtime.savedHostUpdated({...host,credentialId:'saved'});
  assert.equal(h.calls.filter(c=>c.method==='ssh.selectCredential').length,0);
  h.authenticationState({phase:'auth',credentialBusy:false}); h.runtime.savedHostUpdated({...host,credentialId:'saved'}); await connecting;
  assert.equal(h.calls.filter(c=>c.method==='ssh.selectCredential').length,1);
});

test('transport loss allows an automatic saved-credential reconnect without restarting a run', async () => {
  const h=harness(); const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);
  h.closed('network unavailable');
  assert.equal(h.runtime.view(task.id).connected,false);
  const reconnect=h.runtime.ensureConnected(task,configured);
  assert.strictEqual(h.runtime.ensureConnected(task,configured,true),reconnect);
  await reconnect;
  assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.calls.filter(c=>c.method==='hello').length,2);
  assert.equal(h.calls.some(c=>c.method==='run.start'||c.method==='run.stop'),false);
});

test('ordinary status refreshes use exponential retry cooldown capped at one minute', async () => {
  const h=harness({snapshotPatch:{sessionId:'invalid'}}); const configured={...host,credentialId:'saved'};
  await assert.rejects(h.runtime.ensureConnected(task,configured),/数据无效/);
  let attempts=1;
  for(const delay of [5000,10000,20000,40000,60000,60000]){
    for(let refresh=0;refresh<4;refresh++)await h.runtime.ensureConnected(task,configured);
    h.advance(delay-1);await h.runtime.ensureConnected(task,configured);
    assert.equal(h.prepareCount(),attempts);
    h.advance(1);await assert.rejects(h.runtime.ensureConnected(task,configured),/数据无效/);
    assert.equal(h.prepareCount(),++attempts);
  }
});

test('foreground or task re-entry retries a prior failure immediately and deduplicates concurrent resume', async () => {
  const h=harness({snapshotPatch:{sessionId:'invalid'}}); const configured={...host,credentialId:'saved'};
  await assert.rejects(h.runtime.ensureConnected(task,configured),/数据无效/);
  await h.runtime.ensureConnected(task,configured);assert.equal(h.prepareCount(),1);
  const resumed=h.runtime.ensureConnected(task,configured,true);
  assert.strictEqual(h.runtime.ensureConnected(task,configured,true),resumed);
  await assert.rejects(resumed,/数据无效/);
  assert.equal(h.prepareCount(),2);
  await h.runtime.ensureConnected(task,configured);assert.equal(h.prepareCount(),2);
});

test('publishing initial connection state cannot create a reentrant bootstrap', async () => {
  const h=harness({pauseBootstrap:true}); const configured={...host,credentialId:'saved'};
  const attempts=[];
  h.runtime.subscribe(view=>{if(view.busy&&!view.connected)attempts.push(h.runtime.ensureConnected(task,configured));});
  const connecting=h.runtime.ensureConnected(task,configured);
  await new Promise(setImmediate);
  assert.equal(h.prepareCount(),1);assert.ok(attempts.length>0);
  assert.ok(attempts.every(operation=>operation===connecting));
  h.release();await connecting;
  assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
});

test('foreground resume preserves a channel waiting for host trust or credential interaction', async () => {
  for(const phase of ['verify','auth']){
    const h=harness({pauseAuthentication:true}); const configured={...host,credentialId:'saved'};
    const connecting=h.runtime.ensureConnected(task,configured);
    await new Promise(setImmediate);
    h.authenticationState({phase,credentialBusy:false});
    const waiting=h.runtime.connection(task.id);
    assert.strictEqual(h.runtime.ensureConnected(task,configured,true),connecting);
    assert.strictEqual(h.runtime.connection(task.id),waiting);
    assert.equal(h.calls.some(c=>c.method==='ssh.selectCredential'),false);
    assert.equal(h.prepareCount(),1);
    h.releaseAuthentication();await connecting;
  }
});

test('cancelling password authentication publishes a non-interactive state and fences stale callbacks', async () => {
  const h = harness({ pauseAuthentication: true });
  const pending = h.runtime.connect(task, host); pending.catch(() => {});
  await new Promise(setImmediate);
  h.authenticationState({ phase: 'auth', requiresInteraction: true, message: 'rejected' });
  assert.equal(h.runtime.view(task.id).sshState.requiresInteraction, true);
  const old = h.runtime.connection(task.id);
  h.runtime.disconnect(task.id);
  assert.equal(old.closed, true);
  assert.equal(h.runtime.view(task.id).sshState.phase, 'closed');
  assert.equal(h.runtime.view(task.id).sshState.requiresInteraction, false);
  h.authenticationState({ phase: 'auth', requiresInteraction: true, message: 'late' });
  assert.equal(h.runtime.view(task.id).sshState.phase, 'closed');
  h.releaseAuthentication();
  await assert.rejects(pending, /取消/);
});

test('a corrected password is forwarded to later SSH channels only within that connection attempt', async () => {
  const h = harness({ pauseAuthentication: true });
  const pending = h.runtime.connect(task, host);
  await new Promise(setImmediate);
  h.runtime.authenticate(task.id, 'password', 'wrong', '');
  h.authenticationState({ phase: 'auth', requiresInteraction: true, message: 'rejected' });
  h.runtime.authenticate(task.id, 'password', 'corrected', '');
  h.releaseAuthentication();
  await pending;
  assert.equal(h.channels.at(-1).initialPassword, 'corrected');
  assert.doesNotMatch(JSON.stringify(h.runtime.view(task.id)), /corrected/);
  h.runtime.disconnect(task.id);
  const next = h.runtime.connect(task, host); await new Promise(setImmediate); h.releaseAuthentication(); await next;
  assert.equal(h.channels.at(-1).initialPassword, undefined);
});

test('explicit cancellation remains stopped through refreshes and resumes when the task is reopened', async () => {
  const h=harness({pauseAuthentication:true}); const configured={...host,credentialId:'saved'};
  const canceled=h.runtime.ensureConnected(task,configured);canceled.catch(()=>{});
  await new Promise(setImmediate);h.runtime.disconnect(task.id);
  h.advance(120000);await h.runtime.ensureConnected(task,configured);
  assert.equal(h.prepareCount(),1);assert.equal(h.runtime.connection(task.id),undefined);
  const reopened=h.runtime.ensureConnected(task,configured,true);
  assert.notStrictEqual(reopened,canceled);
  h.releaseAuthentication();await assert.rejects(canceled,/取消/);await reopened;
  assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.prepareCount(),2);
});

test('detachAll permits a fresh foreground connection before an older bootstrap settles', async () => {
  const h=harness({pauseBootstrap:true}); const configured={...host,credentialId:'saved'};
  const abandoned=h.runtime.ensureConnected(task,configured);abandoned.catch(()=>{});
  await new Promise(setImmediate);h.runtime.detachAll();
  const resumed=h.runtime.ensureConnected(task,configured,true);
  assert.notStrictEqual(resumed,abandoned);
  await new Promise(setImmediate);assert.equal(h.prepareCount(),2);
  h.release();await assert.rejects(abandoned,/取消/);await resumed;
  assert.equal(h.calls.filter(c=>c.method==='hello').length,1);
  assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.calls.some(c=>c.method==='run.stop'),false);
});

test('a late atomic snapshot reply from a detached transport cannot replace the resumed session', async () => {
  const h=harness({pauseSnapshot:true}); const configured={...host,credentialId:'saved'};
  const abandoned=h.runtime.ensureConnected(task,configured);abandoned.catch(()=>{});
  await new Promise(setImmediate);
  assert.equal(h.calls.filter(c=>c.method==='session.resume').length,1);
  h.runtime.detachAll();const resumed=h.runtime.ensureConnected(task,configured,true);
  await new Promise(setImmediate);h.releaseSnapshot();
  await assert.rejects(abandoned,/取消/);await resumed;
  assert.equal(h.calls.filter(c=>c.method==='session.resume').length,2);
  assert.equal(h.calls.some(c=>c.method==='session.subscribe'),false);
  assert.equal(h.runtime.view(task.id).connected,true);
});

test('reconnecting keeps the last conversation snapshot visible throughout transport preparation', async () => {
  const h=harness({snapshotPatch:{messages:[{id:'saved',role:'user',text:'Previous question',runId:'old',createdAt:'2026-09-11'}]}});
  const configured={...host,credentialId:'saved'};await h.runtime.ensureConnected(task,configured);
  const retained=h.runtime.view(task.id).snapshot;
  h.closed('network unavailable');const before=h.views.length;
  const resumed=h.runtime.ensureConnected(task,configured,true);await Promise.resolve();
  assert.strictEqual(h.runtime.view(task.id).snapshot,retained);
  await resumed;
  assert.ok(h.views.slice(before).every(view=>view.snapshot?.messages[0]?.text==='Previous question'));
});

test('status-only views keep the execution array reference and new tool events replace it', async () => {
  const h=harness();await h.runtime.connect(task,host);
  const previous=h.runtime.view(task.id).tools;
  assert.strictEqual(h.runtime.view(task.id).tools,previous);
  h.emit({sessionId:task.id,runId:'r1',seq:1,type:'run.started',time:'2026-09-11',data:{requestId:'q1',prompt:'Read file'}});
  assert.strictEqual(h.runtime.view(task.id).tools,previous);
  h.emit({sessionId:task.id,runId:'r1',seq:2,type:'tool.started',time:'2026-09-11',data:{toolCallId:'t1',toolName:'read',input:{path:'file'}}});
  assert.notStrictEqual(h.runtime.view(task.id).tools,previous);
  assert.equal(previous.length,0);assert.equal(h.runtime.view(task.id).tools.length,1);
});

test('an outbox pinned to another target throttles automatic retries without executing remote commands', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  h.records.set(task.id,{taskId:task.id,accountId:account.id,enabled:true,afterSeq:0,
    pending:{target,requestId:'pending',prompt:'Pending work',accountId:account.id,model:{provider:account.provider,modelId:account.model}}});
  const changed={...configured,hostname:'elsewhere'};
  await assert.rejects(h.runtime.ensureConnected(task,changed),/原连接/);
  const viewCount=h.views.length;
  await h.runtime.ensureConnected(task,changed);
  assert.equal(h.views.length,viewCount);assert.equal(h.prepareCount(),0);assert.equal(h.calls.length,0);
  await h.runtime.ensureConnected(task,configured);
  assert.equal(h.runtime.view(task.id).connected,true);
});

test('foreground probes and refreshes a live session without bootstrap or a loading transition', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.blockHello();
  const before=h.views.length;const resumed=h.runtime.ensureConnected(task,configured,true);
  assert.strictEqual(h.runtime.ensureConnected(task,configured,true),resumed);
  await new Promise(setImmediate);
  assert.equal(h.runtime.view(task.id).busy,false);assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.prepareCount(),1);assert.equal(h.views.length,before+1);
  assert.equal(h.runtime.view(task.id).synchronizing,true);
  assert.equal(h.runtime.view(task.id).connectionBusy,true);
  assert.equal(h.calls.at(-1).method,'hello');assert.equal(h.calls.at(-1).timeout,5000);
  h.releaseHello();await resumed;
  assert.equal(h.prepareCount(),1);assert.equal(h.views.length,before+3);
  assert.equal(h.views.at(-1).busy,false);assert.equal(h.views.at(-1).synchronizing,false);
  assert.equal(h.views.at(-1).connectionBusy,false);
  assert.equal(h.calls.at(-1).method,'session.subscribe');
});

test('a socket that fails on its first foreground poll reconnects within the same resume operation', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.blockHello();
  const resumed=h.runtime.ensureConnected(task,configured,true);
  await new Promise(setImmediate);assert.equal(h.runtime.view(task.id).connected,true);
  h.closed('socket was lost while suspended');await resumed;
  assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.prepareCount(),2);
  assert.equal(h.calls.filter(c=>c.method==='session.resume').length,2);
  assert.equal(h.calls.some(c=>c.method==='run.start'||c.method==='run.stop'),false);
});

test('a foreground probe timeout makes one reconnect attempt and retains ordinary failure throttling', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.blockHello();
  const resumed=h.runtime.ensureConnected(task,configured,true);
  await new Promise(setImmediate);h.patchSnapshot({sessionId:'invalid'});h.rejectHello('request timeout');
  await assert.rejects(resumed,/数据无效/);
  assert.equal(h.prepareCount(),2);assert.equal(h.runtime.view(task.id).connected,false);
  await h.runtime.ensureConnected(task,configured);assert.equal(h.prepareCount(),2);
});

test('disconnect and detachAll cancel foreground probes without allowing a stale probe to reconnect', async () => {
  for(const detach of [false,true]){
    const h=harness();const configured={...host,credentialId:'saved'};
    await h.runtime.ensureConnected(task,configured);h.blockHello();
    const resumed=h.runtime.ensureConnected(task,configured,true);resumed.catch(()=>{});
    await new Promise(setImmediate);
    if(detach)h.runtime.detachAll();else h.runtime.disconnect(task.id);
    await assert.rejects(resumed,/取消/);
    assert.equal(h.runtime.view(task.id).connected,false);assert.equal(h.prepareCount(),1);
    await h.runtime.ensureConnected(task,configured);assert.equal(h.prepareCount(),1);
  }
});

test('changing targets while a foreground probe is pending cannot reconnect the previous endpoint', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.blockHello();
  const probe=h.runtime.ensureConnected(task,configured,true);probe.catch(()=>{});
  await new Promise(setImmediate);
  await h.runtime.ensureConnected(task,{...configured,hostname:'replacement'},true);
  await assert.rejects(probe,/取消/);
  assert.equal(h.prepareCount(),2);assert.equal(h.preparingHost().hostname,'replacement');
  assert.equal(h.runtime.view(task.id).connected,true);
});

test('a valid authoritative reconnect snapshot replaces retained history even after remote storage was reset', async () => {
  const h=harness({snapshotPatch:{latestSeq:12}});const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.closed('network unavailable');
  h.patchSnapshot({latestSeq:0,title:'Recovered remote session'});
  await h.runtime.ensureConnected(task,configured,true);
  assert.equal(h.runtime.view(task.id).snapshot.latestSeq,0);
  assert.equal(h.runtime.view(task.id).snapshot.title,'Recovered remote session');
  assert.equal(h.calls.filter(c=>c.method==='session.resume').length,2);
  assert.equal(h.calls.some(c=>c.method==='session.subscribe'),false);
});

test('verified installation fast path skips bootstrap and restores with one snapshot RPC', async () => {
  const h=harness({cachedInstallation:true,capabilities:['sessions.resume']});
  await h.runtime.connect(task,host);
  assert.equal(h.prepareCount(),0); assert.equal(h.bridgeOpens(),1);
  assert.deepEqual(h.calls.map(c=>c.method),['hello','session.resume']);
  assert.equal(h.remembered.length,1); assert.equal(h.keyReads(),0);
  assert.equal(h.runtime.view(task.id).connected,true);
  const stages=h.timings.map(t=>t[1]);
  for(const name of ['ssh-ready','agent-hello','session-sync','total-ready'])assert.ok(stages.includes(name));
  const logs=JSON.stringify(h.timings);
  for(const value of [secret,host.hostname,host.username,task.directory,task.draft])assert.equal(logs.includes(value),false);
});

test('an explicit missing installation performs exactly one full fallback and remembers only the successful bridge', async () => {
  const h=harness({cachedInstallation:true,capabilities:['sessions.resume'],
    bridgeExit:{exitCode:72,stderr:'NERVLET_INSTALLATION_MISSING_V1\n',stdout:''}});
  await h.runtime.connect(task,host);
  assert.equal(h.invalidations(),1); assert.equal(h.prepareCount(),1); assert.equal(h.bridgeOpens(),2);
  assert.equal(h.remembered.length,1); assert.equal(h.remembered[0].installation.command,'bridge');
  assert.equal(h.calls.filter(c=>c.method==='session.resume').length,1);
  assert.equal(h.calls.some(c=>c.method==='run.start'),false);
});

test('network and arbitrary remote exits do not invalidate cache or trigger an extra bootstrap', async () => {
  for(const options of [{bridgeError:'network unreachable'}, {bridgeExit:{exitCode:1,stderr:'failed',stdout:''}},
    {bridgeExit:{exitCode:72,stderr:'different application failure',stdout:''}}]) {
    const h=harness({cachedInstallation:true,...options});
    await assert.rejects(h.runtime.connect(task,host));
    assert.equal(h.invalidations(),0); assert.equal(h.prepareCount(),0); assert.equal(h.bridgeOpens(),1);
    assert.equal(h.remembered.length,0); assert.equal(h.runtime.view(task.id).connected,false);
    assert.equal(h.calls.some(c=>c.method.startsWith('session.')),false);
  }
});

test('cancel while looking up the installation hint prevents any remote work or cache commit', async () => {
  const h=harness({cachedInstallation:true,pauseCache:true});
  const pending=h.runtime.connect(task,host); await new Promise(setImmediate);
  h.runtime.disconnect(task.id);h.releaseCache();
  await assert.rejects(pending,/取消/);
  assert.equal(h.prepareCount(),0);assert.equal(h.bridgeOpens(),0);assert.equal(h.remembered.length,0);
});

test('cancel during a missing-installation fallback cannot launch the repaired bridge', async () => {
  const h=harness({cachedInstallation:true,pauseBootstrap:true,
    bridgeExit:{exitCode:72,stderr:'NERVLET_INSTALLATION_MISSING_V1',stdout:''}});
  const pending=h.runtime.connect(task,host);await new Promise(setImmediate);
  assert.equal(h.invalidations(),1);h.runtime.disconnect(task.id);h.release();
  await assert.rejects(pending,/取消/);
  assert.equal(h.bridgeOpens(),1);assert.equal(h.remembered.length,0);
});

test('snapshot and live events received together preserve the first new run and following output', async () => {
  const time='2026-09-11T00:00:00Z';
  const started={sessionId:task.id,runId:'r1',seq:1,type:'run.started',time,data:{requestId:'q1',prompt:'Read file'}};
  const message={sessionId:task.id,runId:'r1',seq:2,type:'message.delta',time,data:{messageId:'m1',delta:'Latest output',contentIndex:0,contentType:'text'}};
  const h=harness({capabilities:['sessions.resume'],resumeEvents:[started,message,message]});
  await h.runtime.connect(task,host);
  const view=h.runtime.view(task.id);
  assert.equal(view.snapshot.latestSeq,2);assert.equal(view.snapshot.activeRunId,'r1');
  assert.equal(view.snapshot.messages.at(-1).text,'Latest output');
  assert.equal(h.calls.some(c=>c.method==='session.subscribe'),false);
});

test('resume event buffer ignores other sessions and events already included in the snapshot', async () => {
  const time='2026-09-11T00:00:00Z';
  const event={sessionId:task.id,runId:'r1',seq:1,type:'run.started',time,data:{requestId:'q1',prompt:'Read file'}};
  const h=harness({capabilities:['sessions.resume'],snapshotPatch:{latestSeq:1},resumeEvents:[event,{...event,sessionId:'other',seq:2}]});
  await h.runtime.connect(task,host);
  assert.equal(h.runtime.view(task.id).snapshot.latestSeq,1);
  assert.equal(h.runtime.view(task.id).snapshot.messages.length,0);
});

test('oversized restoration increments fail closed instead of silently dropping new messages', async () => {
  const event={sessionId:task.id,runId:'r1',seq:1,type:'message.delta',time:'2026-09-11T00:00:00Z',data:{messageId:'m1',delta:'x'.repeat(1024)}};
  const h=harness({capabilities:['sessions.resume'],resumeEvents:Array(4097).fill(event)});
  await assert.rejects(h.runtime.connect(task,host),/超过限制/);
  assert.equal(h.runtime.view(task.id).connected,false);
});

test('a late atomic snapshot from a cancelled connection cannot overwrite its replacement', async () => {
  const h=harness({capabilities:['sessions.resume'],pauseSnapshot:true});
  const pending=h.runtime.connect(task,host); await new Promise(setImmediate);
  h.runtime.disconnect(task.id);const next=h.runtime.connect(task,host);h.releaseSnapshot();
  await assert.rejects(pending,/取消/);await next;
  assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.calls.filter(c=>c.method==='session.resume').length,2);
});

test('atomic resume still reconciles an accepted outbox without starting or authenticating a model run', async () => {
  const h=harness({cachedInstallation:true,capabilities:['sessions.resume'],lookupAccepted:true});
  h.records.set(task.id,{taskId:task.id,accountId:'deleted-account',enabled:true,afterSeq:0,
    pending:{target,requestId:'old-request',prompt:task.draft,accountId:'deleted-account',model:{provider:'deepseek',modelId:'test-model'}}});
  await h.runtime.send(task,host);
  assert.deepEqual(h.calls.map(c=>c.method),['hello','session.resume','run.lookup']);
  assert.equal(h.records.get(task.id).pending,undefined);assert.equal(h.keyReads(),0);
});

test('a snapshot reply followed by EOF in the same poll cannot mark a dead channel connected', async () => {
  const h=harness({cachedInstallation:true,capabilities:['sessions.resume'],closeDuringResume:true});
  await assert.rejects(h.runtime.connect(task,host),/通道已关闭/);
  assert.equal(h.runtime.view(task.id).connected,false);
  assert.equal(h.invalidations(),0);assert.equal(h.prepareCount(),0);
  assert.equal(h.views.some(v=>v.connected),false);
});

test('cancelling during buffered replay stops old events and preserves the disconnect state', async () => {
  const time='2026-09-11T00:00:00Z';
  const events=[{sessionId:task.id,runId:'r1',seq:1,type:'run.started',time,data:{requestId:'q1',prompt:'Read file'}},
    {sessionId:task.id,runId:'r1',seq:2,type:'message.delta',time,data:{messageId:'m1',delta:'must not apply'}}];
  const h=harness({capabilities:['sessions.resume'],resumeEvents:events});let cancelled=false;
  h.runtime.subscribe(view=>{if(view.snapshot?.latestSeq===1&&!cancelled){cancelled=true;h.runtime.disconnect(task.id);}});
  await assert.rejects(h.runtime.connect(task,host),/取消/);
  const view=h.runtime.view(task.id);
  assert.equal(view.connected,false);assert.equal(view.snapshot.latestSeq,1);assert.equal(view.status,zh('agent_disconnected_234'));
  assert.match(view.error,/远端任务继续执行/);
});

test('a matching remote version without atomic resume fails before session mutation or caching', async () => {
  for (const capabilities of [null, [], ['sessions.read']]) {
    const h=harness({cachedInstallation:true,capabilities});
    await assert.rejects(h.runtime.connect(task,host), /缺少 sessions\.resume 能力/);
    assert.deepEqual(h.calls.map(call=>call.method),['hello']);
    assert.equal(h.remembered.length,0);assert.equal(h.invalidations(),0);
    assert.equal(h.runtime.connection(task.id),undefined);
    assert.equal(h.runtime.view(task.id).connected,false);assert.equal(h.runtime.view(task.id).busy,false);
    assert.equal(h.runtime.view(task.id).snapshot,undefined);
  }
});

for (const pauseStage of ['ready','upload']) {
  test('background interrupts '+pauseStage+' preparation and foreground rebuilds once with the same resume scope', async () => {
    const h=harness({pauseStage});const configured={...host,credentialId:'saved'};
    const first=h.runtime.ensureConnected(task,configured);first.catch(()=>{});
    await new Promise(setImmediate);const oldChannel=h.runtime.connection(task.id);
    assert.equal(h.prepareCount(),1);assert.equal(h.bootstrapContracts[0].resumeScope,task.id);
    h.foreground(false);await assert.rejects(first,/取消/);
    assert.equal(oldChannel.closed,true);assert.equal(h.runtime.connection(task.id),undefined);
    assert.equal(h.runtime.view(task.id).busy,false);assert.match(h.runtime.view(task.id).status,/返回 App 后自动继续/);
    assert.equal(h.runtime.view(task.id).error,'');assert.equal(h.bootstrapContracts[0].cancelled(),true);
    await h.runtime.ensureConnected(task,configured,true);assert.equal(h.prepareCount(),1);
    h.foreground(true);const resumed=h.runtime.ensureConnected(task,configured,true);
    assert.notStrictEqual(resumed,first);assert.strictEqual(h.runtime.ensureConnected(task,configured,true),resumed);
    await new Promise(setImmediate);assert.equal(h.prepareCount(),2);
    assert.equal(h.bootstrapContracts[0].cancelled(),true);assert.equal(h.bootstrapContracts[1].cancelled(),false);
    assert.equal(h.bootstrapContracts[1].resumeScope,task.id);h.releaseStage();await resumed;
    assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.bridgeOpens(),1);
    assert.equal(h.calls.filter(call=>call.method==='session.resume').length,1);
    assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.stop'),false);
  });
}

test('background pause preserves retained messages and the uncertain outbox until the fresh connection reconciles it', async () => {
  const h=harness({pauseStage:'upload',lookupAccepted:true});const configured={...host,credentialId:'saved'};
  const initial=h.runtime.connect(task,configured);await new Promise(setImmediate);h.releaseStage();await initial;
  h.emit({sessionId:task.id,runId:'old',seq:1,type:'run.started',time:'2026-09-11',data:{requestId:'old-request',prompt:'Keep history'}});
  const snapshot=h.runtime.view(task.id).snapshot;h.closed('network unavailable');
  h.records.set(task.id,{taskId:task.id,accountId:account.id,enabled:true,afterSeq:1,pending:{target,requestId:'uncertain',prompt:'Uncertain',accountId:account.id,model:{provider:account.provider,modelId:account.model}}});
  // Stop during the cache-await gap before a replacement channel can be created.
  const reconnect=h.runtime.ensureConnected(task,configured,true);reconnect.catch(()=>{});h.foreground(false);
  await assert.rejects(reconnect,/取消/);assert.strictEqual(h.runtime.view(task.id).snapshot,snapshot);
  assert.equal(h.records.get(task.id).pending.requestId,'uncertain');
  h.foreground(true);await h.runtime.ensureConnected(task,configured,true);
  assert.equal(h.records.get(task.id).pending,undefined);assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.stop'),false);
});

test('real host-trust and bad-credential interaction remains on its original channel across background and foreground', async () => {
  for(const phase of ['verify','auth']) {
    const h=harness({pauseAuthentication:true});const configured={...host,credentialId:'saved'};
    const first=h.runtime.ensureConnected(task,configured);await new Promise(setImmediate);
    h.authenticationState({phase,credentialBusy:false,requiresInteraction:true});const channel=h.runtime.connection(task.id);
    h.foreground(false);h.foreground(true);
    assert.strictEqual(h.runtime.ensureConnected(task,configured,true),first);
    assert.strictEqual(h.runtime.connection(task.id),channel);assert.equal(channel.closed,false);
    assert.equal(h.prepareCount(),1);assert.equal(h.calls.some(call=>call.method==='ssh.selectCredential'),false);
    h.releaseAuthentication();await first;
  }
});

test('connected Agent survives background and uses the bounded foreground probe instead of bootstrapping', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};await h.runtime.ensureConnected(task,configured);
  const channel=h.runtime.connection(task.id);h.foreground(false);
  assert.equal(h.runtime.view(task.id).connected,true);assert.equal(channel.closed,false);
  h.foreground(true);h.blockHello();const resumed=h.runtime.ensureConnected(task,configured,true);
  await new Promise(setImmediate);assert.equal(h.calls.at(-1).timeout,5000);h.releaseHello();await resumed;
  assert.equal(h.prepareCount(),1);assert.strictEqual(h.runtime.connection(task.id),channel);
});

test('session reentry and foreground refresh a missed final event without sending or replaying a prompt', async () => {
  for (const foreground of [false, true]) {
    const reply = { id:'reply', role:'assistant', runId:'run', createdAt:'2026-11-08T00:00:00Z',
      text:'Partial', content:[{type:'text',text:'Partial'}], status:'streaming' };
    const h = harness({snapshotPatch:{status:'running',activeRunId:'run',latestSeq:10,messages:[reply]}});
    const configured = {...host,credentialId:'saved'};
    await h.runtime.ensureConnected(task,configured);
    const channel = h.runtime.connection(task.id);
    h.patchSnapshot({status:'idle',activeRunId:null,latestSeq:12,messages:[{...reply,
      text:'Finished',content:[{type:'text',text:'Finished'}],status:'completed'}]});
    if (foreground) { h.foreground(false); h.foreground(true); }
    const start = h.calls.length;
    await h.runtime.ensureConnected(task,configured,true);
    const view = h.runtime.view(task.id);
    assert.equal(view.snapshot.status,'idle'); assert.equal(view.snapshot.latestSeq,12);
    assert.equal(view.snapshot.messages.at(-1).status,'completed'); assert.equal(view.snapshot.messages.at(-1).text,'Finished');
    assert.equal(view.synchronizing,false);
    assert.deepEqual(h.calls.slice(start).map(call=>call.method),['hello','session.subscribe']);
    assert.strictEqual(h.runtime.connection(task.id),channel); assert.equal(h.prepareCount(),1);
    assert.equal(h.keyReads(),0); assert.equal(task.draft,'Fix this');
    h.runtime.detachAll();
  }
});

test('concurrent session entries share the foreground probe and bounded snapshot refresh', async () => {
  let release;
  const h = harness({featureRequest:async (method,_params,{snapshot})=>{
    if(method==='session.subscribe') return new Promise(resolve=>{release=()=>resolve({snapshot:normalize(snapshot)});});
  }});
  const configured = {...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);
  const start = h.calls.length;
  const first = h.runtime.ensureConnected(task,configured,true);
  assert.strictEqual(h.runtime.ensureConnected(task,configured,true),first);
  await new Promise(setImmediate);
  assert.strictEqual(h.runtime.ensureConnected(task,configured,true),first);
  assert.equal(h.calls.at(-1).timeout,8000);
  assert.deepEqual(h.calls.slice(start).map(call=>call.method),['hello','session.subscribe']);
  release(); await first;
  h.runtime.detachAll();
});

test('failed entry refresh preserves history and retries on the next entry without reconnecting or running', async () => {
  let failed = true;
  const message = {id:'reply',role:'assistant',runId:'run',createdAt:'2026-11-08T00:00:00Z',text:'Keep',content:[{type:'text',text:'Keep'}],status:'completed'};
  const h = harness({snapshotPatch:{messages:[message]},featureRequest:method=>{
    if(method==='session.subscribe'&&failed) throw Error('sync unavailable');
  }});
  const configured = {...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);
  await h.runtime.ensureConnected(task,configured,true);
  assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.runtime.view(task.id).synchronizing,true);
  assert.equal(h.runtime.view(task.id).connectionBusy,false);
  assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[message]);
  failed=false; h.patchSnapshot({status:'failed',latestSeq:2,lastError:{code:'MODEL_ERROR',message:'Failed remotely'}});
  await h.runtime.ensureConnected(task,configured,true);
  assert.equal(h.runtime.view(task.id).snapshot.status,'failed');
  assert.equal(h.runtime.view(task.id).synchronizing,false);
  assert.equal(h.prepareCount(),1); assert.equal(h.calls.some(call=>call.method.startsWith('run.')),false);
  h.runtime.detachAll();
});

test('entry refresh cannot roll back newer live events or replace the history window being read', async () => {
  let release;
  const older={id:'pi-older',piEntryId:'older',role:'user',runId:'old',createdAt:'2026-11-08T00:00:00Z',text:'Older'};
  const h=harness({snapshotPatch:{messages:[older],history:{after:'older',total:10}},featureRequest:async (method,_params,{snapshot})=>{
    if(method==='session.subscribe') return new Promise(resolve=>{release=()=>resolve({snapshot:normalize(snapshot)});});
  }});
  const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);
  h.patchSnapshot({messages:[{...older,id:'pi-latest',piEntryId:'latest',text:'Latest'}],history:{before:'latest',total:11}});
  const refresh=h.runtime.ensureConnected(task,configured,true); await new Promise(setImmediate);
  release(); await refresh;
  assert.equal(h.runtime.view(task.id).snapshot.messages[0].id,older.id);
  assert.equal(h.runtime.view(task.id).snapshot.history.after,'older');
  assert.equal(h.runtime.view(task.id).snapshot.history.total,11);
  const next=h.runtime.ensureConnected(task,configured,true); await new Promise(setImmediate);
  h.emit({sessionId:task.id,runId:'new-run',seq:1,type:'run.started',time:'2026-11-08T00:00:01Z',data:{requestId:'new',prompt:'New'}});
  release(); await next;
  assert.equal(h.runtime.view(task.id).snapshot.status,'running'); assert.equal(h.runtime.view(task.id).snapshot.latestSeq,1);
  assert.equal(h.runtime.view(task.id).synchronizing,false);
  h.runtime.detachAll();
});

test('foreground state set before runtime configuration prevents startup connections until the app returns', async () => {
  const h=harness({foregroundBeforeConfigure:false});const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured,true);assert.equal(h.prepareCount(),0);assert.equal(h.calls.length,0);
  await assert.rejects(h.runtime.connect(task,configured),/返回 App/);
  h.foreground(true);await h.runtime.ensureConnected(task,configured,true);assert.equal(h.prepareCount(),1);
});

test('a canceled send waiting for bootstrap cannot overwrite a foreground reconnect or submit a run', async () => {
  const h=harness({pauseStage:'ready'});const configured={...host,credentialId:'saved'};
  const sending=h.runtime.send(task,configured);sending.catch(()=>{});await new Promise(setImmediate);
  h.foreground(false);h.foreground(true);const resumed=h.runtime.ensureConnected(task,configured,true);
  await assert.rejects(sending,/取消/);h.releaseStage();await resumed;
  assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.runtime.view(task.id).error,'');
  assert.equal(h.runtime.view(task.id).busy,false);assert.equal(h.calls.some(call=>call.method==='run.start'),false);
});

test('an account list returning after background or explicit disconnect cannot start an old send', async () => {
  for (const interrupt of ['background','disconnect']) {
    const h=harness(); let release, entered;
    const waiting=new Promise(resolve=>{entered=resolve;});
    h.accounts.list=async()=>{entered();await new Promise(resolve=>{release=resolve;});return [account];};
    const sending=h.runtime.send(task,host);sending.catch(()=>{});await waiting;
    if(interrupt==='background'){h.foreground(false);h.foreground(true);}else h.runtime.disconnect(task.id);
    release();await assert.rejects(sending,/取消/);
    assert.equal(h.prepareCount(),0);assert.equal(h.channels.length,0);assert.equal(h.keyReads(),0);
    assert.equal(h.calls.some(call=>call.method==='run.start'),false);
    assert.equal(h.runtime.view(task.id).busy,false);
  }
});

test('a model key returning after background or replacement cannot submit on the current connection', async () => {
  for (const interrupt of ['background','replacement']) {
    const h=harness();const configured={...host,credentialId:'saved'};
    await h.runtime.ensureConnected(task,configured);let release, entered;
    const waiting=new Promise(resolve=>{entered=resolve;});
    h.accounts.readKeyForConnection=async()=>{entered();await new Promise(resolve=>{release=resolve;});return secret;};
    const sending=h.runtime.send(task,configured);sending.catch(()=>{});await waiting;
    if(interrupt==='background'){
      h.foreground(false);h.foreground(true);await h.runtime.ensureConnected(task,configured,true);
    }else {
      h.runtime.disconnect(task.id);await h.runtime.ensureConnected(task,configured,true);
    }
    release();await assert.rejects(sending,/取消/);
    assert.equal(h.calls.some(call=>call.method==='run.start'),false);
    assert.equal(h.records.get(task.id).pending,undefined);
    assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.runtime.view(task.id).error,'');
  }
});

test('runtime installation progress is exposed as remote setup, unlike ordinary connecting states', async () => {
  const h=harness({pauseStage:'upload',lookupAccepted:true});const configured={...host,credentialId:'saved'};
  const connecting=h.runtime.connect(task,configured);await new Promise(setImmediate);
  assert.equal(h.runtime.view(task.id).remoteSetup,false);
  h.setupProgress('Uploading 41%');
  assert.equal(h.runtime.view(task.id).remoteSetup,true);assert.equal(h.runtime.view(task.id).status,'Uploading 41%');
  h.releaseStage();await connecting;
  assert.equal(h.runtime.view(task.id).remoteSetup,false);assert.equal(h.runtime.view(task.id).connected,true);
});

test('the chat error strip separates sign-in, transport and failed-turn outcomes', async () => {
  const transport = harness(); await transport.runtime.connect(task, host);
  transport.closed('SSH connection lost');
  assert.equal(transport.runtime.view(task.id).errorKind, 'connection');
  for (const failure of [new AgentRemoteError('AUTH_FAILED', 'discarded credential'), oauthRejectedError(),
    signInRequiredError('Sign in to ChatGPT again')]) {
    const h = harness({ runError: failure }); await h.runtime.connect(task, host);
    await assert.rejects(h.runtime.send(task, host));
    assert.equal(h.runtime.view(task.id).errorKind, 'auth', failure.message);
    assert.equal(h.runtime.view(task.id).connectionError, failure.message);
  }
  for (const code of ['PROVIDER_ERROR', 'PROVIDER_RATE_LIMIT', 'CONTEXT_LIMIT']) {
    const h = harness({ runError: new AgentRemoteError(code, 'upstream refused the turn') });
    await h.runtime.connect(task, host); await assert.rejects(h.runtime.send(task, host));
    assert.equal(h.runtime.view(task.id).errorKind, 'run', code);
  }
  const cleared = harness(); await cleared.runtime.connect(task, host);
  assert.equal(cleared.runtime.view(task.id).errorKind, 'connection'); assert.equal(cleared.runtime.view(task.id).error, '');
});

test('each failure category owns one strip label and only transport offers reconnecting', async () => {
  const { agentErrorLabel } = loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets');
  assert.equal(agentErrorLabel('connection').id, 'app.string.chat_connection_failed');
  assert.equal(agentErrorLabel('auth').id, 'app.string.chat_sign_in_required');
  assert.equal(agentErrorLabel('run').id, 'app.string.chat_turn_failed');
  assert.equal(zh('chat_sign_in_required'), '需要重新登录');
  assert.equal(zh('chat_turn_failed'), '本轮执行失败');
});
