import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
import {agentAccountModel} from '../helpers/agent-account-model.mjs';

const when='2026-09-11T06:00:00.000Z';
const task={id:'task-order',directory:'/work/project',projectId:'project-order',title:'Ordering',draft:''};
const host={id:'host-order',name:'Fixture',hostname:'fixture.invalid',port:22,username:'dev',authentication:'privateKey'};
const clone=value=>JSON.parse(JSON.stringify(value));
const running=()=>({sessionId:task.id,cwd:task.directory,projectId:task.projectId,title:task.title,status:'running',activeRunId:'run-order',latestSeq:1,updatedAt:when,
  messages:[{id:'user-run-order',role:'user',text:'Run the task',runId:'run-order',createdAt:when}]});
const live=(type,data={})=>({sessionId:task.id,runId:'run-order',seq:2,type,time:when,data});

// The RPC parser, reducer and Runtime are the production modules. Only SSH I/O,
// persistence and model-account storage are substituted; no provider request is made.
function harness(nextEvent,{eventAfterResume=true}={}){
 const records=new Map(),packets=[],views=[];let channel;
 const rpcModule=loadEts('entry/src/main/ets/core/agent/AgentRpcClient.ets',{}, {setTimeout,clearTimeout});
 const reducer=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
 class Cache{
  get(id){return clone(records.get(id)||{taskId:id,accountId:'',enabled:false,afterSeq:0});}
  put(record){records.set(record.taskId,clone(record));}
 }
 class Channel{
  constructor(_transport,_trust,_vault,listener,onData){channel=this;this.listener=listener;this.onData=onData;this.ready=Promise.resolve();this.done=new Promise(()=>{});}
  async open(){this.listener({phase:'ready',message:'ready',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  close(){this.listener({phase:'closed',message:'closed',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  async send(line){
   const request=JSON.parse(line);let result;
   if(request.method==='hello')result={protocolVersion:3,apiVersion:1,version:'0.1.2',runtimeSha256:'a'.repeat(64),sdkReady:true,capabilities:['sessions.resume']};
   else if(request.method==='session.resume')result={snapshot:running()};
   else if(request.method==='session.subscribe')result={snapshot:running(),replayed:0};
   else throw Error('Unexpected RPC method: '+request.method);
   let packet=JSON.stringify({v:3,id:request.id,result})+'\n';
   if(request.method==='session.subscribe'||(request.method==='session.resume'&&eventAfterResume))packet+=JSON.stringify({v:3,event:nextEvent})+'\n';
   packets.push({method:request.method,packet});
   // A single native poll can return the response and a later live frame together.
   queueMicrotask(()=>this.onData(packet));
  }
 }
 class Bootstrap{async cached(){return undefined;}async discover(){return undefined;}remember(){}async prepare(){return {version:'0.1.2',sha256:'a'.repeat(64),command:'fixture-bridge'};}}
 const {AgentRuntime}=loadEts('entry/src/main/ets/core/agent/AgentRuntime.ets',{
 '../workspace/SessionDeletion':{sessionDeletionPending:()=>false},
 '../network/NetworkProxyRemote':{NetworkProxyRemote:class{}},
    '../workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
  '@kit.PerformanceAnalysisKit':{hilog:{info(){}}},
  './RemoteInstallationCache':{RemoteInstallationCache:class{}},
  './AgentAccount':agentAccountModel,
  './AgentErrorKind':loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets'),
  './oauth/CodexOAuth':loadEts('entry/src/main/ets/core/agent/oauth/CodexOAuth.ets',{ './OAuthCredential':loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets') },{setTimeout,clearTimeout}),
  './AgentState':reducer,
  '../ssh/SshCore':{nativeSshDataTransport:()=>({})},
  '../ssh/KnownHostsStore':{KnownHostsStore:class{}},
  '../credentials/CredentialRuntime':{CredentialRuntime:{connections:()=>({})}},
  './AgentAccountRuntime':{AgentAccountRuntime:{configure(){},store:()=>({list:async()=>[]})}},
  '../ssh/SshExecChannel':{SshExecChannel:Channel},'./RemoteBootstrap':{RemoteBootstrap:Bootstrap},
  './AgentRpcClient':rpcModule,'./AgentSessionCache':{AgentSessionCache:Cache}
 },{setTimeout,clearTimeout,Date,Math});
 AgentRuntime.configure({});const runtime=AgentRuntime.manager();runtime.subscribe(view=>views.push(clone(view)));
 return {runtime,packets,views,emit:event=>channel.onData(JSON.stringify({v:3,event})+'\n')};
}

test('event-gap resync and completion in one SSH chunk never roll the Runtime back to running',async t=>{
 const event=live('run.completed');const h=harness(event,{eventAfterResume:false});t.after(()=>h.runtime.disconnect(task.id));
 await h.runtime.connect(task,host);h.emit({...event,seq:4});await new Promise(setImmediate);
 assert.deepEqual(h.packets.map(item=>item.method),['hello','session.resume','session.subscribe']);
 const batch=h.packets.find(item=>item.method==='session.subscribe').packet.trim().split('\n').map(JSON.parse);
 assert.equal(batch.length,2);assert.equal(batch[0].result.snapshot.latestSeq,1);assert.equal(batch[1].event.seq,2);
 assert.ok(h.views.some(view=>view.snapshot?.latestSeq===2),'the live event must actually have reached the Runtime');
 const result=h.runtime.view(task.id);assert.equal(result.connected,true);assert.equal(result.snapshot.latestSeq,2);
 assert.equal(result.snapshot.status,'idle');assert.equal(result.snapshot.activeRunId,null);
});

test('live tool output after event-gap resync survives await continuations',async t=>{
 const output={toolCallId:'tool-order',toolName:'write',text:'wrote file.txt',isError:false};
 const event=live('tool.completed',output);const h=harness(event,{eventAfterResume:false});t.after(()=>h.runtime.disconnect(task.id));
 await h.runtime.connect(task,host);h.emit({...event,seq:4});await new Promise(setImmediate);
 assert.deepEqual(h.packets.map(item=>item.method),['hello','session.resume','session.subscribe']);
 assert.ok(h.views.some(view=>view.tools.length===1),'tool output must be applied before the response continuation');
 const result=h.runtime.view(task.id);assert.equal(result.snapshot.latestSeq,2);assert.equal(result.snapshot.status,'running');
 assert.equal(result.tools.length,1);assert.match(result.tools[0],/wrote file.txt/);
});

for(const type of ['run.completed','tool.completed']) {
 test('atomic resume keeps '+type+' received immediately after snapshot in one JSONL chunk',async t=>{
  const data=type==='tool.completed'?{toolCallId:'tool-order',toolName:'write',text:'wrote file.txt',isError:false}:{};
  const h=harness(live(type,data));t.after(()=>h.runtime.disconnect(task.id));
  await h.runtime.connect(task,host);
  assert.deepEqual(h.packets.map(p=>p.method),['hello','session.resume']);
  assert.equal(h.packets[1].packet.trim().split('\n').length,2);
  const view=h.runtime.view(task.id);assert.equal(view.connected,true);assert.equal(view.snapshot.latestSeq,2);
  assert.equal(view.snapshot.status,type==='run.completed'?'idle':'running');
  assert.equal(view.tools.length,type==='run.completed'?0:1);
 });
}
