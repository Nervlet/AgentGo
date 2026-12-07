import { getCurrentSystemPrompt, getCurrentTools } from '@earendil-works/pi-ai';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createPhoneRuntime } from './phone-harness.mjs';
import { createNativeFetch } from '../src/transport.mjs';
import { AssistantMessageEventStream } from '@earendil-works/pi-ai';
const scope = { taskId: 'global-test', runId: 'run-test' };
const tick = () => new Promise(r => setTimeout(r, 0));

function projected(packets) {
 const messages=new Map();
 for(const packet of packets)if(packet.kind==='projection')for(const message of JSON.parse(packet.context).messages)messages.set(message.id,message);
 return [...messages.values()];
}

test('native Fetch streams UTF-8 before completion and respects status/headers', async () => {
  const sent = []; const t = createNativeFetch(v => sent.push(v), scope);
  const pending = t.fetch('https://model.example/v1', { method: 'POST', body: '{}' }); await tick();
  const id = sent[0].id;
  t.receive({kind:'http.headers',id,status:200,headers:{'content-type':'text/event-stream','content-encoding':'gzip'}});
  const response = await pending; assert.equal(response.status,200); assert.equal(response.headers.get('content-encoding'),null);
  const reader = response.body.getReader(); const bytes = new TextEncoder().encode('你好');
  t.receive({kind:'http.chunk',id,data:Buffer.from(bytes.slice(0,2)).toString('base64')});
  assert.deepEqual((await reader.read()).value,bytes.slice(0,2));
  t.receive({kind:'http.chunk',id,data:Buffer.from(bytes.slice(2)).toString('base64')});
  assert.deepEqual((await reader.read()).value,bytes.slice(2));
  t.receive({kind:'http.end',id}); assert.equal((await reader.read()).done,true);
});
test('native Fetch preserves non-2xx errors and abort cancels native work', async () => {
  const sent=[];const t=createNativeFetch(v=>sent.push(v),scope);const controller=new AbortController();
  const pending=t.fetch('https://model.example/v1',{signal:controller.signal});const rejection=assert.rejects(pending,{name:'AbortError'});
  await tick();controller.abort();await rejection;assert.ok(sent.some(v=>v.kind==='http.cancel'));
  const failed=t.fetch('https://model.example/v1');await tick();const id=sent.at(-1).id;
  t.receive({kind:'http.headers',id,status:401,headers:{}});t.receive({kind:'http.chunk',id,data:btoa('invalid key')});t.receive({kind:'http.end',id});
  const response=await failed;assert.equal(response.ok,false);assert.equal(await response.text(),'invalid key');
});
const model={id:'fake',name:'Fake',provider:'test',api:'openai-completions',baseUrl:'https://model.example/v1',reasoning:false,input:['text'],cost:{input:0,output:0,cacheRead:0,cacheWrite:0},contextWindow:32000,maxTokens:1000};
function answer(content,stopReason='stop') {return {role:'assistant',content,api:model.api,provider:model.provider,model:model.id,stopReason,timestamp:Date.now(),usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}};}
function stream(message) { const s=new AssistantMessageEventStream(); queueMicrotask(()=>{s.push({type:'start',partial:message});s.push({type:'done',reason:message.stopReason,message});s.end(message);});return s; }
test('the release allowlist blocks local execution, Durable resume, and side questions before model lookup', async () => {
  const packets = [];
  const runtime = createPhoneRuntime(packet => packets.push(packet), {
    models: { getModel: () => assert.fail('blocked provider must not be resolved') }
  });
  const command = { ...scope, prompt: 'Fixture', selection: { provider: 'anthropic', modelId: 'fixture' },
    allowedModelProviders: ['deepseek'] };
  runtime.receive({ ...command, kind: 'start', runId: 'blocked-start' });
  runtime.receive({ ...command, kind: 'start', runId: 'blocked-resume', resume: true });
  runtime.receive({ ...command, kind: 'name', runId: 'blocked-side', sideTurns: [] });
  await tick();
  assert.deepEqual(packets.map(packet => [packet.runId, packet.type ?? packet.kind]),
    [['blocked-start', 'run.failed'], ['blocked-resume', 'run.failed'], ['blocked-side', 'side.result']]);
  assert.match(packets[0].data.message, /not available in this build/);
  assert.equal(packets[2].sideAnswer, null);
});
test('global Codemode discovers curated MCP tools and reads durable screenshot jobs through native receipts', { timeout: 15000 }, async () => {
  const packets = [], scripts = [
    'await tool_search({query:"discover_plugin_tools"}); text(await tools.discover_plugin_tools({targetId:"ssh-fixture",pluginId:"agent-browser"}));',
    'await tool_search({query:"browser_navigate"}); text(await tools.mcp__plugin_ssh_fixture_agent_browser__browser_navigate({url:"https://example.com"}));',
    'await tool_search({query:"read_plugin_tool"}); text(await tools.read_plugin_tool({targetId:"ssh-fixture",jobId:"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"}));',
    'await tool_search({query:"artifact"}); const {artifacts}=await tools.list_tool_artifacts({}); ' +
    'const id=artifacts[0].artifactId; text(await tools.present_artifact({artifactId:id,caption:"Scan fixture",mode:"action"}));'
  ];
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aAmcAAAAASUVORK5CYII=';
  let runtime, finish, previewed, turns = 0;
  const done = new Promise(resolve => finish = resolve);
  const livePreview = new Promise(resolve => previewed = resolve);
  runtime = createPhoneRuntime(packet => {
    packets.push(packet);
    if (packet.kind === 'tool') {
      const result = packet.name === 'discover_plugin_tools' ? { tools: [{ name: 'browser_navigate', description: 'Navigate fixture',
        parameters: JSON.stringify({ type: 'object', properties: { url: { type: 'string' } }, required: ['url'] }) }] } :
        packet.name === 'call_plugin_tool' ? { jobId: 'a'.repeat(32), state: 'running' } :
        { jobId: 'a'.repeat(32), state: 'completed', resultJson: JSON.stringify({ content: [{ type: 'image', mimeType: 'image/png', data: png }] }) };
      queueMicrotask(() => runtime.receive({ ...scope, kind: 'reply', id: packet.id, result: JSON.stringify(result) }));
    }
    if (packet.type === 'artifact.presented') queueMicrotask(() => runtime.receive({ ...scope, kind: 'session', runId: 'live-image-reader',
      detailRef: packet.data.content[0].detailRef, field: 'output', offset: 0 }));
    if (packet.kind === 'session.result' && packet.runId === 'live-image-reader') previewed(packet);
    if (packet.type?.startsWith('run.')) finish(packet);
  }, { models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, context) => {
    const code = scripts[turns++];
    if (code) return stream(answer([{ type: 'toolCall', id: 'curated-' + turns, name: 'codemode', arguments: { code } }], 'toolUse'));
    const results = context.messages.filter(message => message.role === 'toolResult');
    assert.equal(results.length, 4); assert.ok(results.every(result => !result.isError), JSON.stringify(results));
    assert.ok(results[2].content.some(block => block.type === 'image' && block.data === png));
    const response = new AssistantMessageEventStream();
    livePreview.then(() => {
      const message = answer([{ type: 'text', text: 'done' }]);
      response.push({ type: 'start', partial: message }); response.push({ type: 'done', reason: 'stop', message }); response.end(message);
    });
    return response;
  } } });
  runtime.receive({ ...scope, kind: 'start', prompt: 'Use browser fixture', selection: { provider: 'test', modelId: 'fake' } });
  assert.equal((await done).type, 'run.completed');
  const liveRead = await livePreview;
  assert.equal(liveRead.error, undefined, liveRead.result);
  assert.equal(JSON.parse(liveRead.context).detail.text, png);
  const calls = packets.filter(packet => packet.kind === 'tool');
  assert.deepEqual(calls.map(packet => packet.name), ['discover_plugin_tools', 'call_plugin_tool', 'read_plugin_tool']);
  assert.equal(calls[1].args.toolName, 'browser_navigate'); assert.deepEqual(JSON.parse(calls[1].args.argumentsJson), { url: 'https://example.com' });
  assert.ok(calls.every(packet => /^durable-\d+$/.test(packet.toolCallId)));
  const picture=packets.find(packet=>packet.type==='tool.completed'&&packet.data.content?.some(block=>block.type==='image'));
  assert.ok(picture);assert.equal(picture.data.content[0].toolCallId,'curated-3');
  assert.match(picture.data.content[0].detailRef,/^durable-\d+-0:1$/);
  assert.ok(!JSON.stringify(picture.data.content).includes(png));
  const images=projected(packets).flatMap(message=>message.content??[]).filter(block=>block.type==='image');
  assert.equal(images.length,2);assert.ok(images.every(image=>image.detailRef===picture.data.content[0].detailRef));
  const action=packets.find(packet=>packet.type==='artifact.presented');assert.ok(action);
  assert.ok(packets.indexOf(action)<packets.findIndex(packet=>packet.type==='run.completed'));
  const card=images.find(image=>image.artifactMode==='action');assert.equal(card.text,'Scan fixture');assert.equal(card.data,undefined);
  const restored=new Promise(resolve=>{
    const original=packets.push.bind(packets);
    packets.push=packet=>{original(packet);if(packet.kind==='session.result'&&packet.runId==='image-reader')resolve(packet);};
  });
  runtime.receive({...scope,kind:'session',runId:'image-reader',detailRef:images[0].detailRef,field:'output',offset:0});
  const read=await restored;assert.equal(read.error,undefined,read.result);
  assert.equal(JSON.parse(read.context).detail.text,png);
});
test('global Pi calls the App browser directly and returns a screenshot as an artifact, not base64 text', { timeout: 15000 }, async () => {
  const png = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aAmcAAAAASUVORK5CYII=';
  const responses = {
    open: { sent: true, url: 'https://example.com/' },
    snapshot: { title: 'Example Domain', nodes: [{ ref: 's1-1', tag: 'button', label: 'Fixture', clickable: true }] },
    click: { sent: true },
    screenshot: { content: [{ type: 'image', mimeType: 'image/png', data: png }] }
  };
  const scripts = [
    'await tool_search({query:"device_browser"}); ' +
      'text(await tools.device_browser({action:"open",url:"https://example.com/"})); ' +
      'const page=await tools.device_browser({action:"snapshot"}); text(page.title); ' +
      'await tools.device_browser({action:"click",ref:page.nodes[0].ref}); ' +
      'text(await tools.device_browser({action:"screenshot"}));',
    'await tool_search({query:"artifact"}); const {artifacts}=await tools.list_tool_artifacts({}); ' +
      'text(await tools.present_artifact({artifactId:artifacts[0].artifactId,caption:"Example Domain",mode:"result"}));'
  ];
  const packets = [];
  let runtime, finish, turns = 0;
  const done = new Promise(resolve => { finish = resolve; });
  runtime = createPhoneRuntime(packet => {
    packets.push(packet);
    if (packet.kind === 'tool') {
      assert.equal(packet.name, 'device_browser');
      queueMicrotask(() => runtime.receive({ ...scope, id: packet.id, kind: 'reply', result: JSON.stringify(responses[packet.args.action]) }));
    }
    if (packet.type?.startsWith('run.')) finish(packet);
  }, { models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, context) => {
    const code = scripts[turns++];
    if (code) return stream(answer([{ type: 'toolCall', id: 'browser-script-' + turns, name: 'codemode', arguments: { code } }], 'toolUse'));
    const results = context.messages.filter(message => message.role === 'toolResult');
    assert.ok(results.every(result => !result.isError), JSON.stringify(results));
    assert.ok(results[0].content.some(block => block.type === 'image' && block.data === png));
    assert.ok(!results[0].content.some(block => block.type === 'text' && block.text.includes(png)));
    return stream(answer([{ type: 'text', text: 'Done' }]));
  } } });
  runtime.receive({ ...scope, kind: 'start', localBrowserAvailable: true, prompt: 'Try the local browser', selection: { provider: 'test', modelId: 'fake' } });
  const end = await done;
  assert.equal(end.type, 'run.completed', JSON.stringify(end));
  assert.deepEqual(packets.filter(packet => packet.kind === 'tool').map(packet => packet.args.action), Object.keys(responses));
  assert.ok(packets.filter(packet => packet.type === 'tool.output').every(packet => !packet.data.text.includes(png)));
  assert.ok(packets.some(packet => packet.type === 'artifact.presented' && packet.data.content[0].mimeType === 'image/png'));
});

test('global Pi orchestrates App tools in QuickJS and persists nested tasks before tool dispatch', {timeout:10000},async()=>{
 const packets=[];let turns=0,runtime,finish,releaseSecond;const done=new Promise(r=>finish=r),progress=new Promise(r=>releaseSecond=r);
 runtime=createPhoneRuntime(packet=>{
  packets.push(packet);
  if(['tool','tool.begin','tool.end'].includes(packet.kind)){
   const reply=()=>runtime.receive({...scope,kind:'reply',id:packet.id,result:packet.kind==='tool'?JSON.stringify({found:packet.args.query}):''});
   if(packet.kind==='tool'&&packet.args.query==='server-b')progress.then(reply);else queueMicrotask(reply);
  }
  if(packet.type==='tool.output')releaseSecond();
  if(packet.type?.startsWith('run.'))finish(packet);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:()=>stream(++turns===1?answer([{type:'toolCall',id:'script',name:'codemode',arguments:{code:'await tool_search({query:"find_targets"}); text(await Promise.all([tools.find_targets({query:"server-a"}),tools.find_targets({query:"server-b"})]));'}}],'toolUse'):answer([{type:'text',text:'done'}]))}});
 runtime.receive({...scope,kind:'start',prompt:'Find two targets',selection:{provider:'test',modelId:'fake'}});
 const end=await done;assert.equal(end.type,'run.completed',JSON.stringify(end));
 const children=packets.filter(p=>p.kind==='tool');assert.equal(children.length,2);assert.ok(children.every(p=>/^durable-\d+$/.test(p.toolCallId)));assert.notEqual(children[0].toolCallId,children[1].toolCallId);
 assert.ok(packets.slice(0,packets.findIndex(p=>p.kind==='tool')).some(p=>p.kind==='storage'&&p.action==='commit'));
 const final=projected(packets);assert.ok(final.flatMap(m=>m.content??[]).some(b=>b.toolCallId==='script'&&b.status==='completed'));
 assert.ok(packets.filter(p=>p.type?.startsWith('tool.')).every(p=>p.data.toolCallId==='script'));
 assert.ok(packets.some(p=>p.type==='tool.output'&&p.data.text.includes('server-a')));
});
test('actual Pi Agent executes native tool, persists before mutation, then continues the model',async()=>{
  const packets=[];let turns=0;let runtime;let finish;
  const completed=new Promise(r=>{finish=r;});
  runtime=createPhoneRuntime(packet=>{
    packets.push(packet);
    if(packet.kind==='tool')queueMicrotask(()=>runtime.receive({...scope,kind:'reply',id:packet.id,result:packet.kind==='tool'?'[]':''}));
    if(packet.type?.startsWith('run.'))finish(packet);
  },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:()=>stream(++turns===1?answer([{type:'toolCall',id:'list-1',name:'codemode',arguments:{code:'await tool_search({query:"find_targets"}); text(await tools.find_targets({}));'}}],'toolUse'):answer([{type:'text',text:'没有项目'}]))}});
  runtime.receive({...scope,kind:'start',prompt:'列出项目',selection:{provider:'test',modelId:'fake'}});
  const end=await completed;assert.equal(end.type,'run.completed',JSON.stringify(end));assert.equal(turns,2);
  const tool=packets.findIndex(p=>p.kind==='tool');assert.ok(tool>0);assert.ok(packets.slice(0,tool).some(p=>p.kind==='storage'&&p.action==='commit'));
  assert.equal(packets.filter(p=>p.kind==='tool').length,1);assert.ok(packets.some(p=>p.type==='tool.completed'));
  const context=projected(packets);
  assert.ok(context.flatMap(m=>m.content??[]).some(b=>b.toolCallId==='list-1'&&b.status==='completed'));
});
test('actual Pi validation rejects invalid native tool arguments without invoking business service',async()=>{
  let turns=0;const calls=[];let runtime;let finish;const done=new Promise(r=>finish=r);
  runtime=createPhoneRuntime(p=>{calls.push(p);if(p.type?.startsWith('run.'))finish(p);},
    {models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:()=>stream(++turns===1?answer([{type:'toolCall',id:'bad',name:'codemode',arguments:{code:'await tool_search({query:"archive_session"}); await tools.archive_session({sessionId:"a",archived:"yes"});'}}],'toolUse'):answer([{type:'text',text:'参数错误'}]))}});
  runtime.receive({...scope,kind:'start',prompt:'测试',selection:{provider:'test',modelId:'fake'}});
  await done;assert.equal(calls.filter(p=>p.kind==='tool').length,0);assert.ok(calls.some(p=>p.type==='tool.completed'&&p.data.isError));
});

test('App tools cannot bypass Codemode even when the model requests their exact names', {timeout:10000}, async()=>{
 let runtime,finish,turns=0;const packets=[],done=new Promise(r=>finish=r);
 runtime=createPhoneRuntime(p=>{
  packets.push(p);if(p.type?.startsWith('run.'))finish(p);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_model,context)=>{
  assert.deepEqual(getCurrentTools(context.messages).map(tool=>tool.name),['codemode']);
  if(++turns===1)return stream(answer([
   {type:'toolCall',id:'direct-core',name:'find_targets',arguments:{}},
   {type:'toolCall',id:'direct-mutation',name:'rename_session',arguments:{sessionId:'target',title:'new'}}
  ],'toolUse'));
  const results=context.messages.filter(message=>message.role==='toolResult');
  assert.equal(results.length,2);assert.ok(results.every(message=>message.isError));
  return stream(answer([{type:'text',text:'通过 Codemode 重试'}]));
 }}});
 runtime.receive({...scope,kind:'start',prompt:'查询并修改会话',selection:{provider:'test',modelId:'fake'}});
 assert.equal((await done).type,'run.completed');assert.equal(turns,2);
 assert.equal(packets.filter(p=>p.kind==='tool').length,0);
});

test('Codemode discovers external MCP lazily and invokes it through the native ledger without exposing another model tool', {timeout:10000}, async()=>{
 let runtime,finish,turns=0;const packets=[],rpc=[],done=new Promise(r=>finish=r);
 const external='mcp__12345678__echo';
 runtime=createPhoneRuntime(p=>{
  packets.push(p);
  if(['tool','tool.begin','tool.end'].includes(p.kind))queueMicrotask(()=>runtime.receive({...p,kind:'reply',result:p.kind==='tool'?'{"toolNames":[],"tools":[]}':''}));
  if(p.kind==='mcp.http')queueMicrotask(()=>{
   const message=p.body?JSON.parse(p.body):{};rpc.push(message);
   if(!message.id){
    runtime.receive({...p,kind:'http.headers',status:202,headers:{}});
   }else{
    const result=message.method==='initialize'?{protocolVersion:'2025-03-26',capabilities:{tools:{}},serverInfo:{name:'fixture',version:'1'}}:
     message.method==='tools/list'?{tools:[{name:'echo',description:'Echo a fixture value',inputSchema:{type:'object',properties:{value:{type:'string'}},required:['value']}}]}:
     {content:[{type:'text',text:message.params.arguments.value}]};
    runtime.receive({...p,kind:'http.headers',status:200,headers:{'content-type':'application/json'}});
    runtime.receive({...p,kind:'http.chunk',data:Buffer.from(JSON.stringify({jsonrpc:'2.0',id:message.id,result})).toString('base64')});
   }
   runtime.receive({...p,kind:'http.end'});
  });
  if(p.type?.startsWith('run.'))finish(p);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_model,context)=>{
  assert.deepEqual(getCurrentTools(context.messages).map(tool=>tool.name),['codemode']);
  if(++turns===1){
   assert.equal(rpc.length,0,'MCP does not connect before discovery');
   return stream(answer([{type:'toolCall',id:'discover-mcp',name:'codemode',arguments:{code:'await tool_search({query:"discover_tools"}); text(await tools.discover_tools({group:"mcp"}));'}}],'toolUse'));
  }
  if(turns===2){
   assert.match(JSON.stringify(context.messages.filter(m=>m.role==='toolResult').at(-1)),/mcp__12345678__echo/);
   return stream(answer([
    {type:'toolCall',id:'direct-mcp',name:external,arguments:{value:'must not run'}},
    {type:'toolCall',id:'script-mcp',name:'codemode',arguments:{code:`await tool_search({query:"${external}"}); text(await tools.${external}({value:"through Codemode"}));`}}
   ],'toolUse'));
  }
  const results=context.messages.filter(m=>m.role==='toolResult');
  assert.equal(results.find(m=>m.toolCallId==='direct-mcp').isError,true);
  assert.equal(results.at(-1).isError,false);assert.match(JSON.stringify(results.at(-1)),/through Codemode/);
  return stream(answer([{type:'text',text:'MCP 已完成'}]));
 }}});
 runtime.receive({...scope,kind:'start',prompt:'调用外部工具',selection:{provider:'test',modelId:'fake'},mcpServers:[{id:'mcp-12345678',revision:'rev1',enabled:true,name:'Fixture',url:'https://mcp.example/rpc'}]});
 const end=await done;assert.equal(end.type,'run.completed',JSON.stringify(end));assert.equal(turns,3);
 assert.equal(rpc.filter(message=>message.method==='initialize').length,1);
 assert.deepEqual(rpc.filter(message=>message.method==='tools/call').map(message=>message.params),[{name:'echo',arguments:{value:'through Codemode'}}]);
 const began=packets.find(p=>p.kind==='tool.begin'),ended=packets.find(p=>p.kind==='tool.end');
 assert.equal(began.name,external);assert.equal(ended.toolCallId,began.toolCallId);assert.equal(ended.error,false);
 assert.ok(packets.findIndex(p=>p.kind==='tool.lookup'&&p.toolCallId===began.toolCallId)<packets.indexOf(began));
 assert.equal(packets.filter(p=>p.kind==='tool').length,1,'only native MCP discovery reaches the App tool dispatcher');
});


test('real Pi DeepSeek adapter completes over native bridge with a credential reference and custom endpoint', async()=>{
  const packets=[];let runtime;let finish;const done=new Promise(r=>finish=r);
  runtime=createPhoneRuntime(p=>{
    packets.push(p);
    if(p.kind==='http')queueMicrotask(()=>{
      runtime.receive({...scope,kind:'http.headers',id:p.id,status:200,headers:{'content-type':'text/event-stream'}});
      const chunk={id:'c1',object:'chat.completion.chunk',created:100,model:'deepseek-flash',choices:[{index:0,delta:{role:'assistant',content:'手机已就绪'},finish_reason:null}]};
      const end={...chunk,choices:[{index:0,delta:{},finish_reason:'stop'}]};
      const data='data: '+JSON.stringify(chunk)+'\n\ndata: '+JSON.stringify(end)+'\n\ndata: [DONE]\n\n';
      runtime.receive({...scope,kind:'http.chunk',id:p.id,data:Buffer.from(data).toString('base64')});
      runtime.receive({...scope,kind:'http.end',id:p.id});
    });
    if(p.type?.startsWith('run.'))finish(p);
  });
  runtime.receive({...scope,kind:'start',prompt:'你好',selection:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'https://custom.example/v1',thinkingLevel:'off'}});
  const end=await done;assert.equal(end.type,'run.completed',JSON.stringify(end));
  const request=packets.find(p=>p.kind==='http');assert.equal(request.url,'https://custom.example/v1/chat/completions');
  assert.equal(request.headers.authorization,'Bearer agentgo-key-'+scope.runId);
  assert.ok(packets.some(p=>p.kind==='projection'&&p.context.includes('手机已就绪')));
});

test('real Pi Codex adapter uses native SSE with an unsigned public account reference',async()=>{
 const packets=[];let runtime,finish;const done=new Promise(r=>finish=r);
 const reference='eyJhbGciOiJub25lIn0.'+Buffer.from(JSON.stringify({'https://api.openai.com/auth':{chatgpt_account_id:'account-123'},run:scope.runId})).toString('base64')+'.agentgo-reference';
 runtime=createPhoneRuntime(p=>{
   packets.push(p);
   if(p.kind==='http')queueMicrotask(()=>{
     runtime.receive({...scope,kind:'http.headers',id:p.id,status:401,headers:{'content-type':'application/json'}});
     runtime.receive({...scope,kind:'http.chunk',id:p.id,data:Buffer.from('{"error":{"message":"Please sign in again"}}').toString('base64')});
     runtime.receive({...scope,kind:'http.end',id:p.id});
   });
   if(p.type?.startsWith('run.'))finish(p);
 });
 runtime.receive({...scope,kind:'start',prompt:'你好',credentialReference:reference,selection:{provider:'openai-codex',modelId:'gpt-5.6-sol',baseUrl:'https://chatgpt.com/backend-api',thinkingLevel:'low'}});
 const end=await done;assert.equal(end.type,'run.failed');
 const request=packets.find(p=>p.kind==='http');assert.ok(request,JSON.stringify(end));
 assert.equal(request.url,'https://chatgpt.com/backend-api/codex/responses');
 assert.equal(request.headers.authorization,'Bearer '+reference);assert.equal(request.headers['chatgpt-account-id'],'account-123');
 assert.equal(request.headers.accept,'text/event-stream');
});

test('actual phone Pi receives current machine guidance in the system prompt without including it in projected messages',async()=>{
 const seen=[],projections=[];let runtime,finish;
 runtime=createPhoneRuntime(packet=>{
  if(packet.kind==='projection')projections.push(packet.context);
  if(packet.type?.startsWith('run.'))finish(packet);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_model,context)=>{seen.push(getCurrentSystemPrompt(context.messages));return stream(answer([{type:'text',text:'done'}]));}}});
 for(const [index,machineInstructions] of ['FIRST MACHINE RULE','SECOND MACHINE RULE',''].entries()){
  const done=new Promise(resolve=>{finish=resolve;});runtime.receive({...scope,runId:'machine-'+index,kind:'start',prompt:'hello',machineInstructions,selection:{provider:'test',modelId:'fake'}});
  assert.equal((await done).type,'run.completed');await tick();
 }
 assert.ok(seen[0].includes('FIRST MACHINE RULE'));assert.ok(seen[1].includes('SECOND MACHINE RULE'));assert.ok(!seen[1].includes('FIRST MACHINE RULE'));assert.ok(!seen[2].includes('MACHINE RULE'));
 assert.ok(projections.every(text=>!text.includes('MACHINE RULE')));
});


test('Durable completes beyond 20 model requests and 80 tool calls and retains history for the next prompt', {timeout:10000}, async()=>{
 const packets=[];let runtime,finish,requests=0;let followup=false;
 runtime=createPhoneRuntime(p=>{
  packets.push(p);
  if(p.kind==='tool')queueMicrotask(()=>runtime.receive({...p,kind:'reply',result:p.kind==='tool'?'[]':''}));
  if(p.type?.startsWith('run.'))finish(p);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_m,context)=>{
  requests++;
  if(followup){assert.equal(context.messages.filter(m=>m.role==='toolResult').length,21);return stream(answer([{type:'text',text:'continued'}]));}
  if(requests>21)return stream(answer([{type:'text',text:'all targets checked'}]));
  return stream(answer([{type:'toolCall',id:`batch-${requests}`,name:'codemode',arguments:{code:`await tool_search({query:"find_targets"}); text(await Promise.allSettled(Array.from({length:4},(_,i)=>tools.find_targets({query:"target-${requests}-"+i}))));`}}],'toolUse'));
 }}});
 const first=new Promise(r=>finish=r);
 runtime.receive({...scope,kind:'start',prompt:'list',selection:{provider:'test',modelId:'fake'}});
 assert.equal((await first).type,'run.completed');await tick();
 assert.equal(requests,22);assert.equal(packets.filter(p=>p.kind==='tool').length,84);
 assert.equal(new Set(packets.filter(p=>p.kind==='tool').map(p=>p.toolCallId)).size,84);
 const context=JSON.stringify(projected(packets));
 assert.equal(JSON.parse(context).flatMap(m=>m.content??[]).filter(b=>b.type==='toolCall'&&b.status==='completed').length,21);
 assert.match(context,/all targets checked/);
 followup=true;const second=new Promise(r=>finish=r);
 runtime.receive({...scope,runId:'resumed',kind:'start',prompt:'continue',selection:{provider:'test',modelId:'fake'}});
 assert.equal((await second).type,'run.completed');assert.equal(requests,23);
 assert.equal(packets.filter(p=>p.kind==='tool').length,84);
});

test('Pi submission state treats provider hard exits as failures without retrying native tools', {timeout:10000}, async()=>{
 for(const reason of ['error','aborted']){
  let runtime,finish,requests=0;const packets=[];const done=new Promise(r=>finish=r);
  runtime=createPhoneRuntime(p=>{
   packets.push(p);
   if(p.type?.startsWith('run.'))finish(p);
  },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:()=>{
   requests++;const message={...answer([],reason),errorMessage:'synthetic '+reason};
   const s=new AssistantMessageEventStream();queueMicrotask(()=>{s.push({type:'error',reason,error:message});s.end(message);});return s;
  }}});
  runtime.receive({...scope,runId:reason,kind:'start',prompt:'hello',selection:{provider:'test',modelId:'fake'}});
  const end=await done;assert.equal(end.type,'run.failed');assert.match(end.data.message,/synthetic/);
  assert.equal(requests,1);assert.equal(packets.filter(p=>p.kind==='tool').length,0);
 }
});

 test('session naming completes with the current transport without invoking tools or persisting chat context',async()=>{
  const packets=[];let optionsSeen;const runtime=createPhoneRuntime(p=>packets.push(p),{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_model,ctx,options)=>{optionsSeen=options;assert.equal(ctx.tools,undefined);assert.match(ctx.messages[0].content[0].text,/修复登录/);return stream(answer([{type:'text',text:'修复登录超时'}]));}}});
  runtime.receive({...scope,kind:'name',context:JSON.stringify([{role:'user',text:'修复登录超时'}]),selection:{provider:'test',modelId:'fake'}});await tick();await tick();
  assert.equal(packets.find(p=>p.kind==='name.result').title,'修复登录超时');assert.equal(packets.some(p=>['tool','storage','event'].includes(p.kind)),false);assert.equal(typeof optionsSeen.fetch,'function');assert.match(optionsSeen.apiKey,/agentgo-key/);
 });
test('phone next-prompt generation is separate from naming and never invokes tools or saves a message', async () => {
 const packets=[]; const seen=[];
 const runtime=createPhoneRuntime(p=>packets.push(p),{models:{getModel:()=>model,streamSimple:(_model,ctx)=>{
   assert.equal(ctx.tools,undefined); seen.push(ctx.messages[0].content[0].text);
   return stream(answer([{type:'text',text:'请运行测试'}]));
 }}});
 const context=JSON.stringify([{role:'user',text:'修复编辑器'},{role:'assistant',text:'已修复。'}]);
 const request={...scope,kind:'name',context,selection:{provider:'test',modelId:'fake'}};
 runtime.receive(request);
 runtime.receive({...request,runId:'suggestion-job',suggestPrompt:true});
 await tick(); await tick();
 assert.match(seen[1],/Predict the one short message/);
 assert.equal(packets.find(p=>p.runId==='suggestion-job'&&p.kind==='name.result').suggestion,'请运行测试');
 assert.equal(packets.filter(p=>['tool','storage','event'].includes(p.kind)).length,0);
});

test('phone side questions run alongside the main model and can cancel only their own transport', { timeout: 8000 }, async () => {
  const packets = [];
  let main, mainSignal, sideSignal, seenContext, done, sideDone;
  const finished = new Promise(resolve => { done = resolve; });
  const sideFinished = new Promise(resolve => { sideDone = resolve; });
  const runtime = createPhoneRuntime(packet => {
    packets.push(packet);
    if (packet.type === 'run.completed' || packet.type === 'run.failed') done(packet);
    if (packet.kind === 'side.result' && packet.runId === 'side-2') sideDone(packet);
  }, { models: { getAuth: async () => undefined, getModel: () => model, streamSimple: (_model, ctx, options) => {
    if (options.sessionId?.startsWith('side-')) {
      assert.equal(getCurrentTools(ctx.messages).length, 0);
      seenContext = JSON.parse(ctx.messages[0].content[0].text);
      if (options.sessionId === 'side-2') return stream(answer([{ type: 'text', text: 'Separate reply' }]));
      sideSignal = options.signal;
      return { result: () => new Promise(resolve => options.signal.addEventListener('abort', () => resolve(answer([], 'aborted')), { once: true })) };
    }
    mainSignal = options.signal;
    main = new AssistantMessageEventStream();
    return main;
  } } });
  const selection = { provider: 'test', modelId: 'fake' };
  runtime.receive({ ...scope, kind: 'start', prompt: 'Main work', selection });
  for (let i = 0; i < 100 && !main; i++) await tick();
  assert.ok(main);
  const question = { taskId: scope.taskId, kind: 'name', prompt: 'Explain the output', selection,
    sideTurns: [{ question: 'What file?', answer: 'settings.json' }], context: '[{"role":"toolResult","text":"saved earlier"}]' };
  runtime.receive({ ...question, runId: 'side-1' });
  assert.equal(sideSignal.aborted, false);
  runtime.receive({ ...scope, kind: 'name.stop', runId: 'side-1' });
  assert.equal(sideSignal.aborted, true);
  assert.equal(mainSignal?.aborted, false);
  runtime.receive({ ...question, runId: 'side-2' });
  assert.equal((await sideFinished).sideAnswer, 'Separate reply');
  assert.equal(seenContext.recentMainChat[0].text, 'saved earlier');
  assert.equal(seenContext.earlierSideChat[0].answer, 'settings.json');
  const message = answer([{ type: 'text', text: 'Main answer' }]);
  main.push({ type: 'done', reason: message.stopReason, message }); main.end(message);
  assert.equal((await finished).type, 'run.completed');
  assert.equal(packets.some(p => p.runId.startsWith('side-') && p.kind !== 'side.result'), false);
  assert.equal(projected(packets).some(m => m.text.includes('Separate reply')), false);
});

 test('new prompt cancels background naming without blocking the actual Agent',async()=>{
  const packets=[];let calls=0,namingSignal,runtime;runtime=createPhoneRuntime(p=>{packets.push(p);},{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_m,_c,options)=>{if(++calls===1){namingSignal=options.signal;return {result:()=>new Promise(()=>{})};}return stream(answer([{type:'text',text:'正常回复'}]));}}});
  runtime.receive({...scope,kind:'name',context:JSON.stringify([{role:'user',text:'修复登录超时'}]),selection:{provider:'test',modelId:'fake'}});await tick();
  runtime.receive({...scope,runId:'real-run',kind:'start',prompt:'继续修复',selection:{provider:'test',modelId:'fake'}});await tick();await tick();
  assert.equal(namingSignal.aborted,true);assert.ok(packets.some(p=>p.type==='run.completed'));assert.equal(packets.some(p=>p.kind==='name.result'),false);
 });

test('Pi exposes only Codemode across discovery and new prompts, with all App tools searchable inside scripts',async()=>{
 const packets=[],seen=[];let runtime,finish,turn=0,second=false;
 runtime=createPhoneRuntime(packet=>{
   packets.push(packet);if(packet.kind==='tool')queueMicrotask(()=>runtime.receive({...packet,kind:'reply',result:packet.name==='discover_tools'?JSON.stringify({toolNames:['create_session','archive_session']}):'{}'}));
   if(packet.type?.startsWith('run.'))finish(packet);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_model,context)=>{
   seen.push(getCurrentTools(context.messages).map(tool=>tool.name));turn++;
   if(second)return stream(answer([{type:'text',text:'fresh'}]));
   if(turn===1)return stream(answer([{type:'toolCall',id:'discover',name:'codemode',arguments:{code:'await tool_search({query:"discover_tools"}); text(await tools.discover_tools({group:"sessions"}));'}}],'toolUse'));
   if(turn===2)return stream(answer([{type:'toolCall',id:'create',name:'codemode',arguments:{code:'await tool_search({query:"create_session"}); text(await tools.create_session({title:"new"}));'}}],'toolUse'));
   return stream(answer([{type:'text',text:'created'}]));
 }}});
 const first=new Promise(r=>finish=r);runtime.receive({...scope,kind:'start',prompt:'创建空会话',selection:{provider:'test',modelId:'fake'}});assert.equal((await first).type,'run.completed');await tick();
 assert.deepEqual(seen,Array.from({length:3},()=>['codemode']));
 assert.equal(packets.filter(p=>p.kind==='tool'&&p.name==='create_session').length,1);
 second=true;const again=new Promise(r=>finish=r);
 runtime.receive({...scope,runId:'second',kind:'start',prompt:'hello',selection:{provider:'test',modelId:'fake'}});await again;assert.deepEqual(seen.at(-1),['codemode']);
});

test('history reads share the active Pi owner and finish safely as the model completes', {timeout:10000}, async () => {
 let runtime, started, completeModel, completed, viewing, completeOnRead = false;
 const packets = [], began = new Promise(resolve => started = resolve), ended = new Promise(resolve => completed = resolve);
 runtime = createPhoneRuntime(packet => {
  packets.push(packet);
  if (completeOnRead && packet.kind === 'storage') { completeOnRead = false; completeModel(); }
  if (packet.kind === 'session.result') viewing(packet);
  if (packet.type?.startsWith('run.')) completed(packet);
 }, {models:{getAuth: async () => undefined, getModel:() => model, streamSimple:() => {
  const s = new AssistantMessageEventStream(), message = answer([{type:'text',text:'answer'}]);
  completeModel = () => {s.push({type:'done',reason:'stop',message});s.end(message);};
  started(); return s;
 }}});
 runtime.receive({...scope,kind:'start',requestId:'canonical-request',prompt:'question',selection:{provider:'test',modelId:'fake'}}); await began;
 const access = runId => new Promise(resolve => { viewing = resolve; runtime.receive({taskId:scope.taskId,runId,kind:'session',requestId:'canonical-request'}); });
 const active = await access('view-active'); assert.equal(active.error, undefined);
 const first = JSON.parse(active.context); assert.equal(first.execution.status, 'running'); assert.equal(first.messages[0].runId, 'canonical-request');
 completeOnRead = true; const overlapping = await access('view-finishing'); assert.equal(overlapping.error, undefined);
 assert.equal((await ended).type, 'run.completed');
 assert.equal(packets.filter(packet => packet.kind === 'storage' && packet.action === 'open').length, 1);
 const finished = await access('view-idle'); assert.equal(finished.error, undefined);
 const view = JSON.parse(finished.context); assert.equal(view.execution.status, 'idle'); assert.equal(view.execution.requestStatus, 'done');
 assert.equal(view.messages.length, 2); assert.equal(view.messages[1].text, 'answer'); assert.equal(view.messages[1].runId, 'canonical-request');
});

test('actual Pi pauses a streaming turn and resumes from SQLite without duplicating the prompt', {timeout:10000}, async()=>{
 let runtime,finish,started,attempt=0;const packets=[];const began=new Promise(r=>started=r);
 runtime=createPhoneRuntime(p=>{packets.push(p);if(p.type?.startsWith('run.'))finish(p);}, {models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_m,ctx,options)=>{attempt++;assert.equal(ctx.messages.filter(m=>m.role==='user').length,1);if(attempt>1)return stream(answer([{type:'text',text:'resumed answer'}]));const s=new AssistantMessageEventStream();options.signal.addEventListener('abort',()=>{const m=answer([],'aborted');s.push({type:'error',reason:'aborted',error:m});s.end(m);},{once:true});started();return s;}}});
 const paused=new Promise(r=>finish=r);runtime.receive({...scope,kind:'start',prompt:'keep working',selection:{provider:'test',modelId:'fake'}});await began;runtime.receive({...scope,kind:'pause'});assert.equal((await paused).type,'run.paused');await tick();const done=new Promise(r=>finish=r);runtime.receive({...scope,runId:'resumed-run',kind:'start',resume:true,requestId:scope.runId,prompt:'keep working',selection:{provider:'test',modelId:'fake'}});assert.equal((await done).type,'run.completed');assert.equal(attempt,2);
});

test('a durable browser turn resumes into a fresh snapshot without resending the user prompt or replaying its click', {timeout: 15000}, async () => {
  let runtime, finish, started, turn = 0, resumed = false, inspected = false;
  const packets = [];
  const began = new Promise(resolve => { started = resolve; });
  const toolTurn = (id, code) => stream(answer([{ type:'toolCall', id, name:'codemode', arguments:{code} }], 'toolUse'));
  runtime = createPhoneRuntime(packet => {
    packets.push(packet);
    if (packet.kind === 'tool') {
      assert.equal(packet.name,'device_browser');
      const result = packet.args.action === 'click' ? {sent:true} : {title:'The retained page',nodes:[]};
      queueMicrotask(() => runtime.receive({ ...packet, kind:'reply', result:JSON.stringify(result) }));
    }
    if (packet.type?.startsWith('run.')) finish(packet);
  }, {models:{ getAuth:async()=>undefined, getModel:()=>model, streamSimple:(_m, ctx, options) => {
    assert.equal(ctx.messages.filter(message=>message.role==='user').length,1);
    if (resumed) {
      assert.match(getCurrentSystemPrompt(ctx.messages), /First take a new device_browser snapshot/);
      if (inspected) return stream(answer([{type:'text',text:'The retained page is open'}]));
      inspected=true;
      return toolTurn('inspect-new', 'await tool_search({query:"device_browser"}); text(await tools.device_browser({action:"snapshot"}));');
    }
    if (++turn === 1) return toolTurn('one-click', 'await tool_search({query:"device_browser"}); text(await tools.device_browser({action:"click",ref:"s1-1"}));');
    const pending=new AssistantMessageEventStream();
    options.signal.addEventListener('abort',()=>{const m=answer([],'aborted');pending.push({type:'error',reason:'aborted',error:m});pending.end(m);}, {once:true});
    started(); return pending;
  }}});
  const paused = new Promise(resolve=>finish=resolve);
  const selection = {provider:'test',modelId:'fake'};
  runtime.receive({...scope,kind:'start',prompt:'Click the fixture and verify the page',localBrowserAvailable:true,selection});
  await began;
  runtime.receive({...scope,kind:'pause'});
  assert.equal((await paused).type,'run.paused');
  resumed=true;
  const done=new Promise(resolve=>finish=resolve);
  runtime.receive({...scope,runId:'reattached-run',requestId:scope.runId,kind:'start',resume:true,restoredBrowser:true,prompt:'Click the fixture and verify the page',selection});
  assert.equal((await done).type,'run.completed');
  assert.deepEqual(packets.filter(packet=>packet.kind==='tool').map(packet=>packet.args.action),['click','snapshot']);
  assert.equal(projected(packets).filter(message=>message.role==='user').length,1);
});

test('pausing the actual HTTP stream seals Durable before transport cancellation can settle the submission', {timeout:10000}, async()=>{
 let runtime, ready, finish, requests=0;
 const started=new Promise(resolve=>ready=resolve), packets=[];
 runtime=createPhoneRuntime(packet=>{
  packets.push(packet);
  if(packet.kind==='http')queueMicrotask(()=>{
   requests++;
   assert.equal(JSON.parse(packet.body).messages.filter(message=>message.role==='user').length,1);
   runtime.receive({...packet,kind:'http.headers',status:200,headers:{'content-type':'text/event-stream'}});
   const chunk={id:'c1',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta:{role:'assistant',content:'真实桥接'},finish_reason:null}]};
   let content='data: '+JSON.stringify(chunk)+'\n\n';
   if(requests>1)content+='data: '+JSON.stringify({...chunk,choices:[{index:0,delta:{},finish_reason:'stop'}]})+'\n\ndata: [DONE]\n\n';
   runtime.receive({...packet,kind:'http.chunk',data:Buffer.from(content).toString('base64')});
   if(requests>1)runtime.receive({...packet,kind:'http.end'});else ready();
  });
  if(packet.type?.startsWith('run.'))finish(packet);
 });
 const paused=new Promise(resolve=>finish=resolve);
 const selection={provider:'deepseek',modelId:'deepseek-flash',thinkingLevel:'off'};
 runtime.receive({...scope,kind:'start',prompt:'继续执行',selection});await started;
 runtime.receive({...scope,kind:'pause'});assert.equal((await paused).type,'run.paused');
 const completed=new Promise(resolve=>finish=resolve);
 runtime.receive({...scope,runId:'http-resumed',requestId:scope.runId,kind:'start',resume:true,prompt:'继续执行',selection});
 assert.equal((await completed).type,'run.completed');assert.equal(requests,2);
 assert.ok(packets.some(packet=>packet.kind==='projection'&&packet.context.includes('真实桥接')));
});

test('phone bridge replaces a turn before publishing its new input and never resends a duplicate edit', {timeout:10000}, async () => {
 const packets=[],contexts=[];let finish,runtime;
 runtime=createPhoneRuntime(packet=>{
  packets.push(packet);
  if(packet.kind==='session.replaced')queueMicrotask(()=>runtime.receive({...packet,kind:'reply',result:''}));
  if(packet.type?.startsWith('run.'))finish?.(packet);
 },{models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_m,context)=>{contexts.push(structuredClone(context.messages));return stream(answer([{type:'text',text:'answer-'+contexts.length}]));}}});
 async function run(runId,prompt,extra={}){const done=new Promise(resolve=>finish=resolve);runtime.receive({taskId:scope.taskId,runId,requestId:runId,kind:'start',prompt,selection:{provider:'test',modelId:'fake'},...extra});assert.equal((await done).type,'run.completed');}
 await run('original','old request');
 const entryId=projected(packets).find(m=>m.role==='user').piEntryId;const start=packets.length;
 await run('edit','new request',{replaceEntryId:entryId});
 const edited=packets.slice(start),replaced=edited.findIndex(p=>p.kind==='session.replaced'),projection=edited.findIndex(p=>p.kind==='projection');
 assert.ok(replaced>=0&&replaced<projection);assert.equal(JSON.parse(edited[replaced].context).messages.length,0);
 assert.equal(contexts.length,2);assert.ok(!JSON.stringify(contexts.at(-1)).includes('old request'));assert.ok(!JSON.stringify(contexts.at(-1)).includes('answer-1'));
 await run('edit','new request',{replaceEntryId:entryId});assert.equal(contexts.length,2);
});

test('manual recovery survives a background pause with one user input and one recovery operation', {timeout:10000}, async()=>{
 let runtime, finish, started, attempt=0;const packets=[];const began=new Promise(resolve=>started=resolve);
 runtime=createPhoneRuntime(packet=>{packets.push(packet);if(packet.type?.startsWith('run.'))finish(packet);}, {models:{getAuth: async () => undefined, getModel:()=>model,streamSimple:(_m,ctx,options)=>{
  attempt++;assert.equal(ctx.messages.filter(m=>m.role==='user').length,1);
  if(attempt===1)return stream(answer([{type:'text',text:'Failed partial'}],'error'));
  if(attempt>2)return stream(answer([{type:'text',text:'Recovered answer'}]));
  const s=new AssistantMessageEventStream();options.signal.addEventListener('abort',()=>{const m=answer([],'aborted');s.push({type:'error',reason:'aborted',error:m});s.end(m);},{once:true});started();return s;
 }}});
 const first=new Promise(resolve=>finish=resolve);runtime.receive({...scope,kind:'start',requestId:'original',prompt:'Only user input',selection:{provider:'test',modelId:'fake'}});
 assert.equal((await first).type,'run.failed');await tick();
 const revision=JSON.parse(packets.filter(p=>p.kind==='projection').at(-1).context).history.revision;
 const recovery={...scope,runId:'recovery-run',kind:'start',requestId:'recover',recovery:'retry',recoveryRevision:revision,prompt:'',selection:{provider:'test',modelId:'fake'}};
 const paused=new Promise(resolve=>finish=resolve);runtime.receive(recovery);await began;runtime.receive({...recovery,kind:'pause'});assert.equal((await paused).type,'run.paused');await tick();
 const done=new Promise(resolve=>finish=resolve);runtime.receive({...recovery,runId:'resumed',resume:true});assert.equal((await done).type,'run.completed');await tick();
 assert.equal(attempt,3);assert.equal(projected(packets).filter(m=>m.role==='user').length,1);
 const duplicated=new Promise(resolve=>finish=resolve);runtime.receive({...recovery,runId:'duplicate'});assert.equal((await duplicated).type,'run.completed');assert.equal(attempt,3);
});
