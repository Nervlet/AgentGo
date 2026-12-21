import { zh } from '../helpers/localization.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
import { credentialReference } from '../helpers/local-credential-reference.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const state=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain=v=>JSON.parse(JSON.stringify(v));const tick=()=>new Promise(r=>setTimeout(r,0));
function harness(initial=new Map(), durableViews=new Map(), locale={language:'zh-CN'}, browser) {
  const records=new Map(initial),commands=[],views=[],http=[];
  const account={id:'a',provider:'deepseek',baseUrl:'https://api.deepseek.com',credentialId:'hidden',updatedAt:1};
  let failSave=false; const instructions={content:"",error:undefined};
  class Store {load(id){return records.has(id)?plain(records.get(id)):undefined;}save(value){if(failSave)throw Error('disk full');records.set(value.taskId,plain(value));}remove(id){records.delete(id);}}
  const module=loadEts('entry/src/main/ets/core/agent/local/LocalAgentRuntime.ets',{
    '@kit.ArkTS':{util:{generateRandomUUID:randomUUID}},'../../workspace/WorkbenchModels':model,'../../workspace/TaskAttachment':loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),'../AgentAccount':agentAccountModel,
    '../AgentAccountRuntime':{AgentAccountRuntime:{credentialForConnection:async()=>({apiKey:'secret-never-in-packet',authType:account.authType,accountId:account.oauth?.accountId,expiresAt:account.oauth?.expiresAt}),store:()=>({list:async()=>[account],readKeyForConnection:async()=> 'secret-never-in-packet'})}},
    '../../instructions/MachineInstructionsRuntime':{MachineInstructionsRuntime:{read:async()=>{if(instructions.error)throw instructions.error;return {content:instructions.content};}}},
    '../../instructions/MachineInstructionsModels':{resolveInstructionsTarget:()=>({targetId:'local'})},
    '../AgentState':state,'./LocalAgentProjection':loadEts('entry/src/main/ets/core/agent/local/LocalAgentProjection.ets'),'./LocalCredentialReference':credentialReference,'./LocalAgentStore':{LocalAgentStore:Store},'./LocalDurableStorage':{LocalDurableStorage:class{async closeAll(){}async remove(){}async request(){return '';}}},'./LocalModelPolicy':{supportsLocalProvider:()=>true},
    '../../mcp/McpService':{McpService:{manager:()=>({list:async()=>[]})}},

    '../../plugins/CuratedPluginRuntime':{CuratedPluginRuntime:{beginSession(){},releaseSession(){}}},
    '../../mcp/McpHttp':{McpHttp:class {cancelRun(){}cancel(){}}},
    ...(browser ? {'../../browser/LocalBrowserRuntime':browser} : {}),
    './LocalToolScheduler':loadEts('entry/src/main/ets/core/agent/local/LocalToolScheduler.ets'),
    './LocalAgentProtocol':loadEts('entry/src/main/ets/core/agent/local/LocalAgentProtocol.ets'),
    './LocalImagePreview':{localImagePreview:async(ref,read)=>{await read(0);return {detailRef:ref,field:'thumbnail',text:'small-jpeg',mimeType:'image/jpeg',nextOffset:10,hasMore:false};}},
    '../../application/CapabilityDefinitions':loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets'),
    './LocalAgentHttp':{LocalAgentHttp:class {cancelRun(){}cancel(){}async request(packet,_account,key){http.push({packet,key:plain(key)});}}}
  },{__testLocaleState:locale,setTimeout:(fn,ms)=>{const t=setTimeout(fn,ms);t.unref();return t;},clearTimeout});
  module.LocalAgentRuntime.configure({});const runtime=module.LocalAgentRuntime.manager();runtime.attach(async command=>{
    commands.push(plain(command));
    if(command.kind==='session') {
      const saved=durableViews.get(command.taskId)??{accountId:'',provider:'',modelId:'',thinkingLevel:'',messages:[],history:{total:0,revision:'0'},execution:{status:'idle'},retiredReceipts:[]};
      if(command.selection)Object.assign(saved,{...command.selection,accountId:command.accountId});
      if(command.stopOnly)saved.execution={status:'interrupted',requestStatus:'unanswered',reason:'aborted'};
      durableViews.set(command.taskId,plain(saved));
      await runtime.handle(JSON.stringify({kind:'durable.ready',taskId:command.taskId,runId:command.runId,id:'initialized'}));
      const failure=commands.at(-1).error;
      const result=command.detailRef ? {...saved,messages:undefined,history:undefined,detail:{detailRef:command.detailRef,field:'output',text:'image-base64',mimeType:'image/png',nextOffset:command.offset+12,hasMore:false}} : saved;
      await runtime.handle(JSON.stringify({...command,kind:'session.result',context:JSON.stringify(result),error:!!failure,result:failure}));
    }
    if(command.kind==='start') {
      const saved=durableViews.get(command.taskId);
      const id='durable-'+command.requestId;
      if(saved)saved.execution={status:'running',requestStatus:'placed'};
      if(saved&&!command.recovery&&!saved.messages.some(m=>m.id===id))saved.messages.push({id,piEntryId:String(saved.messages.length+1),runId:command.requestId,role:'user',text:command.prompt,content:[{type:'text',text:command.prompt}],createdAt:new Date().toISOString(),status:'completed'});
    }
  },()=>{});runtime.subscribe(view=>views.push(plain(view)));
  const task=model.newGlobalTask();runtime.open(task);runtime.receive(JSON.stringify({kind:'ready'}));
  return {runtime,task,records,durableViews,commands,views,http,account,instructions,failSave:()=>{failSave=true;},async start(){await tick();task.draft='查询项目';await runtime.send(task);return commands.find(c=>c.kind==='start');}};
}
test('title preparation awaits local history restoration without sending a chat turn', async () => {
  const task = model.newGlobalTask();
  const saved = { taskId: task.id, receipts: [], durableReady: true };
  const reply = { id: 'a', role: 'assistant', text: '回复完成', content: [{ type: 'text', text: '回复完成' }],
    status: 'completed', runId: 'r', createdAt: new Date().toISOString() };
  const history = { messages: [reply], accountId: 'a', provider: 'deepseek', modelId: 'deepseek-chat', thinkingLevel: '',
    history: { total: 1, revision: '1' }, execution: { status: 'idle' }, retiredReceipts: [] };
  const h = harness(new Map([[task.id, saved]]), new Map([[task.id, history]]));
  await tick();
  const view = await h.runtime.openForTitle(task);
  assert.equal(view.taskId, task.id);
  assert.equal(view.busy, false);
  assert.equal(view.snapshot.messages.at(-1).text, reply.text);
  const commands = h.commands.filter(command => command.taskId === task.id);
  assert.deepEqual(commands.map(command => command.kind), ['session', 'reply']);
  assert.equal(commands[1].id, 'initialized');
});

test('offscreen naming uses restored local history and omits the failed reply and tool output', async () => {
  const task = model.newGlobalTask();
  const saved = { taskId: task.id, receipts: [], durableReady: true };
  const messages = [
    { id: 'u', runId: 'r', role: 'user', text: '检查应用上架进度' },
    { id: 'a', runId: 'r', role: 'assistant', text: '请扫码登录', status: 'completed',
      content: [{ type: 'text', text: '请扫码登录' }, { type: 'toolCall', toolCallId: 'action', output: 'private tool data' }] },
    { id: 'u2', runId: 'r2', role: 'user', text: '登录好了' },
    { id: 'a2', runId: 'r2', role: 'assistant', text: 'failed partial', status: 'failed', content: [{ type: 'text', text: 'failed partial' }] }
  ].map(m => ({ ...m, createdAt: new Date().toISOString() }));
  const history = { messages, accountId: 'a', provider: 'deepseek', modelId: 'deepseek-chat', thinkingLevel: '',
    history: { total: messages.length, revision: '4' }, execution: { status: 'failed', reason: 'network timeout' }, retiredReceipts: [] };
  const h = harness(new Map([[task.id, saved]]), new Map([[task.id, history]]));
  await tick();
  await h.runtime.openForTitle(task);
  assert.equal(task.messages.length, 0);
  const pending = h.runtime.generateTitle(task);
  await tick(); await tick();
  const name = h.commands.find(command => command.kind === 'name');
  assert.ok(name);
  assert.deepEqual(JSON.parse(name.context), messages.slice(0, 3).map(({ role, text }) => ({ role, text })));
  await h.runtime.handle(JSON.stringify({ ...name, kind: 'name.result', title: '应用上架进度' }));
  assert.equal(await pending, '应用上架进度');
});

test('global tool images read through the durable viewer and share a bounded thumbnail cache without changing the transcript', async () => {
  const h=harness();await tick();
  const before=JSON.stringify(h.runtime.view(h.task.id).snapshot),ref='durable-12-0:1';
  const output=await h.runtime.readDetail(h.task.id,ref,'output',0);
  assert.equal(output.text,'image-base64');assert.equal(output.mimeType,'image/png');
  const [a,b]=await Promise.all([h.runtime.readDetail(h.task.id,ref,'thumbnail',0),h.runtime.readDetail(h.task.id,ref,'thumbnail',0)]);
  assert.equal(a,b);assert.equal(a.mimeType,'image/jpeg');
  assert.equal(h.commands.filter(command=>command.detailRef===ref).length,2);
  assert.equal(JSON.stringify(h.runtime.view(h.task.id).snapshot),before);
  assert.ok(!JSON.stringify([...h.records.values()]).includes('image-base64'));
  await assert.rejects(h.runtime.readDetail(h.task.id,ref,'thumbnail',1),/位置无效/);
  await assert.rejects(h.runtime.readDetail(h.task.id,'other:1','output',0),/位置无效/);
});
test('local model failures belong to the transcript while setup failures remain actionable at the composer', async () => {
  const h = harness(), start = await h.start();
  await h.runtime.handle(JSON.stringify({ ...start, kind: 'event', type: 'run.failed', data: { code: 'LOCAL_MODEL_ERROR', message: 'HTTP 503' } }));
  assert.equal(h.runtime.view(h.task.id).error, 'HTTP 503'); assert.equal(h.runtime.view(h.task.id).connectionError, '');
  const setup = harness(); setup.instructions.error = new Error('Cannot read instructions');
  await assert.rejects(setup.start(), /Cannot read instructions/);
  assert.equal(setup.runtime.view(setup.task.id).connectionError, 'Cannot read instructions');
});

test('global lifecycle exposes a paused flag independently of translated status and clears it after stop', async () => {
  const h = harness(); let allowed = true; h.runtime.setExecutionPolicy(() => allowed, () => {});
  const start = await h.start(); assert.equal(h.runtime.view(h.task.id).paused, false);
  h.runtime.setForeground(false); allowed = false; h.runtime.executionChanged(false);
  await h.runtime.handle(JSON.stringify({ kind: 'event', taskId: h.task.id, runId: start.runId, type: 'run.paused', data: {} }));
  assert.equal(h.runtime.view(h.task.id).paused, true); assert.equal(h.runtime.view(h.task.id).snapshot.activeRunId, null);
  h.runtime.stop(h.task.id); assert.equal(h.runtime.view(h.task.id).paused, false);
});

test('only a supported local run can dispatch a shell call and cancellation is scoped to that call', async () => {
  const h = harness();
  const disabled = await h.start();
  assert.equal(disabled.localShellAvailable, undefined);
  await h.runtime.handle(JSON.stringify({ ...disabled, kind: 'tool', id: 'shell-disabled',
    name: 'local_shell', toolCallId: 'durable-1', args: { command: 'pwd' } }));
  assert.ok(h.commands.at(-1).error);

  const enabled = harness();
  let continueShell, ownsRun;
  const wait = new Promise(resolve => { continueShell = resolve; });
  enabled.runtime.setLocalShell({ available: () => true, async execute(args, active) {
    assert.equal(args.command, 'pwd');
    ownsRun = active;
    await wait;
    return 'stopped';
  } });
  const start = await enabled.start();
  assert.equal(start.localShellAvailable, true);
  const call = enabled.runtime.handle(JSON.stringify({ ...start, kind: 'tool', id: 'one-shell',
    name: 'local_shell', toolCallId: 'durable-2', args: { command: 'pwd' } }));
  await tick();
  assert.equal(ownsRun(), true);
  await enabled.runtime.handle(JSON.stringify({ ...start, kind: 'tool.cancel', id: 'other-shell' }));
  assert.equal(ownsRun(), true);
  await enabled.runtime.handle(JSON.stringify({ ...start, kind: 'tool.cancel', id: 'one-shell' }));
  assert.equal(ownsRun(), false);
  continueShell();
  await call;
});

test('a fresh global turn owns its browser calls; cancellation and background revoke them without replay', async () => {
  const deviceInfo = { deviceType: 'phone', distributionOSApiVersion: 260000 };
  const browser = loadEts('entry/src/main/ets/core/browser/LocalBrowserRuntime.ets', {
    '@kit.ArkTS': { url: { URL } }, '@kit.BasicServicesKit': { deviceInfo }
  }, { canIUse: () => true, setTimeout });
  const { LocalBrowserRuntime } = browser;
  const h = harness(undefined, undefined, undefined, browser);
  const calls = [];
  let detachPane, release, entered;
  const waiting = new Promise(resolve => { release = resolve; });
  const started = new Promise(resolve => { entered = resolve; });
  const detach = LocalBrowserRuntime.attachPresenter({ available: (host, task) => host === '' && task === h.task.id,
    async show(hostId, taskId) {
      detachPane = LocalBrowserRuntime.attachPane({ hostId, taskId, visible: () => true, async execute(request, current) {
        calls.push(request.action);
        if (request.action === 'open') return { url: request.url, sent: true };
        if (request.action === 'screenshot') return { png: 'iVBORw0KGgo=' };
        entered(); await waiting;
        assert.equal(current(), false);
        return { sent: true };
      } });
    } });
  try {
    const start = await h.start();
    assert.equal(start.localBrowserAvailable, true);
    const call = (n, args) => h.runtime.handle(JSON.stringify({ ...start, kind: 'tool', name: 'device_browser', id: 'browser-' + n, toolCallId: 'durable-' + n, args }));
    await call(1, { action: 'open', url: 'file:///not-allowed' });
    assert.match(h.commands.at(-1).error, /invalid/);
    await call(2, { action: 'open', url: 'https://example.com/' });
    assert.equal(JSON.parse(h.commands.at(-1).result).sent, true);
    await call(2, { action: 'open', url: 'https://example.com/' });
    assert.deepEqual(calls, ['open']);
    await call(3, { action: 'screenshot' });
    assert.equal(JSON.parse(h.commands.at(-1).result).content[0].mimeType, 'image/png');
    const click = call(4, { action: 'click', ref: 's1-1' });
    await started;
    await h.runtime.handle(JSON.stringify({ ...start, kind: 'tool.cancel', id: 'browser-4' }));
    release(); await click;
    assert.match(h.commands.at(-1).error, /session ended/);
    // Background continues model execution under policy but never keeps browser access.
    h.runtime.setExecutionPolicy(() => true, () => {});
    h.runtime.setForeground(false); h.runtime.setForeground(true);
    await call(5, { action: 'open', url: 'https://example.com/' });
    assert.match(h.commands.at(-1).error, /unavailable/);
    assert.deepEqual(calls, ['open', 'screenshot', 'click']);
    deviceInfo.distributionOSApiVersion = 259999;
    const older = harness(undefined, undefined, undefined, browser);
    const detachOlder = LocalBrowserRuntime.attachPresenter({ available: () => true, show: () => assert.fail('Unsupported device opened a browser') });
    try { assert.equal((await older.start()).localBrowserAvailable, undefined); }
    finally { detachOlder(); }
  } finally { release(); detachPane?.(); detach(); }
});

test('global runtime starts with no SSH and never puts credentials in its JS command or disk record',async()=>{
  const h=harness();const start=await h.start();assert.equal(start.context,undefined);assert.equal(h.records.get(h.task.id).context,undefined);assert.equal(start.selection.provider,'deepseek');assert.equal(start.selection.modelId,'deepseek-flash');
  assert.equal(h.runtime.view(h.task.id).snapshot.status,'running');assert.equal(h.views.filter(v=>v.acceptedPrompt==='查询项目').length,1);
  assert.ok(!JSON.stringify([...h.records.values(),h.commands,h.views]).includes('secret-never-in-packet'));
  await assert.rejects(h.runtime.send(h.task),/执行中/);
  await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}}));
  assert.equal(h.runtime.view(h.task.id).snapshot.status,'idle');
});

test('idle history and model selection reload from Pi with only delivery state in the native JSON', async()=>{
  const h=harness();const start=await h.start();
  await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}}));
  h.durableViews.get(h.task.id).execution={status:'idle',requestStatus:'done'};
  const record=h.records.get(h.task.id);
  assert.deepEqual(Object.keys(record).sort(),['durableReady','receipts','taskId']);
  const restored=harness(h.records,h.durableViews);restored.runtime.open(h.task);await tick();await tick();
  const view=restored.runtime.view(h.task.id);
  assert.equal(view.accountId,'a');assert.equal(view.modelId,'deepseek-flash');assert.equal(view.snapshot.messages[0].text,'查询项目');
  assert.equal(view.busy,false);assert.equal(restored.commands.some(c=>c.kind==='start'),false);assert.equal(restored.http.length,0);
});

test('Pi completion settles a lost native terminal event without resubmission and only retires confirmed receipts', async () => {
  const h = harness(); await h.start();
  h.records.get(h.task.id).receipts = [{id:'durable-12',state:'completed',result:'done'}, {id:'durable-13',state:'started'}];
  Object.assign(h.durableViews.get(h.task.id), {execution:{status:'idle',requestStatus:'done'},retiredReceipts:['durable-12']});
  const restored = harness(h.records, h.durableViews); restored.runtime.open(h.task); await tick(); await tick();
  assert.equal(restored.commands.some(command => command.kind === 'start'), false);
  assert.equal(restored.records.get(h.task.id).resume, undefined); assert.equal(restored.runtime.view(h.task.id).snapshot.status, 'idle');
  assert.deepEqual(restored.records.get(h.task.id).receipts, [{id:'durable-13',state:'started'}]);
});

test('a paused task can be stopped and durably acknowledged with no usable model account', async () => {
  const h = harness(), start = await h.start(); h.runtime.setForeground(false); h.account.id = 'removed-account';
  await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.paused',data:{}})); await tick(); await tick();
  h.runtime.stop(h.task.id); await tick(); await tick();
  assert.equal(h.commands.filter(command => command.kind === 'start').length, 1);
  assert.ok(h.commands.some(command => command.kind === 'session' && command.stopOnly));
  assert.equal(h.records.get(h.task.id).abortPending, false); assert.equal(h.records.get(h.task.id).resume, undefined);
  assert.equal(h.runtime.view(h.task.id).snapshot.status, 'interrupted');
});

test('native tool receipts remain until the matching Pi commit acknowledgement', async () => {
  const h = harness(), start = await h.start(); h.runtime.setTools(async () => 'done');
  for (const id of ['durable-12', 'durable-13']) await h.runtime.handle(JSON.stringify({...start,kind:'tool',id:'invoke-' + id,toolCallId:id,name:'find_targets',args:{}}));
  assert.equal(h.records.get(h.task.id).receipts.length, 2);
  await h.runtime.handle(JSON.stringify({...start,kind:'tool.committed',id:'commit',toolCallId:'durable-12'}));
  assert.deepEqual(h.records.get(h.task.id).receipts.map(receipt => receipt.id), ['durable-13']);
  Object.assign(h.durableViews.get(h.task.id), {execution:{status:'idle',requestStatus:'done'},retiredReceipts:['durable-13']});
  await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.completed',data:{}})); await tick(); await tick();
  assert.deepEqual(h.records.get(h.task.id).receipts, [], 'a missed live acknowledgement is collected after Pi closes the run');
});

test('model choices persist before the first prompt without storing duplicate selection fields in JSON',async()=>{
 const h=harness();await tick();await h.runtime.selectModel(h.task.id,'a','deepseek-flash');
 assert.equal(h.commands.some(c=>c.kind==='start'),false);
 assert.deepEqual(Object.keys(h.records.get(h.task.id)).sort(),['durableReady','receipts','taskId']);
 const restored=harness(h.records,h.durableViews);restored.runtime.open(h.task);await tick();await tick();
 assert.equal(restored.runtime.view(h.task.id).accountId,'a');assert.equal(restored.runtime.view(h.task.id).modelId,'deepseek-flash');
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
test('failed native receipt persistence blocks mutation and stopped runs reject late tool dispatch',async()=>{
  const h=harness();const start=await h.start();let calls=0;h.runtime.setTools(async()=>{calls++;return 'changed';});h.failSave();
  await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'1',toolCallId:'1',name:'rename_session',args:{}}));
  assert.equal(calls,0);assert.match(h.commands.at(-1).error,/disk full/);
  h.runtime.stop(h.task.id);
  await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'2',toolCallId:'2',name:'rename_session',args:{}}));
  assert.equal(calls,0);assert.match(h.commands.at(-1).error,/停止/);
});
test('reopening an admitted run preserves history and resumes without a duplicate user prompt',async()=>{
  const h=harness();const start=await h.start();
  const restarted=harness(h.records,h.durableViews);const restored=restarted.runtime.open(h.task);
  assert.equal(restored.snapshot,undefined);assert.equal(restored.error,'');
  assert.equal(restarted.durableViews.get(h.task.id).messages[0].text,'查询项目');assert.equal(restarted.records.get(h.task.id).context,undefined);assert.equal(restarted.commands.length,0);await tick();await tick();assert.equal(restarted.commands.filter(c=>c.kind==='start').length,1);assert.equal(restarted.commands.find(c=>c.kind==='start').resume,true);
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
 const h=harness();await tick();h.failSave();await assert.rejects(h.runtime.selectModel(h.task.id,'a','deepseek-flash'),/disk full/);
 assert.equal(h.runtime.view(h.task.id).accountId,'');assert.equal(h.runtime.view(h.task.id).modelId,'');
});
test('a paused run with a missing account can repair its model and continue the original submission',async()=>{
 const h=harness();let allowed=true;h.runtime.setExecutionPolicy(()=>allowed,()=>{});const start=await h.start();
 h.runtime.setForeground(false);allowed=false;h.runtime.executionChanged(false);
 await h.runtime.handle(JSON.stringify({...start,kind:'event',type:'run.paused',data:{}}));
 h.account.id='replacement-account';allowed=true;h.runtime.setForeground(true);await tick();
 assert.match(h.runtime.view(h.task.id).error,/重新选择模型服务/);
 await h.runtime.selectModel(h.task.id,'replacement-account','deepseek-flash');await tick();
 const resumed=h.commands.filter(c=>c.kind==='start').at(-1);
 assert.equal(resumed.requestId,start.requestId);assert.equal(resumed.resume,true);assert.notEqual(resumed.runId,start.runId);
 assert.equal(h.runtime.view(h.task.id).error,'');
 await assert.rejects(h.runtime.selectModel(h.task.id,'replacement-account','deepseek-flash'),/执行中/);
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
  await h.runtime.syncTitle({...h.task,title:'修复登录超时',titleSource:'auto',titleRevision:1});assert.equal(h.runtime.view(h.task.id).snapshot.titleRevision,1);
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
   assert.equal(identities[0].operationId,h.task.id+':wait-call');
 } finally {release();await slow;}
});

test('switching apps keeps native HTTP and tools active while the system execution allowance is valid',async()=>{const h=harness();let allowed=true;const activity=[];h.runtime.setExecutionPolicy(()=>allowed,(id,active)=>activity.push({id,active}));const start=await h.start();h.runtime.setForeground(false);assert.equal(h.commands.some(c=>c.kind==='stop'||c.kind==='pause'),false);let tools=0;h.runtime.setTools(async()=>{tools++;return 'ok';});await h.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:start.runId,id:'bg-tool',toolCallId:'bg-call',name:'find_targets',args:{}}));assert.equal(tools,1);await h.runtime.handle(JSON.stringify({kind:'http',taskId:h.task.id,runId:start.runId,id:start.runId+'-http-1',url:'https://api.deepseek.com',method:'POST'}));assert.equal(h.http.length,1);assert.equal(h.runtime.view(h.task.id).status,zh('agent_running_in_background_367'));});
test('quota expiry persists a pause and foreground resumes without adding a second user message',async()=>{const h=harness();let allowed=true;h.runtime.setExecutionPolicy(()=>allowed,()=>{});const start=await h.start();h.runtime.setForeground(false);allowed=false;h.runtime.executionChanged(false);assert.equal(h.commands.at(-1).kind,'pause');assert.equal(h.records.get(h.task.id).resume.paused,true);await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:start.runId,type:'run.paused',data:{}}));assert.equal(h.runtime.view(h.task.id).snapshot.activeRunId,null);allowed=true;h.runtime.setForeground(true);await tick();await tick();const resumed=h.commands.filter(c=>c.kind==='start').at(-1);assert.equal(resumed.resume,true);assert.notEqual(resumed.runId,start.runId);assert.equal(h.runtime.view(h.task.id).snapshot.messages.filter(m=>m.role==='user').length,1);await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:resumed.runId,type:'run.completed',data:{}}));assert.equal(h.records.get(h.task.id).resume,undefined);});
for (const replaceDuringPause of [false, true]) {
  test(`paused browser work ${replaceDuringPause ? 'does not attach to a replacement tab' : 'reattaches to its retained tab in the foreground'}`, async () => {
    const browser = loadEts('entry/src/main/ets/core/browser/LocalBrowserRuntime.ets', {
      '@kit.ArkTS': { url: { URL } }, '@kit.BasicServicesKit': { deviceInfo: { deviceType:'2in1', distributionOSApiVersion:260001 } }
    }, { canIUse: () => true, setTimeout, clearTimeout });
    const { LocalBrowserRuntime } = browser;
    const h = harness(undefined, undefined, undefined, browser);
    const calls = [];
    let foreground = true, allowed = true, blocked = false;
    h.runtime.setExecutionPolicy(() => allowed, () => {});
    const detach = LocalBrowserRuntime.attachPresenter({ available: () => foreground, async show() { assert.fail('The original tab is already mounted'); } });
    const mount = () => LocalBrowserRuntime.attachPane({ hostId:'', taskId:h.task.id, visible:() => foreground, retainedRenderer:() => 1,
      async execute(request) {
        calls.push(request.action);
        if (request.action === 'click' && blocked) throw Error('Click dispatched but acknowledgement was lost');
        if (request.action === 'snapshot') return { title:'Original page', nodes:[] };
        return { sent:true };
      } });
    let close = mount();
    const call = (run, n, action, ref) => h.runtime.handle(JSON.stringify({ ...run, kind:'tool', id:'browser-'+n,
      name:'device_browser', toolCallId:'durable-'+n, args:{action,ref} }));
    try {
      const start = await h.start();
      assert.equal(start.localBrowserAvailable,true);
      blocked = true;
      await call(start, 1, 'click', 's1-1');
      assert.equal(h.records.get(h.task.id).receipts[0].state, 'started');
      foreground = false; h.runtime.setForeground(false); allowed = false; h.runtime.executionChanged(false);
      await h.runtime.handle(JSON.stringify({ ...start, kind:'event', type:'run.paused', data:{} }));
      assert.ok(!JSON.stringify(h.records.get(h.task.id)).includes('mountId'));
      if (replaceDuringPause) { close(); close = mount(); }
      foreground = true; allowed = true; h.runtime.setForeground(true); await tick(); await tick();
      const resumed = h.commands.filter(command => command.kind === 'start').at(-1);
      assert.equal(resumed.resume,true);
      assert.equal(resumed.requestId,start.requestId);
      assert.equal(resumed.restoredBrowser, replaceDuringPause ? undefined : true);
      assert.notEqual(resumed.runId,start.runId);
      if (replaceDuringPause) {
        await call(resumed, 2, 'snapshot');
        assert.match(h.commands.at(-1).error, /unavailable/);
        assert.deepEqual(calls,['click']);
      } else {
        await call(resumed, 2, 'click', 's2-1');
        assert.match(h.commands.at(-1).error, /fresh snapshot/);
        await call(resumed, 3, 'snapshot');
        assert.equal(JSON.parse(h.commands.at(-1).result).title,'Original page');
        await call(resumed, 1, 'click', 's1-1');
        assert.match(h.commands.at(-1).error, /未确认/);
        assert.deepEqual(calls,['click','snapshot']);
      }
    } finally { close(); detach(); }
  });
}

test('native recovery preserves pending mutations for Durable reconciliation and blocks replay at the executor',async()=>{
 const h=harness();await h.start();const record=h.records.get(h.task.id);record.receipts=[{id:'durable-42',state:'started'}];
 const restored=harness(h.records,h.durableViews);restored.runtime.open(h.task);await tick();await tick();
 const resumed=restored.commands.find(command=>command.kind==='start');assert.ok(resumed);assert.equal(resumed.requestId,record.resume.originRunId);
 let calls=0;restored.runtime.setTools(async()=>{calls++;return 'unexpected';});
 await restored.runtime.handle(JSON.stringify({kind:'tool',taskId:h.task.id,runId:resumed.runId,id:'retry',toolCallId:'durable-42',name:'archive_session',args:{sessionId:'x',archived:true}}));
 assert.equal(calls,0);assert.match(restored.commands.at(-1).error,/未确认/);
 restored.runtime.stop(h.task.id);assert.equal(restored.records.get(h.task.id).resume,undefined);assert.equal(restored.records.get(h.task.id).abortPending,true);
});

test('archiving a paused global conversation clears automatic recovery',async()=>{const h=harness();let allowed=true;h.runtime.setExecutionPolicy(()=>allowed,()=>{});const start=await h.start();h.runtime.setForeground(false);allowed=false;h.runtime.executionChanged(false);await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:start.runId,type:'run.paused',data:{}}));h.runtime.restoreTasks([{...h.task,archived:true}]);allowed=true;h.runtime.setForeground(true);await tick();assert.equal(h.records.get(h.task.id).resume,undefined);assert.equal(h.commands.filter(c=>c.kind==='start').length,1);});

test('cold launch restores an accepted prompt even before sidebar messages or Durable submission admission',async()=>{
 const h=harness();const first=await h.start();
 await h.runtime.handle(JSON.stringify({kind:'event',taskId:h.task.id,runId:first.runId,type:'run.completed',data:{}}));
 h.task.draft='new question';await h.runtime.send(h.task);
 const restored=harness(h.records,h.durableViews);restored.runtime.restoreTasks([{...h.task,messages:[]}]);await tick();await tick();
 const starts=restored.commands.filter(c=>c.kind==='start');assert.equal(starts.length,1);assert.equal(starts[0].resume,true);
 assert.equal(starts[0].prompt,'new question');assert.equal(starts[0].requestId,h.commands.filter(c=>c.kind==='start').at(-1).requestId);assert.equal(starts[0].context,undefined);assert.equal(starts[0].receipts,undefined);assert.equal(restored.runtime.view(h.task.id).snapshot.messages.filter(m=>m.role==='user').length,2);
 restored.runtime.restoreTasks([{...h.task,messages:[]}]);restored.runtime.receive(JSON.stringify({kind:'ready'}));await tick();assert.equal(restored.commands.filter(c=>c.kind==='start').length,1);
});
test('cold launch does not resume explicitly stopped or archived conversations',async()=>{
 const h=harness();await h.start();h.runtime.stop(h.task.id);
 const stopped=harness(h.records,h.durableViews);stopped.runtime.restoreTasks([{...h.task,messages:[]}]);await tick();await tick();assert.equal(stopped.commands.filter(c=>c.kind==='start').length,0);
 const a=harness();await a.start();const archived=harness(a.records,a.durableViews);archived.runtime.restoreTasks([{...a.task,archived:true}]);await tick();assert.equal(archived.commands.filter(c=>c.kind==='start').length,0);
});

test('local editing preserves the draft until Pi confirms replacement and carries its identity through delivery', async () => {
 const h = harness(), start = await h.start();
 await h.runtime.handle(JSON.stringify({ ...start, kind: 'event', type: 'run.completed', data: {} }));
 h.task.draft = 'edited question'; await h.runtime.send(h.task, false, '1');
 const command = h.commands.filter(c => c.kind === 'start').at(-1);
 assert.equal(command.replaceEntryId, '1'); assert.equal(h.records.get(h.task.id).resume.replaceEntryId, '1');
 assert.ok(!h.views.some(view => view.acceptedPrompt === 'edited question'));
 await h.runtime.handle(JSON.stringify({ ...command, kind: 'session.replaced', id: 'edit-confirm', context: JSON.stringify({ messages: [], history: { revision: '0', total: 0 } }) }));
 assert.equal(h.views.at(-1).acceptedEditEntryId, '1'); assert.deepEqual(h.views.at(-1).snapshot.messages, []);
});

test('local continue preserves the composer draft and rejects a completed task', async () => {
 const h = harness(), start = await h.start();
 await h.runtime.handle(JSON.stringify({ ...start, kind: 'event', type: 'run.stopped', data: {} }));
 h.task.draft = 'continue unfinished work'; await h.runtime.continueTask(h.task);
 const command = h.commands.filter(c => c.kind === 'start').at(-1);
 assert.notEqual(command.requestId, start.requestId); assert.equal(command.prompt, ''); assert.equal(command.recovery, 'continue'); assert.equal(command.replaceEntryId, undefined);
 assert.ok(!h.views.some(view => view.acceptedPrompt === 'continue unfinished work'));
 await h.runtime.handle(JSON.stringify({ ...command, kind: 'event', type: 'run.completed', data: {} }));
 await assert.rejects(h.runtime.continueTask(h.task), /没有可继续/);
});


test('cached app-authored local errors translate at view time without changing the active task or run', async () => {
  const locale = { language: 'zh-CN' }, h = harness(new Map(), new Map(), locale);
  const start = await h.start(); h.failSave(); h.runtime.executionChanged(false);
  const chinese = h.runtime.view(h.task.id);
  assert.equal(chinese.connectionError, zh('agent_could_not_save_background_progress_354'));
  const before = plain({ snapshot: chinese.snapshot, paused: chinese.paused, busy: chinese.busy, commands: h.commands });
  locale.language = 'en';
  const english = h.runtime.view(h.task.id);
  assert.equal(english.connectionError, 'Could not save background progress');
  assert.equal(english.error, english.connectionError);
  assert.equal(english.taskId, h.task.id);
  assert.equal(english.snapshot.activeRunId, start.runId);
  assert.deepEqual(plain({ snapshot: english.snapshot, paused: english.paused, busy: english.busy, commands: h.commands }), before);
  // Arbitrary engine/service failures must replace, rather than inherit, a resource descriptor.
  h.runtime.setError(h.runtime.sessions.get(h.task.id), 'Upstream error 原始错误');
  locale.language = 'zh-CN'; assert.equal(h.runtime.view(h.task.id).connectionError, 'Upstream error 原始错误');
  locale.language = 'en'; assert.equal(h.runtime.view(h.task.id).connectionError, 'Upstream error 原始错误');
});
