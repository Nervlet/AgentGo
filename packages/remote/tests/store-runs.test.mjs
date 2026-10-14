import {nativeHistory} from './native-history-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventEmitter} from 'node:events';
import {EventStore} from '../src/event-store.mjs';
import {RunService} from '../src/run-service.mjs';
const model={provider:'deepseek',modelId:'deepseek-flash'};
function fixture(t){const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-test-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const cwd=path.join(root,'project');fs.mkdirSync(cwd);const store=new EventStore(root);store.ensure({sessionId:'s1',cwd});return {root,cwd,store};}
class Child extends EventEmitter{sent=[];send(message,callback){this.sent.push(message);callback?.();}kill(){this.emit('exit',0);}}
function service(store){const children=[];const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>{const child=new Child();children.push(child);return child;},stopTimeoutMs:10});return {runs,children};}
const start=(runs,extra={})=>runs.start({sessionId:'s1',requestId:'request-1',prompt:'Inspect the project',model,credential:{apiKey:'test-only-secret-123'},...extra});
test('run requests survive restart and ACK loss without reexecution or persisted credentials',t=>{
 const {root,store}=fixture(t),{runs,children}=service(store);const first=start(runs);const native=nativeHistory(store.directory('s1'),store.snapshot('s1').cwd,first.runId);const user=native.user('Inspect the project');store.append('s1',first.runId,'message.context',{messageId:'user-'+first.runId,piEntryId:user});
 assert.equal(start(runs).runId,first.runId);assert.equal(children.length,1);
 assert.throws(()=>start(runs,{prompt:'changed'}),{code:'REQUEST_CONFLICT'});
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'assistant-1',delta:'hello',contentIndex:0,contentType:'text'}});
 const answer=native.assistant([{type:'text',text:'hello'}]);store.append('s1',first.runId,'message.context',{messageId:'assistant-1',piEntryId:answer});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 const reopened=new EventStore(root);assert.equal(reopened.snapshot('s1').messages[0].id,'pi-'+user);
 const restarted=service(reopened);assert.equal(start(restarted.runs).duplicate,true);assert.equal(restarted.children.length,0);
 assert.equal(reopened.snapshot('s1').messages[1].text,'hello');assert.equal(reopened.snapshot('s1').status,'idle');
 assert.ok(!fs.readFileSync(path.join(store.directory('s1'),'state.json'),'utf8').includes('test-only-secret-123'));
});
test('tool execution records flow directly through the worker without approval messages',t=>{
 const {store}=fixture(t),{runs,children}=service(store);start(runs);
 const events=[];const collect=event=>events.push(event);store.on('event',collect);t.after(()=>store.off('event',collect));
 children[0].emit('message',{type:'event',eventType:'tool.started',data:{toolCallId:'tc1',toolName:'bash',input:{command:'pwd'}}});
 const started=events.find(event=>event.type==='tool.started');
 children[0].emit('message',{type:'event',eventType:'tool.completed',data:{toolCallId:'tc1',toolName:'bash',text:'/project',isError:false}});
 assert.equal(store.snapshot('s1').status,'running');
 assert.deepEqual(children[0].sent.map(m=>m.type),['start']);
 const block=store.snapshot('s1').messages.at(-1).content[0];
 assert.equal(block.status,'completed');
 assert.equal(block.startedAt,started.time);
 // The assistant envelope replays the same step without a stamp; the live start time survives the merge.
 children[0].emit('message',{type:'event',eventType:'message.completed',data:{messageId:'assistant-1',status:'completed',text:'done',
   content:[{type:'toolCall',toolCallId:'tc1',toolName:'bash',status:'completed'}]}});
 const merged=store.snapshot('s1').messages.at(-1).content.find(item=>item.toolCallId==='tc1');
 assert.equal(merged.startedAt,started.time);
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 assert.equal(store.snapshot('s1').status,'idle');
});
test('stop waits for worker exit before releasing its session without blocking another session in the workspace',async t=>{
 const {store,cwd}=fixture(t);store.ensure({sessionId:'s2',cwd});const {runs,children}=service(store),{runId}=start(runs);
 children[0].emit('message',{type:'event',eventType:'tool.started',data:{toolCallId:'tc1',toolName:'write',input:{path:'a.txt'}}});
 runs.stop({sessionId:'s1',runId});assert.equal(runs.active.size,1);assert.equal(children[0].sent.at(-1).type,'stop');
 assert.throws(()=>start(runs,{requestId:'next'}),{code:'RUN_ACTIVE'});
 const second=start(runs,{sessionId:'s2'});assert.equal(runs.active.size,2);
 await new Promise(resolve=>setTimeout(resolve,25));assert.equal(runs.active.size,1);assert.equal(store.snapshot('s1').status,'interrupted');
 assert.equal(store.record('s1').runs.get(runId).status,'cancelled');
 assert.equal(store.snapshot('s2').activeRunId,second.runId);assert.equal(children[1].sent.some(message=>message.type==='stop'),false);
 children[1].emit('message',{type:'end'});children[1].emit('exit',0);
});
test('restart interrupts active runs and ignores an incomplete atomic state replacement',t=>{
 const {root,store}=fixture(t);store.begin('s1','one','prompt',model);const file=path.join(store.directory('s1'),'state.json');
 fs.writeFileSync(file+'.pending','{partial');const loaded=new EventStore(root);loaded.recoverInterrupted();
 assert.equal(loaded.snapshot('s1').status,'interrupted');assert.equal(loaded.snapshot('s1').lastError.code,'REMOTE_RESTARTED');
 assert.ok(loaded.snapshot('s1').latestSeq>store.snapshot('s1').latestSeq);
 fs.writeFileSync(file,'not-json');assert.throws(()=>new EventStore(root),{code:'STATE_CORRUPT'});
});
test('missing SDK is explicit and does not create a fake run',t=>{const {store}=fixture(t);const runs=new RunService(store,{sdkReady:()=>false});assert.throws(()=>start(runs),{code:'SDK_MISSING'});assert.equal(store.snapshot('s1').messages.length,0);});

test('lookup resolves lost acknowledgements without requiring original configuration or a key',t=>{
 const {root,store}=fixture(t),{runs,children}=service(store);assert.deepEqual(runs.lookup({sessionId:'s1',requestId:'request-1'}),{accepted:false});
 const first=start(runs);assert.deepEqual(runs.lookup({sessionId:'s1',requestId:'request-1'}),{accepted:true,runId:first.runId});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);assert.equal(runs.lookup({sessionId:'s1',requestId:'request-1'}).runId,first.runId);
 const restarted=service(new EventStore(root));assert.equal(restarted.runs.lookup({sessionId:'s1',requestId:'request-1'}).runId,first.runId);assert.equal(restarted.children.length,0);
});

test('a prior daemon worker lease locks only its own session and counts toward worker capacity',t=>{
 const {store,cwd}=fixture(t);fs.writeFileSync(path.join(store.directory('s1'),'worker.json'),JSON.stringify({pid:process.pid,runId:'previous-run'}));
 for(const sessionId of ['s2','s3','s4'])store.ensure({sessionId,cwd});
 const {runs,children}=service(store);assert.equal(runs.isBusy(),true);assert.throws(()=>start(runs),{code:'RUN_ACTIVE'});
 start(runs,{sessionId:'s2'});start(runs,{sessionId:'s3'});
 assert.throws(()=>start(runs,{sessionId:'s4'}),{code:'CAPACITY_EXCEEDED'});
 for(const child of children){child.emit('message',{type:'end'});child.emit('exit',0);}
});

test('same-project sessions in shared and nested directories run independently within the worker limit',t=>{
 const {store,cwd}=fixture(t);const nested=path.join(cwd,'nested');fs.mkdirSync(nested);
 for(const [sessionId,directory] of [['s2',cwd],['s3',nested],['s4',cwd]])store.ensure({sessionId,cwd:directory,projectId:store.snapshot('s1').projectId});
 const {runs,children}=service(store);const first=start(runs),second=start(runs,{sessionId:'s2'}),third=start(runs,{sessionId:'s3'});
 assert.equal(new Set([first.runId,second.runId,third.runId]).size,3);
 assert.equal(children.length,3);assert.equal(runs.active.size,3);
 assert.throws(()=>start(runs,{requestId:'another'}),{code:'RUN_ACTIVE'});
 assert.throws(()=>start(runs,{sessionId:'s4'}),{code:'CAPACITY_EXCEEDED'});
 assert.equal(runs.lookup({sessionId:'s4',requestId:'request-1'}).accepted,false);
 children[1].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'reply-s2',delta:'Only session two',contentIndex:0,contentType:'text'}});
 assert.equal(store.snapshot('s2').messages.at(-1).text,'Only session two');
 assert.equal(store.snapshot('s1').messages.some(message=>message.text==='Only session two'),false);
 assert.equal(store.snapshot('s3').messages.some(message=>message.text==='Only session two'),false);
 children[1].emit('message',{type:'end'});children[1].emit('exit',0);
 assert.equal(store.snapshot('s1').activeRunId,first.runId);assert.equal(store.snapshot('s3').activeRunId,third.runId);
 assert.equal(start(runs,{sessionId:'s4'}).accepted,true);
 for(const child of [children[0],children[2],children[3]]){child.emit('message',{type:'end'});child.emit('exit',0);}
 assert.equal(runs.active.size,0);
});

test('an interrupted first journal write can be safely recreated',t=>{
 const {root,cwd,store}=fixture(t);const directory=path.join(store.root,'partial');fs.mkdirSync(directory);fs.writeFileSync(path.join(directory,'state.json.pending'),'partial first record');
 const recovered=new EventStore(root);recovered.ensure({sessionId:'partial',cwd});assert.equal(new EventStore(root).snapshot('partial').status,'idle');
});

test('a synchronous IPC startup failure remains accepted and does not leave an idle worker occupying the session',t=>{
 const {store}=fixture(t);class BrokenChild extends Child{send(){throw Error('broken IPC');}}
 const child=new BrokenChild();const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>child});
 const result=start(runs);assert.equal(result.accepted,true);assert.equal(runs.active.size,0);assert.equal(store.snapshot('s1').status,'failed');
 assert.equal(runs.lookup({sessionId:'s1',requestId:'request-1'}).runId,result.runId);assert.equal(start(runs).duplicate,true);
});
test('an asynchronous IPC delivery failure kills the waiting worker and keeps the accepted request index',async t=>{
 const {store}=fixture(t);class DeliveryFailure extends Child{send(message,callback){queueMicrotask(()=>callback(Error('delivery failed')));}}
 const child=new DeliveryFailure();const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>child});
 const result=start(runs);assert.equal(result.accepted,true);await new Promise(resolve=>setImmediate(resolve));
 assert.equal(runs.active.size,0);assert.equal(store.snapshot('s1').lastError.code,'WORKER_START_FAILED');assert.equal(start(runs).duplicate,true);
});


test('removed approval events cannot enter a current journal or mutate accepted history',t=>{
 const {root,store}=fixture(t);const runId=store.begin('s1','request','Inspect the project',model);
 const file=path.join(store.directory('s1'),'state.json'),before=fs.readFileSync(file),snapshot=store.snapshot('s1');
 for(const type of ['approval.requested','approval.resolved','run.unknown','session.unknown','tool.unknown'])
  assert.throws(()=>store.append('s1',runId,type,{}),{code:'INVALID_EVENT'});
 assert.deepEqual(store.snapshot('s1'),snapshot);assert.deepEqual(fs.readFileSync(file),before);
 assert.equal(new EventStore(root).snapshot('s1').status,snapshot.status);
});

test('reasoning level passes to the worker and participates in durable request identity',t=>{
 const {root,store}=fixture(t),{runs,children}=service(store);const selected={...model,thinkingLevel:'high'};
 const first=start(runs,{model:selected});
 assert.equal(children[0].sent[0].model.thinkingLevel,'high');
 assert.throws(()=>start(runs,{model:{...model,thinkingLevel:'low'}}),{code:'REQUEST_CONFLICT'});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 const restored=service(new EventStore(root));
 assert.equal(start(restored.runs,{model:selected}).runId,first.runId);assert.equal(restored.children.length,0);
 assert.throws(()=>start(restored.runs,{model}),{code:'REQUEST_CONFLICT'});
});

test('large live output does not terminate the worker or impose a conversation lifetime cap',t=>{
 const {store}=fixture(t),{runs,children}=service(store);start(runs);
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'large',delta:'x'.repeat(2*1024*1024),contentIndex:0,contentType:'text'}});
 assert.equal(store.snapshot('s1').status,'running');assert.equal(runs.active.size,1);
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
});

test('delegated run reads and cancellation stay bound to the original run after a later user prompt',t=>{
 const {store}=fixture(t),{runs,children}=service(store);const first=start(runs);
 children[0].emit('message',{type:'event',eventType:'message.completed',data:{messageId:'reply-1',text:'first result',content:[{type:'text',text:'first result'}],status:'completed'}});children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 const second=start(runs,{requestId:'request-2',prompt:'later user task'});
 const read=runs.read({sessionId:'s1',requestId:'request-1',limit:5}).delegatedRun;assert.equal(read.runId,first.runId);assert.equal(read.status,'completed');assert.equal(read.output,'first');assert.equal(read.hasMore,true);
 assert.throws(()=>runs.stop({sessionId:'s1',runId:first.runId}),{code:'RUN_CONFLICT'});assert.equal(children[1].sent.some(m=>m.type==='stop'),false);
 assert.equal(runs.read({sessionId:'s1',requestId:'request-2'}).delegatedRun.runId,second.runId);assert.throws(()=>runs.read({sessionId:'s1',requestId:'missing'}),{code:'RUN_NOT_FOUND'});
 children[1].emit('message',{type:'end'});children[1].emit('exit',0);
});

test('latest-message replacement is validated before admission and deduplicated after ACK loss', t => {
 const {root,store}=fixture(t),{runs,children}=service(store);
 const initial=start(runs), native=nativeHistory(store.directory('s1'),store.snapshot('s1').cwd,initial.runId);
 const first=native.user('first');native.assistant([{type:'text',text:'first answer'}]);
 const last=native.user('last');native.assistant([{type:'text',text:'last answer'}]);
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 assert.throws(()=>start(runs,{requestId:'old-edit',replaceEntryId:first}),{code:'EDIT_CONFLICT'});
 assert.equal(runs.lookup({sessionId:'s1',requestId:'old-edit'}).accepted,false);
 const edit=start(runs,{requestId:'edit',replaceEntryId:last,prompt:'edited last'});
 assert.equal(children[1].sent[0].replaceEntryId,last);
 assert.equal(start(runs,{requestId:'edit',replaceEntryId:last,prompt:'edited last'}).runId,edit.runId);
 assert.throws(()=>start(runs,{requestId:'edit',prompt:'edited last'}),{code:'REQUEST_CONFLICT'});
 assert.throws(()=>start(runs,{requestId:'edit',replaceEntryId:first,prompt:'edited last'}),{code:'REQUEST_CONFLICT'});
 const restarted=service(new EventStore(root));
 assert.equal(start(restarted.runs,{requestId:'edit',replaceEntryId:last,prompt:'edited last'}).duplicate,true);
 assert.equal(restarted.children.length,0);
 children[1].emit('exit',0);
});

test('recovery is a deduplicated control run with a stale-state guard and no user message', t => {
 const {root,store}=fixture(t),{runs,children}=service(store);const first=start(runs);
 children[0].emit('message',{type:'end',error:{code:'PROVIDER_ERROR',message:'failed'}});children[0].emit('exit',0);
 const recoverySeq=store.snapshot('s1').latestSeq, before=store.snapshot('s1').messages;
 const params={sessionId:'s1',requestId:'recover-1',recoverySeq,model,credential:{apiKey:'fixture-key'}};
 assert.throws(()=>runs.start({...params,recoverySeq:0},'retry'),{code:'RECOVERY_CONFLICT'});
 const accepted=runs.start(params,'retry');assert.equal(children[1].sent[0].prompt,'');
 assert.equal(children[1].sent[0].replaceEntryId,undefined);assert.deepEqual(store.snapshot('s1').messages,before);
 assert.equal(runs.start(params,'retry').runId,accepted.runId);assert.equal(children.length,2);
 children[1].emit('message',{type:'end'});children[1].emit('exit',0);
 const reopened=service(new EventStore(root));assert.equal(reopened.runs.start(params,'retry').duplicate,true);assert.equal(reopened.children.length,0);
 assert.throws(()=>reopened.runs.start({...params,requestId:'new'},'continue'),{code:'RECOVERY_CONFLICT'});
});
