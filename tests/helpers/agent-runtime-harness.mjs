import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel, agentProviderCatalog } from '../helpers/agent-account-model.mjs';
export const task = {id:'task-1',directory:'~/project',projectId:'project-1',title:'Fix',draft:'Fix this'};
export const host = {id:'host-1',name:'Mac',hostname:'localhost',port:22,username:'dev',authentication:'privateKey'};
export const account = {id:'account-1',name:'Model',provider:'deepseek',model:'deepseek-flash',baseUrl:'https://models.example/v1'};
export const secret = 'runtime-key-sentinel';
export const runtimeHash = 'a'.repeat(64);
export const target = JSON.stringify([host.id,host.hostname,host.port,host.username,task.directory]);
export class AgentRemoteError extends Error { constructor(code,message){super(message);this.code=code;} }
const errorKindModel = loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets');
const oauthModel = loadEts('entry/src/main/ets/core/agent/oauth/CodexOAuth.ets',
  {'./OAuthCredential':loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets')},{setTimeout,clearTimeout});
export const signInRequiredError = message => new errorKindModel.AgentSignInRequiredError(message);
export const oauthRejectedError = (status = 400) => new oauthModel.OAuthAuthorizationError(status);
export const normalize = value => JSON.parse(JSON.stringify(value));

export function harness({identityAccess=()=>()=>{},locale={language:'zh-CN'},pauseBootstrap=false,pauseAuthentication=false,pauseSnapshot=false,lookupAccepted=false,readKeyError,runError,snapshotPatch,
  savedAccounts=[account], checkResult={valid:true,modelAvailable:true}, cachedInstallation=false, bridgeExit, bridgeError,
  capabilities=['sessions.resume','session.model'], resumeEvents=[], pauseCache=false, closeDuringResume=false, pauseStage='', foregroundBeforeConfigure, cacheImplementation, featureRequest, browserDependency}={}) {
  const records=new Map(), calls=[], views=[], timings=[], remembered=[], bootstrapContracts=[], channels=[], updateRequests=[];
  let releaseStage; const stageGate=pauseStage?new Promise(resolve=>{releaseStage=resolve;}):Promise.resolve();
  let invalidations=0, cacheRelease, bridgeOpens=0;
  const cacheGate=pauseCache?new Promise(resolve=>{cacheRelease=resolve;}):Promise.resolve();
  let releaseBootstrap, firstFactory, releaseAuthentication, preparingHost, waitingChannel, releaseSnapshot;
  let setupProgress;
  let now = 100000, prepareCount = 0, blockNextHello = false, releaseHello, rejectHello;
  class Clock extends Date { static now(){return now;} }
  const updates={configure(){},subscribe(){return ()=>{};},view(){return undefined;},request(host){updateRequests.push(host);}};
  const snapshotGate=pauseSnapshot?new Promise(resolve=>{releaseSnapshot=resolve;}):Promise.resolve();
  const authenticationGate=pauseAuthentication?new Promise(resolve=>{releaseAuthentication=resolve;}):Promise.resolve();
  const gate=pauseBootstrap?new Promise(resolve=>{releaseBootstrap=resolve;}):Promise.resolve();
  const snapshot={sessionId:task.id,cwd:'/project',projectId:'project-1',title:'Fix',status:'idle',activeRunId:null,latestSeq:0,updatedAt:'2026-09-11T00:00:00Z',messages:[]};
  Object.assign(snapshot,snapshotPatch);
  let client; let keyReads=0;
  class Cache {
    get(id){return normalize(records.get(id)||{taskId:id,accountId:'',enabled:false,afterSeq:0});}
    put(value){records.set(value.taskId,normalize(value));}
    remove(id){records.delete(id);}
  }
  class Channel {
    constructor(_transport,_trust,_credentials,listener,onData){channels.push(this);this.closed=false;this.listener=listener;this.onData=onData;this.ready=Promise.resolve();this.done=new Promise(resolve=>{this.finish=resolve;});}
    async open(_host,command){if(command!=='bootstrap'){bridgeOpens++;if(bridgeOpens===1){if(bridgeExit)this.finish(bridgeExit);if(bridgeError)this.ready=Promise.reject(new Error(bridgeError));}}if(command==='bootstrap')waitingChannel=this;this.listener({phase:command==='bootstrap'?'auth':'ready',message:'ready',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});if(bridgeExit&&bridgeOpens===1&&command!=='bootstrap')this.listener({phase:'closed',message:'closed'});}
    setInitialPassword(value){this.initialPassword=value;}
    authenticate(kind, secret, passphrase){this.listener({phase:'authenticating',requiresInteraction:true});return kind==='password' && !!secret;}
    selectCredential(id,kind){calls.push({method:'ssh.selectCredential',params:{id,kind}});this.listener({phase:'authenticating',credentialBusy:true});releaseAuthentication?.();}
    close(){this.closed=true;this.listener({phase:'closed',message:'closed',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  }
  class Bootstrap {
    constructor(_context,factory,progress,_cache,_timing,cancelled=()=>false,resumeScope=''){this.factory=factory;setupProgress=progress;firstFactory=factory;this.cancelled=cancelled;bootstrapContracts.push({cancelled,resumeScope});}
    async discover(){return undefined;}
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
          releaseHello=()=>resolve({protocolVersion:3,apiVersion:1,version:'0.1.2',runtimeSha256:runtimeHash,capabilities});rejectHello=reject;this.rejectHello=reject;
        });}
        return {protocolVersion:3,apiVersion:1,version:'0.1.2',runtimeSha256:runtimeHash,capabilities};
      }
      if(method==='session.model.set'){snapshot.model=normalize(params.model);snapshot.modelRevision=(snapshot.modelRevision??0)+1;return {snapshot:normalize(snapshot)};}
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
    ...(browserDependency ? {'../browser/LocalBrowserRuntime':browserDependency} : {}),
    '../workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    './AgentAccount':agentAccountModel,
    './AgentErrorKind':errorKindModel,
    './oauth/CodexOAuth':oauthModel,
    '../identity/AppIdentityRuntime':{AppIdentityRuntime:{access:identityAccess}},
    './AgentState':reducer,
    '../ssh/SshCore':{nativeSshDataTransport:()=>({})},
    '../ssh/KnownHostsStore':{KnownHostsStore:class{}},
    '../credentials/CredentialRuntime':{CredentialRuntime:{connections:()=>({})}},
    './AgentAccountRuntime':{AgentAccountRuntime:{configure(){},store:()=>accounts,async credentialForConnection(id,hostId){const a=savedAccounts.find(v=>v.id===id);if(a?.authType==='oauth'&&!a.oauth.allowedHostIds.includes(hostId))throw Error('尚未授权此机器');return {apiKey:await accounts.readKeyForConnection(id),...(a?.authType==='oauth'?{authType:'oauth',accountId:a.oauth.accountId,expiresAt:a.oauth.expiresAt}:{})};}}},
    '../ssh/SshExecChannel':{SshExecChannel:Channel},
    './RemoteBootstrap':{RemoteBootstrap:Bootstrap,REMOTE_INSTALLATION_MISSING_SENTINEL:'NERVLET_INSTALLATION_MISSING_V1',REMOTE_INSTALLATION_MISSING_EXIT_CODE:72},
    './RemoteInstallationCache':{RemoteInstallationCache:class{},remoteInstallationKey:host=>JSON.stringify([host.hostname,host.port,host.username])},
    './RemoteRuntimeUpdates':{RemoteRuntimeUpdates:updates},
    '@kit.PerformanceAnalysisKit':{hilog:{info:(_domain,_tag,_format,...values)=>timings.push(values)}},
    './AgentRpcClient':{AgentRpcClient:Rpc,AgentRemoteError},
    './AgentSessionCache':{AgentSessionCache:cacheImplementation ?? Cache}
  },{setTimeout,clearTimeout,Date:Clock,Math,__testLocaleState:locale,
    __nativeDependencies:{'./RemoteRuntimeUpdates':{RemoteRuntimeUpdates:updates}}});
  if(foregroundBeforeConfigure!==undefined)AgentRuntime.foreground(foregroundBeforeConfigure);
  AgentRuntime.configure({});const runtime=AgentRuntime.manager();
  runtime.subscribe(view=>views.push(normalize(view)));
  return {runtime,accounts,records,calls,views,timings,remembered,channels,updateRequests,bootstrapContracts,foreground:active=>AgentRuntime.foreground(active),releaseStage:()=>releaseStage?.(),invalidations:()=>invalidations,bridgeOpens:()=>bridgeOpens,releaseCache:()=>cacheRelease?.(),blockHello:()=>{blockNextHello=true;},releaseHello:()=>releaseHello?.(),rejectHello:reason=>rejectHello?.(new Error(reason)),patchSnapshot:patch=>Object.assign(snapshot,patch),advance:ms=>{now+=ms;},prepareCount:()=>prepareCount,setupProgress:message=>setupProgress?.(message),releaseSnapshot:()=>releaseSnapshot?.(),releaseAuthentication:()=>releaseAuthentication?.(),release:()=>releaseBootstrap?.(),emit:event=>client.emit(event),factory:()=>firstFactory,preparingHost:()=>preparingHost,authenticationState:state=>waitingChannel.listener(state),keyReads:()=>keyReads,closed:reason=>{client.close();client.onClosed(reason);}};
}

// Use the production outbox serializer for cloud-routing/retry tests, substituting native file I/O only.
export function persistentCloudCache() {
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

export const cloudAccounts = [
  { id: 'bedrock', provider: 'amazon-bedrock', baseUrl: '', model: 'amazon.nova-2-lite-v1:0', config: { region: 'eu-west-1' } },
  { id: 'azure', provider: 'azure', baseUrl: 'https://fixture.openai.azure.com', model: 'gpt-5-mini', config: { azureDeployment: 'team-chat', azureApiVersion: 'v1' } },
  { id: 'cloudflare', provider: 'cloudflare-ai-gateway', baseUrl: '', model: 'gpt-5-mini', config: { cloudflareAccountId: '0123456789abcdef0123456789abcdef', cloudflareGatewayId: 'production' } },
  { id: 'vertex', provider: 'google-vertex', baseUrl: '', model: 'gemini-2.5-flash' }
];

export const featureCaps=['sessions.resume','runs.queue','session.usage','session.compact','session.fork'];

export const activeFeatureSnapshot={status:'running',activeRunId:'feature-run'};

export const featureQueue=(status='queued')=>({requestId:'queue-existing',runId:'feature-run',mode:'steer',prompt:'Inspect the race first',status});

export const visionAccount={...account,model:'deepseek-flash'};

export const visionAttachment=(path='/home/dev/.nervlet-attachments/photo.png')=>({id:'11111111-1111-4111-a111-111111111111',name:'photo.png',size:8,transferred:8,status:'ready',
 remotePath:path,target,error:'',mimeType:'image/png',localPath:'/app/chat-attachments/11111111-1111-4111-a111-111111111111'});

export const resourceFixture = () => [
  {id:'skill-code',kind:'skill',name:'explain-code',description:'Explain selected code',path:'/project/.pi/skills/explain-code/SKILL.md',command:'/skill:explain-code'},
  {id:'prompt-review',kind:'prompt',name:'review',description:'Review a change',path:'/home/dev/.pi/agent/prompts/review.md',command:'/review'}
];

export const navigationEntry=index=>({piEntryId:'entry-'+index,messageIndex:index*2,role:'user',text:'Question '+index,
 preview:'Answer '+index,createdAt:'2026-10-01T09:00:00Z'});
