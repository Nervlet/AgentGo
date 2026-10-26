import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventEmitter} from 'node:events';
import {EventStore} from '../src/event-store.mjs';
import { DatabaseSync } from 'node:sqlite';
import { controlFile, readControl } from './helpers/control.mjs';
import {RunService} from '../src/run-service.mjs';
import {PiHistory,HISTORY_PAGE_BYTES} from '../src/pi-history.mjs';
import {nativeHistory} from './native-history-fixture.mjs';

function fixture(t){const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-native-history-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const cwd=fs.realpathSync(root),store=new EventStore(root);store.ensure({sessionId:'long',cwd,projectId:'project'});return {root,cwd,store,native:nativeHistory(store.directory('long'),cwd)};}

test('tool image references survive reopening, with cached previews and paged original bytes',async t=>{
 const {root,store,native}=fixture(t),data=Buffer.alloc(700000,9).toString('base64');
 native.user('Show the screenshot');
 const owner=native.assistant([{type:'toolCall',id:'screen',name:'codemode',arguments:{code:'image(result.content[0])'}}]);
 const result=native.append('message',{message:{role:'toolResult',toolCallId:'screen',toolName:'codemode',isError:false,
  content:[{type:'text',text:'Screenshot'},{type:'image',mimeType:'image/png',data},{type:'image',mimeType:'text/html',data:'bad'}]}});
 native.assistant([{type:'text',text:'Scan this code'}]);
 const before=fs.readFileSync(native.file),snapshot=new EventStore(root).snapshot('long');
 const content=snapshot.messages.find(message=>message.piEntryId===owner).content;
 assert.equal(content[0].status,'completed');
 assert.deepEqual(content[1],{type:'image',mimeType:'image/png',detailRef:result+':1',toolCallId:'screen'});
 assert.equal(content.length,2);assert.ok(JSON.stringify(snapshot).length<4000);
 let calls=0;store.record('long').history.resizeImage=async(bytes)=>{calls++;assert.equal(bytes.length,700000);return {mimeType:'image/png',data:'cGlj'};};
 const request={detailRef:result+':1',field:'thumbnail'};
 assert.equal((await store.detail('long',request)).text,'cGlj');assert.equal((await store.detail('long',request)).text,'cGlj');assert.equal(calls,1);
 let original='',offset=0;
 do{const page=store.detail('long',{detailRef:result+':1',offset,limit:32000});original+=page.text;offset=page.nextOffset;if(!page.hasMore)break;}while(true);
 assert.equal(original,data);assert.deepEqual(fs.readFileSync(native.file),before);
});

test('thumbnail requests are bounded, cached and leave the full native image untouched',async t=>{
 const {store,native}=fixture(t);const original=Buffer.from('original-image').toString('base64');
 const id=native.append('message',{message:{role:'user',content:[{type:'text',text:'看看图片'}, {type:'image',mimeType:'image/png',data:original}]}});
 const before=fs.readFileSync(native.file);const history=store.record('long').history;let calls=0;
 history.resizeImage=async(bytes,mime)=>{calls++;assert.equal(bytes.toString(),'original-image');assert.equal(mime,'image/png');return {mimeType:'image/jpeg',data:'cHJldmlldw=='};};
 const request={detailRef:id+':1',field:'thumbnail'};
 const [first,second]=await Promise.all([store.detail('long',request),store.detail('long',request)]);
 assert.deepEqual(first,second);assert.equal(calls,1);assert.equal(first.text,'cHJldmlldw==');assert.equal(first.hasMore,false);
 assert.equal(first.nextOffset,first.text.length);assert.equal(first.mimeType,'image/jpeg');
 assert.equal(store.detail('long',{detailRef:id+':1'}).text,original);assert.deepEqual(fs.readFileSync(native.file),before);
 await assert.rejects(store.detail('long',{detailRef:id+':0',field:'thumbnail'}),{code:'INVALID_ARGUMENT'});
 assert.throws(()=>store.detail('long',{...request,offset:1}),{code:'INVALID_CURSOR'});
});

test('failed thumbnails can be retried and an oversized encoder result is never sent to the client',async t=>{
 const {store,native}=fixture(t);const id=native.append('message',{message:{role:'user',content:[{type:'image',mimeType:'image/png',data:'cGlj'}]}});
 const history=store.record('long').history,request={detailRef:id+':0',field:'thumbnail'};
 history.resizeImage=async()=>({mimeType:'image/png',data:'x'.repeat(24*1024+1)});
 await assert.rejects(store.detail('long',request),{code:'IMAGE_PREVIEW_FAILED'});
 history.resizeImage=async()=>({mimeType:'image/png',data:'cGlj'});
 assert.equal((await store.detail('long',request)).text,'cGlj');
});

test('the complete directory is byte-bounded, text-only and independent of the loaded body window',t=>{
 const {store,native}=fixture(t),ids=[];
 const intro=native.assistant([{type:'text',text:'会话开始'}]);
 for(let i=0;i<260;i++){
  ids.push(native.user('问题 '+i+' '+ '你'.repeat(4000)));
  native.assistant([{type:'thinking',thinking:'PRIVATE_THINKING'},
   {type:'text',text:'回答 '+i+' '+ '好'.repeat(4000)},
   {type:'toolCall',id:'tool-'+i,name:'bash',arguments:{command:'PRIVATE_INPUT'}}]);
  native.result('tool-'+i,'PRIVATE_OUTPUT');
 }
 const before=fs.readFileSync(native.file),body=store.page('long',{});
 assert.ok(body.history.before);assert.equal(body.history.total,521);
 let page=store.navigation('long',{}),anchors=[];const revision=page.revision;
 assert.equal(page.total,261);assert.ok(page.anchors.length<page.total,'byte budget must limit a directory page too');
 // Subsequent directory pages consume cached excerpts, never re-project message bodies.
 store.record('long').history.read=()=>{throw Error('directory must not read full bodies');};
 while(true){
  assert.ok(Buffer.byteLength(JSON.stringify(page))<HISTORY_PAGE_BYTES+1024);
  anchors.push(...page.anchors);if(!page.hasMore)break;
  page=store.navigation('long',{offset:page.nextOffset,revision});
 }
 assert.deepEqual(anchors.map(anchor=>anchor.piEntryId),[intro,...ids]);
 assert.deepEqual(anchors.map(anchor=>anchor.messageIndex),[0,...ids.map((_,i)=>1+2*i)]);
 assert.match(anchors[1].preview,/回答 0/);assert.ok(anchors.every(anchor=>anchor.text.length<=512&&anchor.preview.length<=512));
 assert.equal(JSON.stringify(anchors).includes('PRIVATE_'),false);
 assert.deepEqual(fs.readFileSync(native.file),before);
});

test('directory revisions reject appends and shorter branch switches instead of mixing pages',t=>{
 const {store,native}=fixture(t),first=native.user('first');
 for(let i=0;i<10;i++){native.user('question '+i);native.assistant([{type:'text',text:'answer'}]);}
 const original=store.navigation('long',{limit:2});native.user('appended');
 assert.throws(()=>store.navigation('long',{offset:original.nextOffset,revision:original.revision}),{code:'HISTORY_CHANGED'});
 const appended=store.navigation('long',{});
 native.append('message',{parentId:first,message:{role:'assistant',content:[{type:'text',text:'short branch'}],stopReason:'stop'}});
 assert.throws(()=>store.navigation('long',{offset:appended.nextOffset,revision:appended.revision}),{code:'HISTORY_CHANGED'});
 const branch=store.navigation('long',{});assert.equal(branch.total,1);assert.equal(branch.anchors[0].preview,'short branch');
});

test('around jumps include their exact target and return a contiguous body window with both cursors',t=>{
 const {store,native}=fixture(t),ids=[];
 for(let i=0;i<100;i++){ids.push(native.user('question '+i));ids.push(native.assistant([{type:'text',text:'answer '+i}]));}
 const before=fs.readFileSync(native.file),target=ids[60];
 const page=store.page('long',{around:target,limit:8}),positions=page.messages.map(message=>ids.indexOf(message.piEntryId));
 assert.ok(page.messages.some(message=>message.piEntryId===target));assert.equal(page.messages.length,8);
 assert.deepEqual(positions,Array.from({length:8},(_,index)=>positions[0]+index));assert.ok(page.history.before&&page.history.after);
 assert.equal(store.page('long',{around:ids[0],limit:4}).history.before,undefined);
 assert.equal(store.page('long',{around:ids.at(-1),limit:4}).history.after,undefined);
 assert.throws(()=>store.page('long',{around:target,before:target}),{code:'INVALID_CURSOR'});
 assert.throws(()=>store.page('long',{around:'missing'}),{code:'INVALID_CURSOR'});
 assert.deepEqual(fs.readFileSync(native.file),before);
 const huge=native.assistant(Array.from({length:1100},()=>({type:'text',text:'x'.repeat(1000)})));
 const big=store.page('long',{around:huge});assert.equal(big.messages.at(-1).piEntryId,huge);
 assert.ok(big.messages.at(-1).content[0].detailRef);assert.ok(Buffer.byteLength(JSON.stringify(big))<HISTORY_PAGE_BYTES+1024);
});

test('pages that reach the native tail retain the entire live reply prefix; older pages exclude it',t=>{
 const {store,native}=fixture(t);let last;
 for(let i=0;i<50;i++){native.user('old '+i);last=native.assistant([{type:'text',text:'old answer '+i}]);}
 const run=store.begin('long','live','Current question',{provider:'deepseek',modelId:'deepseek-flash'});
 native.append('custom',{customType:'agentgo.run',data:{runId:run}});const user=native.user('Current question');
 store.append('long',run,'message.context',{messageId:'user-'+run,piEntryId:user});
 store.append('long',run,'message.delta',{messageId:'live-answer',delta:'Already streamed prefix',contentIndex:0,contentType:'text'});
 for(const cursor of [{around:user},{after:last}]){
  const page=store.page('long',cursor);assert.equal(page.history.after,undefined);
  assert.equal(page.messages.at(-1).id,'live-answer');assert.equal(page.messages.at(-1).text,'Already streamed prefix');
  assert.equal(page.messages.filter(message=>message.piEntryId===user).length,1);
 }
 const older=store.page('long',{before:user});assert.ok(older.history.after);
 assert.equal(older.messages.some(message=>message.id==='live-answer'),false);
});
test('multi-megabyte native history pages in both directions without copying transcript data into app state',t=>{
 const {root,store,native}=fixture(t);const ids=[];
 for(let i=0;i<180;i++){ids.push(native.user('Question '+i));ids.push(native.assistant([{type:'text',text:'Answer '+i+' '+ 'x'.repeat(18000)},{type:'toolCall',id:'tool-'+i,name:'bash',arguments:{command:'echo '+i}}]));native.result('tool-'+i,'result '+i+' '+ 'z'.repeat(10000));}
 assert.ok(fs.statSync(native.file).size>4*1024*1024);
 let page=store.page('long',{}),read=page.messages.map(message=>message.piEntryId);const latest=page;
 while(page.history.before){assert.ok(Buffer.byteLength(JSON.stringify(page))<HISTORY_PAGE_BYTES+1024);page=store.page('long',{before:page.history.before});read=page.messages.map(message=>message.piEntryId).concat(read);}
 assert.deepEqual(read,ids);assert.equal(page.history.after,page.messages.at(-1).piEntryId);
 let forward=page.messages.map(message=>message.piEntryId);
 while(page.history.after){page=store.page('long',{after:page.history.after});forward.push(...page.messages.map(message=>message.piEntryId));}
 assert.deepEqual(forward,ids);assert.equal(latest.messages.at(-1).piEntryId,ids.at(-1));
 const restored=new EventStore(root);assert.deepEqual(restored.snapshot('long').messages,store.snapshot('long').messages);
 const state=JSON.parse(readControl(root).sessions[0].snapshot);
 assert.equal(state.messages,undefined);
 assert.equal(fs.existsSync(path.join(store.directory('long'),'events.jsonl')),false);
});
test('detail paging reads exact original input and output; reused tool IDs remain attached to their own assistant entry',t=>{
 const {store,native}=fixture(t);native.user('Start');
 const first=native.assistant([{type:'toolCall',id:'call_0',name:'bash',arguments:{command:'x'.repeat(40000)}}]);native.result('call_0','first '+ 'a'.repeat(45000));
 native.append('custom',{customType:'agentgo.run',data:{runId:'second'}});native.user('Again');
 const second=native.assistant([{type:'toolCall',id:'call_0',name:'bash',arguments:{command:'second'}}]);native.result('call_0','second output');
 const page=store.page('long',{}),tool=page.messages.find(message=>message.piEntryId===first).content[0];
 assert.equal(tool.output,undefined);let output='',offset=0,result;
 do{result=store.detail('long',{detailRef:tool.detailRef,offset});output+=result.text;offset=result.nextOffset;}while(result.hasMore);
 assert.equal(output,'first '+ 'a'.repeat(45000));assert.equal(store.detail('long',{detailRef:second+':0'}).text,'second output');
 assert.equal(store.detail('long',{detailRef:first+':0',field:'input'}).hasMore,true);
 assert.throws(()=>store.page('long',{before:'missing'}),{code:'INVALID_CURSOR'});
 assert.throws(()=>store.detail('long',{detailRef:first+':999'}),{code:'INVALID_ARGUMENT'});
});
test('partial native writes never corrupt the next page and loading never modifies the source',t=>{
 const {cwd,native}=fixture(t);native.user('one');const reader=new PiHistory(path.dirname(path.dirname(native.file)),cwd);reader.page();
 const line=JSON.stringify({id:'partial',parentId:'entry-2',type:'message',timestamp:new Date().toISOString(),message:{role:'assistant',content:[{type:'text',text:'你好'}],stopReason:'stop'}})+'\n';
 const bytes=Buffer.from(line),split=bytes.indexOf(Buffer.from('你'))+1;fs.appendFileSync(native.file,bytes.subarray(0,split));const before=fs.readFileSync(native.file);
 assert.equal(reader.page().messages.length,1);assert.deepEqual(fs.readFileSync(native.file),before);
 fs.appendFileSync(native.file,bytes.subarray(split));assert.equal(reader.page().messages.at(-1).text,'你好');
});
test('a long native conversation can continue, restart, delegate output and fork without the former display limit',async t=>{
 const {root,cwd,store,native}=fixture(t);
 for(let i=0;i<160;i++){native.user('q'+i);native.assistant([{type:'text',text:'x'.repeat(20000)}]);}
 class Child extends EventEmitter{send(){}kill(){this.emit('exit',0);}}const child=new Child();
 const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>child});
 const params={sessionId:'long',requestId:'new-request',prompt:'Continue',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'private-test-key'}};
 const accepted=runs.start(params);native.append('custom',{customType:'agentgo.run',data:{runId:accepted.runId}});const user=native.user('Continue');
 store.append('long',accepted.runId,'message.context',{messageId:'user-'+accepted.runId,piEntryId:user});
 const answer=native.assistant([{type:'text',text:'Continued successfully'}]);
 store.append('long',accepted.runId,'message.completed',{messageId:'live-answer',text:'Continued successfully',content:[{type:'text',text:'Continued successfully'}],status:'completed'});
 store.append('long',accepted.runId,'message.context',{messageId:'live-answer',piEntryId:answer});child.emit('message',{type:'end'});child.emit('exit',0);
 assert.equal(store.snapshot('long').status,'idle');assert.equal(store.snapshot('long').messages.at(-1).text,'Continued successfully');
 const restored=new EventStore(root),restarted=new RunService(restored,{sdkReady:()=>true});
 assert.equal(restarted.start(params).duplicate,true);assert.equal(restarted.read({sessionId:'long',requestId:'new-request'}).delegatedRun.output,'Continued successfully');
 const before=fs.readFileSync(native.file);const fork=await restarted.forkSessionAt({sourceSessionId:'long',targetSessionId:'fork',messageId:'pi-'+user});
 assert.equal(fork.draft,'Continue');assert.ok(fork.snapshot.history.before);assert.equal(fork.snapshot.history.total,320);
 assert.deepEqual(fs.readFileSync(native.file),before);assert.equal(fork.snapshot.messages.some(message=>message.text==='Continue'),false);
 assert.equal(fs.realpathSync(cwd),cwd);
});

test('failed control save never accepts a run in memory and permits a safe retry',t=>{
 const {root,store}=fixture(t),before=store.snapshot('long');
 const db=new DatabaseSync(controlFile(root));
 db.exec("CREATE TRIGGER fail_request BEFORE INSERT ON requests BEGIN SELECT RAISE(ABORT,'forced'); END");
 assert.throws(()=>store.begin('long','retryable','Work',{provider:'deepseek',modelId:'deepseek-flash'}));
 assert.equal(store.record('long').requests.has('retryable'),false);
 assert.deepEqual(store.snapshot('long'),before);assert.equal(new EventStore(root).snapshot('long').activeRunId,null);
 db.exec('DROP TRIGGER fail_request');db.close();
 const run=store.begin('long','retryable','Work',{provider:'deepseek',modelId:'deepseek-flash'});
 assert.equal(new EventStore(root).record('long').requests.get('retryable').runId,run);
});

test('crash after Pi commits a user message but before control save does not duplicate the pending prompt',t=>{
 const {root,store,native}=fixture(t);const run=store.begin('long','req','Only once',{provider:'deepseek',modelId:'deepseek-flash'});
 native.append('custom',{customType:'agentgo.run',data:{runId:run}});native.user('Only once');
 const restored=new EventStore(root);assert.deepEqual(restored.snapshot('long').messages.map(message=>message.text),['Only once']);
 restored.recoverInterrupted();assert.deepEqual(new EventStore(root).snapshot('long').messages.map(message=>message.text),['Only once']);
});

test('native image and oversized text details preserve their content without embedding payloads in history pages',t=>{
 const {store,native}=fixture(t),data='eA=='.repeat(12000),text='long '.repeat(30000);
 const id=native.append('message',{message:{role:'user',content:[{type:'text',text},{type:'image',mimeType:'image/png',data}]}});
 const message=store.page('long',{}).messages[0];assert.equal(message.content[0].detailRef,id+':0');assert.equal(message.content[1].data,undefined);
 assert.equal(message.content[1].type,'image');assert.equal(message.content[1].mimeType,'image/png');assert.ok(!message.text.includes('[图片]'));
 let received='',offset=0,result;do{result=store.detail('long',{detailRef:id+':1',offset});received+=result.text;offset=result.nextOffset;}while(result.hasMore);
 assert.equal(result.mimeType,'image/png');assert.equal(received,data);
});
