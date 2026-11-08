import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel, agentProviderCatalog } from '../helpers/agent-account-model.mjs';
const task = {id:'task-1',directory:'~/project',projectId:'project-1',title:'Fix',draft:'Fix this'};
const host = {id:'host-1',name:'Mac',hostname:'localhost',port:22,username:'dev',authentication:'privateKey'};
const account = {id:'account-1',name:'Model',provider:'deepseek',model:'deepseek-flash',baseUrl:'https://models.example/v1'};
const secret = 'runtime-key-sentinel';
const runtimeHash = 'a'.repeat(64);
const target = JSON.stringify([host.id,host.hostname,host.port,host.username,task.directory]);
class AgentRemoteError extends Error { constructor(code,message){super(message);this.code=code;} }
const normalize = value => JSON.parse(JSON.stringify(value));
function harness({locale={language:'zh-CN'},pauseBootstrap=false,pauseAuthentication=false,pauseSnapshot=false,lookupAccepted=false,readKeyError,runError,snapshotPatch,
  savedAccounts=[account], checkResult={valid:true,modelAvailable:true}, cachedInstallation=false, bridgeExit, bridgeError,
  capabilities=['sessions.resume'], resumeEvents=[], pauseCache=false, closeDuringResume=false, pauseStage='', foregroundBeforeConfigure, cacheImplementation, featureRequest}={}) {
  const records=new Map(), calls=[], views=[], timings=[], remembered=[], bootstrapContracts=[], channels=[];
  let releaseStage; const stageGate=pauseStage?new Promise(resolve=>{releaseStage=resolve;}):Promise.resolve();
  let invalidations=0, cacheRelease, bridgeOpens=0;
  const cacheGate=pauseCache?new Promise(resolve=>{cacheRelease=resolve;}):Promise.resolve();
  let releaseBootstrap, firstFactory, releaseAuthentication, preparingHost, waitingChannel, releaseSnapshot;
  let now = 100000, prepareCount = 0, blockNextHello = false, releaseHello, rejectHello;
  class Clock extends Date { static now(){return now;} }
  const snapshotGate=pauseSnapshot?new Promise(resolve=>{releaseSnapshot=resolve;}):Promise.resolve();
  const authenticationGate=pauseAuthentication?new Promise(resolve=>{releaseAuthentication=resolve;}):Promise.resolve();
  const gate=pauseBootstrap?new Promise(resolve=>{releaseBootstrap=resolve;}):Promise.resolve();
  const snapshot={sessionId:task.id,cwd:'/project',projectId:'project-1',title:'Fix',status:'idle',activeRunId:null,latestSeq:0,updatedAt:'2026-09-11T00:00:00Z',messages:[]};
  Object.assign(snapshot,snapshotPatch);
  let client; let keyReads=0;
  class Cache {
    get(id){return normalize(records.get(id)||{taskId:id,accountId:'',enabled:false,afterSeq:0});}
    put(value){records.set(value.taskId,normalize(value));}
  }
  class Channel {
    constructor(_transport,_trust,_credentials,listener,onData){channels.push(this);this.closed=false;this.listener=listener;this.onData=onData;this.ready=Promise.resolve();this.done=new Promise(resolve=>{this.finish=resolve;});}
    async open(_host,command){if(command!=='bootstrap'){bridgeOpens++;if(bridgeOpens===1){if(bridgeExit)this.finish(bridgeExit);if(bridgeError)this.ready=Promise.reject(new Error(bridgeError));}}if(command==='bootstrap')waitingChannel=this;this.listener({phase:command==='bootstrap'?'auth':'ready',message:'ready',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});if(bridgeExit&&bridgeOpens===1&&command!=='bootstrap')this.listener({phase:'closed',message:'closed'});}
    selectCredential(id,kind){calls.push({method:'ssh.selectCredential',params:{id,kind}});this.listener({phase:'authenticating',credentialBusy:true});releaseAuthentication?.();}
    close(){this.closed=true;this.listener({phase:'closed',message:'closed',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  }
  class Bootstrap {
    constructor(_context,factory,_progress,_cache,_timing,cancelled=()=>false,resumeScope=''){this.factory=factory;firstFactory=factory;this.cancelled=cancelled;bootstrapContracts.push({cancelled,resumeScope});}
    async cached(){await cacheGate;return cachedInstallation&&!invalidations?{version:'0.1.2',sha256:runtimeHash,command:'bridge-cached'}:undefined;}
    remember(host,installation){remembered.push({host:normalize(host),installation});}
    invalidate(){invalidations++;}
    async prepare(host){prepareCount++;await gate;preparingHost=host;const channel=this.factory(()=>{});if(pauseAuthentication){await channel.open(host,'bootstrap');await authenticationGate;}if(pauseStage){await channel.open(host,'bootstrap');channel.listener({phase:pauseStage==='upload'?'ready':'authenticating',credentialBusy:false,requiresInteraction:false,message:pauseStage});await stageGate;if(this.cancelled())throw Error('连接已取消');}return {version:'0.1.2',sha256:runtimeHash,command:'bridge'};}
  }
  class Rpc {
    constructor(_channel,onEvent,onClosed){this.channel=_channel;this.emit=onEvent;this.onClosed=onClosed;client=this;}
    close(){this.rejectHello?.(new Error('RPC connection closed'));}
    async request(method,params,timeout){
      calls.push({method,params:normalize(params),timeout});
      const featureResult = await featureRequest?.(method, params, {snapshot, calls});
      if (featureResult !== undefined) return featureResult;
      if(method==='hello'){
        if(blockNextHello){blockNextHello=false;return new Promise((resolve,reject)=>{
          releaseHello=()=>resolve({protocolVersion:3,version:'0.1.2',runtimeSha256:runtimeHash,capabilities});rejectHello=reject;this.rejectHello=reject;
        });}
        return {protocolVersion:3,version:'0.1.2',runtimeSha256:runtimeHash,capabilities};
      }
      if(method==='session.resume'){await snapshotGate;for(const event of resumeEvents)this.emit(event);if(closeDuringResume){this.channel.finish({exitCode:0,stderr:'',stdout:''});this.channel.listener({phase:'closed',message:'closed'});}return {snapshot:normalize(snapshot)};}
      if(method==='session.subscribe')return {snapshot:normalize(snapshot)};
      if(method==='run.lookup')return {accepted:lookupAccepted,runId:lookupAccepted?'old-run':undefined};
      if(method==='run.start'){
        if(runError) throw runError;
        await new Promise(resolve=>setTimeout(resolve,5));
        return {accepted:true,runId:'run-1'};
      }
      if(method==='credentials.check')return checkResult;
      return {accepted:true};
    }
  }
  const accounts={async list(){return savedAccounts;},async readKeyForConnection(){keyReads++;if(readKeyError)throw readKeyError;return secret;}};
  const reducer=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
  const {AgentRuntime}=loadEts('entry/src/main/ets/core/agent/AgentRuntime.ets',{
 '../workspace/SessionDeletion':{sessionDeletionPending:()=>false},
 '../network/NetworkProxyRemote':{NetworkProxyRemote:class{}},
    '../workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    './AgentAccount':agentAccountModel,
    './AgentState':reducer,
    '../ssh/SshCore':{nativeSshDataTransport:()=>({})},
    '../ssh/KnownHostsStore':{KnownHostsStore:class{}},
    '../credentials/CredentialRuntime':{CredentialRuntime:{connections:()=>({})}},
    './AgentAccountRuntime':{AgentAccountRuntime:{configure(){},store:()=>accounts,async credentialForConnection(id,hostId){const a=savedAccounts.find(v=>v.id===id);if(a?.authType==='oauth'&&!a.oauth.allowedHostIds.includes(hostId))throw Error('尚未授权此机器');return {apiKey:await accounts.readKeyForConnection(id),...(a?.authType==='oauth'?{authType:'oauth',accountId:a.oauth.accountId,expiresAt:a.oauth.expiresAt}:{})};}}},
    '../ssh/SshExecChannel':{SshExecChannel:Channel},
    './RemoteBootstrap':{RemoteBootstrap:Bootstrap,REMOTE_INSTALLATION_MISSING_SENTINEL:'NERVLET_INSTALLATION_MISSING_V1',REMOTE_INSTALLATION_MISSING_EXIT_CODE:72},
    './RemoteInstallationCache':{RemoteInstallationCache:class{}},
    '@kit.PerformanceAnalysisKit':{hilog:{info:(_domain,_tag,_format,...values)=>timings.push(values)}},
    './AgentRpcClient':{AgentRpcClient:Rpc,AgentRemoteError},
    './AgentSessionCache':{AgentSessionCache:cacheImplementation ?? Cache}
  },{setTimeout,clearTimeout,Date:Clock,Math,__testLocaleState:locale});
  if(foregroundBeforeConfigure!==undefined)AgentRuntime.foreground(foregroundBeforeConfigure);
  AgentRuntime.configure({});const runtime=AgentRuntime.manager();
  runtime.subscribe(view=>views.push(normalize(view)));
  return {runtime,accounts,records,calls,views,timings,remembered,channels,bootstrapContracts,foreground:active=>AgentRuntime.foreground(active),releaseStage:()=>releaseStage?.(),invalidations:()=>invalidations,bridgeOpens:()=>bridgeOpens,releaseCache:()=>cacheRelease?.(),blockHello:()=>{blockNextHello=true;},releaseHello:()=>releaseHello?.(),rejectHello:reason=>rejectHello?.(new Error(reason)),patchSnapshot:patch=>Object.assign(snapshot,patch),advance:ms=>{now+=ms;},prepareCount:()=>prepareCount,releaseSnapshot:()=>releaseSnapshot?.(),releaseAuthentication:()=>releaseAuthentication?.(),release:()=>releaseBootstrap?.(),emit:event=>client.emit(event),factory:()=>firstFactory,preparingHost:()=>preparingHost,authenticationState:state=>waitingChannel.listener(state),keyReads:()=>keyReads,closed:reason=>{client.close();client.onClosed(reason);}};
}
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

test('same-version daemon with a different archive digest is replaced before attaching or remembering it', async () => {
  let hellos = 0;
  const h = harness({ cachedInstallation: true, featureRequest(method) {
    if (method === 'hello') return { protocolVersion: 3, version: '0.1.2', runtimeSha256: ++hellos === 1 ? 'b'.repeat(64) : runtimeHash, capabilities: ['sessions.resume'] };
  } });
  await h.runtime.connect(task, host);
  assert.equal(hellos, 2); assert.equal(h.bridgeOpens(), 2);
  const methods = h.calls.map(call => call.method);
  assert.equal(methods.filter(method => method === 'server.shutdownIfIdle').length, 1);
  assert.ok(methods.indexOf('server.shutdownIfIdle') < methods.indexOf('session.resume'));
  assert.equal(h.remembered.length, 1); assert.equal(h.remembered[0].installation.sha256, runtimeHash);
  assert.equal(h.runtime.view(task.id).connected, true);
});

test('a busy daemon with the wrong digest is left running and never recorded as the current build', async () => {
  const h = harness({ featureRequest(method) {
    if (method === 'hello') return { protocolVersion: 3, version: '0.1.2', runtimeSha256: 'b'.repeat(64), capabilities: ['sessions.resume'] };
    if (method === 'server.shutdownIfIdle') throw new AgentRemoteError('UPGRADE_BUSY', '远端有运行中的任务，空闲后再更新');
  } });
  await assert.rejects(h.runtime.connect(task, host), /空闲后再更新/);
  assert.equal(h.bridgeOpens(), 1); assert.equal(h.remembered.length, 0);
  assert.equal(h.calls.some(call => call.method === 'session.resume' || call.method === 'run.stop'), false);
  assert.equal(h.runtime.view(task.id).connected, false);
});

test('a daemon without archive identity cannot pass verification or cause an unbounded restart loop', async () => {
  const h = harness({ featureRequest(method) {
    if (method === 'hello') return { protocolVersion: 3, version: '0.1.2', capabilities: ['sessions.resume'] };
  } });
  await assert.rejects(h.runtime.connect(task, host), /升级未完成/);
  assert.equal(h.bridgeOpens(), 2); assert.equal(h.remembered.length, 0);
  assert.equal(h.calls.filter(call => call.method === 'server.shutdownIfIdle').length, 1);
  assert.equal(h.calls.some(call => call.method === 'session.resume'), false);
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
  assert.equal(view.connected,false);assert.equal(view.snapshot.latestSeq,1);assert.equal(view.status,'已断开连接');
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

test('all catalog models can be selected locally and sessions keep independent provider/model choices', async () => {
  const providers = agentProviderCatalog.agentProviderProfiles().map(profile => profile.id);
  assert.equal(providers.length, 41);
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


// Use the production outbox serializer for cloud-routing/retry tests, substituting native file I/O only.
function persistentCloudCache() {
  const files = new Map(), handles = new Map(); let nextFd = 0;
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync: path => files.has(path), statSync: path => ({ size: files.get(path).length }),
    readTextSync: path => files.get(path).toString('utf8'),
    openSync(path) { files.set(path, Buffer.alloc(0)); const fd = ++nextFd; handles.set(fd, path); return { fd }; },
    writeSync(fd, bytes) { const value = Buffer.from(bytes); const path = handles.get(fd); files.set(path, Buffer.concat([files.get(path), value])); return value.length; },
    fsyncSync() {}, closeSync: file => handles.delete(file.fd),
    renameSync(from, to) { files.set(to, files.get(from)); files.delete(from); }
  };
  const { AgentSessionCache } = loadEts('entry/src/main/ets/core/agent/AgentSessionCache.ets', {
    './AgentAccount': agentAccountModel, '@kit.CoreFileKit': { fileIo },
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } } } }
  });
  class Cache extends AgentSessionCache { constructor() { super({ filesDir: '/app' }); } }
  return { Cache, read: () => new Cache().get(task.id), text: () => files.get('/app/agent-sessions-v1.json')?.toString('utf8') ?? '',
    seed: records => files.set('/app/agent-sessions-v1.json', Buffer.from(JSON.stringify(records))) };
}

const cloudAccounts = [
  { id: 'bedrock', provider: 'amazon-bedrock', baseUrl: '', model: 'amazon.nova-2-lite-v1:0', config: { region: 'eu-west-1' } },
  { id: 'azure', provider: 'azure', baseUrl: 'https://fixture.openai.azure.com', model: 'gpt-5-mini', config: { azureDeployment: 'team-chat', azureApiVersion: 'v1' } },
  { id: 'cloudflare', provider: 'cloudflare-ai-gateway', baseUrl: '', model: 'gpt-5-mini', config: { cloudflareAccountId: '0123456789abcdef0123456789abcdef', cloudflareGatewayId: 'production' } },
  { id: 'vertex', provider: 'google-vertex', baseUrl: '', model: 'gemini-2.5-flash' }
];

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

const featureCaps=['sessions.resume','runs.queue','session.usage','session.compact','session.fork'];
const activeFeatureSnapshot={status:'running',activeRunId:'feature-run'};
const featureQueue=(status='queued')=>({requestId:'queue-existing',runId:'feature-run',mode:'steer',prompt:'Inspect the race first',status});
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
test('queued cancellation uses the entry run ID and refreshes server-authoritative status',async()=>{
 const entry=featureQueue(); const h=harness({capabilities:featureCaps,snapshotPatch:{...activeFeatureSnapshot,queue:[entry]},featureRequest:async(method,params,{snapshot})=>{
  if(method==='run.queueCancel'){assert.equal(params.runId,entry.runId);snapshot.queue=[{...entry,status:'cancelled'}];return {requested:true,requestId:entry.requestId};}
 }});
 await h.runtime.connect(task,host);await h.runtime.cancelQueued(task.id,entry.requestId);
 assert.equal(h.runtime.view(task.id).queue[0].status,'cancelled'); assert.equal(h.keyReads(),0);
 await assert.rejects(h.runtime.cancelQueued(task.id,entry.requestId),/已处理/);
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
 const sourceMessage={id:'user-prior',role:'user',text:'Original source with /work/image.png',runId:'prior',createdAt:'2026-09-15T00:00:00Z'};
 const targetTask={...task,id:'task-branch',draft:sourceMessage.text};let loseAck=true;
 const branchSnapshot={sessionId:targetTask.id,cwd:'/project',projectId:task.projectId,title:'Branch',status:'idle',activeRunId:null,latestSeq:0,updatedAt:'2026-09-15T00:00:00Z',messages:[]};
 const h=harness({capabilities:featureCaps,snapshotPatch:{messages:[sourceMessage]},featureRequest:async(method,params)=>{
  if(method==='session.fork'){
   assert.equal(params.sourceSessionId,task.id);assert.equal(params.targetSessionId,targetTask.id);assert.equal(params.messageId,sourceMessage.id);
   if(loseAck)throw Error('lost fork ACK');
   return {snapshot:normalize(branchSnapshot),draft:sourceMessage.text,duplicate:true};
  }
  if(method==='session.resume'&&params.sessionId===targetTask.id)return {snapshot:normalize(branchSnapshot)};
 }});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.fork(task,host,sourceMessage.id,targetTask),/ACK/);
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

const visionAccount={...account,model:'deepseek-flash'};
const visionAttachment=(path='/home/dev/.nervlet-attachments/photo.png')=>({id:'11111111-1111-4111-a111-111111111111',name:'photo.png',size:8,transferred:8,status:'ready',
 remotePath:path,target,error:'',mimeType:'image/png',localPath:'/app/chat-attachments/11111111-1111-4111-a111-111111111111'});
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

const resourceFixture = () => [
  {id:'skill-code',kind:'skill',name:'explain-code',description:'Explain selected code',path:'/project/.pi/skills/explain-code/SKILL.md',command:'/skill:explain-code'},
  {id:'prompt-review',kind:'prompt',name:'review',description:'Review a change',path:'/home/dev/.pi/agent/prompts/review.md',command:'/review'}
];
test('session resources uses the connected task protocol and returns independent display metadata without reading a key',async()=>{
  const resources=resourceFixture();const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>method==='session.resources'?{resources}:undefined});
  await h.runtime.connect(task,host);const result=await h.runtime.resources(task.id);
  assert.deepEqual(h.calls.filter(call=>call.method==='session.resources').map(call=>call.params),[{sessionId:task.id}]);
  assert.deepEqual(normalize(result),resources);assert.notStrictEqual(result,resources);assert.notStrictEqual(result[0],resources[0]);
  resources[0].description='changed after RPC';assert.equal(result[0].description,'Explain selected code');
  result[1].command='/changed-locally';assert.equal(resources[1].command,'/review');
  assert.equal(h.keyReads(),0);assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.enqueue'),false);
});
test('session resources accepts the remote protocol maximum resource name and an empty catalog',async()=>{
  const fullName='p'.repeat(250),name=fullName.slice(0,200),resources=[{id:'long-prompt',kind:'prompt',name,description:'',path:'/project/.pi/prompts/'+fullName+'.md',command:'/'+fullName}];
  const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>method==='session.resources'?{resources}:undefined});
  await h.runtime.connect(task,host);assert.deepEqual(normalize(await h.runtime.resources(task.id)),resources);
  resources.splice(0);assert.deepEqual(normalize(await h.runtime.resources(task.id)),[]);
});
test('session resources cannot dispatch against an unsupported or disconnected remote',async()=>{
  const unsupported=harness();await unsupported.runtime.connect(task,host);
  await assert.rejects(unsupported.runtime.resources(task.id),/暂不支持/);
  assert.equal(unsupported.calls.some(call=>call.method==='session.resources'),false);
  const disconnected=harness({capabilities:['sessions.resume','session.resources']});await disconnected.runtime.connect(task,host);disconnected.runtime.disconnect(task.id);
  await assert.rejects(disconnected.runtime.resources(task.id),/重连/);
  assert.equal(disconnected.calls.some(call=>call.method==='session.resources'),false);
});
test('malformed session resource catalogs cannot reach command insertion',async()=>{
  const skill=resourceFixture()[0];const badReplies=[{}, {resources:null}, {resources:{}}, {resources:[skill,skill]},
    ...[{kind:'extension'},{path:'relative/SKILL.md'},{path:'/project/line\nname.md'},
      {command:'/skill:explain-code\nrun'},{name:''},{name:'x'.repeat(201)},
      {description:'x'.repeat(2001)},{id:''}].map(patch=>({resources:[{...skill,...patch}]})),
    {resources:Array.from({length:257},(_,index)=>({...skill,id:'resource-'+index}))}];
  for(const reply of badReplies){
    const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>method==='session.resources'?reply:undefined});
    await h.runtime.connect(task,host);await assert.rejects(h.runtime.resources(task.id),/命令列表格式无效/);
    assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.keyReads(),0);
    assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.enqueue'),false);
  }
});
for(const change of ['disconnect','replace'])test('an asynchronous resource result from an old connection is rejected after '+change,async()=>{
  let release,requests=0;const resources=resourceFixture();
  const h=harness({capabilities:['sessions.resume','session.resources'],featureRequest:async method=>{
    if(method!=='session.resources')return undefined;
    if(++requests===1)return new Promise(resolve=>{release=()=>resolve({resources});});
    return {resources:[resources[1]]};
  }});
  await h.runtime.connect(task,host);const pending=h.runtime.resources(task.id);const rejected=assert.rejects(pending,/连接已改变/);
  assert.equal(typeof release,'function');
  if(change==='disconnect')h.runtime.disconnect(task.id);else await h.runtime.connect(task,{...host,hostname:'another-machine'});
  release();await rejected;
  assert.equal(h.runtime.view(task.id).connected,change==='replace');
  if(change==='replace')assert.deepEqual(normalize(await h.runtime.resources(task.id)),[resources[1]]);
  assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='run.enqueue'),false);
});

test('an image-only native draft starts one vision run and acknowledges the generated prompt',async()=>{
 const h=harness({savedAccounts:[visionAccount],capabilities:['sessions.resume','input.images']});
 await h.runtime.send({...task,draft:'',attachments:[visionAttachment()]},host);
 const requests=h.calls.filter(call=>call.method==='run.start');assert.equal(requests.length,1);
 assert.match(requests[0].params.prompt,/^Please review the images I attached/);
 assert.deepEqual(requests[0].params.images,[{path:visionAttachment().remotePath,mimeType:'image/png'}]);
 assert.ok(h.views.some(view=>view.acceptedPrompt===requests[0].params.prompt));assert.equal(h.records.get(task.id).pending,undefined);
});

test('global dispatch preserves target draft both after immediate acceptance and lost-response recovery',async()=>{
 const h=harness();await h.runtime.send(task,host,true);assert.ok(!h.views.some(v=>v.acceptedPrompt));
 const lost=harness({runError:new Error('network timeout')});await assert.rejects(lost.runtime.send(task,host,true),/timeout/);
 assert.equal(lost.records.get(task.id).pending.preserveDraft,true);
 const recovered=harness({lookupAccepted:true});recovered.records.set(task.id,lost.records.get(task.id));
 await recovered.runtime.connect(task,host);assert.equal(recovered.records.get(task.id).pending,undefined);assert.ok(!recovered.views.some(v=>v.acceptedPrompt));
 assert.ok(!recovered.calls.some(c=>c.method==='run.start'));
});

test('fork RPCs and the recovery journal use native entry IDs while displayed transport IDs stay stable',async()=>{
 const message={id:'user-live',piEntryId:'native-question',role:'user',text:'Question',runId:'past',createdAt:'now'};
 const branch={...task,id:'native-branch'};
 const h=harness({capabilities:['sessions.resume','session.fork'],snapshotPatch:{messages:[message],history:{total:1}},
  featureRequest:async(method,params,{snapshot})=>{
   if(method!=='session.fork')return undefined;
   assert.equal(params.messageId,'pi-native-question');assert.equal(h.records.get(branch.id).fork.messageId,'pi-native-question');
   return {snapshot:{...snapshot,sessionId:branch.id,messages:[],history:{total:0}},draft:message.text};
  }});
 await h.runtime.connect(task,host);assert.equal(await h.runtime.fork(task,host,message.id,branch),message.text);
 assert.equal(h.runtime.view(task.id).snapshot.messages[0].id,'user-live');assert.equal(h.records.get(branch.id).fork,undefined);
});

test('accumulated history survives checkpoints, resynchronization and overlapping reconnect snapshots',async()=>{
 const message=id=>({id:'pi-'+id,piEntryId:id,role:'user',text:id,runId:id,createdAt:'now'});
 const h=harness({snapshotPatch:{messages:[message('recent')],history:{before:'recent',total:100}},
  featureRequest:async(method,params,{snapshot})=>method==='session.history'?{snapshot:{...snapshot,messages:[message('older')],
   history:{before:'older',after:'older',total:100}}}:undefined});
 await h.runtime.connect(task,host);await h.runtime.loadHistory(task.id,'before');
 assert.equal(h.runtime.view(task.id).snapshot.messages.length,2);
 h.emit({sessionId:task.id,runId:null,seq:1,time:'later',type:'session.history',data:{messages:[message('recent')],history:{before:'recent',total:100}}});
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages).map(m=>m.text),['older','recent']);
 h.patchSnapshot({latestSeq:3});h.emit({sessionId:task.id,runId:null,seq:3,time:'later',type:'session.title',data:{title:'New title',titleRevision:1}});
 await new Promise(setImmediate);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages).map(m=>m.text),['older','recent']);
 assert.equal(h.runtime.view(task.id).snapshot.history.before,'older');
 h.runtime.disconnect(task.id);await h.runtime.connect(task,host);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages).map(m=>m.text),['older','recent']);
 assert.equal(h.runtime.view(task.id).snapshot.history.before,'older');
});

test('paging rejects concurrent requests and invalid responses, and fences late replies after disconnect',async()=>{
 let release;const original={id:'pi-current',piEntryId:'current',role:'user',text:'Keep',runId:'old',createdAt:'now'};
 const h=harness({snapshotPatch:{messages:[original],history:{before:'current',total:100}},
  featureRequest:async method=>method==='session.history'?new Promise(resolve=>{release=resolve;}):undefined});
 await h.runtime.connect(task,host);const first=h.runtime.loadHistory(task.id,'before');await new Promise(setImmediate);
 await assert.rejects(h.runtime.loadHistory(task.id,'before'),/同步/);
 release({snapshot:{...h.runtime.view(task.id).snapshot,messages:[{}]}});await assert.rejects(first,/历史页面无效/);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[original]);
 const second=h.runtime.loadHistory(task.id,'before');await new Promise(setImmediate);h.runtime.disconnect(task.id);
 release({snapshot:{...h.runtime.view(task.id).snapshot,messages:[]}});await assert.rejects(second,/连接已变化/);
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[original]);assert.equal(h.runtime.view(task.id).connected,false);
});

const navigationEntry=index=>({piEntryId:'entry-'+index,messageIndex:index*2,role:'user',text:'Question '+index,
 preview:'Answer '+index,createdAt:'2026-10-01T09:00:00Z'});
test('directory pagination restarts a changed revision and never publishes or persists mixed excerpts',async()=>{
 let attempt=0;
 const h=harness({featureRequest:async(method,params)=>{
  if(method!=='session.navigation')return;
  if(params.offset===0){attempt++;return {navigation:{revision:'r'+attempt,total:3,anchors:[navigationEntry(attempt===1?99:0)],nextOffset:1,hasMore:true}};}
  if(attempt===1)throw new AgentRemoteError('HISTORY_CHANGED','History changed');
  assert.equal(params.revision,'r2');return {navigation:{revision:'r2',total:3,anchors:[navigationEntry(1),navigationEntry(2)],nextOffset:3,hasMore:false}};
 }});
 await h.runtime.connect(task,host);const before=h.runtime.view(task.id).snapshot;
 const result=await h.runtime.readNavigation(task.id);
 assert.equal(attempt,2);assert.equal(result.revision,'r2');assert.deepEqual(normalize(result.anchors).map(entry=>entry.piEntryId),['entry-0','entry-1','entry-2']);
 assert.equal(h.runtime.view(task.id).snapshot,before);assert.equal(JSON.stringify([...h.records.values()]).includes('Question'),false);
});

test('malformed, duplicate and non-progressing directories stop instead of looping or showing partial totals',async()=>{
 for(const patch of [{nextOffset:0},{total:0},{anchors:[]},{anchors:[navigationEntry(0),navigationEntry(0)],nextOffset:2,total:3},
  {anchors:[{...navigationEntry(0),text:'x'.repeat(513)}]}]){
  const h=harness({featureRequest:async method=>method==='session.navigation'?{navigation:{revision:'r',total:2,anchors:[navigationEntry(0)],nextOffset:1,hasMore:true,...patch}}:undefined});
  await h.runtime.connect(task,host);await assert.rejects(h.runtime.readNavigation(task.id),/目录/);
  assert.equal(h.calls.filter(call=>call.method==='session.navigation').length,1);
 }
});

test('late directory replies are fenced after connection replacement',async()=>{
 let release;const h=harness({featureRequest:async method=>method==='session.navigation'?new Promise(resolve=>{release=resolve;}):undefined});
 await h.runtime.connect(task,host);const pending=h.runtime.readNavigation(task.id);await new Promise(setImmediate);
 h.runtime.disconnect(task.id);release({navigation:{revision:'r',total:0,anchors:[],nextOffset:0,hasMore:false}});
 await assert.rejects(pending,/连接已变化/);
});

test('around history requests replace disjoint bodies, preserve aliases and never start a run',async()=>{
 const current={id:'transport-current',piEntryId:'current',role:'user',text:'Current',runId:'r',createdAt:'now'};
 const target={id:'pi-target',piEntryId:'target',role:'user',text:'Target',runId:'r',createdAt:'now'};
 const h=harness({snapshotPatch:{messages:[current],history:{before:'current',total:200}},featureRequest:async(method,params,{snapshot})=>{
  if(method!=='session.history')return;assert.equal(params.around,'target');assert.equal(params.before,undefined);assert.equal(params.after,undefined);
  return {snapshot:{...snapshot,messages:[target],history:{before:'target',after:'target',total:200,revision:'r'}}};
 }});
 await h.runtime.connect(task,host);await h.runtime.loadHistory(task.id,'around','target');
 assert.deepEqual(normalize(h.runtime.view(task.id).snapshot.messages),[target]);assert.equal(h.calls.some(call=>call.method==='run.start'),false);
 await assert.rejects(h.runtime.loadHistory(task.id,'around','bad target'),/位置无效/);
});

test('history page response and live events in the same chunk retain the tail and prepend older messages',async()=>{
 let release;const h=harness({snapshotPatch:{history:{before:'new',total:100},
  messages:[{id:'pi-new',piEntryId:'new',role:'user',text:'Current question',runId:'current',createdAt:'now'}]},featureRequest:async method=>{
  if(method==='session.history')return new Promise(resolve=>{release=resolve;});
 }});
 await h.runtime.connect(task,host);const paging=h.runtime.loadHistory(task.id,'before');await new Promise(resolve=>setTimeout(resolve,0));
 h.emit({sessionId:task.id,runId:'r',seq:1,type:'run.started',time:'now',data:{prompt:'New work',requestId:'req'}});
 release({snapshot:{...h.runtime.view(task.id).snapshot,history:{after:'old',total:100},messages:[{id:'pi-old',piEntryId:'old',role:'user',text:'Old question',runId:'old',createdAt:'now'}]}});
 await paging;const view=h.runtime.view(task.id);assert.equal(view.snapshot.status,'running');assert.equal(view.snapshot.latestSeq,1);
 assert.deepEqual(normalize(view.snapshot.messages).map(message=>message.text),['Old question','Current question','New work']);
 assert.equal(view.snapshot.history.after,undefined);assert.equal(view.snapshot.history.before,undefined);
 assert.equal(h.keyReads(),0);assert.equal(h.calls.some(call=>call.method==='run.start'),false);
});

test('failed paging drains buffered events and stale detail responses cannot update a disconnected conversation',async()=>{
 let rejectPage,resolveDetail;const h=harness({snapshotPatch:{history:{before:'new',total:100}},featureRequest:async method=>{
  if(method==='session.history')return new Promise((_resolve,reject)=>{rejectPage=reject;});
  if(method==='session.detail')return new Promise(resolve=>{resolveDetail=resolve;});
 }});
 await h.runtime.connect(task,host);const paging=h.runtime.loadHistory(task.id,'before');await new Promise(resolve=>setTimeout(resolve,0));
 h.emit({sessionId:task.id,runId:'r',seq:1,type:'run.started',time:'now',data:{prompt:'New work',requestId:'req'}});
 rejectPage(new Error('Read failed'));await assert.rejects(paging,/Read failed/);assert.equal(h.runtime.view(task.id).snapshot.messages[0].text,'New work');
 const reading=h.runtime.readDetail(task.id,'entry:0','output',0);await new Promise(resolve=>setTimeout(resolve,0));
 h.runtime.disconnect(task.id);resolveDetail({detail:{detailRef:'entry:0',field:'output',text:'late',nextOffset:4,hasMore:false}});
 await assert.rejects(reading,/连接已变化/);
});

test('detail cursor must advance by the returned text length',async()=>{
 const h=harness({featureRequest:async method=>method==='session.detail'?{detail:{detailRef:'entry:0',field:'output',text:'',nextOffset:0,hasMore:true}}:undefined});
 await h.runtime.connect(task,host);await assert.rejects(h.runtime.readDetail(task.id,'entry:0','output',0),/内容响应无效/);
});

test('turn file pagination pins the first user entry and does not alter the transcript', async () => {
 const files = Array.from({length:405}, (_, i) => ({path:'file-' + i, previousPath:'', status:'M', added:1, removed:1, binary:false}));
 const h = harness({featureRequest:async (method, params) => {
  if (method !== 'session.changes') return;
  if (params.offset) assert.equal(params.turnId, 'selected-turn');
  const page = files.slice(params.offset, params.offset + params.limit), nextOffset = params.offset + page.length;
  return {changes:{turnId:'selected-turn', root:'/project', state:'completed', fileCount:files.length, files:page, nextOffset, hasMore:nextOffset < files.length}};
 }});
 await h.runtime.connect(task, host); const before = h.runtime.view(task.id).snapshot;
 const result = await h.runtime.readChanges(task.id);
 assert.deepEqual(normalize(result.files), files); assert.equal(result.turnId, 'selected-turn');
 assert.equal(h.calls.filter(call => call.method === 'session.changes').length, 2);
 assert.equal(h.runtime.view(task.id).snapshot, before); assert.equal(h.keyReads(), 0);
});

test('turn file replies stop on non-progressing pages and discarded connections', async () => {
 const change = {turnId:'turn', root:'/project', state:'completed', fileCount:5, files:[], nextOffset:0, hasMore:true};
 const h = harness({featureRequest:async method => method === 'session.changes' ? {changes:change} : undefined});
 await h.runtime.connect(task, host); await assert.rejects(h.runtime.readChanges(task.id), /分页无效/);
 let release;
 const other = harness({featureRequest:async method => method === 'session.changes' ? new Promise(resolve => {release = resolve;}) : undefined});
 await other.runtime.connect(task, host); const pending = other.runtime.readChanges(task.id); await new Promise(setImmediate);
 other.runtime.disconnect(task.id); release({changes:{...change, fileCount:0, hasMore:false}});
 await assert.rejects(pending, /连接已变化/);
});


test('desktop refresh reads one authoritative snapshot without creating connections or replaying queued operations', async () => {
  const h = harness();
  assert.equal(await h.runtime.refreshStatus('unknown-task'), false); assert.equal(h.calls.length, 0);
  await h.runtime.connect(task, host);
  const before = h.calls.length, reads = h.keyReads();
  const record = h.records.get(task.id);
  h.records.set(task.id, { ...record, pending: { requestId: 'do-not-resend', prompt: 'Pending user message' } });
  h.patchSnapshot({ status: 'running', activeRunId: 'new-run', latestSeq: 4 });
  assert.equal(await h.runtime.refreshStatus(task.id), true);
  assert.deepEqual(h.calls.slice(before).map(call => call.method), ['session.subscribe']);
  assert.equal(h.calls.at(-1).timeout, 8000); assert.equal(h.keyReads(), reads);
  assert.equal(h.runtime.view(task.id).snapshot.activeRunId, 'new-run');
  assert.equal(h.records.get(task.id).pending.requestId, 'do-not-resend');
  h.runtime.disconnect(task.id);
  const count = h.calls.length; assert.equal(await h.runtime.refreshStatus(task.id), false); assert.equal(h.calls.length, count);
});

test('desktop refresh cannot install a late response after a disconnect and reports request failures', async () => {
  let release, fail = false;
  const h = harness({ featureRequest: async method => {
    if (method !== 'session.subscribe') return;
    if (fail) throw Error('network unavailable');
    return new Promise(resolve => { release = resolve; });
  } });
  await h.runtime.connect(task, host);
  const before = h.runtime.view(task.id).snapshot;
  const pending = h.runtime.refreshStatus(task.id); await new Promise(setImmediate);
  h.runtime.disconnect(task.id);
  release({ snapshot: { ...before, status: 'running', activeRunId: 'stale-run', latestSeq: 4 } });
  assert.equal(await pending, false); assert.notEqual(h.runtime.view(task.id).snapshot.activeRunId, 'stale-run');
  await h.runtime.connect(task, host); fail = true;
  assert.equal(await h.runtime.refreshStatus(task.id), false);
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
 assert.equal(snapshot.lastError.message,'无法访问模型服务，请检查地址和远端网络');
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
