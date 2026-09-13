import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from './helpers/ets-loader.mjs';
import {agentAccountModel} from './helpers/agent-account-model.mjs';

const when='2026-09-11T06:00:00.000Z';
const task={id:'task-order',directory:'/work/project',projectId:'project-order',title:'Ordering',draft:''};
const host={id:'host-order',name:'Fixture',hostname:'fixture.invalid',port:22,username:'dev',authentication:'privateKey'};
const clone=value=>JSON.parse(JSON.stringify(value));
const running=()=>({sessionId:task.id,cwd:task.directory,projectId:task.projectId,title:task.title,status:'running',activeRunId:'run-order',latestSeq:1,updatedAt:when,
  messages:[{id:'user-run-order',role:'user',text:'Run the task',runId:'run-order',createdAt:when}],approvals:[]});
const live=(type,data={})=>({sessionId:task.id,runId:'run-order',seq:2,type,time:when,data});

// The RPC parser, reducer and Runtime are the production modules. Only SSH I/O,
// persistence and model-account storage are substituted; no provider request is made.
function harness(nextEvent,atomic=false){
 const records=new Map(),packets=[],views=[];
 const rpcModule=loadEts('entry/src/main/ets/service/agent/AgentRpcClient.ets',{}, {setTimeout,clearTimeout});
 const reducer=loadEts('entry/src/main/ets/model/AgentState.ets');
 class Cache{
  get(id){return clone(records.get(id)||{taskId:id,accountId:'',enabled:false,afterSeq:0});}
  put(record){records.set(record.taskId,clone(record));}
 }
 class Channel{
  constructor(_transport,_trust,_vault,listener,onData){this.listener=listener;this.onData=onData;this.ready=Promise.resolve();this.done=new Promise(()=>{});}
  async open(){this.listener({phase:'ready',message:'ready',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  close(){this.listener({phase:'closed',message:'closed',fingerprint:'',previousFingerprint:'',keyType:'',generation:1});}
  async send(line){
   const request=JSON.parse(line);let result;
   if(request.method==='hello')result={protocolVersion:1,version:'0.1.0',sdkReady:true,capabilities:atomic?['sessions.resume']:[]};
   else if(request.method==='session.ensure')result=running();
   else if(request.method==='session.resume')result={snapshot:running()};
   else if(request.method==='session.subscribe')result={snapshot:running(),replayed:0};
   else throw Error('Unexpected RPC method: '+request.method);
   let packet=JSON.stringify({v:1,id:request.id,result})+'\n';
   if(request.method==='session.subscribe'||request.method==='session.resume')packet+=JSON.stringify({v:1,event:nextEvent})+'\n';
   packets.push({method:request.method,packet});
   // A single native poll can return the response and a later live frame together.
   queueMicrotask(()=>this.onData(packet));
  }
 }
 class Bootstrap{async cached(){return undefined;}remember(){}async prepare(){return {version:'0.1.0',command:'fixture-bridge'};}}
 const {AgentRuntime}=loadEts('entry/src/main/ets/service/agent/AgentRuntime.ets',{
  '@kit.PerformanceAnalysisKit':{hilog:{info(){}}},
  './RemoteInstallationCache':{RemoteInstallationCache:class{}},
  '../../model/AgentAccount':agentAccountModel,
  '../../model/AgentState':reducer,
  '../SshCore':{nativeSshDataTransport:()=>({})},
  '../ssh/KnownHostsStore':{KnownHostsStore:class{}},
  '../credentials/CredentialRuntime':{CredentialRuntime:{connections:()=>({})}},
  './AgentAccountRuntime':{AgentAccountRuntime:{configure(){},store:()=>({list:async()=>[]})}},
  './RemoteDataChannel':{RemoteDataChannel:Channel},'./RemoteBootstrap':{RemoteBootstrap:Bootstrap},
  './AgentRpcClient':rpcModule,'./AgentSessionCache':{AgentSessionCache:Cache}
 },{setTimeout,clearTimeout,Date,Math});
 AgentRuntime.configure({});const runtime=AgentRuntime.manager();runtime.subscribe(view=>views.push(clone(view)));
 return {runtime,packets,views};
}

test('a subscribe response and completion in one SSH chunk never roll the Runtime back to running',async t=>{
 const h=harness(live('run.completed'));t.after(()=>h.runtime.disconnect(task.id));
 await h.runtime.connect(task,host);await Promise.resolve();
 const batch=h.packets.find(item=>item.method==='session.subscribe').packet.trim().split('\n').map(JSON.parse);
 assert.equal(batch.length,2);assert.equal(batch[0].result.snapshot.latestSeq,1);assert.equal(batch[1].event.seq,2);
 assert.ok(h.views.some(view=>view.snapshot?.latestSeq===2),'the live event must actually have reached the Runtime');
 const result=h.runtime.view(task.id);assert.equal(result.connected,true);assert.equal(result.snapshot.latestSeq,2);
 assert.equal(result.snapshot.status,'idle');assert.equal(result.snapshot.activeRunId,null);
});

test('a live approval after the subscribe response remains actionable after await continuations',async t=>{
 const approval={approvalId:'approval-order',toolCallId:'tool-order',toolName:'write',input:{path:'file.txt',content:'change'},createdAt:when};
 const h=harness(live('approval.requested',approval));t.after(()=>h.runtime.disconnect(task.id));
 await h.runtime.connect(task,host);await Promise.resolve();
 assert.ok(h.views.some(view=>view.snapshot?.approvals.length===1),'approval must be applied before the response continuation');
 const result=h.runtime.view(task.id);assert.equal(result.snapshot.latestSeq,2);assert.equal(result.snapshot.status,'waiting_approval');
 assert.equal(result.snapshot.approvals.length,1);assert.equal(result.snapshot.approvals[0].approvalId,'approval-order');
 assert.equal(result.snapshot.approvals[0].runId,'run-order');
});

for(const type of ['run.completed','approval.requested']) {
 test('atomic resume keeps '+type+' received immediately after snapshot in one JSONL chunk',async t=>{
  const data=type==='approval.requested'?{approvalId:'approval-order',toolCallId:'tool-order',toolName:'write',input:{path:'file.txt',content:'change'},createdAt:when}:{};
  const h=harness(live(type,data),true);t.after(()=>h.runtime.disconnect(task.id));
  await h.runtime.connect(task,host);
  assert.deepEqual(h.packets.map(p=>p.method),['hello','session.resume']);
  assert.equal(h.packets[1].packet.trim().split('\n').length,2);
  const view=h.runtime.view(task.id);assert.equal(view.connected,true);assert.equal(view.snapshot.latestSeq,2);
  assert.equal(view.snapshot.status,type==='run.completed'?'idle':'waiting_approval');
  assert.equal(view.snapshot.approvals.length,type==='run.completed'?0:1);
 });
}
