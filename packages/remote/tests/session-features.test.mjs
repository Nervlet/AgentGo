import {nativeHistory} from './native-history-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventEmitter} from 'node:events';
import {EventStore} from '../src/event-store.mjs';
import { controlText } from './helpers/control.mjs';
import {RunService} from '../src/run-service.mjs';
import {createPiRun,loadPi} from '../src/pi-adapter.mjs';
import {createWorkerRun} from '../src/worker-runtime.mjs';
import {forkPiSession} from '../src/pi-fork.mjs';
const model={provider:'deepseek',modelId:'deepseek-flash'},credential={apiKey:'private-key-never-persist'};
class Child extends EventEmitter{sent=[];send(message,callback){this.sent.push(message);callback?.();}kill(){this.emit('exit',0);}}
function fixture(t,options={}){const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-features-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const store=new EventStore(root);store.ensure({sessionId:'source',cwd:root});const children=[];const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>{const child=new Child();children.push(child);return child;},...options});return {root,store,runs,children};}
const start=runs=>runs.start({sessionId:'source',requestId:'initial',prompt:'Original',model,credential});
const enqueue=(runs,runId,extra={})=>runs.enqueue({sessionId:'source',runId,requestId:'q1',mode:'steer',prompt:'Guidance',...extra});
function finish(child){child.emit('message',{type:'end'});child.emit('exit',0);}
test('queue acceptance survives acknowledgement loss, reconnect and restart without a second handoff',t=>{
 const {root,store,runs,children}=fixture(t);const {runId}=start(runs);enqueue(runs,runId);assert.equal(enqueue(runs,runId).duplicate,true);assert.equal(children[0].sent.filter(item=>item.type==='enqueue').length,1);assert.equal(store.snapshot('source').messages.length,1);assert.throws(()=>enqueue(runs,runId,{mode:'followUp'}),{code:'REQUEST_CONFLICT'});
 const recovered=new EventStore(root);recovered.recoverInterrupted();const restarted=new RunService(recovered,{sdkReady:()=>true});assert.equal(enqueue(restarted,runId).duplicate,true);assert.equal(restarted.lookup({sessionId:'source',requestId:'q1'}).status,'interrupted');assert.equal(recovered.snapshot('source').queue[0].status,'interrupted');assert.ok(!controlText(root).includes(credential.apiKey));finish(children[0]);
});
test('queue delivery appends exactly one user message and a durable Pi context anchor',t=>{
 const {store,runs,children}=fixture(t);const {runId}=start(runs);enqueue(runs,runId);const item=store.snapshot('source').queue[0],child=children[0];child.emit('message',{type:'queue',requestId:'q1',status:'delivered'});for(let i=0;i<2;i++)child.emit('message',{type:'event',eventType:'message.user',data:{messageId:item.messageId,text:item.prompt,requestId:'q1'}});child.emit('message',{type:'event',eventType:'message.context',data:{messageId:item.messageId,piEntryId:'pi-entry'}});assert.equal(store.snapshot('source').messages.length,2);assert.equal(store.snapshot('source').messages[1].piEntryId,'pi-entry');finish(child);assert.equal(store.snapshot('source').queue[0].status,'delivered');
});
test('stale queue operations cannot cross run boundaries and undelivered work is explicit',t=>{
 const {store,runs,children}=fixture(t);const {runId}=start(runs);assert.throws(()=>enqueue(runs,'old'),{code:'RUN_CONFLICT'});enqueue(runs,runId);finish(children[0]);assert.equal(store.snapshot('source').queue[0].status,'failed');assert.match(store.snapshot('source').queue[0].error,/未执行/);assert.throws(()=>enqueue(runs,runId,{requestId:'new'}),{code:'RUN_CONFLICT'});
});
test('cancel acknowledgement only becomes cancelled when the worker confirms',t=>{
 const {store,runs,children}=fixture(t);const {runId}=start(runs);enqueue(runs,runId);runs.cancelQueued({sessionId:'source',runId,requestId:'q1'});assert.equal(store.snapshot('source').queue[0].status,'queued');assert.equal(children[0].sent.at(-1).type,'queueCancel');children[0].emit('message',{type:'queue',requestId:'q1',status:'cancelled'});assert.equal(store.snapshot('source').queue[0].status,'cancelled');finish(children[0]);
});
test('steer acknowledges only a worker-confirmed promotion and preserves the original durable identity',async t=>{
 const {root,store,runs,children}=fixture(t);const {runId}=start(runs),child=children[0];
 const original={mode:'followUp',prompt:'Original follow-up'};
 enqueue(runs,runId,original);
 const before=structuredClone(store.snapshot('source').queue[0]);
 const params={sessionId:'source',runId,requestId:'q1'};
 const first=runs.steerQueued(params),retry=runs.steerQueued(params);
 assert.deepEqual(store.snapshot('source').queue,[before]);
 assert.deepEqual(child.sent.slice(1).map(item=>item.type),['enqueue','queueSteer']);
 child.emit('message',{type:'queueSteered',requestId:'q1',moved:true});
 assert.deepEqual(await first,{steered:true,requestId:'q1'});assert.deepEqual(await retry,await first);
 assert.deepEqual(store.snapshot('source').queue,[{...before,mode:'steer'}]);
 assert.deepEqual(new EventStore(root).snapshot('source').queue,[{...before,mode:'steer'}]);
 assert.equal(enqueue(runs,runId,original).duplicate,true);
 assert.equal((await runs.steerQueued(params)).steered,true);assert.equal(child.sent.length,3);
 await assert.rejects(runs.steerQueued({...params,runId:'older'}),{code:'QUEUE_NOT_FOUND'});
 finish(child);
});
test('steering a message Pi already took never changes or creates a queue entry',async t=>{
 const {store,runs,children}=fixture(t);const {runId}=start(runs),child=children[0];
 enqueue(runs,runId,{mode:'followUp'});
 const params={sessionId:'source',runId,requestId:'q1'};
 const pending=runs.steerQueued(params);
 child.emit('message',{type:'queueSteered',requestId:'q1',moved:false});
 await assert.rejects(pending,{code:'QUEUE_NOT_PENDING'});
 child.emit('message',{type:'queue',requestId:'q1',status:'delivered'});
 await assert.rejects(runs.steerQueued(params),{code:'QUEUE_NOT_PENDING'});
 assert.deepEqual(store.snapshot('source').queue.map(item=>[item.requestId,item.mode,item.status]),[['q1','followUp','delivered']]);
 assert.deepEqual(child.sent.slice(1).map(item=>item.type),['enqueue','queueSteer']);
 finish(child);
});
for (const status of ['failed', 'interrupted']) test('dismiss ' + status + ' queue record without affecting a newer run or replaying work', t => {
 const {root,store,runs,children}=fixture(t);const {runId}=start(runs);enqueue(runs,runId);
 const native=nativeHistory(store.directory('source'),root,runId);native.user('Original');
 if(status==='interrupted')runs.stop({sessionId:'source',runId});
 finish(children[0]);assert.equal(store.snapshot('source').queue[0].status,status);
 const next=runs.start({sessionId:'source',requestId:'edited',prompt:'Edited previous message',model,credential});
 const before=store.snapshot('source'),sent=children.map(child=>child.sent.length),events=[];
 store.on('event',event=>events.push(event));
 const params={sessionId:'source',runId,requestId:'q1'};
 assert.throws(()=>runs.dismissQueued({...params,runId:next.runId}),{code:'RUN_CONFLICT'});
 assert.equal(runs.dismissQueued(params).removed,true);
 const after=store.snapshot('source');assert.deepEqual(after.queue,[]);
 assert.equal(after.activeRunId,next.runId);assert.equal(after.status,'running');
 assert.deepEqual(after.messages,before.messages);assert.deepEqual(children.map(child=>child.sent.length),sent);
 assert.equal(events.at(-1).type,'session.queue');assert.deepEqual(events.at(-1).data.queue,[]);
 const seq=after.latestSeq;assert.equal(runs.dismissQueued(params).removed,true);assert.equal(store.snapshot('source').latestSeq,seq);
 assert.equal(enqueue(runs,runId).duplicate,true,'original request stays deduplicated after dismissal');
 assert.deepEqual(children.map(child=>child.sent.length),sent,'no stop, enqueue or prompt IPC');
 assert.deepEqual(new EventStore(root).snapshot('source').queue,[],'dismissal survives restart');
 assert.equal(store.record('source').history.page().messages.some(message=>message.text==='Original'),true);
 finish(children[1]);
});
test('dismissal never acts as cancellation for live or delivered messages',t=>{
 const {store,runs,children}=fixture(t);const {runId}=start(runs);enqueue(runs,runId);
 const params={sessionId:'source',runId,requestId:'q1'},sent=children[0].sent.length;
 assert.throws(()=>runs.dismissQueued(params),{code:'RUN_CONFLICT'});
 children[0].emit('message',{type:'queue',requestId:'q1',status:'delivered'});
 assert.throws(()=>runs.dismissQueued(params),{code:'RUN_CONFLICT'});
 assert.equal(store.snapshot('source').queue[0].status,'delivered');assert.equal(children[0].sent.length,sent);
 finish(children[0]);
});
test('manual compaction is deduplicated and stoppable without inventing a chat prompt',t=>{
 const {root,store,runs,children}=fixture(t);const params={sessionId:'source',requestId:'compact-1',model,credential};const result=runs.compact(params);assert.equal(store.snapshot('source').messages.length,0);assert.equal(store.snapshot('source').activity.type,'compacting');assert.equal(children[0].sent[0].operation,'compact');assert.equal(runs.compact(params).duplicate,true);assert.throws(()=>enqueue(runs,result.runId),{code:'RUN_CONFLICT'});children[0].emit('message',{type:'event',eventType:'session.activity',data:{activity:{type:'idle',summary:'Retained context'}}});finish(children[0]);const recovered=new EventStore(root);assert.equal(recovered.snapshot('source').activity.summary,'Retained context');assert.equal(runs.lookup({sessionId:'source',requestId:'compact-1'}).kind,'compact');
});
test('fork commits native Pi data, preserves source, and retries idempotently',async t=>{
 const {root,store,runs,children}=fixture(t);const {runId}=start(runs);const native=nativeHistory(store.directory('source'),root,runId),id=native.user('Original');
 store.append('source',runId,'message.context',{messageId:'user-'+runId,piEntryId:id});finish(children[0]);
 const original=fs.readFileSync(native.file),params={sourceSessionId:'source',targetSessionId:'branch',messageId:'pi-'+id};
 const result=await runs.forkSessionAt(params);assert.equal(result.draft,'Original');assert.equal(result.snapshot.messages.length,0);
 assert.equal((await runs.forkSessionAt(params)).duplicate,true);assert.deepEqual(fs.readFileSync(native.file),original);
 assert.equal(new EventStore(root).snapshot('branch').fork.sourceSessionId,'source');
});
test('forking while the source streams preserves its active run, queue and Pi history',async t=>{
 const {root,store,runs,children}=fixture(t);
 const first=start(runs),native=nativeHistory(store.directory('source'),root,first.runId);
 native.user('Earlier prompt');native.assistant([{type:'text',text:'Earlier answer'}]);
 finish(children[0]);
 const next=runs.start({sessionId:'source',requestId:'next',prompt:'Streaming now',model,credential});
 native.append('custom',{customType:'agentgo.run',data:{runId:next.runId}});
 const anchor=native.user('Streaming now');enqueue(runs,next.runId,{mode:'followUp'});
 const child=children[1], sent=structuredClone(child.sent), before=store.snapshot('source');
 const original=fs.readFileSync(native.file);
 const params={sourceSessionId:'source',targetSessionId:'branch',messageId:'pi-'+anchor};
 const result=await runs.forkSessionAt(params);
 assert.equal(result.draft,'Streaming now');
 assert.deepEqual(result.snapshot.messages.map(m=>m.text),['Earlier prompt','Earlier answer']);
 assert.equal(result.snapshot.activeRunId,null);
 assert.equal((await runs.forkSessionAt(params)).duplicate,true);
 assert.deepEqual(store.snapshot('source'),before);
 assert.deepEqual(child.sent,sent);
 assert.deepEqual(fs.readFileSync(native.file),original);
 child.emit('message',{type:'event',eventType:'message.delta',data:{messageId:'live-answer',contentIndex:0,contentType:'text',delta:'still streaming'}});
 assert.equal(store.snapshot('source').activeRunId,next.runId);
 assert.equal(store.snapshot('source').queue[0].status,'queued');
 finish(child);
 assert.equal(store.snapshot('source').activeRunId,null);
});

test('a live transport user cannot be forked before a complete Pi entry exists',async t=>{
 const {root,store,runs,children}=fixture(t);
 const {runId}=start(runs),native=nativeHistory(store.directory('source'),root,runId);
 await assert.rejects(runs.forkSessionAt({sourceSessionId:'source',targetSessionId:'branch',messageId:'user-'+runId}),
  {code:'FORK_MESSAGE_UNAVAILABLE'});
 assert.equal(fs.existsSync(store.directory('branch')),false);
 assert.equal(store.snapshot('source').activeRunId,runId);
 finish(children[0]);
});

test('source can settle during fork and the same target can be recovered after a lost reply',async t=>{
 let release;
 const gate=new Promise(resolve=>{release=resolve;});
 const {root,store,runs,children}=fixture(t,{forkSession:async args=>{await gate;return forkPiSession(args);}});
 const {runId}=start(runs),native=nativeHistory(store.directory('source'),root,runId),id=native.user('Original');
 const params={sourceSessionId:'source',targetSessionId:'branch',messageId:'pi-'+id};
 const pending=runs.forkSessionAt(params);
 await assert.rejects(runs.forkSessionAt(params),{code:'RUN_ACTIVE'});
 assert.throws(()=>runs.start({sessionId:'source',requestId:'edit',prompt:'edited',model,credential,replaceEntryId:id}),{code:'RUN_ACTIVE'});
 native.assistant([{type:'text',text:'Source finishes'}]);finish(children[0]);release();
 assert.equal((await pending).draft,'Original');
 assert.equal((await runs.forkSessionAt(params)).duplicate,true);
 assert.equal(store.snapshot('source').messages.at(-1).text,'Source finishes');
});

test('failed fork leaves no empty target and cannot race source execution',async t=>{
 let release;const {root,store,runs,children}=fixture(t,{forkSession:()=>new Promise((resolve,reject)=>{release=()=>reject(Error('synthetic failure'));})});
 const {runId}=start(runs),native=nativeHistory(store.directory('source'),root,runId),id=native.user('Original');finish(children[0]);
 const pending=runs.forkSessionAt({sourceSessionId:'source',targetSessionId:'branch',messageId:'pi-'+id});
 assert.throws(()=>runs.start({sessionId:'source',requestId:'next',prompt:'next',model,credential}),{code:'RUN_ACTIVE'});
 release();await assert.rejects(pending);assert.equal(store.sessions.has('branch'),false);assert.equal(fs.existsSync(store.directory('branch')),false);
});
function workerFixture(){
 const output=[],queued=[],live=new Map();let hooks,finish;
 const worker=createWorkerRun({runId:'r',prompt:'Original',credential},m=>output.push(m),{createRun:async(_,h)=>{
   hooks=h;return {prompt:()=>new Promise(resolve=>{finish=resolve;}),enqueue:async(mode,prompt,_images,capture)=>{
     const message={role:'user',content:[{type:'text',text:prompt}]};queued.push(message);live.set(message,mode);capture(message);
   },editQueue(mode,message,promote){
     if(live.get(message)!==mode)return false;
     if(promote)live.set(message,'steer');else live.delete(message);
     return true;
   },usage:()=>({tokens:{input:10,output:2,cacheRead:8,cacheWrite:0,total:20},cost:0.01,contextUsage:{tokens:null,contextWindow:1000,percent:null}}),
   abort:async()=>{finish?.();},dispose(){}};
 }});
 return {worker,output,queued,live,event:event=>hooks.onEvent(event),finish:()=>finish()};
}
const tick=()=>new Promise(resolve=>setImmediate(resolve));
test('worker maps initial and queued user messages once while preserving null context estimates',async()=>{
 const f=workerFixture();const running=f.worker.run();await tick();const initial={role:'user',content:[{type:'text',text:'Original'}],timestamp:1};f.event({type:'message_start',message:initial});f.event({type:'nervlet_message_entry',message:initial,entryId:'entry-original'});await f.worker.enqueue({requestId:'one',mode:'steer',prompt:'Guidance',messageId:'queued-one'});await f.worker.enqueue({requestId:'one',mode:'steer',prompt:'Guidance',messageId:'queued-one'});const next=f.queued[0];f.event({type:'message_start',message:next});f.event({type:'nervlet_message_entry',message:next,entryId:'entry-guidance'});f.finish();await running;assert.equal(f.queued.length,1);assert.equal(f.output.filter(item=>item.eventType==='message.user').length,1);assert.deepEqual(f.output.filter(item=>item.eventType==='message.context').map(item=>item.data.messageId),['user-r','queued-one']);assert.equal(f.output.find(item=>item.eventType==='session.usage').data.usage.contextUsage.tokens,null);
});
test('worker edits only the exact pending message even when another copy of the text was taken',async()=>{
 const f=workerFixture();const running=f.worker.run();await tick();
 f.event({type:'message_start',message:{role:'user',content:[{type:'text',text:'Original'}]}});
 for(const id of ['one','two','three'])await f.worker.enqueue({requestId:id,mode:'followUp',prompt:'Same',messageId:id});
 const [one,two,three]=f.queued;f.live.delete(one);
 assert.equal(await f.worker.steer('one'),false);await f.worker.cancel('one');
 assert.equal(await f.worker.steer('two'),true);assert.equal(await f.worker.steer('two'),true);
 assert.equal(f.live.get(two),'steer');assert.equal(f.live.get(three),'followUp');
 await f.worker.cancel('three');assert.equal(f.live.has(three),false);
 for(const message of [one,two])f.event({type:'message_start',message});
 assert.deepEqual(f.output.filter(item=>item.type==='queue').map(item=>[item.requestId,item.status]),[['three','cancelled'],['one','delivered'],['two','delivered']]);
 assert.deepEqual(f.output.filter(item=>item.eventType==='message.user').map(item=>item.data.messageId),['one','two']);
 assert.equal(f.queued.length,3);f.finish();await running;
});
test('retry and compaction metadata are safe, bounded, and followed by idle state',async()=>{
 const f=workerFixture();const running=f.worker.run();await tick();f.event({type:'auto_retry_start',attempt:1,maxAttempts:2,delayMs:100,errorMessage:credential.apiKey});f.event({type:'auto_retry_end',success:true});f.event({type:'compaction_start',reason:'auto'});f.event({type:'compaction_end',result:{summary:'summary '+credential.apiKey,tokensBefore:900}});f.finish();await running;const activities=f.output.filter(item=>item.eventType==='session.activity').map(item=>item.data.activity);assert.deepEqual(activities.map(item=>item.type),['retrying','idle','compacting','idle']);assert.equal(activities[0].delayMs,100);assert.ok(!JSON.stringify(f.output).includes(credential.apiKey));assert.match(activities.at(-1).summary,/redacted/);
});

test('installed Pi promotes the original duplicate-text item, delivers each once and persists its exact anchor without network', {timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-pi-queue-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const image=path.join(root,'original.png');
 fs.writeFileSync(image,Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAEElEQVR4AQEFAPr/AP////8J+wP9o9FJCgAAAABJRU5ErkJggg==','base64'));
 const images=[{path:image,mimeType:'image/png'}];
 const {sdk,ai}=await loadPi();const output=[],calls=[],imageCounts=[];let releaseFirst,firstStarted;const started=new Promise(resolve=>{firstStarted=resolve;});
 const worker=createWorkerRun({sessionDir:root,cwd:root,runId:'actual',prompt:'Original',model:{provider:'openai',modelId:'gpt-4o-mini'},credential},item=>output.push(item),{createRun:(config,handlers)=>createPiRun(config,{...handlers,load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{
   const result=await sdk.createAgentSession(options);result.session.agent.streamFunction=(selected,context)=>{
     const stream=new ai.AssistantMessageEventStream();calls.push(context.messages.filter(item=>item.role==='user').map(item=>typeof item.content==='string'?item.content:item.content.filter(block=>block.type==='text').map(block=>block.text).join('')));
     imageCounts.push(context.messages.flatMap(item=>Array.isArray(item.content)?item.content:[]).filter(block=>block.type==='image').length);
     const answer={role:'assistant',content:[{type:'text',text:'Synthetic answer'}],api:selected.api,provider:selected.provider,model:selected.id,stopReason:'stop',timestamp:Date.now(),usage:{input:10,output:2,cacheRead:0,cacheWrite:0,totalTokens:12,cost:{input:0.001,output:0.001,cacheRead:0,cacheWrite:0,total:0.002}}};
     const complete=()=>stream.push({type:'done',reason:'stop',message:answer});if(calls.length===1){releaseFirst=complete;firstStarted();}else queueMicrotask(complete);return stream;
   };return result;}}})})});
 const running=worker.run();await started;
 await worker.enqueue({requestId:'follow',mode:'followUp',prompt:'Same',messageId:'user-later'});
 await worker.enqueue({requestId:'steer',mode:'followUp',prompt:'Same',messageId:'user-guide',images});
 fs.unlinkSync(image); // Moving the original Pi object must not reopen the uploaded image.
 assert.equal(await worker.steer('steer'),true);
 releaseFirst();assert.equal(await running,undefined);
 assert.deepEqual(calls,[['Original'],['Original','Same'],['Original','Same','Same']]);
 assert.deepEqual(imageCounts,[0,1,1]);
 assert.deepEqual(output.find(item=>item.eventType==='message.user').data.images,images);
 assert.deepEqual(output.filter(item=>item.eventType==='message.user').map(item=>item.data.requestId),['steer','follow']);
 assert.deepEqual(output.filter(item=>item.type==='queue').map(item=>item.status),['delivered','delivered']);
 assert.deepEqual(output.filter(item=>item.eventType==='message.context'&&item.data.messageId.startsWith('user-')).map(item=>item.data.messageId),['user-actual','user-guide','user-later']);
 const stored=sdk.SessionManager.continueRecent(root,path.join(root,'pi'));const entries=stored.getBranch().filter(item=>item.type==='message'&&item.message.role==='user');assert.equal(entries.length,3);
 assert.deepEqual(output.filter(item=>item.eventType==='message.context'&&item.data.messageId.startsWith('user-')).map(item=>item.data.piEntryId),entries.map(item=>item.id));
 const usage=output.filter(item=>item.eventType==='session.usage').at(-1).data.usage;assert.equal(usage.tokens.input,30);assert.equal(usage.tokens.output,6);assert.ok(usage.cost>0);
});
