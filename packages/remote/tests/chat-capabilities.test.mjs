import {PiHistory} from '../src/pi-history.mjs';
import {nativeHistory} from './native-history-fixture.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventEmitter} from 'node:events';
import {applyPatch} from 'diff';
import {imageReferences,readImageInputs,modelImages} from '../src/image-input.mjs';
import {fileDiff,writeToolWithDiff,DIFF_LIMIT} from '../src/tool-diff.mjs';
import {sessionResources} from '../src/session-resources.mjs';
import {createPiRun,loadPi} from '../src/pi-adapter.mjs';
import {createWorkerRun} from '../src/worker-runtime.mjs';
import {EventStore} from '../src/event-store.mjs';
import { controlText } from './helpers/control.mjs';
import {builtinExtensionFactories} from '../src/plugins.mjs';
import {RunService} from '../src/run-service.mjs';
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAEElEQVR4AQEFAPr/AP////8J+wP9o9FJCgAAAABJRU5ErkJggg==','base64');
const credential={apiKey:'synthetic-private-test-key'},model={provider:'openai',modelId:'gpt-4o-mini'};
function fixture(t){const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-capability-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const image=path.join(root,'photo.png');fs.writeFileSync(image,png);return {root,images:[{path:image,mimeType:'image/png'}]};}
function answer(selected,content=[{type:'text',text:'Synthetic answer'}],reason='stop'){return {role:'assistant',content,api:selected.api,provider:selected.provider,model:selected.id,stopReason:reason,timestamp:Date.now(),usage:{input:10,output:2,cacheRead:0,cacheWrite:0,totalTokens:12,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}};}
function write(root,file,content){const full=path.join(root,file);fs.mkdirSync(path.dirname(full),{recursive:true});fs.writeFileSync(full,content);}
test('images are byte-validated, bounded, and remain structured Pi inputs',t=>{
 const {root,images}=fixture(t);assert.deepEqual(readImageInputs(images),[{type:'image',mimeType:'image/png',data:png.toString('base64')}]);assert.throws(()=>imageReferences([{path:'relative',mimeType:'image/png'}]),{code:'INVALID_IMAGES'});assert.throws(()=>readImageInputs([{path:images[0].path,mimeType:'image/jpeg'}]),{code:'INVALID_IMAGES'});assert.throws(()=>readImageInputs([{path:root,mimeType:'image/png'}]),{code:'INVALID_IMAGES'});assert.throws(()=>imageReferences(Array(11).fill(images[0])),{code:'INVALID_IMAGES'});assert.throws(()=>modelImages({input:['text']},images),{code:'IMAGE_MODEL_UNSUPPORTED'});
 const huge=path.join(root,'huge.png');fs.writeFileSync(huge,png);fs.truncateSync(huge,20*1024*1024+1);assert.throws(()=>readImageInputs([{path:huge,mimeType:'image/png'}]),{code:'INVALID_IMAGES'});fs.truncateSync(huge,17*1024*1024);assert.throws(()=>readImageInputs(Array(2).fill({path:huge,mimeType:'image/png'}),{metadataOnly:true}),{code:'INVALID_IMAGES'});
});
test('diff is an applicable per-operation patch, redacts before clipping, and signals unavailable previews',async t=>{
 const {root}=fixture(t);const {sdk}=await loadPi();const tool=writeToolWithDiff(sdk,root,credential.apiKey);const file=path.join(root,'file.txt');fs.writeFileSync(file,'original\n');
 const [one,two]=await Promise.all([tool.execute('one',{path:file,content:'first\n'},undefined,undefined,{cwd:root}),tool.execute('two',{path:file,content:'second\n'},undefined,undefined,{cwd:root})]);assert.equal(applyPatch('original\n',one.details.agentgoDiff.patch),'first\n');assert.equal(applyPatch('first\n',two.details.agentgoDiff.patch),'second\n');assert.equal(one.details.agentgoDiff.added,1);assert.equal(one.details.agentgoDiff.removed,1);
 fs.writeFileSync(file,Buffer.from([0,1,2]));const binary=await tool.execute('binary',{path:file,content:'new\n'},undefined,undefined,{cwd:root});assert.equal(binary.details.agentgoDiff.truncated,true);assert.equal(binary.details.agentgoDiff.patch,'');
 const diff=fileDiff(file,'',('x\n'.repeat(18000))+credential.apiKey+'\n',credential.apiKey);assert.equal(diff.truncated,true);assert.ok(diff.patch.length<=DIFF_LIMIT);assert.ok(!diff.patch.includes(credential.apiKey));assert.equal(fileDiff(file,undefined,'a').truncated,true);
});
test('native diff details survive reconnect and fork without embedding patches in history pages',async t=>{
 const {root}=fixture(t),store=new EventStore(root);store.ensure({sessionId:'source',cwd:root});
 const native=nativeHistory(store.directory('source'),root);native.user('change');const diff=fileDiff('file.txt','before\n','after\n');
 const assistant=native.assistant([{type:'toolCall',id:'edit',name:'edit',arguments:{path:'file.txt'}}]);
 native.append('message',{message:{role:'toolResult',toolCallId:'edit',toolName:'edit',content:[{type:'text',text:'changed'}],isError:false,details:{agentgoDiff:diff}}});
 const forkPoint=native.user('Continue');const restored=new EventStore(root);
 const block=restored.snapshot('source').messages[1].content[0];assert.deepEqual(block.diff,{...diff,patch:''});
 assert.equal(restored.detail('source',{detailRef:assistant+':0',field:'diff'}).text,diff.patch);
 const fork=await new RunService(restored).forkSessionAt({sourceSessionId:'source',targetSessionId:'branch',messageId:'pi-'+forkPoint});
 assert.deepEqual(fork.snapshot.messages[1].content[0].diff,{...diff,patch:''});assert.equal(restored.detail('branch',{detailRef:assistant+':0',field:'diff'}).text,diff.patch);
});
test('image request identity and journal references survive ACK loss without persisting base64',t=>{
 const {root,images}=fixture(t),store=new EventStore(root);store.ensure({sessionId:'source',cwd:root});const children=[];class Child extends EventEmitter{sent=[];send(m,cb){this.sent.push(m);cb?.();}kill(){}}
 const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>{const c=new Child();children.push(c);return c;}});const params={sessionId:'source',requestId:'one',prompt:'look',images,model,credential};const accepted=runs.start(params);assert.deepEqual(children[0].sent[0].images,images);const q={sessionId:'source',runId:accepted.runId,requestId:'q',prompt:'again',images,mode:'steer'};runs.enqueue(q);assert.deepEqual(store.snapshot('source').queue[0].images,images);assert.throws(()=>runs.start({...params,images:[]}),{code:'REQUEST_CONFLICT'});fs.unlinkSync(images[0].path);assert.equal(runs.start(params).duplicate,true);assert.equal(runs.enqueue(q).duplicate,true);const restored=new EventStore(root);assert.deepEqual(restored.snapshot('source').messages[0].images,images);assert.ok(!controlText(root).includes(png.toString('base64')));
 children[0].emit('message',{type:'end'});children[0].emit('exit',0);
});
for(const skillRoot of ['.pi','.agents']) test('discovered '+skillRoot+' Markdown skills and prompts really expand in Pi; project JS never loads',{timeout:20000},async t=>{
 const {root,images}=fixture(t);write(root,skillRoot+'/skills/explain/SKILL.md','---\nname: explain\ndescription: Explain code carefully\n---\nRead related code before explaining.');write(root,'.pi/prompts/review.md','---\ndescription: Review a change\n---\nReview $ARGUMENTS carefully.');write(root,'.pi/extensions/unwanted.js','throw new Error("must never execute");');write(root,'.pi/settings.json',JSON.stringify({extensions:['./extensions/unwanted.js'],packages:['npm:must-not-install']}));write(root,'.pi/prompts/oversize.md','x'.repeat(128*1024+1));
 const config={sessionDir:path.join(root,'session'),resourceHome:path.join(root,'empty-home'),cwd:root,runId:'actual',prompt:'/skill:explain initial',images,model,credential};
 const listed=await sessionResources(config);assert.deepEqual(listed.resources.map(x=>[x.kind,x.command]),[['skill','/skill:explain'],['skill','/skill:harmonyos-remote-development'],['prompt','/review']]);
 const {sdk,ai}=await loadPi();let releaseFirst,started;const ready=new Promise(resolve=>started=resolve);const calls=[],events=[];
 const worker=createWorkerRun(config,item=>events.push(item),{createRun:(c,h)=>createPiRun(c,{...h,load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{const result=await sdk.createAgentSession(options);assert.deepEqual(options.resourceLoader.getExtensions().extensions.map(x=>x.path),['<inline:nervlet-credential-privacy>','<inline:agentgo-turn-changes>',...builtinExtensionFactories().map(item=>'<inline:'+item.name+'>'),'<inline:agentgo-codemode>','<inline:agentgo-tool-search>','<inline:agentgo-mcp>']);result.session.agent.streamFunction=(selected,context)=>{calls.push(structuredClone(context.messages.filter(x=>x.role==='user')));const stream=new ai.AssistantMessageEventStream(),complete=()=>stream.push({type:'done',reason:'stop',message:answer(selected)});if(calls.length===1){releaseFirst=complete;started();}else queueMicrotask(complete);return stream;};return result;}}})})});
 const running=worker.run();await Promise.race([ready,running.then(result=>{throw Error('Worker ended before the first model request: '+JSON.stringify(result));})]);await worker.enqueue({requestId:'guide',mode:'steer',prompt:'/review module',images,messageId:'queued-guide'});await worker.enqueue({requestId:'follow',mode:'followUp',prompt:'/review later',images,messageId:'queued-follow'});await worker.enqueue({requestId:'cancel',mode:'steer',prompt:'/review cancelled',images,messageId:'queued-cancel'});await worker.cancel('cancel');releaseFirst();assert.equal(await running,undefined);assert.equal(calls.length,3);assert.match(calls[0][0].content[0].text,/<skill name="explain"/);assert.match(calls[0][0].content[0].text,/initial/);assert.equal(calls[0][0].content[1].type,'image');assert.equal(calls[0][0].content[1].data,png.toString('base64'));assert.equal(calls[1][1].content[0].text,'Review module carefully.');assert.equal(calls[1][1].content[1].type,'image');const queued=events.find(x=>x.eventType==='message.user');assert.equal(queued.data.text,'/review module');assert.deepEqual(queued.data.images,images);assert.equal(events.filter(x=>x.eventType==='message.context').length,6);assert.equal(calls[2][2].content[0].text,'Review later carefully.');assert.equal(calls[2][2].content[1].type,'image');assert.equal(events.filter(x=>x.eventType==='message.user').length,2);assert.ok(events.some(x=>x.type==='queue'&&x.requestId==='cancel'&&x.status==='cancelled'));
});
test('actual Pi queued follow-ups get separate immutable user-turn snapshots',{timeout:20000},async t=>{
 const {root}=fixture(t), {sdk,ai}=await loadPi(), sessionDir=path.join(root,'session');
 fs.writeFileSync(path.join(root,'turn.txt'),'zero\n');
 let releaseFirst,started,count=0;const ready=new Promise(resolve=>{started=resolve;});
 const worker=createWorkerRun({cwd:root,sessionDir,resourceHome:path.join(root,'empty-home'),runId:'queued-snapshots',prompt:'first',model,credential},()=>{},
  {createRun:(c,h)=>createPiRun(c,{...h,load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{
   const result=await sdk.createAgentSession(options);
   result.session.agent.streamFunction=selected=>{
    count++;fs.writeFileSync(path.join(root,'turn.txt'),count+'\n');
    const stream=new ai.AssistantMessageEventStream(),complete=()=>stream.push({type:'done',reason:'stop',message:answer(selected)});
    if(count===1){releaseFirst=complete;started();}else queueMicrotask(complete);
    return stream;
   };return result;
  }}})})});
 const running=worker.run();
 await Promise.race([ready,running.then(()=>{throw Error('Worker ended before the first input');})]);
 await worker.enqueue({requestId:'second',mode:'followUp',prompt:'second',messageId:'queued-second'});
 releaseFirst();await running;assert.equal(count,2);
 const history=new PiHistory(sessionDir,root),users=history.page().messages.filter(message=>message.role==='user');
 assert.equal(users.length,2);
 assert.match((await history.changes({turnId:users[0].piEntryId,path:'turn.txt'})).patch,/-zero\n\+1/);
 assert.match((await history.changes({turnId:users[1].piEntryId,path:'turn.txt'})).patch,/-1\n\+2/);
});

test('actual Pi write and edit tools emit redacted unified patches through worker events',{timeout:20000},async t=>{
 const {root}=fixture(t);const {sdk,ai}=await loadPi();const events=[];let turn=0;const worker=createWorkerRun({cwd:root,sessionDir:path.join(root,'session'),resourceHome:path.join(root,'empty-home'),runId:'tools',prompt:'local fixture',model,credential},item=>events.push(item),{createRun:(c,h)=>createPiRun(c,{...h,load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{const result=await sdk.createAgentSession(options);result.session.agent.streamFunction=selected=>{const stream=new ai.AssistantMessageEventStream();const content=turn===0?[{type:'toolCall',id:'write-test',name:'write',arguments:{path:'made.txt',content:'before\n'}}]:turn===1?[{type:'toolCall',id:'edit-test',name:'edit',arguments:{path:'made.txt',edits:[{oldText:'before',newText:'after '+credential.apiKey}]}}]:[{type:'text',text:'done'}];const reason=turn++<2?'toolUse':'stop';queueMicrotask(()=>stream.push({type:'done',reason,message:answer(selected,content,reason)}));return stream;};return result;}}})})});assert.equal(await worker.run(),undefined);const diffs=events.filter(x=>x.eventType==='tool.completed').map(x=>x.data.diff);assert.equal(diffs.length,2);assert.equal(diffs[1].path,path.join(root,'made.txt'));assert.equal(applyPatch('',diffs[0].patch),'before\n');assert.equal(applyPatch('before\n',diffs[1].patch),'after [redacted]\n');assert.ok(!JSON.stringify(events).includes(credential.apiKey));assert.equal(fs.readFileSync(path.join(root,'made.txt'),'utf8'),'after [redacted]\n');
 const history=new PiHistory(path.join(root,'session'),root),page=history.page();
 const summary=page.messages.at(-1).turnChanges;assert.deepEqual(summary.files,[]);
 const changes=await history.changes({turnId:summary.turnId});assert.equal(summary.fileCount,1,JSON.stringify(changes.files));assert.deepEqual(changes.files.map(file=>file.path),['made.txt']);
 assert.match((await history.changes({turnId:summary.turnId,path:'made.txt'})).patch,/\+after \[redacted\]/);
 assert.ok(events.some(event=>event.type==='history'));

});
