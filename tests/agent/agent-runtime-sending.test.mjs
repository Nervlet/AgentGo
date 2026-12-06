import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel, agentProviderCatalog } from '../helpers/agent-account-model.mjs';
import { task, host, account, secret, target, AgentRemoteError, normalize, harness, persistentCloudCache, cloudAccounts, featureCaps, activeFeatureSnapshot, featureQueue, visionAccount, visionAttachment } from '../helpers/agent-runtime-harness.mjs';

test('a run uses an independent connection and never persists or publishes the API key',async()=>{
  const h=harness();await h.runtime.send(task,host);
  const start=h.calls.find(call=>call.method==='run.start');
  assert.equal(start.params.credential.apiKey,secret);
  assert.equal(start.params.model.modelId,account.model);
  assert.equal(h.records.get(task.id).enabled,true);
  assert.equal(h.records.get(task.id).pending,undefined);
  assert.equal(JSON.stringify([...h.records.values()]).includes(secret),false);
  assert.equal(JSON.stringify(h.views).includes(secret),false);
});

test('new foreground HiShell sends offer the App browser before any pane opens', async () => {
  const browserDependency = loadEts('entry/src/main/ets/core/browser/LocalBrowserRuntime.ets', {
    '@kit.ArkTS': { url: { URL } }, '@kit.BasicServicesKit': { deviceInfo: { deviceType: '2in1', distributionOSApiVersion: 260001 } }
  }, { canIUse: () => true });
  const browser = browserDependency.LocalBrowserRuntime;
  const detach = browser.attachPresenter({ available: (hostId, taskId) => hostId === host.id && taskId === task.id,
    show: () => assert.fail('Sending should not open a browser until the first tool request') });
  try {
    const hishell = { ...host, hostname: '127.0.0.1', localEnvironment: 'hishell' };
    for (const [targetHost, capabilities, localBrowser] of [
      [hishell, ['sessions.resume', 'browser.device'], true],
      [hishell, ['sessions.resume'], undefined],
      [{ ...hishell, localEnvironment: undefined }, ['sessions.resume', 'browser.device'], undefined]
    ]) {
      const h = harness({ browserDependency, capabilities });
      await h.runtime.send(task, targetHost);
      assert.equal(h.calls.find(call => call.method === 'run.start').params.localBrowser, localBrowser);
    }
  } finally { detach(); }
});

test('connect clears a pending request the remote explicitly rejected', async () => {
  const h = harness({ lookupAccepted: false });
  h.records.set(task.id, { taskId: task.id, enabled: true, afterSeq: 0,
    pending: { target, requestId: 'run-1-1', prompt: 'Unconfirmed', accountId: account.id,
      model: { provider: account.provider, modelId: account.model } } });
  await h.runtime.connect(task, host);
  assert.equal(h.records.get(task.id).pending, undefined);
  assert.equal(h.runtime.view(task.id).pendingOperation, false);
});

test('an admitted pending request is reconciled without starting a duplicate run', async () => {
  const pending = harness({lookupAccepted:true});
  pending.records.set(task.id,{taskId:task.id,enabled:true,afterSeq:0,
    pending:{target,requestId:'old-request',prompt:task.draft,accountId:account.id,model:{provider:account.provider,modelId:account.model}}});
  await pending.runtime.send(task,host); assert.equal(pending.records.get(task.id).pending, undefined);
  assert.equal(pending.calls.some(c=>c.method==='run.start'), false);
});

test('Codex checks remote capability and host grant before forwarding short-lived credentials',async()=>{
 const codex={...account,provider:'openai-codex',model:'gpt-5.6-sol',baseUrl:'https://chatgpt.com/backend-api',authType:'oauth',oauth:{accountId:'account-123',expiresAt:Date.now()+60000,allowedHostIds:[host.id]}};
 const old=harness({savedAccounts:[codex]});await assert.rejects(old.runtime.send(task,host),/更新远端/);
 assert.equal(old.keyReads(),0);assert.ok(!old.calls.some(c=>c.method==='run.start'));
 const denied=harness({savedAccounts:[{...codex,oauth:{...codex.oauth,allowedHostIds:[]}}],capabilities:['sessions.resume','credentials.oauth.openai-codex']});
 await assert.rejects(denied.runtime.send(task,host),/授权此机器/);assert.equal(denied.keyReads(),0);
 const h=harness({savedAccounts:[codex],capabilities:['sessions.resume','credentials.oauth.openai-codex']});await h.runtime.send(task,host);
 const sent=h.calls.find(c=>c.method==='run.start').params.credential;
 assert.deepEqual(sent,{apiKey:secret,authType:'oauth',accountId:'account-123',expiresAt:codex.oauth.expiresAt});
 assert.ok(!('refreshToken' in sent));assert.ok(!JSON.stringify([...h.records.values(),h.views]).includes(secret));
});

test('removed providers cannot be selected, validated or sent to a new run',async()=>{
  const legacy={...account,provider:'removed-provider'};
  const h=harness({savedAccounts:[legacy]});
  await assert.rejects(h.runtime.selectModel(task.id,legacy.id,account.model),/暂不支持/);
  await assert.rejects(h.runtime.verify(legacy,task),/暂不支持/);
  await assert.rejects(h.runtime.send(task,host),/配置模型供应商/);
  assert.equal(h.keyReads(),0);
  assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='credentials.check'),false);
});

test('an unselected task ignores an invalid provider returned by its account dependency',async()=>{
  const invalid={...account,id:'invalid',provider:'unknown'};
  const h=harness({savedAccounts:[invalid,account]});
  await h.runtime.send(task,host);
  assert.equal(h.calls.find(call=>call.method==='run.start').params.model.provider,'deepseek');
  assert.equal(h.records.get(task.id).accountId,account.id);
});

test('providers without model listings do not read a key or issue a verification request',async()=>{
  const h=harness();
  await assert.rejects(h.runtime.verify({...account,provider:'qwen-token-plan-cn'},task),/不提供模型列表/);
  assert.equal(h.keyReads(),0);assert.equal(h.calls.length,0);
});

test('provider verification succeeds when its model listing is readable without requiring a selected model',async()=>{
  const h=harness({checkResult:{valid:true,modelAvailable:false}});
  await h.runtime.connect(task,host);
  assert.equal(await h.runtime.verify(account,task),'verified');
  assert.equal(h.calls.some(call=>call.method==='run.start'),false);
});

test('rapid send clicks cannot create two pending requests while connection is being prepared',async()=>{
  const h=harness({pauseBootstrap:true});const first=h.runtime.send(task,host);
  await assert.rejects(h.runtime.send(task,host),/稍候/);
  h.release();await first;
  assert.equal(h.calls.filter(call=>call.method==='run.start').length,1);
});

test('cancel during an async bootstrap gap fences later channel creation',async()=>{
  const h=harness({pauseBootstrap:true});const connecting=h.runtime.connect(task,host);
  h.runtime.disconnect(task.id);h.release();await assert.rejects(connecting,/取消/);
  assert.equal(h.calls.length,0);
  assert.equal(h.runtime.view(task.id).connected,false);
});

test('a lost acceptance reply is reconciled without sending the prompt again or reading a key',async()=>{
  const h=harness({lookupAccepted:true});
  h.records.set(task.id,{taskId:task.id,accountId:'deleted-account',enabled:true,afterSeq:0,
    pending:{target,requestId:'old-request',prompt:task.draft,accountId:'deleted-account',model:{provider:'deepseek',modelId:'test-model'}}});
  await h.runtime.send(task,host);
  assert.equal(h.calls.some(call=>call.method==='run.start'),false);
  assert.equal(h.records.get(task.id).pending,undefined);
  assert.ok(h.views.some(view=>view.acceptedPrompt===task.draft));
});

test('disconnect detaches transport without issuing run.stop',async()=>{
  const h=harness();await h.runtime.connect(task,host);h.runtime.disconnect(task.id);
  assert.equal(h.calls.some(call=>call.method==='run.stop'),false);
  assert.equal(h.runtime.view(task.id).connected,false);
});

test('replayed tool events do not duplicate the visible execution record',async()=>{
  const h=harness();await h.runtime.connect(task,host);
  h.emit({sessionId:task.id,runId:'r1',seq:1,type:'run.started',time:'2026-09-11T00:00:00Z',data:{requestId:'q1',prompt:'Read file'}});
  const event={sessionId:task.id,runId:'r1',seq:2,type:'tool.started',time:'2026-09-11T00:00:00Z',data:{toolCallId:'t1',toolName:'read',input:{path:'file'}}};
  h.emit(event);h.emit(event);
  assert.equal(h.runtime.view(task.id).tools.length,1);
});

test('invalid cross-session, run state or message snapshots cannot enter the UI',async()=>{
  for(const snapshotPatch of [{sessionId:'wrong-task'},{status:'made-up'},{status:'running',activeRunId:null},{messages:[{id:'a'}]}]){
    const h=harness({snapshotPatch});await assert.rejects(h.runtime.connect(task,host),/数据无效/);
    assert.equal(h.runtime.view(task.id).snapshot,undefined);
  }
});

test('unknown delivery remains pinned to its original machine',async()=>{
  const h=harness({runError:new Error('network timeout')});await assert.rejects(h.runtime.send(task,host),/timeout/);
  assert.equal(h.records.get(task.id).pending.target,target);
  const count=h.calls.length;
  await assert.rejects(h.runtime.connect(task,{...host,hostname:'elsewhere'}),/原连接/);
  assert.equal(h.calls.length,count);
});

test('new key-read failures and explicit pre-acceptance rejection release the outbox',async()=>{
  for(const options of [{readKeyError:new Error('locked')},{runError:new AgentRemoteError('INVALID_MODEL','bad model')},{runError:new AgentRemoteError('CREDENTIAL_EXPIRED','expired')}]){
    const h=harness(options);await assert.rejects(h.runtime.send(task,host));
    assert.equal(h.records.get(task.id).pending,undefined);
    await h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro');
  }
});

test('ambiguous remote errors preserve request identity for later lookup',async()=>{
  for(const code of ['INTERNAL_ERROR','REQUEST_CONFLICT','UNKNOWN_ERROR']){
    const h=harness({runError:new AgentRemoteError(code,'uncertain')});await assert.rejects(h.runtime.send(task,host));
    assert.ok(h.records.get(task.id).pending);
  }
});

test('an already connected session reconciles old acceptance before reading credentials',async()=>{
  const h=harness({lookupAccepted:true});await h.runtime.connect(task,host);
  h.records.set(task.id,{taskId:task.id,accountId:'deleted-account',enabled:true,afterSeq:0,
    pending:{target,requestId:'old-request',prompt:'Old draft',accountId:'deleted-account',model:{provider:'deepseek',modelId:'test-model'}}});
  await h.runtime.send({...task,draft:'New draft'},host);
  assert.equal(h.keyReads(),0);assert.equal(h.calls.some(c=>c.method==='run.start'),false);
  assert.ok(h.views.some(v=>v.acceptedPrompt==='Old draft'));
});

test('active or disconnected remote tasks cannot lose their local recovery entry',async()=>{
  const h=harness();await h.runtime.connect(task,host);assert.doesNotThrow(()=>h.runtime.assertCanForget(task.id));
  h.emit({sessionId:task.id,runId:'r1',seq:1,type:'run.started',time:'2026-09-11T00:00:00Z',data:{requestId:'q',prompt:'work'}});
  assert.throws(()=>h.runtime.assertCanForget(task.id),/执行中/);
  h.runtime.disconnect(task.id);assert.throws(()=>h.runtime.assertCanForget(task.id),/重连/);
});

test('all catalog models can be selected locally and sessions keep independent provider/model choices', async () => {
  const providers = agentProviderCatalog.agentProviderProfiles().map(profile => profile.id);
  assert.equal(providers.length, 42);
  const savedAccounts = providers.map(provider => ({ ...account, id: 'account-' + provider, provider, model: undefined }));
  const h = harness({ savedAccounts });
  for (const entry of savedAccounts) {
    for (const model of agentAccountModel.agentProviderModels(entry.provider)) {
      await h.runtime.selectModel('task-' + entry.provider, entry.id, model.id);
      assert.equal(h.runtime.view('task-' + entry.provider).modelId, model.id);
    }
  }
  assert.equal(h.calls.length, 0); assert.equal(h.keyReads(), 0);
  const deepseek = savedAccounts.find(a=>a.provider==='deepseek');
  await h.runtime.selectModel('task-a', deepseek.id, 'deepseek-flash');
  await h.runtime.selectModel('task-b', deepseek.id, 'deepseek-v4-pro');
  assert.equal(h.runtime.view('task-a').modelId, 'deepseek-flash');
  assert.equal(h.runtime.view('task-b').modelId, 'deepseek-v4-pro');
  const restarted = harness({ savedAccounts });
  for (const [id, record] of h.records) restarted.records.set(id, normalize(record));
  assert.equal(restarted.runtime.view('task-a').modelId, 'deepseek-flash');
  assert.equal(restarted.runtime.view('task-b').modelId, 'deepseek-v4-pro');
});

test('sending uses the chat selection without changing provider metadata or authenticating during selection', async () => {
  const saved = { ...account }; const h = harness({ savedAccounts: [saved] });
  await h.runtime.selectModel(task.id, saved.id, 'deepseek-v4-pro');
  assert.equal(h.keyReads(), 0); assert.equal(h.calls.length, 0);
  await h.runtime.send(task, host);
  assert.equal(h.calls.find(call => call.method === 'run.start').params.model.modelId, 'deepseek-v4-pro');
  assert.equal(saved.model, account.model);
  assert.equal(h.records.get(task.id).modelId, 'deepseek-v4-pro');
});

test('missing providers and foreign models cannot silently replace a saved chat selection', async () => {
  const h = harness(); await h.runtime.selectModel(task.id, account.id, 'deepseek-v4-pro');
  await assert.rejects(h.runtime.selectModel(task.id, 'removed', 'deepseek-flash'), /已移除/);
  await assert.rejects(h.runtime.selectModel(task.id, account.id, 'kimi-for-coding'), /不支持此模型/);
  assert.equal(h.runtime.view(task.id).modelId, 'deepseek-v4-pro');
  assert.equal(h.runtime.view(task.id).busy, false); assert.equal(h.keyReads(), 0);
});

test('a retry preserves the original model, request identity and prompt even when the current selection differs', async () => {
  const lost = harness({runError:new Error('network timeout')});
  await lost.runtime.selectModel(task.id, account.id, 'deepseek-v4-pro');
  await assert.rejects(lost.runtime.send(task, host), /timeout/);
  const record = normalize(lost.records.get(task.id));
  const original = normalize(record.pending); record.modelId = 'deepseek-flash';
  const retry = harness(); retry.records.set(task.id, record);
  assert.equal(retry.runtime.view(task.id).modelId, original.model.modelId);
  await retry.runtime.send({...task,draft:'A newer draft'}, host);
  const request = retry.calls.find(call => call.method === 'run.start').params;
  assert.deepEqual(request.model, original.model); assert.equal(request.prompt, original.prompt);
  assert.equal(request.requestId, original.requestId);
  assert.equal(retry.runtime.view(task.id).modelId, original.model.modelId);
});

test('unconfirmed delivery is not redirected to a changed provider endpoint', async () => {
  const lost = harness({runError:new Error('network timeout')});
  await assert.rejects(lost.runtime.send(task, host), /timeout/);
  const record = normalize(lost.records.get(task.id));
  const retry = harness({savedAccounts:[{...account,baseUrl:'https://different.example/v1'}]});
  retry.records.set(task.id,record);
  await assert.rejects(retry.runtime.send(task,host), /配置已变更/);
  assert.equal(retry.keyReads(),0); assert.equal(retry.calls.some(call=>call.method==='run.start'),false);
  assert.deepEqual(retry.records.get(task.id).pending,record.pending);
});

test('in-flight runs and uncertain disconnected delivery block model changes', async () => {
  const h=harness({snapshotPatch:{status:'running',activeRunId:'active'}});
  await h.runtime.connect(task,host);
  await assert.rejects(h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro'),/执行中/);
  const disconnected=harness();
  disconnected.records.set(task.id,{taskId:task.id,accountId:account.id,modelId:account.model,enabled:true,afterSeq:0,
    pending:{target,requestId:'pending',prompt:'Uncertain',accountId:account.id,model:{provider:account.provider,modelId:account.model,baseUrl:account.baseUrl}}});
  await assert.rejects(disconnected.runtime.selectModel(task.id,account.id,'deepseek-v4-pro'),/请先重连/);
  assert.equal(disconnected.records.get(task.id).modelId,account.model);
});

test('model selection retains the synchronized snapshot after reconciling a previously accepted message', async () => {
  const h=harness({lookupAccepted:true}); await h.runtime.connect(task,host);
  h.records.set(task.id,{taskId:task.id,accountId:account.id,modelId:account.model,enabled:true,afterSeq:0,
    pending:{target,requestId:'old-request',prompt:'Accepted',accountId:account.id,model:{provider:account.provider,modelId:account.model,baseUrl:account.baseUrl}}});
  h.patchSnapshot({latestSeq:9});
  await h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro');
  assert.equal(h.runtime.view(task.id).snapshot.latestSeq,9);
  assert.equal(h.records.get(task.id).modelId,'deepseek-v4-pro');
  assert.equal(h.records.get(task.id).pending,undefined);
});

test('reasoning effort is independent per session, restored after restart and sent with the model',async()=>{
 const h=harness();
 await h.runtime.selectModel(task.id,account.id,'deepseek-flash','high');
 await h.runtime.selectModel('second',account.id,'deepseek-flash','low');
 assert.equal(h.runtime.view(task.id).thinkingLevel,'high');assert.equal(h.runtime.view('second').thinkingLevel,'low');
 assert.equal(h.calls.length,0);assert.equal(h.keyReads(),0);
 const restarted=harness();for(const [id,record] of h.records)restarted.records.set(id,normalize(record));
 assert.equal(restarted.runtime.view(task.id).thinkingLevel,'high');
 await restarted.runtime.send(task,host);
 assert.equal(restarted.calls.find(call=>call.method==='run.start').params.model.thinkingLevel,'high');
});

test('model changes clamp to supported effort and explicit unsupported selections are rejected',async()=>{
 const h=harness();
 await h.runtime.selectModel(task.id,account.id,'deepseek-flash','low');
 await h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro');
 assert.equal(h.runtime.view(task.id).thinkingLevel,'high');
 await assert.rejects(h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro','low'),/不支持所选推理强度/);
 assert.equal(h.runtime.view(task.id).thinkingLevel,'high');
});

test('an uncertain request retains its original reasoning level through disconnect, restart and retry',async()=>{
 const h=harness({runError:new Error('network timeout')});
 await h.runtime.selectModel(task.id,account.id,account.model,'max');
 await assert.rejects(h.runtime.send(task,host),/timeout/);
 const before=normalize(h.records.get(task.id));const retry=harness();
 retry.records.set(task.id,{...before,thinkingLevel:'off'});
 assert.equal(retry.runtime.view(task.id).thinkingLevel,'max');
 await retry.runtime.send(task,host);
 const sent=retry.calls.find(call=>call.method==='run.start').params;
 assert.deepEqual(sent.model,before.pending.model);assert.equal(sent.requestId,before.pending.requestId);
 assert.equal(retry.records.get(task.id).thinkingLevel,'max');
});

test('file-only requests send absolute file references, while unfinished or wrong-machine files send no request', async () => {
  const model = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
  const file = { id: '11111111-1111-4111-a111-111111111111', name: 'report.txt', size: 3, transferred: 3,
    status: 'ready', remotePath: '/remote/file.txt', target: model.attachmentTarget(host, task.directory), error: '' };
  const h = harness(); await h.runtime.send({ ...task, draft: '', attachments: [file] }, host);
  assert.ok(h.calls.find(call => call.method === 'run.start').params.prompt.includes(file.remotePath));
  for (const patch of [{ status: 'uploading' }, { status: 'error' }, { target: 'other-machine' }]) {
    const h = harness(); await assert.rejects(h.runtime.send({ ...task, attachments: [{ ...file, ...patch }] }, host));
    assert.equal(h.calls.some(call => call.method === 'run.start'), false);
  }
});

test('authoritative snapshots preserve structured messages and reject malformed content before entering the UI', async t => {
  const message = { id: 'structured', role: 'assistant', text: '', runId: 'old-run', createdAt: '2026-09-14T10:00:00Z',
    status: 'completed', content: [{ type: 'thinking', text: 'Read configuration' },
      { type: 'toolCall', toolCallId: 'read-1', toolName: 'read', status: 'completed', output: 'Ready' }] };
  const h = harness({ snapshotPatch: { messages: [message] } }); t.after(() => h.runtime.disconnect(task.id));
  await h.runtime.connect(task, host);
  assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages), [message]);
  for (const patch of [{ status: 'invalid' }, { error: [] }, { content: [{ type: 'thinking', text: {} }] },
    { content: [{ type: 'toolCall', toolName: 'read' }] }, { content: null }]) {
    const bad = harness({ snapshotPatch: { messages: [{ ...message, ...patch }] } });
    await assert.rejects(bad.runtime.connect(task, host), /数据无效/);
    assert.equal(bad.runtime.view(task.id).snapshot, undefined);
  }
});

test('cloud requests with native endpoints persist routing and retry unchanged after a real outbox reload', async t => {
  for (const cloud of cloudAccounts) {
    const disk = persistentCloudCache();
    const first = harness({ savedAccounts: [structuredClone(cloud)], runError: new Error('network timeout'), cacheImplementation: disk.Cache });
    t.after(() => first.runtime.disconnect(task.id));
    await assert.rejects(first.runtime.send(task, host), /timeout/);
    const queued = normalize(disk.read());
    assert.deepEqual(queued.pending.model.config, cloud.config);
    assert.equal(queued.pending.model.baseUrl, cloud.baseUrl);
    assert.equal(disk.text().includes(secret), false); assert.equal(JSON.stringify(first.views).includes(secret), false);
    const retry = harness({ savedAccounts: [structuredClone(cloud)], cacheImplementation: disk.Cache });
    t.after(() => retry.runtime.disconnect(task.id));
    await retry.runtime.send({ ...task, draft: 'A newer draft must not replace the queued request' }, host);
    const sent = retry.calls.find(call => call.method === 'run.start').params;
    assert.deepEqual(sent.model, queued.pending.model); assert.equal(sent.requestId, queued.pending.requestId);
    assert.equal(sent.prompt, queued.pending.prompt); assert.equal(sent.credential.apiKey, secret);
    assert.equal(disk.read().pending, undefined); assert.equal(disk.text().includes(secret), false);
  }
});

test('changed cloud routing cannot redirect an uncertain request or read the replacement Key', async t => {
  const cloud = cloudAccounts[2], disk = persistentCloudCache();
  const first = harness({ savedAccounts: [structuredClone(cloud)], runError: new Error('network timeout'), cacheImplementation: disk.Cache });
  t.after(() => first.runtime.disconnect(task.id)); await assert.rejects(first.runtime.send(task, host), /timeout/);
  const queued = normalize(disk.read());
  const changed = { ...cloud, config: { ...cloud.config, cloudflareGatewayId: 'different-gateway' } };
  const retry = harness({ savedAccounts: [changed], cacheImplementation: disk.Cache });
  t.after(() => retry.runtime.disconnect(task.id));
  await assert.rejects(retry.runtime.send(task, host), /配置已变更/);
  assert.equal(retry.keyReads(), 0); assert.equal(retry.calls.some(call => call.method === 'run.start'), false);
  assert.deepEqual(normalize(disk.read().pending), queued.pending);
});

test('outbox cloud config uses a whitelist and rejects malformed routes without overwriting disk', () => {
  const disk = persistentCloudCache(), cloud = cloudAccounts[2];
  const record = { taskId: task.id, accountId: cloud.id, enabled: true, afterSeq: 0,
    pending: { target, requestId: 'request-cloud', prompt: task.draft, accountId: cloud.id,
      model: { provider: cloud.provider, modelId: cloud.model, baseUrl: cloud.baseUrl,
        config: { ...cloud.config, apiKey: 'must-not-persist' }, credential: { apiKey: 'must-not-persist' } } } };
  const cache = new disk.Cache(); cache.put(record);
  assert.equal(disk.text().includes('must-not-persist'), false);
  assert.deepEqual(normalize(disk.read().pending.model.config), cloud.config);
  record.pending.model.config.cloudflareGatewayId = 'caller-mutation';
  assert.equal(disk.read().pending.model.config.cloudflareGatewayId, 'production');
  const preserved = disk.text();
  for (const config of [{}, { ...cloud.config, cloudflareAccountId: 'invalid' }, { ...cloud.config, cloudflareGatewayId: '../gateway' }]) {
    assert.throws(() => cache.put({ ...record, pending: { ...record.pending, model: { ...record.pending.model, config } } }), /无效/);
    assert.equal(disk.text(), preserved);
  }
  disk.seed([{ ...record, pending: { ...record.pending, model: { ...record.pending.model, config: {} } } }]);
  assert.throws(() => new disk.Cache().load(), /损坏/);
});

test('running input is queued with the same target run and no credential read or premature conversation bubble',async()=>{
 const h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot}); await h.runtime.connect(task,host);
 await h.runtime.enqueue({...task,draft:'Inspect the race first'},host,'steer');
 const request=h.calls.find(call=>call.method==='run.enqueue');
 assert.equal(request.params.runId,'feature-run'); assert.equal(request.params.mode,'steer');
 assert.equal(request.params.prompt,'Inspect the race first'); assert.equal(h.keyReads(),0);
 assert.equal(h.runtime.view(task.id).snapshot.messages.length,0);
 assert.equal(h.records.get(task.id).control,undefined);
 assert.ok(h.views.some(view=>view.acceptedPrompt==='Inspect the race first'));
});

test('uncertain queue acceptance keeps the stable ID and payload, then reconnect lookup clears it without replay',async()=>{
 let accepted=false;
 const h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot,featureRequest:async(method)=>{
  if(method==='run.enqueue')throw Error('lost queue ACK');
  if(method==='run.lookup')return {accepted};
 }});
 await h.runtime.connect(task,host); await assert.rejects(h.runtime.enqueue(task,host,'followUp'),/ACK/);
 const pending=normalize(h.records.get(task.id).control);
 assert.equal(h.runtime.view(task.id).queue[0].status,'unknown');
 await assert.rejects(h.runtime.send(task,host),/待处理/);
 await assert.rejects(h.runtime.enqueue({...task,draft:'newer text'},host,'steer'),/ACK/);
 const requests=h.calls.filter(call=>call.method==='run.enqueue');
 assert.equal(requests[0].params.requestId,requests[1].params.requestId);
 assert.equal(requests[1].params.prompt,pending.prompt); assert.equal(requests[1].params.mode,'followUp');
 accepted=true; h.runtime.disconnect(task.id); await h.runtime.connect(task,host);
 assert.equal(h.records.get(task.id).control,undefined); assert.equal(h.keyReads(),0);
 assert.equal(h.calls.filter(call=>call.method==='run.enqueue').length,2);
 assert.ok(h.views.some(view=>view.acceptedPrompt===task.draft));
});

test('unaccepted queued outbox can be cancelled after lookup without sending or changing a newer draft',async()=>{
 const h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot,featureRequest:async(method)=>{
  if(method==='run.enqueue')throw Error('lost ACK');
  if(method==='run.lookup')return {accepted:false};
 }});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.enqueue(task,host,'steer'));
 const id=h.records.get(task.id).control.requestId;
 await h.runtime.cancelQueued(task.id,id);
 assert.equal(h.records.get(task.id).control,undefined);
 assert.equal(h.calls.some(call=>call.method==='run.queueCancel'),false);
 assert.equal(h.views.some(view=>view.acceptedPrompt),false);
});

test('promoting a follow-up sends only its original identifiers and uses the server-authoritative mode',async()=>{
 const entry={...featureQueue(),mode:'followUp',images:[{path:'/repo/screenshot.png',mimeType:'image/png'}]};
 const h=harness({capabilities:[...featureCaps,'runs.queue.steer'],snapshotPatch:{...activeFeatureSnapshot,queue:[entry]},
  featureRequest:async(method,params,{snapshot})=>{
   if(method==='run.queueSteer'){
    assert.deepEqual(normalize(params),{sessionId:task.id,runId:entry.runId,requestId:entry.requestId});
    snapshot.queue=[{...entry,mode:'steer'}];
    return {steered:true,requestId:entry.requestId};
   }
  }});
 await h.runtime.connect(task,host);await h.runtime.steerQueued(task.id,entry.requestId);
 assert.deepEqual(normalize(h.runtime.view(task.id).queue),[{...entry,mode:'steer'}]);
 await h.runtime.steerQueued(task.id,entry.requestId);
 assert.deepEqual(h.calls.filter(call=>call.method.startsWith('run.')).map(call=>call.method),['run.queueSteer']);
 assert.equal(h.keyReads(),0);
});

test('queued cancellation uses the entry run ID and refreshes server-authoritative status',async()=>{
 const entry=featureQueue(); const h=harness({capabilities:featureCaps,snapshotPatch:{...activeFeatureSnapshot,queue:[entry]},featureRequest:async(method,params,{snapshot})=>{
  if(method==='run.queueCancel'){assert.equal(params.runId,entry.runId);snapshot.queue=[{...entry,status:'cancelled'}];return {requested:true,requestId:entry.requestId};}
 }});
 await h.runtime.connect(task,host);await h.runtime.cancelQueued(task.id,entry.requestId);
 assert.equal(h.runtime.view(task.id).queue[0].status,'cancelled'); assert.equal(h.keyReads(),0);
 await assert.rejects(h.runtime.cancelQueued(task.id,entry.requestId),/已处理/);
});

for(const status of ['failed','interrupted']) test('dismiss '+status+' from the old run while a newer run keeps executing',async()=>{
 const entry={...featureQueue(),runId:'old-run',status};
 const h=harness({capabilities:[...featureCaps,'runs.queue.dismiss'],snapshotPatch:{...activeFeatureSnapshot,queue:[entry]},featureRequest:async(method,params,{snapshot})=>{
  if(method==='run.queueDismiss'){
   assert.equal(params.runId,'old-run');assert.equal(params.requestId,entry.requestId);
   snapshot.queue=[];return {removed:true,requestId:entry.requestId};
  }
 }});
 await h.runtime.connect(task,host);await h.runtime.dismissQueued(task.id,entry.requestId);
 const view=h.runtime.view(task.id);assert.equal(view.snapshot.activeRunId,activeFeatureSnapshot.activeRunId);
 assert.equal(view.queue.length,0);assert.equal(h.keyReads(),0);
 assert.equal(h.calls.some(call=>['run.stop','run.enqueue','run.start','run.queueCancel'].includes(call.method)),false);
});
test('dismissal rejects live entries and unsupported runtimes without changing the outbox',async()=>{
 for(const status of ['queued','delivered','cancelled']){
  const h=harness({capabilities:[...featureCaps,'runs.queue.dismiss'],snapshotPatch:{...activeFeatureSnapshot,queue:[{...featureQueue(),status}]}});
  await h.runtime.connect(task,host);await assert.rejects(h.runtime.dismissQueued(task.id,featureQueue().requestId));
  assert.equal(h.calls.some(call=>call.method==='run.queueDismiss'),false);
 }
 const h=harness({capabilities:featureCaps,snapshotPatch:{...activeFeatureSnapshot,queue:[{...featureQueue(),status:'interrupted'}]}});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.dismissQueued(task.id,featureQueue().requestId),/不支持/);
 assert.equal(h.calls.some(call=>call.method==='run.queueDismiss'),false);
});
test('lost dismissal acknowledgement does not hide the record or replay queued work',async()=>{
 const entry={...featureQueue(),status:'interrupted'};
 const h=harness({capabilities:[...featureCaps,'runs.queue.dismiss'],snapshotPatch:{...activeFeatureSnapshot,queue:[entry]},
  featureRequest:async method=>{if(method==='run.queueDismiss')throw Error('lost ACK');}});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.dismissQueued(task.id,entry.requestId),/ACK/);
 assert.equal(h.runtime.view(task.id).queue[0].requestId,entry.requestId);
 assert.equal(h.calls.filter(call=>call.method==='run.queueDismiss').length,1);assert.equal(h.runtime.view(task.id).busy,false);
});
test('feature controls are gated by capabilities, current run, and their original machine',async()=>{
 const old=harness();await old.runtime.connect(task,host);
 await assert.rejects(old.runtime.enqueue(task,host,'steer'),/不支持/);
 await assert.rejects(old.runtime.compact(task.id),/不支持/);
 const idle=harness({capabilities:featureCaps});await idle.runtime.connect(task,host);
 await assert.rejects(idle.runtime.enqueue(task,host,'steer'),/已结束/);
 const h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot});await h.runtime.connect(task,host);
 await assert.rejects(h.runtime.compact(task.id),/结束后/);
 await assert.rejects(h.runtime.enqueue(task,{...host,hostname:'other'},'steer'),/连接已变更/);
 assert.equal(h.keyReads(),0);
});

test('manual compaction preserves an uncertain operation ID and does not clear the composer or persist credentials',async()=>{
 let accepted=false; const h=harness({capabilities:featureCaps,featureRequest:async(method)=>{
  if(method==='session.compact')throw Error('lost compact ACK');
  if(method==='run.lookup')return {accepted,kind:'compact'};
 }});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.compact(task.id),/ACK/);
 const pending=h.records.get(task.id).control;
 assert.equal(pending.kind,'compact');assert.equal(pending.prompt,'');
 assert.equal(JSON.stringify([...h.records.values()]).includes(secret),false);
 assert.equal(JSON.stringify(h.views).includes(secret),false);
 assert.equal(h.views.some(view=>view.acceptedPrompt),false);
 accepted=true; await h.runtime.compact(task.id);
 assert.equal(h.calls.filter(call=>call.method==='session.compact').length,1);
 assert.equal(h.keyReads(),1);assert.equal(h.records.get(task.id).control,undefined);
});

test('an expired credential rejected before compaction starts releases its pending control',async()=>{
 const h=harness({capabilities:featureCaps,featureRequest:async(method)=>{
   if(method==='session.compact')throw new AgentRemoteError('CREDENTIAL_EXPIRED','expired');
 }});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.compact(task.id),/expired/);
 assert.equal(h.records.get(task.id).control,undefined);
});

test('well-formed queue rejection releases outbox while event delivery never re-enqueues on replay',async()=>{
 const h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot,featureRequest:async(method)=>{
  if(method==='run.enqueue')throw new AgentRemoteError('QUEUE_FULL','queue full');
 }});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.enqueue(task,host,'followUp'),/full/);
 assert.equal(h.records.get(task.id).control,undefined);
 const event={sessionId:task.id,runId:'feature-run',seq:1,type:'session.queue',time:'2026-09-15T00:00:00Z',data:{queue:[featureQueue()]}};
 h.emit(event);h.emit(event);
 assert.equal(h.runtime.view(task.id).queue.length,1);
 assert.equal(h.calls.filter(call=>call.method==='run.enqueue').length,1);
});

test('fork uses real returned history, durable target routing and draft acknowledgement across recreation',async()=>{
 const sourceMessage={id:'user-prior',piEntryId:'native-prior',role:'user',text:'Original source with /work/image.png',runId:'prior',createdAt:'2026-09-15T00:00:00Z'};
 const anchor='pi-'+sourceMessage.piEntryId;
 const targetTask={...task,id:'task-branch',draft:sourceMessage.text};let loseAck=true;
 const branchSnapshot={sessionId:targetTask.id,cwd:'/project',projectId:task.projectId,title:'Branch',status:'idle',activeRunId:null,latestSeq:0,updatedAt:'2026-09-15T00:00:00Z',messages:[]};
 const h=harness({capabilities:featureCaps,snapshotPatch:{messages:[sourceMessage]},featureRequest:async(method,params)=>{
  if(method==='session.fork'){
   assert.equal(params.sourceSessionId,task.id);assert.equal(params.targetSessionId,targetTask.id);assert.equal(params.messageId,anchor);
   if(loseAck)throw Error('lost fork ACK');
   return {snapshot:normalize(branchSnapshot),draft:sourceMessage.text,duplicate:true};
  }
  if(method==='session.resume'&&params.sessionId===targetTask.id)return {snapshot:normalize(branchSnapshot)};
 }});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.fork(task,host,anchor,targetTask),/ACK/);
 assert.equal(h.records.get(targetTask.id).fork.sourceSessionId,task.id);
 assert.equal(h.runtime.view(task.id).snapshot.messages.length,1,'source remains untouched');
 loseAck=false;await h.runtime.connect(targetTask,host);
 assert.equal(h.records.get(targetTask.id).fork,undefined);
 assert.equal(h.runtime.view(targetTask.id).forkDraft,sourceMessage.text);
 assert.equal(h.runtime.view(targetTask.id).snapshot.messages.length,0,'selected source is excluded from target context');
 assert.equal(h.keyReads(),0);
 h.runtime.sessions.delete(targetTask.id);
 assert.equal(h.runtime.view(targetTask.id).forkDraft,sourceMessage.text,'draft survives native runtime recreation');
 h.runtime.acknowledgeForkDraft(targetTask.id);
 assert.equal(h.records.get(targetTask.id).forkDraft,undefined);
 assert.equal(h.runtime.view(targetTask.id).forkDraft,undefined);
});

test('a definite native anchor rejection removes the target routing record',async()=>{
 const branch={...task,id:'rejected-branch'};
 const h=harness({capabilities:featureCaps,featureRequest:async(method)=>{
  if(method==='session.fork')throw new AgentRemoteError('FORK_MESSAGE_UNAVAILABLE','Not written to history');
 }});
 await h.runtime.connect(task,host);
 await assert.rejects(h.runtime.fork(task,host,'transport-only',branch));
 assert.equal(h.calls.some(call=>call.method==='session.fork'),false);
 await assert.rejects(h.runtime.fork(task,host,'pi-missing',branch),/Not written/);
 assert.equal(h.records.has(branch.id),false);
});

test('authoritative queue event before a lost reply confirms delivery and clears the draft only once',async()=>{
 let h;h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot,featureRequest:async(method,params)=>{
  if(method==='run.enqueue'){
   h.emit({sessionId:task.id,runId:'feature-run',seq:1,type:'session.queue',time:'2026-09-15T00:00:00Z',
    data:{queue:[{requestId:params.requestId,runId:params.runId,mode:params.mode,prompt:params.prompt,status:'queued'}]}});
   throw Error('reply lost after event');
  }
 }});
 await h.runtime.connect(task,host);await h.runtime.enqueue(task,host,'steer');
 assert.equal(h.records.get(task.id).control,undefined);
 assert.equal(h.runtime.view(task.id).queue[0].status,'queued');
 assert.equal(h.views.filter(view=>view.acceptedPrompt===task.draft).length,1);
 assert.equal(h.runtime.view(task.id).error,'');
});

test('compaction started event before a lost reply confirms execution without a prompt bubble',async()=>{
 let h;h=harness({capabilities:featureCaps,featureRequest:async(method,params)=>{
  if(method==='session.compact'){
   h.emit({sessionId:task.id,runId:'compact-active',seq:1,type:'run.started',time:'2026-09-15T00:00:00Z',
    data:{requestId:params.requestId,operation:'compact'}});
   throw Error('reply lost after start');
  }
 }});
 await h.runtime.connect(task,host);await h.runtime.compact(task.id);
 assert.equal(h.records.get(task.id).control,undefined);
 assert.equal(h.runtime.view(task.id).snapshot.activeRunId,'compact-active');
 assert.equal(h.runtime.view(task.id).snapshot.messages.length,0);
 assert.equal(h.runtime.view(task.id).error,'');assert.equal(h.views.some(view=>view.acceptedPrompt),false);
});

for (const rejectionCode of ['RUN_CONFLICT','QUEUE_LIMIT']) {
 test('definitive '+rejectionCode+' enqueue rejection releases control and retains the unsent draft',async()=>{
  const h=harness({capabilities:featureCaps,snapshotPatch:activeFeatureSnapshot,featureRequest:async(method)=>{
   if(method==='run.enqueue')throw new AgentRemoteError(rejectionCode,'Task ended or queue full');
  }});
  await h.runtime.connect(task,host);await assert.rejects(h.runtime.enqueue(task,host,'followUp'),/Task ended/);
  assert.equal(h.records.get(task.id).control,undefined);assert.equal(h.runtime.view(task.id).queue.length,0);
  assert.equal(h.views.some(view=>view.acceptedPrompt),false);assert.equal(h.keyReads(),0);
 });
}

test('image send passes explicit vision references and keeps local preview paths out of RPC payloads',async()=>{
 const h=harness({savedAccounts:[visionAccount],capabilities:['sessions.resume','input.images']});
 await h.runtime.send({...task,attachments:[visionAttachment()]},host);
 const request=h.calls.find(call=>call.method==='run.start');
 assert.deepEqual(request.params.images,[{path:visionAttachment().remotePath,mimeType:'image/png'}]);
 assert.equal(JSON.stringify(request.params).includes('/app/chat-attachments'),false);
 assert.equal(h.records.get(task.id).pending,undefined);
});

test('non-vision selections and missing image capability reject images before key access or run creation',async()=>{
 for(const nonVision of [true,false]){
  const h=harness(nonVision ? {capabilities:['sessions.resume','input.images']} : {savedAccounts:[visionAccount]});
  if(nonVision) await h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro');
  await assert.rejects(h.runtime.send({...task,attachments:[visionAttachment()]},host),/不支持/);
  assert.equal(h.calls.some(call=>call.method==='run.start'),false);assert.equal(h.keyReads(),0);
  assert.equal(h.records.get(task.id)?.pending,undefined);
 }
});

test('uncertain image send retries its original picture and ID even after the composer changes',async()=>{
 const h=harness({savedAccounts:[visionAccount],capabilities:['sessions.resume','input.images'],runError:Error('lost image ACK')});
 await assert.rejects(h.runtime.send({...task,attachments:[visionAttachment()]},host),/ACK/);
 const saved=normalize(h.records.get(task.id).pending);
 await assert.rejects(h.runtime.send({...task,draft:'New prompt',attachments:[visionAttachment('/new.png')]},host),/ACK/);
 const requests=h.calls.filter(call=>call.method==='run.start');
 assert.equal(requests[1].params.requestId,saved.requestId);assert.deepEqual(requests[1].params.images,saved.images);
 assert.equal(requests[1].params.prompt,saved.prompt);assert.equal(JSON.stringify([...h.records.values()]).includes('/app/chat-attachments'),false);
});

test('uncertain queued pictures retain vision metadata in pending view and retry exactly once per request',async()=>{
 const h=harness({capabilities:[...featureCaps,'input.images'],snapshotPatch:activeFeatureSnapshot,featureRequest:async(method)=>{
  if(method==='run.enqueue')throw Error('lost image queue ACK');
 }});
 await h.runtime.connect(task,host);
 await assert.rejects(h.runtime.enqueue({...task,attachments:[visionAttachment()]},host,'followUp'),/ACK/);
 const pending=normalize(h.records.get(task.id).control);
 assert.deepEqual(normalize(h.runtime.view(task.id).queue[0].images),pending.images);
 await assert.rejects(h.runtime.enqueue({...task,draft:'New prompt',attachments:[visionAttachment('/new.png')]},host,'steer'),/ACK/);
 const requests=h.calls.filter(call=>call.method==='run.enqueue');
 assert.equal(requests[1].params.requestId,pending.requestId);assert.deepEqual(requests[1].params.images,pending.images);
 assert.equal(requests[1].params.mode,'followUp');
});

test('edited input keeps its Pi target in the outbox and restores edit acceptance after a lost reply', async () => {
 let accepted=false;
 const h=harness({capabilities:['sessions.resume','session.edit'],featureRequest:(method)=>{
  if(method==='run.start'){accepted=true;throw Error('lost edit ACK');}
  if(method==='run.lookup')return {accepted,runId:accepted?'edited-run':undefined};
 }});
 await assert.rejects(h.runtime.send(task,host,false,undefined,undefined,'latest-native-entry'),/lost edit ACK/);
 const pending=h.records.get(task.id).pending;assert.equal(pending.replaceEntryId,'latest-native-entry');
 await h.runtime.send({...task,draft:'do not replace this new draft'},host,false,undefined,undefined,'different-entry');
 assert.equal(h.calls.filter(call=>call.method==='run.start').length,1);
 assert.ok(h.views.some(view=>view.acceptedEditEntryId==='latest-native-entry'));
 assert.equal(h.records.get(task.id).pending,undefined);h.runtime.detachAll();
});

test('remote continuation keeps the draft and rejects an already completed task', async () => {
 const h=harness({capabilities:['sessions.resume','runs.recover'],snapshotPatch:{status:'interrupted'}});
 await h.runtime.continueTask(task,host);
 assert.equal(h.calls.filter(call=>call.method==='run.continue').length,1);
 assert.ok(h.views.every(view=>!view.acceptedPrompt));
 h.patchSnapshot({status:'idle'});h.runtime.disconnect(task.id);
 await assert.rejects(h.runtime.continueTask(task,host),/没有可继续/);h.runtime.detachAll();
});

test('workspace configuration updates the snapshot without changing transport identity after projection', async () => {
  const workspace={mode:'worktree',sourceCwd:'/project',sourceRoot:'/project',root:'/agentgo/task',branch:'agentgo/task',targetBranch:'main',baseCommit:'a'.repeat(40),autoMerge:true,state:'ready',message:'Ready'};
  const h=harness({capabilities:['sessions.resume','workspace.worktree'],featureRequest:(method,params,{snapshot})=>{
    if(method==='workspace.configure'){Object.assign(snapshot,{cwd:params.workspaceMode==='current'?'/project':'/agentgo/task',workspace:params.workspaceMode==='current'?undefined:workspace,latestSeq:snapshot.latestSeq+1});return {snapshot:normalize(snapshot)};}
  }});
  await h.runtime.connect(task,host);
  await h.runtime.workspaceRequest(task.id,'workspace.configure',{workspaceMode:'worktree',autoMerge:true});
  const projected={...task,projectDirectory:task.directory,directory:'/agentgo/task',workspace};
  const opens=h.calls.filter(call=>call.method==='session.resume').length;
  await h.runtime.connect(projected,host);
  assert.equal(h.calls.filter(call=>call.method==='session.resume').length,opens);
  await h.runtime.workspaceRequest(task.id,'workspace.configure',{workspaceMode:'current'});
  await h.runtime.connect(task,host);
  assert.equal(h.calls.filter(call=>call.method==='session.resume').length,opens);
  assert.equal(h.runtime.view(task.id).snapshot.workspace,undefined);
});

test('cached authored remote errors and disconnect notices follow locale changes without replacing diagnostics', async () => {
 const locale={language:'zh-CN'}, h=harness({locale});
 await h.runtime.connect(task,host); h.runtime.disconnect(task.id);
 assert.match(h.runtime.view(task.id).connectionError,/远端/);
 locale.language='en'; assert.match(h.runtime.view(task.id).connectionError,/Remote tasks/);
 await h.runtime.connect(task,host);
 h.closed('Upstream 原始诊断');
 assert.equal(h.runtime.view(task.id).connectionError,'Upstream 原始诊断');
 locale.language='zh-CN'; assert.equal(h.runtime.view(task.id).connectionError,'Upstream 原始诊断');
 await h.runtime.connect(task,host);
 h.emit({sessionId:task.id,runId:'run',seq:1,type:'run.started',time:'2026-09-28',data:{prompt:'Work'}});
 h.emit({sessionId:task.id,runId:'run',seq:2,type:'run.failed',time:'2026-09-28',data:{code:'NETWORK_ERROR',message:'无法访问模型服务，请检查地址和远端网络'}});
 const snapshot=h.runtime.view(task.id).snapshot;
 locale.language='en'; assert.match(h.runtime.view(task.id).error,/cannot be reached/);
 assert.equal(h.runtime.view(task.id).snapshot,snapshot);
 assert.equal(snapshot.lastError.message,zh('remote_the_model_service_cannot_be_reached_check_its_address_and_the_remote_net_220'));
 h.runtime.detachAll();
});

test('fast mode is session scoped, survives restart and clears for an unsupported model', async () => {
 const saved={...account,provider:'openai',model:'gpt-6-astra'};
 const h=harness({savedAccounts:[saved, {...account,id:'other'}]});
 await h.runtime.selectModel(task.id,saved.id,saved.model,'high',true);
 await h.runtime.selectModel('second',saved.id,saved.model,'high');
 assert.equal(h.runtime.view(task.id).fastMode,true);assert.equal(h.runtime.view('second').fastMode,false);
 assert.equal(h.calls.length,0);assert.equal(h.keyReads(),0);
 const restarted=harness({savedAccounts:[saved]});for(const [id,record] of h.records)restarted.records.set(id,normalize(record));
 assert.equal(restarted.runtime.view(task.id).fastMode,true);
 await restarted.runtime.send(task,host);
 assert.equal(restarted.calls.find(call=>call.method==='run.start').params.model.fastMode,true);
 await h.runtime.selectModel(task.id,'other','deepseek-flash');
 assert.equal(h.runtime.view(task.id).fastMode,false);
 await h.runtime.selectModel(task.id,saved.id,saved.model);
 assert.equal(h.runtime.view(task.id).fastMode,false);
});

test('uncertain fast requests retain the exact original selection on restart and retry', async () => {
 const saved={...account,provider:'openai',model:'gpt-6-astra'};
 const h=harness({savedAccounts:[saved],runError:new Error('network timeout')});
 await h.runtime.selectModel(task.id,saved.id,saved.model,'high',true);
 await assert.rejects(h.runtime.send(task,host),/timeout/);
 const before=normalize(h.records.get(task.id));const retry=harness({savedAccounts:[saved]});
 retry.records.set(task.id,{...before,fastMode:false});
 assert.equal(retry.runtime.view(task.id).fastMode,true);
 await retry.runtime.send(task,host);
 const sent=retry.calls.find(call=>call.method==='run.start').params;
 assert.deepEqual(sent.model,before.pending.model);assert.equal(sent.requestId,before.pending.requestId);
 assert.equal(retry.records.get(task.id).fastMode,true);
});

test('continuation refreshes the current revision and never resends a settled or unconfirmed conversation', async () => {
 const h = harness({capabilities:['sessions.resume','runs.recover'],snapshotPatch:{status:'failed',latestSeq:3}});
 await h.runtime.connect(task,host); h.patchSnapshot({latestSeq:5}); await h.runtime.continueTask(task,host);
 assert.equal(h.calls.find(call=>call.method==='run.continue').params.recoverySeq,5);
 h.patchSnapshot({status:'idle',latestSeq:6});
 await assert.rejects(h.runtime.continueTask(task,host),/没有可继续/);
 assert.equal(h.calls.filter(call=>call.method==='run.continue').length,1);
 assert.equal(h.calls.filter(call=>call.method==='run.start').length,0);h.runtime.detachAll();
 const offline = harness({capabilities:['sessions.resume','runs.recover'],snapshotPatch:{status:'interrupted'},featureRequest:method=>{
  if(method==='session.subscribe')throw Error('offline refresh');
 }});
 await assert.rejects(offline.runtime.continueTask(task,host));
 assert.equal(offline.calls.filter(call=>call.method==='run.continue'||call.method==='run.start').length,0);offline.runtime.detachAll();
});

test('remote session model takes precedence over a stale device selection for both display and submission',async()=>{
 const shared={provider:account.provider,modelId:'deepseek-v4-pro',baseUrl:account.baseUrl,thinkingLevel:'high',fastMode:false};
 const h=harness({snapshotPatch:{model:shared,modelRevision:4}});
 h.records.set(task.id,{taskId:task.id,accountId:account.id,modelId:'deepseek-flash',thinkingLevel:'off',enabled:true,afterSeq:0});
 await h.runtime.connect(task,host);
 assert.equal(h.runtime.view(task.id).modelId,'deepseek-v4-pro');assert.equal(h.runtime.view(task.id).thinkingLevel,'high');
 await h.runtime.send(task,host);
 const start=h.calls.find(c=>c.method==='run.start');assert.deepEqual(start.params.model,shared);assert.equal(start.params.modelRevision,4);
});
test('model selection conflicts refresh authoritative state instead of overwriting or replaying the change',async()=>{
 const newer={provider:account.provider,modelId:'deepseek-v4-pro',baseUrl:account.baseUrl,thinkingLevel:'high',fastMode:false};
 const h=harness({featureRequest:(method,_params,{snapshot})=>{
  if(method==='session.model.set'){snapshot.model=newer;snapshot.modelRevision=7;snapshot.latestSeq=7;
   throw new AgentRemoteError('MODEL_CONFLICT','Model changed');}
 }});
 await h.runtime.connect(task,host);
 await assert.rejects(h.runtime.selectModel(task.id,account.id,'deepseek-flash'),e=>e.code==='MODEL_CONFLICT');
 assert.equal(h.runtime.view(task.id).modelId,newer.modelId);
 assert.equal(h.calls.filter(c=>c.method==='session.model.set').length,1);
 assert.equal(h.calls.some(c=>c.method==='run.start'),false);
});
test('a late model selection reply after disconnect cannot change local or authoritative selection',async()=>{
 let resolve,entered;const started=new Promise(r=>{entered=r;});
 const h=harness({featureRequest:async(method)=>{if(method==='session.model.set'){entered();return new Promise(r=>{resolve=r;});}}});
 await h.runtime.connect(task,host);const change=h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro');
 await started;h.runtime.disconnect(task.id);
 resolve({snapshot:{...h.runtime.view(task.id).snapshot,model:{provider:account.provider,modelId:'deepseek-v4-pro'},modelRevision:1}});
 await assert.rejects(change,/取消/);assert.notEqual(h.runtime.view(task.id).modelId,'deepseek-v4-pro');
});

test('a peer model change during account lookup cannot silently advance the expected write revision',async()=>{
 const original={provider:account.provider,modelId:'deepseek-flash',baseUrl:account.baseUrl,thinkingLevel:'high',fastMode:false};
 const h=harness({snapshotPatch:{model:original,modelRevision:3},featureRequest:(method,params)=>{
  if(method==='session.model.set'){assert.equal(params.modelRevision,3);assert.equal(params.model.thinkingLevel,'high');
   throw new AgentRemoteError('MODEL_CONFLICT','Model changed');}
 }});
 await h.runtime.connect(task,host);let resolve,entered;const began=new Promise(r=>{entered=r;});
 h.accounts.list=()=>{entered();return new Promise(r=>{resolve=r;});};
 const change=h.runtime.selectModel(task.id,account.id,'deepseek-v4-pro');await began;
 const newer={...original,thinkingLevel:'low'};
 h.emit({sessionId:task.id,runId:null,seq:1,type:'session.model',time:new Date().toISOString(),data:{model:newer,modelRevision:4}});
 h.patchSnapshot({latestSeq:1,model:newer,modelRevision:4});resolve([account]);
 await assert.rejects(change,e=>e.code==='MODEL_CONFLICT');
 assert.equal(h.calls.filter(c=>c.method==='session.model.set').length,1);
 assert.equal(h.runtime.view(task.id).thinkingLevel,'low');
});

test('app sign-in gates model requests but not history connections or stopping an accepted run',async()=>{
 const required=()=>{throw Object.assign(Error('Sign in with HUAWEI ID'),{code:'APP_SIGN_IN_REQUIRED'});};
 const h=harness({identityAccess:required,snapshotPatch:{activeRunId:'existing-run',status:'running'}});
 await h.runtime.connect(task,host);assert.equal(h.runtime.view(task.id).connected,true);
 await assert.rejects(h.runtime.send(task,host),e=>e.code==='APP_SIGN_IN_REQUIRED');
 assert.equal(h.keyReads(),0);assert.equal(h.calls.some(c=>c.method==='run.start'),false);
 await h.runtime.stop(task.id);assert.ok(h.calls.some(c=>c.method==='run.stop'));
});
test('signing out while provider credentials are loading cannot dispatch a new run or consume the draft',async()=>{
 let permitted=true;const check=()=>{if(!permitted)throw Object.assign(Error('Sign in'),{code:'APP_SIGN_IN_REQUIRED'});};
 const h=harness({identityAccess:()=>{check();return check;}});
 const original=h.accounts.readKeyForConnection;
 h.accounts.readKeyForConnection=async(...args)=>{const key=await original(...args);permitted=false;return key;};
 await assert.rejects(h.runtime.send(task,host),e=>e.code==='APP_SIGN_IN_REQUIRED');
 assert.equal(h.calls.some(c=>c.method==='run.start'),false);assert.equal(h.records.get(task.id)?.pending,undefined);
 assert.equal(task.draft,'Fix this');
});
