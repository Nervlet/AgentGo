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
const record=()=>({version:4,taskId:'global-test',accountId:'',modelId:'',thinkingLevel:'',receipts:[],snapshot:{sessionId:'global-test',projectId:'',cwd:'',title:'你好 😀',status:'idle',latestSeq:0,activeRunId:null,updatedAt:'2026-09-16T00:00:00Z',messages:[]}});
test('global store handles partial UTF-8 writes and failed writes leave the durable history intact',()=>{
 const h=harness();const value=record();h.store.save(value);assert.equal(h.store.load(value.taskId).snapshot.title,value.snapshot.title);assert.equal(h.handles.size,0);
 h.fail();assert.throws(()=>h.store.save({...value,snapshot:{...value.snapshot,title:'changed'}}),/未保存/);assert.equal(h.store.load(value.taskId).snapshot.title,value.snapshot.title);assert.equal(h.handles.size,0);
});
test('invalid bindings and ambiguous mutation receipts cannot be loaded or overwrite original files',()=>{
 const h=harness();const file='/app/global-agent/global-test.json';
 for(const invalid of [{...record(),version:1},{...record(),version:3},{...record(),snapshot:{...record().snapshot,cwd:'/project'}},{...record(),receipts:[null]},{...record(),receipts:[{id:'same',state:'started'},{id:'same',state:'completed'}]}]){
  const text=JSON.stringify(invalid);h.files.set(file,Buffer.from(text));assert.throws(()=>h.store.load('global-test'),/无法读取|存储版本不匹配/);assert.equal(h.files.get(file).toString(),text);
 }
 assert.throws(()=>h.store.load('../escape'),/标识无效/);
});
