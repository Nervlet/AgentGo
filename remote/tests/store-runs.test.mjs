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
 const {root,store}=fixture(t),{runs,children}=service(store);const first=start(runs);
 assert.equal(start(runs).runId,first.runId);assert.equal(children.length,1);
 assert.throws(()=>start(runs,{prompt:'changed'}),{code:'REQUEST_CONFLICT'});
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'assistant-1',delta:'hello'}});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 const reopened=new EventStore(root);assert.equal(reopened.snapshot('s1').messages[0].id,'user-'+first.runId);
 const restarted=service(reopened);assert.equal(start(restarted.runs).duplicate,true);assert.equal(restarted.children.length,0);
 assert.equal(reopened.snapshot('s1').messages[1].text,'hello');assert.equal(reopened.snapshot('s1').status,'idle');
 assert.ok(!fs.readFileSync(path.join(store.directory('s1'),'events.jsonl'),'utf8').includes('test-only-secret-123'));
});
test('tool execution records flow directly through the worker without approval messages',t=>{
 const {store}=fixture(t),{runs,children}=service(store);start(runs);
 children[0].emit('message',{type:'event',eventType:'tool.started',data:{toolCallId:'tc1',toolName:'bash',input:{command:'pwd'}}});
 children[0].emit('message',{type:'event',eventType:'tool.completed',data:{toolCallId:'tc1',toolName:'bash',text:'/project',isError:false}});
 assert.equal(store.snapshot('s1').status,'running');
 assert.deepEqual(children[0].sent.map(m=>m.type),['start']);
 assert.deepEqual(store.record('s1').events.slice(-2).map(e=>e.type),['tool.started','tool.completed']);
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 assert.equal(store.snapshot('s1').status,'idle');
});
test('stop interrupts a running tool and waits for worker exit before releasing workspace',async t=>{
 const {store,cwd}=fixture(t);store.ensure({sessionId:'s2',cwd});const {runs,children}=service(store),{runId}=start(runs);
 children[0].emit('message',{type:'event',eventType:'tool.started',data:{toolCallId:'tc1',toolName:'write',input:{path:'a.txt'}}});
 runs.stop({sessionId:'s1',runId});assert.equal(runs.active.size,1);assert.equal(children[0].sent.at(-1).type,'stop');
 assert.throws(()=>start(runs,{sessionId:'s2'}),{code:'WORKSPACE_BUSY'});
 await new Promise(resolve=>setTimeout(resolve,25));assert.equal(runs.active.size,0);assert.equal(store.snapshot('s1').status,'idle');
 assert.equal(store.record('s1').events.at(-1).type,'run.stopped');
});
test('restart marks active runs interrupted and only repairs incomplete journal tail',t=>{
 const {root,store}=fixture(t);store.begin('s1','one','prompt',{provider:'deepseek',modelId:'deepseek-flash'});
 const file=path.join(store.directory('s1'),'events.jsonl');fs.appendFileSync(file,'{"partial":');
 const loaded=new EventStore(root);loaded.recoverInterrupted();assert.equal(loaded.snapshot('s1').status,'interrupted');
 const last=loaded.record('s1').events.at(-1);assert.equal(last.seq,3);assert.equal(last.data.code,'REMOTE_RESTARTED');
 fs.appendFileSync(file,'not-json\n');assert.throws(()=>new EventStore(root),{code:'STATE_CORRUPT'});
});
test('missing SDK is explicit and does not create a fake run',t=>{const {store}=fixture(t);const runs=new RunService(store,{sdkReady:()=>false});assert.throws(()=>start(runs),{code:'SDK_MISSING'});assert.equal(store.snapshot('s1').messages.length,0);});

test('lookup resolves lost acknowledgements without requiring original configuration or a key',t=>{
 const {root,store}=fixture(t),{runs,children}=service(store);assert.deepEqual(runs.lookup({sessionId:'s1',requestId:'request-1'}),{accepted:false});
 const first=start(runs);assert.deepEqual(runs.lookup({sessionId:'s1',requestId:'request-1'}),{accepted:true,runId:first.runId});
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);assert.equal(runs.lookup({sessionId:'s1',requestId:'request-1'}).runId,first.runId);
 const restarted=service(new EventStore(root));assert.equal(restarted.runs.lookup({sessionId:'s1',requestId:'request-1'}).runId,first.runId);assert.equal(restarted.children.length,0);
});

test('a prior daemon worker lease prevents overlapping execution while its process still exists',t=>{
 const {store}=fixture(t);fs.writeFileSync(path.join(store.directory('s1'),'worker.json'),JSON.stringify({pid:process.pid,runId:'previous-run'}));
 const {runs}=service(store);assert.equal(runs.isBusy(),true);assert.throws(()=>start(runs),{code:'WORKSPACE_BUSY'});
});

test('an interrupted first journal write can be safely recreated',t=>{
 const {root,cwd,store}=fixture(t);const directory=path.join(store.root,'partial');fs.mkdirSync(directory);fs.writeFileSync(path.join(directory,'events.jsonl'),'partial first record');
 const recovered=new EventStore(root);recovered.ensure({sessionId:'partial',cwd});assert.equal(new EventStore(root).snapshot('partial').latestSeq,1);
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


test('completed historical journals retain chat and request identity without carrying removed approval state',t=>{
 const {root,store}=fixture(t);const runId=store.begin('s1','historical-request','Inspect the project',model);
 store.append('s1',runId,'approval.requested',{approvalId:'old-confirmation',toolCallId:'old-tool',toolName:'bash',input:{command:'pwd'}});
 store.append('s1',runId,'approval.resolved',{approvalId:'old-confirmation',decision:'allow'});
 store.append('s1',runId,'message.completed',{messageId:'historical-answer',text:'Project inspected'});
 store.append('s1',runId,'run.completed',{});
 const file=path.join(store.directory('s1'),'events.jsonl'),before=fs.readFileSync(file);
 const reopened=new EventStore(root),snapshot=reopened.snapshot('s1');
 assert.equal(snapshot.status,'idle');assert.equal(snapshot.activeRunId,null);assert.equal(snapshot.latestSeq,6);
 assert.deepEqual(snapshot.messages.map(message=>message.text),['Inspect the project','Project inspected']);
 assert.equal('approvals' in snapshot,false);assert.equal(reopened.record('s1').requests.get('historical-request').runId,runId);
 assert.deepEqual(fs.readFileSync(file),before,'opening history must not rewrite the journal');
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

 test('snapshot capacity errors remain actionable instead of pretending disk writes failed',t=>{
 const {store}=fixture(t),{runs,children}=service(store);start(runs);
 children[0].emit('message',{type:'event',eventType:'message.delta',data:{messageId:'large',delta:'x'.repeat(2*1024*1024)}});
 const snapshot=store.snapshot('s1');assert.equal(snapshot.status,'failed');
 assert.equal(snapshot.lastError.code,'STATE_LIMIT');assert.doesNotMatch(snapshot.lastError.message,/无法保存/);
 });

test('delegated run reads and cancellation stay bound to the original run after a later user prompt',t=>{
 const {store}=fixture(t),{runs,children}=service(store);const first=start(runs);
 children[0].emit('message',{type:'event',eventType:'message.completed',data:{messageId:'reply-1',text:'first result'}});children[0].emit('message',{type:'end'});children[0].emit('exit',0);
 const second=start(runs,{requestId:'request-2',prompt:'later user task'});
 const read=runs.read({sessionId:'s1',requestId:'request-1',limit:5}).delegatedRun;assert.equal(read.runId,first.runId);assert.equal(read.status,'completed');assert.equal(read.output,'first');assert.equal(read.hasMore,true);
 assert.throws(()=>runs.stop({sessionId:'s1',runId:first.runId}),{code:'RUN_CONFLICT'});assert.equal(children[1].sent.some(m=>m.type==='stop'),false);
 assert.equal(runs.read({sessionId:'s1',requestId:'request-2'}).delegatedRun.runId,second.runId);assert.throws(()=>runs.read({sessionId:'s1',requestId:'missing'}),{code:'RUN_NOT_FOUND'});
 children[1].emit('message',{type:'end'});children[1].emit('exit',0);
});
