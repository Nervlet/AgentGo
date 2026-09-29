import test from 'node:test';
import {messageEventData} from '../../../tests/helpers/agent-fixtures.mjs';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventStore} from '../src/event-store.mjs';
import {createWorkerRun} from '../src/worker-runtime.mjs';
import {RemoteError} from '../src/errors.mjs';

const model={provider:'deepseek',modelId:'deepseek-flash'};
const secret='test-secret-123';
function fixture(t) {
  const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-content-'));
  t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
  const cwd=path.join(root,'project');fs.mkdirSync(cwd);
  const store=new EventStore(root);store.ensure({sessionId:'s1',cwd});
  const runId=store.begin('s1','request-1','Inspect the project',model);
  return {root,store,runId,append:(type,data)=>store.append('s1',runId,type,messageEventData(type,data))};
}
function mockWorker(runId,send,prompt,abort=async()=>{}) {
  return createWorkerRun({runId,credential:{apiKey:secret}},send,{
    createRun:async(_,hooks)=>({prompt:()=>prompt(hooks.onEvent),abort,dispose(){}})
  });
}

test('Pi thinking, text, images and tools retain order through streaming, completion and journal replay',async t=>{
  const {root,store,runId,append}=fixture(t),events=[];
  const worker=mockWorker(runId,event=>{events.push(event);append(event.eventType,event.data);},async emit=>{
    emit({type:'message_start',message:{role:'assistant'}});
    emit({type:'message_update',assistantMessageEvent:{type:'thinking_delta',contentIndex:0,delta:'Plan: test-'}});
    emit({type:'message_update',assistantMessageEvent:{type:'thinking_delta',contentIndex:0,delta:'secret-123 safely'}});
    emit({type:'message_update',assistantMessageEvent:{type:'thinking_end',contentIndex:0}});
    let message=store.snapshot('s1').messages.at(-1);
    assert.equal(message.status,'streaming');assert.equal(message.text,'');
    assert.deepEqual(message.content,[{type:'thinking',text:'Plan: [redacted] safely'}]);
    emit({type:'message_update',assistantMessageEvent:{type:'text_delta',contentIndex:1,delta:'Reading files'}});
    emit({type:'message_update',assistantMessageEvent:{type:'text_end',contentIndex:1}});
    message=store.snapshot('s1').messages.at(-1);
    assert.equal(message.text,'Reading files');
    emit({type:'message_end',message:{role:'assistant',stopReason:'toolUse',content:[
      {type:'thinking',thinking:'Plan: test-secret-123 safely',thinkingSignature:'provider-private'},
      {type:'text',text:'Reading files',textSignature:'provider-private'},
      {type:'toolCall',id:'tool1',name:'bash',arguments:{command:'pwd'}},
      {type:'image',mimeType:'image/png',data:'cG5n'}
    ]}});
    emit({type:'tool_execution_start',toolCallId:'tool1',toolName:'bash',args:{command:'pwd'}});
    emit({type:'tool_execution_update',toolCallId:'tool1',partialResult:{content:[{type:'text',text:'old preview'}]}});
    emit({type:'tool_execution_update',toolCallId:'tool1',partialResult:{content:[{type:'text',text:'new preview'}]}});
    assert.equal(store.snapshot('s1').messages.at(-1).content[2].output,'new preview');
    emit({type:'tool_execution_end',toolCallId:'tool1',toolName:'bash',isError:false,result:{content:[{type:'text',text:'/project'}]}});
  });
  assert.equal(await worker.run(),undefined);append('run.completed',{});
  const snapshot=store.snapshot('s1'),message=snapshot.messages[1];
  assert.equal(snapshot.messages.length,2);
  assert.deepEqual(message.content.map(block=>block.type),['thinking','text','toolCall','image']);
  assert.equal(message.text,'Reading files');assert.equal(message.status,'completed');
  assert.deepEqual(message.content[2],{type:'toolCall',toolCallId:'tool1',toolName:'bash',input:'{"command":"pwd"}',status:'completed',output:'/project'});
  assert.deepEqual(new EventStore(root).snapshot('s1'),snapshot);
  const deltas=events.filter(event=>event.eventType==='message.delta');
  assert.equal(deltas.filter(event=>event.data.contentType==='thinking').map(event=>event.data.delta).join(''),'Plan: [redacted] safely');
  const journal=fs.readFileSync(path.join(store.directory('s1'),'events.jsonl'),'utf8');
  assert.ok(!journal.includes(secret));assert.ok(!journal.includes('provider-private'));
});

test('tool events preceding their assistant envelope are durable display blocks and are adopted without losing execution state',t=>{
  const {root,store,runId,append}=fixture(t);
  append('tool.started',{toolCallId:'tc1',toolName:'read',input:{path:'README.md'}});
  append('tool.completed',{toolCallId:'tc1',toolName:'read',isError:true,text:'permission denied'});
  append('tool.started',{toolCallId:'tc1',toolName:'read',input:{path:'README.md'}});
  const fallback=store.snapshot('s1').messages[1];
  assert.equal(fallback.id,'tool-'+runId+'-tc1');assert.equal(fallback.runId,runId);assert.ok(fallback.createdAt);
  assert.deepEqual(new EventStore(root).snapshot('s1'),store.snapshot('s1'));
  append('message.completed',{messageId:'assistant-1',text:'',content:[{type:'toolCall',toolCallId:'tc1',toolName:'read'}]});
  let messages=store.snapshot('s1').messages;
  assert.equal(messages.length,2);assert.equal(messages[1].id,'assistant-1');
  assert.equal(messages[1].content[0].status,'failed');assert.equal(messages[1].content[0].output,'permission denied');
  assert.equal(messages[1].content[0].input,'{"path":"README.md"}');
  append('message.completed',{messageId:'assistant-1',text:'',content:[{type:'toolCall',toolCallId:'tc1',toolName:'read',input:'{"path":"README.md"}'}]});
  append('run.completed',{});
  messages=store.snapshot('s1').messages;
  assert.equal(messages[1].content[0].status,'failed');
  assert.deepEqual(new EventStore(root).snapshot('s1'),store.snapshot('s1'));
});

test('empty assistant envelopes are absent in live and historical snapshots',t=>{
  const {root,store,append}=fixture(t);
  append('message.completed',{messageId:'intro',text:'I will inspect the project.'});
  for (let index=0;index<26;index++) append('message.completed',{messageId:'empty-'+index,text:'',content:index%2 ? [] : [{type:'thinking',text:''}]});
  append('message.delta',{messageId:'whitespace',delta:'   '});
  append('message.completed',{messageId:'whitespace',text:' '});
  append('message.completed',{messageId:'answer',text:'The project uses ArkTS.'});
  append('run.completed',{});
  assert.deepEqual(store.snapshot('s1').messages.map(message=>message.id),['user-'+store.snapshot('s1').messages[0].runId,'intro','answer']);
  assert.deepEqual(new EventStore(root).snapshot('s1'),store.snapshot('s1'));
});

for (const [eventType,messageStatus,toolStatus] of [
  ['run.completed','completed','interrupted'],['run.failed','failed','failed'],
  ['run.stopped','interrupted','interrupted'],['run.interrupted','interrupted','interrupted']
]) test(eventType+' settles partial messages and unfinished tools without claiming success',t=>{
  const {root,store,runId,append}=fixture(t);
  append('message.delta',{messageId:'partial',delta:'Still working',contentIndex:0,contentType:'thinking'});
  append('tool.started',{toolCallId:'pending',toolName:'bash',input:{command:'sleep 1'}});
  append('tool.completed',{toolCallId:'done',toolName:'read',isError:false,text:'complete'});
  append(eventType,eventType==='run.failed' ? {code:'AGENT_ERROR',message:'network failed'} : {});
  const messages=store.snapshot('s1').messages;
  assert.equal(messages.find(message=>message.id==='partial').status,messageStatus);
  assert.equal(messages.find(message=>message.id==='tool-'+runId+'-pending').content[0].status,toolStatus);
  assert.equal(messages.find(message=>message.id==='tool-'+runId+'-done').content[0].status,'completed');
  assert.deepEqual(new EventStore(root).snapshot('s1'),store.snapshot('s1'));
});

test('SDK model errors and aborts retain partial content and explicit message states',async t=>{
  const {store,runId,append}=fixture(t);
  const worker=mockWorker(runId,event=>append(event.eventType,event.data),async emit=>{
    emit({type:'message_start',message:{role:'assistant'}});
    emit({type:'message_end',message:{role:'assistant',stopReason:'error',errorMessage:'Rejected test-secret-123',content:[]}});
  });
  assert.deepEqual(await worker.run(),{code:'AGENT_ERROR',message:'Rejected [redacted]'});
  assert.equal(store.snapshot('s1').messages[1].status,'failed');
  assert.equal(store.snapshot('s1').messages[1].error,'Rejected [redacted]');
  let finish;const abortedEvents=[];
  const aborted=mockWorker('aborted',event=>abortedEvents.push(event),async emit=>{
    emit({type:'message_update',assistantMessageEvent:{type:'thinking_delta',contentIndex:0,delta:'partial thought'}});
    await new Promise(resolve=>finish=()=>{emit({type:'message_end',message:{role:'assistant',stopReason:'aborted',content:[{type:'thinking',thinking:'partial thought'}]}});resolve();});
  },async()=>finish());
  const promise=aborted.run();await new Promise(resolve=>setImmediate(resolve));await aborted.stop();
  assert.equal(await promise,undefined);
  assert.equal(abortedEvents.at(-1).data.status,'interrupted');
  assert.deepEqual(abortedEvents.at(-1).data.content,[{type:'thinking',text:'partial thought'}]);
});

test('worker exceptions flush secret-safe partial streams and return sanitized errors',async()=>{
  const events=[];
  const worker=mockWorker('failed',event=>events.push(event),async emit=>{
    emit({type:'message_update',assistantMessageEvent:{type:'thinking_delta',contentIndex:0,delta:'checking test-'}});
    emit({type:'message_update',assistantMessageEvent:{type:'thinking_delta',contentIndex:0,delta:'secret-123'}});
    throw new RemoteError('NETWORK_ERROR','Rejected test-secret-123');
  });
  assert.deepEqual(await worker.run(),{code:'NETWORK_ERROR',message:'Rejected [redacted]'});
  assert.equal(events.filter(event=>event.eventType==='message.delta').map(event=>event.data.delta).join(''),'checking [redacted]');
  assert.ok(!JSON.stringify(events).includes(secret));
});

test('tool previews redact before clipping and large arguments stay bounded',async()=>{
  const events=[];
  const worker=mockWorker('preview',event=>events.push(event),async emit=>{
    emit({type:'tool_execution_start',toolCallId:'tc',toolName:'bash',args:{command:'x'.repeat(7990)+secret+'z'.repeat(100)}});
    emit({type:'tool_execution_update',toolCallId:'tc',partialResult:{content:[{type:'text',text:'prefix '+secret+'x'.repeat(7995)}]}});
    emit({type:'tool_execution_end',toolCallId:'tc',toolName:'bash',isError:false,result:{content:[{type:'text',text:'prefix '+secret+'x'.repeat(15995)}]}});
  });
  await worker.run();
  assert.ok(events[0].data.input.length<=8002);
  assert.equal(events[1].data.text.length,8000);assert.equal(events[2].data.text.length,16000);
  assert.ok(!JSON.stringify(events).includes(secret));
  assert.ok(!events[1].data.text.includes('ret-123'));assert.ok(!events[2].data.text.includes('ret-123'));
});

test('tool mutations obey snapshot size limits before they reach the journal',t=>{
  const {root,store,append}=fixture(t);
  append('message.completed',{messageId:'long',text:'x'.repeat(1024*1024-6000)});
  append('tool.started',{toolCallId:'tc',toolName:'bash',input:{}});
  const before=store.snapshot('s1'),journal=fs.readFileSync(path.join(store.directory('s1'),'events.jsonl'));
  assert.throws(()=>append('tool.completed',{toolCallId:'tc',toolName:'bash',text:'x'.repeat(16000),isError:false}),{code:'STATE_LIMIT'});
  assert.deepEqual(store.snapshot('s1'),before);
  assert.deepEqual(fs.readFileSync(path.join(store.directory('s1'),'events.jsonl')),journal);
  assert.deepEqual(new EventStore(root).snapshot('s1'),before);
  append('run.failed',{code:'STATE_LIMIT',message:'Session limit reached'});
  assert.equal(store.snapshot('s1').status,'failed');
});

test('oversized events and sparse content indexes fail without mutating session state',t=>{
  const {store,append}=fixture(t),before=store.snapshot('s1');
  assert.throws(()=>append('message.delta',{messageId:'large',delta:'x'.repeat(2*1024*1024)}),{code:'STATE_LIMIT'});
  assert.throws(()=>append('message.delta',{messageId:'sparse',delta:'x',contentIndex:1024,contentType:'thinking'}),{code:'INVALID_EVENT'});
  assert.throws(()=>append('message.completed',{messageId:'blocks',text:'',content:Array.from({length:1025},()=>({type:'text',text:'x'}))}),{code:'STATE_LIMIT'});
  assert.deepEqual(store.snapshot('s1'),before);
});

test('reused SDK tool IDs in a later run keep unique message identities across reload',t=>{
  const {root,store,runId,append}=fixture(t);
  append('tool.completed',{toolCallId:'call_0',toolName:'read',text:'first result',isError:false});
  append('run.completed',{});
  const secondRun=store.begin('s1','request-2','Inspect again',model);
  store.append('s1',secondRun,'tool.completed',{toolCallId:'call_0',toolName:'read',text:'second result',isError:false});
  store.append('s1',secondRun,'run.completed',{});
  const messages=store.snapshot('s1').messages;
  assert.equal(new Set(messages.map(message=>message.id)).size,messages.length);
  assert.equal(messages.find(message=>message.id==='tool-'+runId+'-call_0').content[0].output,'first result');
  assert.equal(messages.find(message=>message.id==='tool-'+secondRun+'-call_0').content[0].output,'second result');
  assert.deepEqual(new EventStore(root).snapshot('s1'),store.snapshot('s1'));
});

test('obsolete journals are rejected without migration, truncation or rewritten history',t=>{
  const {root,store}=fixture(t),file=path.join(store.directory('s1'),'events.jsonl');
  const events=fs.readFileSync(file,'utf8').trim().split('\n').map(JSON.parse);
  delete events[0].data.format;
  fs.writeFileSync(file,events.map(JSON.stringify).join('\n')+'\n{partial');
  const before=fs.readFileSync(file);
  assert.throws(()=>new EventStore(root),{code:'STATE_VERSION'});
  assert.deepEqual(fs.readFileSync(file),before);
});

test('plain-text message events are rejected before changing state or journal',t=>{
  const {store,runId}=fixture(t),before=store.snapshot('s1');
  const file=path.join(store.directory('s1'),'events.jsonl'),journal=fs.readFileSync(file);
  for(const [type,data] of [['message.delta',{messageId:'old',delta:'old'}],['message.completed',{messageId:'old',text:'old'}]])
    assert.throws(()=>store.append('s1',runId,type,data),{code:'INVALID_EVENT'});
  assert.deepEqual(store.snapshot('s1'),before);
  assert.deepEqual(fs.readFileSync(file),journal);
});
