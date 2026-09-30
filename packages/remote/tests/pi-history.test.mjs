import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventEmitter} from 'node:events';
import {EventStore} from '../src/event-store.mjs';
import {RunService} from '../src/run-service.mjs';
import {PiHistory,HISTORY_PAGE_BYTES} from '../src/pi-history.mjs';
import {nativeHistory} from './native-history-fixture.mjs';

function fixture(t){const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-native-history-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const cwd=fs.realpathSync(root),store=new EventStore(root);store.ensure({sessionId:'long',cwd,projectId:'project'});return {root,cwd,store,native:nativeHistory(store.directory('long'),cwd)};}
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
 const state=JSON.parse(fs.readFileSync(path.join(store.directory('long'),'state.json'),'utf8'));
 assert.equal(state.snapshot.messages,undefined);assert.ok(fs.statSync(path.join(store.directory('long'),'state.json')).size<2000);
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
 const pending=path.join(store.directory('long'),'state.json.pending');fs.mkdirSync(pending);
 assert.throws(()=>store.begin('long','retryable','Work',{provider:'deepseek',modelId:'deepseek-flash'}));
 assert.equal(store.record('long').requests.has('retryable'),false);
 assert.deepEqual(store.snapshot('long'),before);assert.equal(new EventStore(root).snapshot('long').activeRunId,null);
 fs.rmdirSync(pending);const run=store.begin('long','retryable','Work',{provider:'deepseek',modelId:'deepseek-flash'});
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
 let received='',offset=0,result;do{result=store.detail('long',{detailRef:id+':1',offset});received+=result.text;offset=result.nextOffset;}while(result.hasMore);
 assert.equal(result.mimeType,'image/png');assert.equal(received,data);
});
