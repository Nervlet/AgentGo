import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from './helpers/ets-loader.mjs';
import { agentAccountModel } from './helpers/agent-account-model.mjs';
const task = {id:'task-1',directory:'~/project',projectId:'project-1',title:'Fix',draft:'Fix this'};
const host = {id:'host-1',name:'Mac',hostname:'localhost',port:22,username:'dev',authentication:'privateKey'};
const account = {id:'account-1',name:'Model',provider:'deepseek',model:'deepseek-v4-flash',baseUrl:'https://models.example/v1'};
const secret = 'runtime-key-sentinel';
const target = JSON.stringify([host.id,host.hostname,host.port,host.username,task.directory]);
class AgentRemoteError extends Error { constructor(code,message){super(message);this.code=code;} }
const normalize = value => JSON.parse(JSON.stringify(value));
function harness({pauseBootstrap=false,pauseAuthentication=false,pauseSnapshot=false,lookupAccepted=false,readKeyError,runError,snapshotPatch,
  savedAccounts=[account], checkResult={valid:true,modelAvailable:true}, cachedInstallation=false, bridgeExit, bridgeError,
  capabilities, resumeEvents=[], pauseCache=false, closeDuringResume=false}={}) {
  const records=new Map(), calls=[], views=[], timings=[], remembered=[];
  let invalidations=0, cacheRelease, bridgeOpens=0;
  const cacheGate=pauseCache?new Promise(resolve=>{cacheRelease=resolve;}):Promise.resolve();
  let releaseBootstrap, firstFactory, releaseAuthentication, preparingHost, waitingChannel, releaseSnapshot;
  let now = 100000, prepareCount = 0, blockNextHello = false, releaseHello, rejectHello;
  class Clock extends Date { static now(){return now;} }
  const snapshotGate=pauseSnapshot?new Promise(resolve=>{releaseSnapshot=resolve;}):Promise.resolve();
  const authenticationGate=pauseAuthentication?new Promise(resolve=>{releaseAuthentication=resolve;}):Promise.resolve();
  const gate=pauseBootstrap?new Promise(resolve=>{releaseBootstrap=resolve;}):Promise.resolve();
  const snapshot={sessionId:task.id,cwd:'/project',projectId:'project-1',title:'Fix',status:'idle',activeRunId:null,latestSeq:0,updatedAt:'2026-09-11T00:00:00Z',messages:[],approvals:[]};
  Object.assign(snapshot,snapshotPatch);
  let client; let keyReads=0;
  class Cache {
    get(id){return normalize(records.get(id)||{taskId:id,accountId:'',enabled:false,afterSeq:0});}
    put(value){records.set(value.taskId,normalize(value));}
  }
  class Channel {
    constructor(_transport,_trust,_credentials,listener,onData){this.listener=listener;this.onData=onData;this.ready=Promise.resolve();this.done=new Promise(resolve=>{this.finish=resolve;});}
    async open(_host,command){if(command!=='bootstrap'){bridgeOpens++;if(bridgeOpens===1){if(bridgeExit)this.finish(bridgeExit);if(bridgeError)this.ready=Promise.reject(new Error(bridgeError));}}if(command==='bootstrap')waitingChannel=this;this.listener({phase:command==='bootstrap'?'auth':'ready',message:'ready',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});if(bridgeExit&&bridgeOpens===1&&command!=='bootstrap')this.listener({phase:'closed',message:'closed'});}
    selectCredential(id,kind){calls.push({method:'ssh.selectCredential',params:{id,kind}});this.listener({phase:'authenticating',credentialBusy:true});releaseAuthentication?.();}
    close(){this.listener({phase:'closed',message:'closed',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  }
  class Bootstrap {
    constructor(_context,factory){this.factory=factory;firstFactory=factory;}
    async cached(){await cacheGate;return cachedInstallation&&!invalidations?{version:'0.1.0',command:'bridge-cached'}:undefined;}
    remember(host,installation){remembered.push({host:normalize(host),installation});}
    invalidate(){invalidations++;}
    async prepare(host){prepareCount++;await gate;preparingHost=host;const channel=this.factory(()=>{});if(pauseAuthentication){await channel.open(host,'bootstrap');await authenticationGate;}return {version:'0.1.0',command:'bridge'};}
  }
  class Rpc {
    constructor(_channel,onEvent,onClosed){this.channel=_channel;this.emit=onEvent;this.onClosed=onClosed;client=this;}
    close(){this.rejectHello?.(new Error('RPC connection closed'));}
    async request(method,params,timeout){
      calls.push({method,params:normalize(params),timeout});
      if(method==='hello'){
        if(blockNextHello){blockNextHello=false;return new Promise((resolve,reject)=>{
          releaseHello=()=>resolve({protocolVersion:1,version:'0.1.0'});rejectHello=reject;this.rejectHello=reject;
        });}
        return {protocolVersion:1,version:'0.1.0',capabilities};
      }
      if(method==='session.resume'){await snapshotGate;for(const event of resumeEvents)this.emit(event);if(closeDuringResume){this.channel.finish({exitCode:0,stderr:'',stdout:''});this.channel.listener({phase:'closed',message:'closed'});}return {snapshot:normalize(snapshot)};}
      if(method==='session.ensure'){await snapshotGate;return normalize(snapshot);}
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
  const reducer=loadEts('entry/src/main/ets/model/AgentState.ets');
  const {AgentRuntime}=loadEts('entry/src/main/ets/service/agent/AgentRuntime.ets',{
    '../../model/AgentAccount':agentAccountModel,
    '../../model/AgentState':reducer,
    '../SshCore':{nativeSshDataTransport:()=>({})},
    '../ssh/KnownHostsStore':{KnownHostsStore:class{}},
    '../credentials/CredentialRuntime':{CredentialRuntime:{connections:()=>({})}},
    './AgentAccountRuntime':{AgentAccountRuntime:{configure(){},store:()=>accounts}},
    './RemoteDataChannel':{RemoteDataChannel:Channel},
    './RemoteBootstrap':{RemoteBootstrap:Bootstrap,REMOTE_INSTALLATION_MISSING_SENTINEL:'NERVLET_INSTALLATION_MISSING_V1',REMOTE_INSTALLATION_MISSING_EXIT_CODE:72},
    './RemoteInstallationCache':{RemoteInstallationCache:class{}},
    '@kit.PerformanceAnalysisKit':{hilog:{info:(_domain,_tag,_format,...values)=>timings.push(values)}},
    './AgentRpcClient':{AgentRpcClient:Rpc,AgentRemoteError},
    './AgentSessionCache':{AgentSessionCache:Cache}
  },{setTimeout,clearTimeout,Date:Clock,Math});
  AgentRuntime.configure({});const runtime=AgentRuntime.manager();
  runtime.subscribe(view=>views.push(normalize(view)));
  return {runtime,records,calls,views,timings,remembered,invalidations:()=>invalidations,bridgeOpens:()=>bridgeOpens,releaseCache:()=>cacheRelease?.(),blockHello:()=>{blockNextHello=true;},releaseHello:()=>releaseHello?.(),rejectHello:reason=>rejectHello?.(new Error(reason)),patchSnapshot:patch=>Object.assign(snapshot,patch),advance:ms=>{now+=ms;},prepareCount:()=>prepareCount,releaseSnapshot:()=>releaseSnapshot?.(),releaseAuthentication:()=>releaseAuthentication?.(),release:()=>releaseBootstrap?.(),emit:event=>client.emit(event),factory:()=>firstFactory,preparingHost:()=>preparingHost,authenticationState:state=>waitingChannel.listener(state),keyReads:()=>keyReads,closed:reason=>{client.close();client.onClosed(reason);}};
}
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
test('removed providers cannot be selected, validated or sent to a new run',async()=>{
  const legacy={...account,provider:'openai'};
  const h=harness({savedAccounts:[legacy]});
  await assert.rejects(h.runtime.selectAccount(task.id,legacy.id),/暂不支持/);
  await assert.rejects(h.runtime.verify(legacy,task),/暂不支持/);
  await assert.rejects(h.runtime.send(task,host),/添加并选择/);
  assert.equal(h.keyReads(),0);
  assert.equal(h.calls.some(call=>call.method==='run.start'||call.method==='credentials.check'),false);
});
test('an unselected task chooses a supported account rather than a retained legacy record',async()=>{
  const legacy={...account,id:'legacy',provider:'anthropic'};
  const h=harness({savedAccounts:[legacy,account]});
  await h.runtime.send(task,host);
  assert.equal(h.calls.find(call=>call.method==='run.start').params.model.provider,'deepseek');
  assert.equal(h.records.get(task.id).accountId,account.id);
});
test('providers without model listings do not read a key or issue a verification request',async()=>{
  const h=harness();
  await assert.rejects(h.runtime.verify({...account,provider:'qwen-token-plan-cn'},task),/不提供模型列表/);
  assert.equal(h.keyReads(),0);assert.equal(h.calls.length,0);
});
test('a model alias absent from a successful listing is reported as unconfirmed instead of an invalid key',async()=>{
  const h=harness({checkResult:{valid:true,modelAvailable:false}});
  await h.runtime.connect(task,host);
  await assert.rejects(h.runtime.verify(account,task),/不代表 Key 无效/);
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
    pending:{target,requestId:'old-request',prompt:task.draft,accountId:'deleted-account',model:{provider:'openai',modelId:'old-model'}}});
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

test('invalid cross-session or approval snapshots cannot enter the UI',async()=>{
  for(const snapshotPatch of [{sessionId:'wrong-task'},{status:'made-up'},{approvals:[{approvalId:'a'}]}]){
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
  for(const options of [{readKeyError:new Error('locked')},{runError:new AgentRemoteError('INVALID_MODEL','bad model')}]){
    const h=harness(options);await assert.rejects(h.runtime.send(task,host));
    assert.equal(h.records.get(task.id).pending,undefined);
    await h.runtime.selectAccount(task.id,'another-account');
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
    pending:{target,requestId:'old-request',prompt:'Old draft',accountId:'deleted-account',model:{provider:'openai',modelId:'old-model'}}});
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
test('automatic Agent preparation excludes unconfigured, removed and demo hosts', async () => {
  const h=harness();
  for(const candidate of [host,{...host,credentialId:'key',removed:true},{...host,credentialId:'key',isDemo:true}])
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
test('a late snapshot reply from a detached transport cannot subscribe or replace the resumed session', async () => {
  const h=harness({pauseSnapshot:true}); const configured={...host,credentialId:'saved'};
  const abandoned=h.runtime.ensureConnected(task,configured);abandoned.catch(()=>{});
  await new Promise(setImmediate);
  assert.equal(h.calls.filter(c=>c.method==='session.ensure').length,1);
  h.runtime.detachAll();const resumed=h.runtime.ensureConnected(task,configured,true);
  await new Promise(setImmediate);h.releaseSnapshot();
  await assert.rejects(abandoned,/取消/);await resumed;
  assert.equal(h.calls.filter(c=>c.method==='session.subscribe').length,1);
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


test('foreground confirms a live socket with one bounded probe and no bootstrap or loading transition', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.blockHello();
  const before=h.views.length;const resumed=h.runtime.ensureConnected(task,configured,true);
  assert.strictEqual(h.runtime.ensureConnected(task,configured,true),resumed);
  await new Promise(setImmediate);
  assert.equal(h.runtime.view(task.id).busy,false);assert.equal(h.runtime.view(task.id).connected,true);
  assert.equal(h.prepareCount(),1);assert.equal(h.views.length,before);
  assert.equal(h.calls.at(-1).method,'hello');assert.equal(h.calls.at(-1).timeout,5000);
  h.releaseHello();await resumed;
  assert.equal(h.prepareCount(),1);assert.equal(h.views.length,before);
});
test('a socket that fails on its first foreground poll reconnects within the same resume operation', async () => {
  const h=harness();const configured={...host,credentialId:'saved'};
  await h.runtime.ensureConnected(task,configured);h.blockHello();
  const resumed=h.runtime.ensureConnected(task,configured,true);
  await new Promise(setImmediate);assert.equal(h.runtime.view(task.id).connected,true);
  h.closed('socket was lost while suspended');await resumed;
  assert.equal(h.runtime.view(task.id).connected,true);assert.equal(h.prepareCount(),2);
  assert.equal(h.calls.filter(c=>c.method==='session.ensure').length,2);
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
  assert.equal(h.calls.filter(c=>c.method==='session.subscribe').at(-1).params.afterSeq,0);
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
  const message={sessionId:task.id,runId:'r1',seq:2,type:'message.delta',time,data:{messageId:'m1',delta:'Latest output'}};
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
    pending:{target,requestId:'old-request',prompt:task.draft,accountId:'deleted-account',model:{provider:'old',modelId:'old-model'}}});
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
