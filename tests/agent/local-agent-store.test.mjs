import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const state=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
function harness(){
 const files=new Map(),handles=new Map();let fd=0,fail=false;
 const io={OpenMode:{CREATE:1,READ_WRITE:2,TRUNC:4},accessSync:p=>files.has(p),mkdirSync(){},statSync:p=>({size:files.get(p).length}),readTextSync:p=>files.get(p).toString(),
 openSync:p=>{files.set(p,Buffer.alloc(0));handles.set(++fd,p);return {fd};},writeSync:(id,value)=>{if(fail)return 0;const p=handles.get(id),part=Buffer.from(value).subarray(0,7);files.set(p,Buffer.concat([files.get(p),part]));return part.length;},
 fsyncSync(){},closeSync:file=>handles.delete(file.fd),renameSync:(from,to)=>{files.set(to,files.get(from));files.delete(from);},unlinkSync:p=>files.delete(p)};
 const {LocalAgentStore}=loadEts('entry/src/main/ets/core/agent/local/LocalAgentStore.ets',{'@kit.CoreFileKit':{fileIo:io},'@kit.ArkTS':{util:{TextEncoder:class{encodeInto(v){return new TextEncoder().encode(v);}}}},'../AgentState':state});
 return {store:new LocalAgentStore({filesDir:'/app'}),files,handles,fail:()=>{fail=true;}};
}
const record=()=>({taskId:'global-test',receipts:[{id:'durable-tool',state:'completed',result:'已执行 😀'}],resume:{originRunId:'local-run',prompt:'继续处理',paused:true},abortPending:false,durableReady:true});
test('global store handles partial UTF-8 writes and failed writes leave stored metadata intact',()=>{
 const h=harness();const value=record();h.store.save(value);assert.deepEqual(JSON.parse(JSON.stringify(h.store.load(value.taskId))),value);assert.equal(h.handles.size,0);
 h.fail();assert.throws(()=>h.store.save({...value,abortPending:true}),/未保存/);assert.equal(h.store.load(value.taskId).abortPending,false);assert.equal(h.handles.size,0);
});
test('invalid bindings and ambiguous mutation receipts cannot be loaded or overwrite original files',()=>{
 const h=harness();const file='/app/global-agent/global-test.json';
 for(const invalid of [null,{...record(),taskId:'global-other'},{...record(),durableReady:'yes'},{...record(),resume:{originRunId:'local-run'}},{...record(),receipts:[null]},{...record(),receipts:[{id:'same',state:'started'},{id:'same',state:'completed'}]}]){
  const text=JSON.stringify(invalid);h.files.set(file,Buffer.from(text));assert.throws(()=>h.store.load('global-test'),/无法读取/);assert.equal(h.files.get(file).toString(),text);
 }
 assert.throws(()=>h.store.load('../escape'),/标识无效/);
});
test('long runs can reopen more than 100 native receipts without dropping unfinished operations',()=>{
 const h=harness(),value=record();value.receipts=Array.from({length:150},(_,index)=>({id:'durable-'+index,state:index%2?'completed':'started',result:index%2?'done':undefined}));
 h.store.save(value);assert.deepEqual(JSON.parse(JSON.stringify(h.store.load(value.taskId))),JSON.parse(JSON.stringify(value)));
});
