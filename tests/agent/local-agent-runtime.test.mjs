import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const state=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain=v=>JSON.parse(JSON.stringify(v));const tick=()=>new Promise(r=>setTimeout(r,0));
function harness(initial=new Map()) {
  const records=new Map(initial),commands=[],views=[],http=[];
  const account={id:'a',provider:'deepseek',baseUrl:'https://api.deepseek.com',credentialId:'hidden',updatedAt:1};
  let failSave=false;
  class Store {load(id){return records.has(id)?plain(records.get(id)):undefined;}save(value){if(failSave)throw Error('disk full');records.set(value.taskId,plain(value));}remove(id){records.delete(id);}}
  const module=loadEts('entry/src/main/ets/core/agent/local/LocalAgentRuntime.ets',{
    '@kit.ArkTS':{util:{generateRandomUUID:randomUUID}},'../../workspace/WorkbenchModels':model,'../AgentAccount':agentAccountModel,
    '../AgentAccountRuntime':{AgentAccountRuntime:{store:()=>({list:async()=>[account],readKeyForConnection:async()=> 'secret-never-in-packet'})}},
    '../AgentState':state,'./LocalAgentStore':{LocalAgentStore:Store},'./LocalModelPolicy':{supportsLocalProvider:()=>true},
    './LocalAgentHttp':{LocalAgentHttp:class {cancelRun(){}cancel(){}async request(packet,_account,key){http.push({packet,key});}}}
  },{setTimeout:(fn,ms)=>{const t=setTimeout(fn,ms);t.unref();return t;},clearTimeout});
  module.LocalAgentRuntime.configure({});const runtime=module.LocalAgentRuntime.manager();runtime.attach(async command=>commands.push(plain(command)),()=>{});runtime.subscribe(view=>views.push(plain(view)));
  const task=model.newGlobalTask();runtime.open(task);runtime.receive(JSON.stringify({kind:'ready'}));
  return {runtime,task,records,commands,views,http,account,failSave:()=>{failSave=true;},async start(){task.draft='查询项目';await runtime.send(task);return commands.find(c=>c.kind==='start');}};
}
test('global runtime starts with no SSH and never puts credentials in its JS command or disk record',async()=>{
  const h=harness();const start=await h.start();assert.equal(start.selection.provider,'deepseek');assert.equal(start.selection.modelId,'deepseek-v4-flash');
  assert.equal(h.runtime.view(h.task.id).snapshot.status,'running');assert.equal(h.views.filter(v=>v.acceptedPrompt==='查询项目').length,1);
  assert.ok(!JSON.stringify([...h.records.values(),h.commands,h.views]).includes('secret-never-in-packet'));
  await assert.rejects(h.runtime.send(h.task),/执行中/);
  await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}}));
  assert.equal(h.runtime.view(h.task.id).snapshot.status,'idle');
});
test('native mutation is journaled before execution and duplicate tool call IDs do not execute twice',async()=>{
  const h=harness();const start=await h.start();let calls=0;
  h.runtime.setTools(async()=>{calls++;assert.equal(h.records.get(h.task.id).receipts[0].state,'started');return 'done';});
  const packet={kind:'tool',taskId:h.task.id,runId:start.runId,id:'tool-request',toolCallId:'mutation-1',name:'rename_session',args:{sessionId:'other',title:'new'}};
  await h.runtime.handle(JSON.stringify(packet));await h.runtime.handle(JSON.stringify({...packet,id:'retry'}));
  assert.equal(calls,1);assert.equal(h.records.get(h.task.id).receipts[0].state,'completed');assert.equal(h.commands.at(-1).result,'done');
  await h.runtime.handle(JSON.stringify({...packet,runId:'stale',toolCallId:'other'}));assert.equal(calls,1);
});
test('failed durable checkpoint blocks mutation and stopped runs reject late tool dispatch',async()=>{
  const h=harness();const start=await h.start();let calls=0;h.runtime.setTools(async()=>{calls++;return 'changed';});h.failSave();
  await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'1',toolCallId:'1',name:'rename_session',args:{}}));
  assert.equal(calls,0);assert.match(h.commands.at(-1).error,/disk full/);
  h.runtime.stop(h.task.id);
  await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'2',toolCallId:'2',name:'rename_session',args:{}}));
  assert.equal(calls,0);assert.match(h.commands.at(-1).error,/停止/);
});
test('reopening an interrupted run preserves history and journal without automatically issuing requests',async()=>{
  const h=harness();const start=await h.start();await h.runtime.handle(JSON.stringify({kind:'checkpoint',taskId:h.task.id,runId:start.runId,id:'checkpoint',context:'[{"role":"user","content":"saved"}]'}));
  const restarted=harness(h.records);const restored=restarted.runtime.open(h.task);
  assert.equal(restored.snapshot.status,'interrupted');assert.equal(restored.snapshot.activeRunId,null);assert.match(restored.error,/中断/);
  assert.equal(restarted.records.get(h.task.id).context,'[{"role":"user","content":"saved"}]');assert.equal(restarted.commands.length,0);
});
test('native HTTP only runs for current run/account and settings changes invalidate in-flight credentials',async()=>{
  const h=harness();const start=await h.start();h.account.updatedAt=2;
  // Snapshot the selected account is immutable in production account storage.
  h.runtime.sessions.get(h.task.id).account={...h.account,updatedAt:1};
  await h.runtime.handle(JSON.stringify({kind:'http',taskId:h.task.id,runId:start.runId,id:'http-1',url:'https://api.deepseek.com',method:'POST'}));
  assert.equal(h.http.length,0);assert.equal(h.commands.at(-1).kind,'http.error');assert.match(h.commands.at(-1).error,/配置已更改/);
});

test('missing raw context never replaces existing visible conversation history',()=>{
 const h=harness();const task=model.newGlobalTask();task.messages=[{id:'m',role:'user',text:'保留',time:''}];
 assert.throws(()=>h.runtime.open(task),/上下文文件缺失/);assert.equal(task.messages[0].text,'保留');
});
test('model selection restores previous state after persistence failure',async()=>{
 const h=harness();h.failSave();await assert.rejects(h.runtime.selectModel(h.task.id,'a','deepseek-v4-flash'),/disk full/);
 assert.equal(h.runtime.view(h.task.id).accountId,'');assert.equal(h.runtime.view(h.task.id).modelId,'');
});
