import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { credentialReference } from '../helpers/local-credential-reference.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const state=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain=v=>JSON.parse(JSON.stringify(v));const tick=()=>new Promise(r=>setTimeout(r,0));
function harness(initial=new Map()) {
  const records=new Map(initial),commands=[],views=[],http=[];
  const account={id:'a',provider:'deepseek',baseUrl:'https://api.deepseek.com',credentialId:'hidden',updatedAt:1};
  let failSave=false; const instructions={content:"",error:undefined};
  class Store {load(id){return records.has(id)?plain(records.get(id)):undefined;}save(value){if(failSave)throw Error('disk full');records.set(value.taskId,plain(value));}remove(id){records.delete(id);}}
  const module=loadEts('entry/src/main/ets/core/agent/local/LocalAgentRuntime.ets',{
    '@kit.ArkTS':{util:{generateRandomUUID:randomUUID}},'../../workspace/WorkbenchModels':model,'../AgentAccount':agentAccountModel,
    '../AgentAccountRuntime':{AgentAccountRuntime:{credentialForConnection:async()=>({apiKey:'secret-never-in-packet',authType:account.authType,accountId:account.oauth?.accountId,expiresAt:account.oauth?.expiresAt}),store:()=>({list:async()=>[account],readKeyForConnection:async()=> 'secret-never-in-packet'})}},
    '../../instructions/MachineInstructionsRuntime':{MachineInstructionsRuntime:{read:async()=>{if(instructions.error)throw instructions.error;return {content:instructions.content};}}},
    '../../instructions/MachineInstructionsModels':{resolveInstructionsTarget:()=>({targetId:'local'})},
    '../AgentState':state,'./LocalCredentialReference':credentialReference,'./LocalAgentStore':{LocalAgentStore:Store},'./LocalModelPolicy':{supportsLocalProvider:()=>true},
    '../../mcp/McpService':{McpService:{manager:()=>({list:async()=>[]})}},
    '../../mcp/McpHttp':{McpHttp:class {cancelRun(){}cancel(){}}},
    './LocalToolScheduler':loadEts('entry/src/main/ets/core/agent/local/LocalToolScheduler.ets'),
    '../../application/CapabilityDefinitions':loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets'),
    './LocalAgentHttp':{LocalAgentHttp:class {cancelRun(){}cancel(){}async request(packet,_account,key){http.push({packet,key:plain(key)});}}}
  },{setTimeout:(fn,ms)=>{const t=setTimeout(fn,ms);t.unref();return t;},clearTimeout});
  module.LocalAgentRuntime.configure({});const runtime=module.LocalAgentRuntime.manager();runtime.attach(async command=>commands.push(plain(command)),()=>{});runtime.subscribe(view=>views.push(plain(view)));
  const task=model.newGlobalTask();runtime.open(task);runtime.receive(JSON.stringify({kind:'ready'}));
  return {runtime,task,records,commands,views,http,account,instructions,failSave:()=>{failSave=true;},async start(){task.draft='查询项目';await runtime.send(task);return commands.find(c=>c.kind==='start');}};
}
test('global lifecycle exposes a paused flag independently of translated status and clears it after stop', async () => {
  const h = harness(); let allowed = true; h.runtime.setExecutionPolicy(() => allowed, () => {});
  const start = await h.start(); assert.equal(h.runtime.view(h.task.id).paused, false);
  h.runtime.setForeground(false); allowed = false; h.runtime.executionChanged(false);
  await h.runtime.handle(JSON.stringify({ kind: 'event', taskId: h.task.id, runId: start.runId, type: 'run.paused', data: {} }));
  assert.equal(h.runtime.view(h.task.id).paused, true); assert.equal(h.runtime.view(h.task.id).snapshot.activeRunId, null);
  h.runtime.stop(h.task.id); assert.equal(h.runtime.view(h.task.id).paused, false);
});

test('global runtime starts with no SSH and never puts credentials in its JS command or disk record',async()=>{
  const h=harness();const start=await h.start();assert.equal(start.selection.provider,'deepseek');assert.equal(start.selection.modelId,'deepseek-flash');
  assert.equal(h.runtime.view(h.task.id).snapshot.status,'running');assert.equal(h.views.filter(v=>v.acceptedPrompt==='查询项目').length,1);
  assert.ok(!JSON.stringify([...h.records.values(),h.commands,h.views]).includes('secret-never-in-packet'));
  await assert.rejects(h.runtime.send(h.task),/执行中/);
  await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}}));
  assert.equal(h.runtime.view(h.task.id).snapshot.status,'idle');
});

test('Codex global session sends only a public account reference into Pi and resolves each HTTP credential natively',async()=>{
 const h=harness();Object.assign(h.account,{provider:'openai-codex',authType:'oauth',baseUrl:'https://chatgpt.com/backend-api',oauth:{accountId:'account-123',expiresAt:Date.now()+60000,allowedHostIds:[]}});
 const start=await h.start();assert.equal(start.selection.provider,'openai-codex');
 assert.equal(JSON.parse(Buffer.from(start.credentialReference.split('.')[1],'base64'))['https://api.openai.com/auth'].chatgpt_account_id,'account-123');
 await h.runtime.handle(JSON.stringify({kind:'http',taskId:h.task.id,runId:start.runId,id:start.runId+'-http-1',url:'https://chatgpt.com/backend-api/codex/responses',method:'POST'}));
 assert.equal(h.http.length,1);
 assert.ok(!JSON.stringify([...h.records.values(),h.commands,h.views]).includes('secret-never-in-packet'));
});
test('native mutation is journaled before execution and duplicate tool call IDs do not execute twice',async()=>{
  const h=harness();const start=await h.start();let calls=0;
  h.runtime.setTools(async()=>{calls++;assert.equal(h.records.get(h.task.id).receipts[0].state,'started');return 'done';});
  const packet={kind:'tool',taskId:h.task.id,runId:start.runId,id:'tool-request',toolCallId:'mutation-1',name:'rename_session',args:{sessionId:'other',title:'new'}};
  await h.runtime.handle(JSON.stringify(packet));await h.runtime.handle(JSON.stringify({...packet,id:'retry'}));
  assert.equal(calls,1);assert.equal(h.records.get(h.task.id).receipts[0].state,'completed');assert.equal(h.commands.at(-1).result,'done');
  await h.runtime.handle(JSON.stringify({...packet,runId:'stale',toolCallId:'other'}));assert.equal(calls,1);
});
test('large machine instruction JSON returns intact with its revision and durable duplicate receipts',async()=>{
 const h=harness();const start=await h.start();let calls=0;
 const document={path:'/work/project/AGENTS.md',exists:true,content:'# Project instructions\n'+('Keep this line intact.\n'.repeat(5000)),revision:'sha256:'+'a'.repeat(64)};
 const result=JSON.stringify(document);assert.ok(result.length>60000);assert.ok(result.length<1024*1024);
 h.runtime.setTools(async(name,args)=>{calls++;assert.equal(name,'read_machine_instructions');assert.equal(args.targetId,'local');assert.equal(h.records.get(h.task.id).receipts[0].state,'started');return result;});
 const packet={kind:'tool',taskId:h.task.id,runId:start.runId,id:'read-request',toolCallId:'read-instructions',name:'read_machine_instructions',args:{targetId:'local'}};
 await h.runtime.handle(JSON.stringify(packet));
 const first=h.commands.at(-1);assert.equal(first.error,'');assert.equal(first.result,result);assert.deepEqual(JSON.parse(first.result),document);
 const receipt=h.records.get(h.task.id).receipts[0];assert.equal(receipt.state,'completed');assert.equal(receipt.result,result);
 await h.runtime.handle(JSON.stringify({...packet,id:'lost-ack-retry'}));
 assert.equal(calls,1);assert.equal(h.commands.at(-1).id,'lost-ack-retry');assert.equal(h.commands.at(-1).result,result);assert.equal(JSON.parse(h.commands.at(-1).result).revision,document.revision);
});
test('tool result size limit reports an explicit error and never truncates or reexecutes an oversized result',async()=>{
 const h=harness();const start=await h.start();let calls=0;
 const result=JSON.stringify({content:'x'.repeat(1024*1024),revision:'sha256:'+'b'.repeat(64)});
 h.runtime.setTools(async()=>{calls++;return result;});
 const packet={kind:'tool',taskId:h.task.id,runId:start.runId,id:'large-result',toolCallId:'large-write-result',name:'write_machine_instructions',args:{targetId:'local',content:'changed',expectedRevision:'missing'}};
 await h.runtime.handle(JSON.stringify(packet));assert.equal(calls,1);
 assert.equal(h.commands.at(-1).result,'');assert.match(h.commands.at(-1).error,/结果过大/);
 const receipt=h.records.get(h.task.id).receipts[0];assert.equal(receipt.state,'started');assert.equal(receipt.result,undefined);
 await h.runtime.handle(JSON.stringify({...packet,id:'retry-oversize'}));assert.equal(calls,1);assert.equal(h.commands.at(-1).result,'');assert.match(h.commands.at(-1).error,/未确认/);
});
test('failed durable checkpoint blocks mutation and stopped runs reject late tool dispatch',async()=>{
  const h=harness();const start=await h.start();let calls=0;h.runtime.setTools(async()=>{calls++;return 'changed';});h.failSave();
  await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'1',toolCallId:'1',name:'rename_session',args:{}}));
  assert.equal(calls,0);assert.match(h.commands.at(-1).error,/disk full/);
  h.runtime.stop(h.task.id);
  await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'2',toolCallId:'2',name:'rename_session',args:{}}));
  assert.equal(calls,0);assert.match(h.commands.at(-1).error,/停止/);
});
test('reopening a checkpointed run preserves history and resumes without a duplicate user prompt',async()=>{
  const h=harness();const start=await h.start();await h.runtime.handle(JSON.stringify({kind:'checkpoint',taskId:h.task.id,runId:start.runId,id:'checkpoint',context:'[{"role":"user","content":"saved"}]'}));
  const restarted=harness(h.records);const restored=restarted.runtime.open(h.task);
  assert.equal(restored.snapshot.status,'interrupted');assert.equal(restored.snapshot.activeRunId,null);assert.equal(restored.error,'');
  assert.equal(restarted.records.get(h.task.id).context,'[{"role":"user","content":"saved"}]');assert.equal(restarted.commands.length,0);await tick();await tick();assert.equal(restarted.commands.filter(c=>c.kind==='start').length,1);assert.equal(restarted.commands.find(c=>c.kind==='start').resume,true);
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
 const h=harness();h.failSave();await assert.rejects(h.runtime.selectModel(h.task.id,'a','deepseek-flash'),/disk full/);
 assert.equal(h.runtime.view(h.task.id).accountId,'');assert.equal(h.runtime.view(h.task.id).modelId,'');
});

test('each local turn reloads machine instructions before accepting the draft',async()=>{
 const h=harness();h.instructions.content='Use Chinese';const first=await h.start();assert.equal(first.machineInstructions,'Use Chinese');
 await h.runtime.handle(JSON.stringify({...first,kind:'event',type:'run.completed',data:{}}));
 h.instructions.content='Be concise';h.task.draft='next';await h.runtime.send(h.task);
 const second=h.commands.filter(c=>c.kind==='start').at(-1);assert.equal(second.machineInstructions,'Be concise');
 assert.ok(!JSON.stringify([...h.records.values()]).includes('Be concise'));
 await h.runtime.handle(JSON.stringify({...second,kind:'event',type:'run.completed',data:{}}));
 h.instructions.error=Error('instructions unreadable');h.task.draft='keep draft';
 await assert.rejects(h.runtime.send(h.task),/unreadable/);assert.equal(h.task.draft,'keep draft');
 assert.equal(h.commands.filter(c=>c.kind==='start').length,2);assert.equal(h.runtime.view(h.task.id).snapshot.activeRunId,null);
});

 test('native naming reuses credentials privately, remains idle and persists synchronized title metadata',async()=>{
  const h=harness();const start=await h.start();await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'message.completed',data:{messageId:'a',text:'登录超时已修复',content:[{type:'text',text:'登录超时已修复'}],status:'completed'}}));await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}}));
  h.task.messages=h.runtime.view(h.task.id).snapshot.messages;const pending=h.runtime.generateTitle(h.task);await tick();await tick();const name=h.commands.find(c=>c.kind==='name');assert.ok(name);assert.equal(h.runtime.view(h.task.id).snapshot.activeRunId,null);assert.match(name.context,/登录/);
  await h.runtime.handle(JSON.stringify({kind:'http',taskId:h.task.id,runId:name.runId,id:name.runId+'-http-1',url:'https://api.deepseek.com/chat/completions',method:'POST'}));assert.equal(h.http.length,1);assert.equal(h.http[0].key.apiKey,'secret-never-in-packet');
  await h.runtime.handle(JSON.stringify({...name,kind:'name.result',title:'修复登录超时'}));assert.equal(await pending,'修复登录超时');
  await h.runtime.syncTitle({...h.task,title:'修复登录超时',titleSource:'auto',titleRevision:1});assert.equal(h.records.get(h.task.id).snapshot.titleRevision,1);
  assert.ok(!JSON.stringify([...h.records.values(),h.commands,h.views]).includes('secret-never-in-packet'));
 });
 test('manual title synchronization cancels background naming and discards late native results',async()=>{
  const h=harness();const start=await h.start();await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}}));h.task.messages=[{role:'user',text:'修复登录超时'}];
  const pending=h.runtime.generateTitle(h.task);await tick();await tick();const name=h.commands.find(c=>c.kind==='name');assert.ok(name);
  await h.runtime.syncTitle({...h.task,title:'人工名称',titleRevision:1});assert.equal(await pending,null);
  await h.runtime.handle(JSON.stringify({...name,kind:'name.result',title:'迟到'}));assert.equal(h.runtime.view(h.task.id).snapshot.title,'人工名称');
 });

test('waiting for a remote job blocks only its own global conversation and forwards a stable operation identity',async()=>{
 const h=harness(),first=await h.start(),other=model.newGlobalTask();other.draft='settings';h.runtime.open(other);await h.runtime.send(other);
 const second=h.commands.find(c=>c.kind==='start'&&c.taskId===other.id);let release;const pending=new Promise(resolve=>release=resolve);const identities=[];
 h.runtime.setTools(async(name,_args,sourceId,operationId)=>{identities.push({sourceId,operationId});if(name==='wait_jobs')await pending;return name;});
 const slow=h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:first.runId,id:'wait',toolCallId:'wait-call',name:'wait_jobs',args:{jobIds:['job']}}));await tick();
 try {
   await Promise.race([h.runtime.handle(JSON.stringify({kind:'tool',taskId:other.id,runId:second.runId,id:'quick',toolCallId:'quick-call',name:'get_settings',args:{}})),new Promise((_,reject)=>setTimeout(()=>reject(Error('another conversation was blocked')),200))]);
   assert.equal(h.commands.find(c=>c.id==='quick').result,'get_settings');assert.equal(h.commands.some(c=>c.id==='wait'),false);
   assert.equal(identities[0].operationId,first.runId+':wait-call');
 } finally {release();await slow;}
});

test('switching apps keeps native HTTP and tools active while the system execution allowance is valid',async()=>{const h=harness();let allowed=true;const activity=[];h.runtime.setExecutionPolicy(()=>allowed,(id,active)=>activity.push({id,active}));const start=await h.start();h.runtime.setForeground(false);assert.equal(h.commands.some(c=>c.kind==='stop'||c.kind==='pause'),false);let tools=0;h.runtime.setTools(async()=>{tools++;return 'ok';});await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'bg-tool',toolCallId:'bg-call',name:'find_targets',args:{}}));assert.equal(tools,1);await h.runtime.handle(JSON.stringify({kind:'http',taskId:h.task.id,runId:start.runId,id:start.runId+'-http-1',url:'https://api.deepseek.com',method:'POST'}));assert.equal(h.http.length,1);assert.equal(h.runtime.view(h.task.id).status,'正在后台执行');});
test('quota expiry checkpoints a pause and foreground resumes without adding a second user message',async()=>{const h=harness();let allowed=true;h.runtime.setExecutionPolicy(()=>allowed,()=>{});const start=await h.start();h.runtime.setForeground(false);allowed=false;h.runtime.executionChanged(false);assert.equal(h.commands.at(-1).kind,'pause');assert.equal(h.records.get(h.task.id).resume.paused,true);await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:start.runId,type:'run.paused',data:{}}));assert.equal(h.runtime.view(h.task.id).snapshot.activeRunId,null);allowed=true;h.runtime.setForeground(true);await tick();await tick();const resumed=h.commands.filter(c=>c.kind==='start').at(-1);assert.equal(resumed.resume,true);assert.notEqual(resumed.runId,start.runId);assert.equal(h.runtime.view(h.task.id).snapshot.messages.filter(m=>m.role==='user').length,1);await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:resumed.runId,type:'run.completed',data:{}}));assert.equal(h.records.get(h.task.id).resume,undefined);});
test('unconfirmed mutation after process loss prevents automatic replay and explicit stop clears recovery',async()=>{const h=harness();const start=await h.start();const record=h.records.get(h.task.id);record.receipts=[{id:'unsafe-call',state:'started'}];const restored=harness(h.records);restored.runtime.open(h.task);await tick();await tick();assert.equal(restored.commands.filter(c=>c.kind==='start').length,0);assert.match(restored.runtime.view(h.task.id).error,/尚未确认/);restored.runtime.stop(h.task.id);restored.runtime.setForeground(false);restored.runtime.setForeground(true);await tick();assert.equal(restored.records.get(h.task.id).resume,undefined);});

test('interrupted Codemode is recovered as a bounded error receipt and never replays completed child operations',async()=>{
 const h=harness();await h.start();const record=h.records.get(h.task.id);
 record.context=JSON.stringify([{role:'assistant',content:[{type:'toolCall',id:'script',name:'codemode',arguments:{code:'pending'}}]}]);
 record.receipts=[{id:'script',kind:'script',state:'started'},{id:'script.call-1',state:'completed',result:'job-existing '+ 'x'.repeat(100000)}];
 const restored=harness(h.records);restored.runtime.open(h.task);await tick();await tick();
 const resumed=restored.commands.find(c=>c.kind==='start');assert.ok(resumed);assert.equal(resumed.resume,true);
 const receipt=resumed.receipts.find(r=>r.id==='script');assert.equal(receipt.state,'completed');assert.equal(receipt.error,true);
 assert.match(receipt.result,/job-existing/);assert.ok(receipt.result.length<10000);
});

test('archiving a paused global conversation clears automatic recovery',async()=>{const h=harness();let allowed=true;h.runtime.setExecutionPolicy(()=>allowed,()=>{});const start=await h.start();h.runtime.setForeground(false);allowed=false;h.runtime.executionChanged(false);await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:start.runId,type:'run.paused',data:{}}));h.runtime.restoreTasks([{...h.task,archived:true}]);allowed=true;h.runtime.setForeground(true);await tick();assert.equal(h.records.get(h.task.id).resume,undefined);assert.equal(h.commands.filter(c=>c.kind==='start').length,1);});

test('cold launch restores an accepted prompt even before sidebar messages or the first engine checkpoint',async()=>{
 const h=harness();const first=await h.start();
 await h.runtime.handle(JSON.stringify({kind:'checkpoint',taskId:h.task.id,runId:first.runId,id:'old',context:JSON.stringify([{role:'user',content:[{type:'text',text:'old question'}]},{role:'assistant',content:[{type:'text',text:'old answer'}],stopReason:'stop'}])}));
 await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:first.runId,type:'run.completed',data:{}}));
 h.task.draft='new question';await h.runtime.send(h.task);
 const restored=harness(h.records);restored.runtime.restoreTasks([{...h.task,messages:[]}]);await tick();await tick();
 const starts=restored.commands.filter(c=>c.kind==='start');assert.equal(starts.length,1);assert.equal(starts[0].resume,true);
 const context=JSON.parse(starts[0].context);assert.equal(context.at(-1).content[0].text,'new question');assert.equal(context.filter(m=>m.role==='user').length,2);
 restored.runtime.restoreTasks([{...h.task,messages:[]}]);restored.runtime.receive(JSON.stringify({kind:'ready'}));await tick();assert.equal(restored.commands.filter(c=>c.kind==='start').length,1);
});
test('cold launch does not resume explicitly stopped or archived conversations',async()=>{
 const h=harness();await h.start();h.runtime.stop(h.task.id);
 const stopped=harness(h.records);stopped.runtime.restoreTasks([{...h.task,messages:[]}]);await tick();await tick();assert.equal(stopped.commands.filter(c=>c.kind==='start').length,0);
 const a=harness();await a.start();const archived=harness(a.records);archived.runtime.restoreTasks([{...a.task,archived:true}]);await tick();assert.equal(archived.commands.filter(c=>c.kind==='start').length,0);
});
