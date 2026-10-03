import { getCurrentSystemPrompt, getCurrentTools } from '@earendil-works/pi-ai';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createPhoneRuntime } from './phone-harness.mjs';
import { createNativeFetch } from '../src/transport.mjs';
import { AssistantMessageEventStream } from '@earendil-works/pi-ai';
const scope = { taskId: 'global-test', runId: 'run-test' };
const tick = () => new Promise(r => setTimeout(r, 0));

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
test('global Pi orchestrates App tools in QuickJS and commits parent and child receipts before continuing', {timeout:10000},async()=>{
 const packets=[];let turns=0,runtime,finish;const done=new Promise(r=>finish=r);
 runtime=createPhoneRuntime(packet=>{
  packets.push(packet);
  if(['checkpoint','tool','tool.begin','tool.end'].includes(packet.kind))queueMicrotask(()=>runtime.receive({...scope,kind:'reply',id:packet.id,result:packet.kind==='tool'?JSON.stringify({found:packet.args.query}):''}));
  if(packet.type?.startsWith('run.'))finish(packet);
 },{models:{getModel:()=>model,streamSimple:()=>stream(++turns===1?answer([{type:'toolCall',id:'script',name:'codemode',arguments:{code:'await tool_search({query:"find_targets"}); text(await Promise.all([tools.find_targets({query:"server-a"}),tools.find_targets({query:"server-b"})]));'}}],'toolUse'):answer([{type:'text',text:'done'}]))}});
 runtime.receive({...scope,kind:'start',prompt:'Find two targets',context:'[]',selection:{provider:'test',modelId:'fake'}});
 const end=await done;assert.equal(end.type,'run.completed',JSON.stringify(end));
 const children=packets.filter(p=>p.kind==='tool');assert.equal(children.length,2);assert.ok(children.every(p=>/^durable-\d+$/.test(p.toolCallId)));assert.notEqual(children[0].toolCallId,children[1].toolCallId);
 assert.ok(packets.slice(0,packets.findIndex(p=>p.kind==='tool')).some(p=>p.kind==='storage'&&p.action==='commit'));
 const final=JSON.parse(packets.filter(p=>p.kind==='checkpoint').at(-1).context);assert.ok(final.some(m=>m.role==='toolResult'&&m.toolCallId==='script'&&!m.isError));
});
test('actual Pi Agent executes native tool, persists before mutation, then continues the model',async()=>{
  const packets=[];let turns=0;let runtime;let finish;
  const completed=new Promise(r=>{finish=r;});
  runtime=createPhoneRuntime(packet=>{
    packets.push(packet);
    if(packet.kind==='checkpoint'||packet.kind==='tool')queueMicrotask(()=>runtime.receive({...scope,kind:'reply',id:packet.id,result:packet.kind==='tool'?'[]':''}));
    if(packet.type?.startsWith('run.'))finish(packet);
  },{models:{getModel:()=>model,streamSimple:()=>stream(++turns===1?answer([{type:'toolCall',id:'list-1',name:'find_targets',arguments:{}}],'toolUse'):answer([{type:'text',text:'没有项目'}]))}});
  runtime.receive({...scope,kind:'start',prompt:'列出项目',context:'[]',selection:{provider:'test',modelId:'fake'}});
  const end=await completed;assert.equal(end.type,'run.completed',JSON.stringify(end));assert.equal(turns,2);
  const tool=packets.findIndex(p=>p.kind==='tool');assert.ok(tool>0);assert.ok(packets.slice(0,tool).some(p=>p.kind==='storage'&&p.action==='commit'));
  assert.equal(packets.filter(p=>p.kind==='tool').length,1);assert.ok(packets.some(p=>p.type==='tool.completed'));
  const context=JSON.parse(packets.filter(p=>p.kind==='checkpoint').at(-1).context);
  assert.ok(context.some(m=>m.role==='toolResult'&&m.toolCallId==='list-1'));
});
test('actual Pi validation rejects invalid native tool arguments without invoking business service',async()=>{
  let turns=0;const calls=[];let runtime;let finish;const done=new Promise(r=>finish=r);
  runtime=createPhoneRuntime(p=>{calls.push(p);if(p.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...scope,kind:'reply',id:p.id}));if(p.type?.startsWith('run.'))finish(p);},
    {models:{getModel:()=>model,streamSimple:()=>stream(++turns===1?answer([{type:'toolCall',id:'bad',name:'archive_session',arguments:{sessionId:'a',archived:'yes'}}],'toolUse'):answer([{type:'text',text:'参数错误'}]))}});
  runtime.receive({...scope,kind:'start',prompt:'测试',context:'[]',selection:{provider:'test',modelId:'fake'}});
  await done;assert.equal(calls.filter(p=>p.kind==='tool').length,0);assert.ok(calls.some(p=>p.type==='tool.completed'&&p.data.isError));
});


test('real Pi DeepSeek adapter completes over native bridge with a credential reference and custom endpoint', async()=>{
  const packets=[];let runtime;let finish;const done=new Promise(r=>finish=r);
  runtime=createPhoneRuntime(p=>{
    packets.push(p);
    if(p.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...scope,kind:'reply',id:p.id}));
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
  runtime.receive({...scope,kind:'start',prompt:'你好',context:'[]',selection:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'https://custom.example/v1',thinkingLevel:'off'}});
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
   if(p.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...scope,kind:'reply',id:p.id}));
   if(p.kind==='http')queueMicrotask(()=>{
     runtime.receive({...scope,kind:'http.headers',id:p.id,status:401,headers:{'content-type':'application/json'}});
     runtime.receive({...scope,kind:'http.chunk',id:p.id,data:Buffer.from('{"error":{"message":"Please sign in again"}}').toString('base64')});
     runtime.receive({...scope,kind:'http.end',id:p.id});
   });
   if(p.type?.startsWith('run.'))finish(p);
 });
 runtime.receive({...scope,kind:'start',prompt:'你好',context:'[]',credentialReference:reference,selection:{provider:'openai-codex',modelId:'gpt-5.6-sol',baseUrl:'https://chatgpt.com/backend-api',thinkingLevel:'low'}});
 const end=await done;assert.equal(end.type,'run.failed');
 const request=packets.find(p=>p.kind==='http');assert.ok(request,JSON.stringify(end));
 assert.equal(request.url,'https://chatgpt.com/backend-api/codex/responses');
 assert.equal(request.headers.authorization,'Bearer '+reference);assert.equal(request.headers['chatgpt-account-id'],'account-123');
 assert.equal(request.headers.accept,'text/event-stream');
});

test('actual phone Pi receives current machine guidance in the system prompt without persisting it in messages',async()=>{
 const seen=[],checkpoints=[];let runtime,finish;
 runtime=createPhoneRuntime(packet=>{
  if(packet.kind==='checkpoint'){checkpoints.push(packet.context);queueMicrotask(()=>runtime.receive({...packet,kind:'reply'}));}
  if(packet.type?.startsWith('run.'))finish(packet);
 },{models:{getModel:()=>model,streamSimple:(_model,context)=>{seen.push(getCurrentSystemPrompt(context.messages));return stream(answer([{type:'text',text:'done'}]));}}});
 for(const [index,machineInstructions] of ['FIRST MACHINE RULE','SECOND MACHINE RULE',''].entries()){
  const done=new Promise(resolve=>{finish=resolve;});runtime.receive({...scope,runId:'machine-'+index,kind:'start',prompt:'hello',machineInstructions,context:'[]',selection:{provider:'test',modelId:'fake'}});
  assert.equal((await done).type,'run.completed');await tick();
 }
 assert.ok(seen[0].includes('FIRST MACHINE RULE'));assert.ok(seen[1].includes('SECOND MACHINE RULE'));assert.ok(!seen[1].includes('FIRST MACHINE RULE'));assert.ok(!seen[2].includes('MACHINE RULE'));
 assert.ok(checkpoints.every(text=>!text.includes('MACHINE RULE')));
});


test('Durable bounds a repeated tool loop and accepts a subsequent prompt from stored history', {timeout:10000}, async()=>{
 const packets=[];let runtime,finish,requests=0;let resume=false;
 runtime=createPhoneRuntime(p=>{
  packets.push(p);
  if(p.kind==='checkpoint'||p.kind==='tool')queueMicrotask(()=>runtime.receive({...p,kind:'reply',result:p.kind==='tool'?'[]':''}));
  if(p.type?.startsWith('run.'))finish(p);
 },{models:{getModel:()=>model,streamSimple:(_m,context)=>{
  requests++;
  if(resume){assert.equal(context.messages.filter(m=>m.role==='toolResult').length,20);return stream(answer([{type:'text',text:'continued'}]));}
  assert.ok(requests<=20,'turn limit must prevent another provider request');
  return stream(answer([{type:'toolCall',id:'loop-'+requests,name:'find_targets',arguments:{}}],'toolUse'));
 }}});
 const first=new Promise(r=>finish=r);
 runtime.receive({...scope,kind:'start',prompt:'list',context:'[]',selection:{provider:'test',modelId:'fake'}});
 assert.equal((await first).type,'run.failed');await tick();
 assert.equal(requests,20);assert.equal(packets.filter(p=>p.kind==='tool').length,20);
 const context=packets.filter(p=>p.kind==='checkpoint').at(-1).context;
 assert.equal(JSON.parse(context).filter(m=>m.role==='toolResult').length,20);
 resume=true;const second=new Promise(r=>finish=r);
 runtime.receive({...scope,runId:'resumed',kind:'start',prompt:'continue',context,selection:{provider:'test',modelId:'fake'}});
 assert.equal((await second).type,'run.completed');assert.equal(requests,21);
 assert.equal(packets.filter(p=>p.kind==='tool').length,20);
});

test('Pi hard exits remain failed or stopped without retrying native tools', {timeout:10000}, async()=>{
 for(const reason of ['error','aborted']){
  let runtime,finish,requests=0;const packets=[];const done=new Promise(r=>finish=r);
  runtime=createPhoneRuntime(p=>{
   packets.push(p);if(p.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...p,kind:'reply'}));
   if(p.type?.startsWith('run.'))finish(p);
  },{models:{getModel:()=>model,streamSimple:()=>{
   requests++;const message={...answer([],reason),errorMessage:'synthetic '+reason};
   const s=new AssistantMessageEventStream();queueMicrotask(()=>{s.push({type:'error',reason,error:message});s.end(message);});return s;
  }}});
  runtime.receive({...scope,runId:reason,kind:'start',prompt:'hello',context:'[]',selection:{provider:'test',modelId:'fake'}});
  const end=await done;assert.equal(end.type,reason==='error'?'run.failed':'run.stopped');
  assert.equal(requests,1);assert.equal(packets.filter(p=>p.kind==='tool').length,0);
 }
});

 test('session naming completes with the current transport without invoking tools or persisting chat context',async()=>{
  const packets=[];let optionsSeen;const runtime=createPhoneRuntime(p=>packets.push(p),{models:{getModel:()=>model,streamSimple:(_model,ctx,options)=>{optionsSeen=options;assert.equal(ctx.tools,undefined);assert.match(ctx.messages[0].content[0].text,/修复登录/);return stream(answer([{type:'text',text:'修复登录超时'}]));}}});
  runtime.receive({...scope,kind:'name',context:JSON.stringify([{role:'user',text:'修复登录超时'}]),selection:{provider:'test',modelId:'fake'}});await tick();await tick();
  assert.equal(packets.find(p=>p.kind==='name.result').title,'修复登录超时');assert.equal(packets.some(p=>['tool','checkpoint','event'].includes(p.kind)),false);assert.equal(typeof optionsSeen.fetch,'function');assert.match(optionsSeen.apiKey,/agentgo-key/);
 });
 test('new prompt cancels background naming without blocking the actual Agent',async()=>{
  const packets=[];let calls=0,namingSignal,runtime;runtime=createPhoneRuntime(p=>{packets.push(p);if(p.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...scope,runId:'real-run',kind:'reply',id:p.id}));},{models:{getModel:()=>model,streamSimple:(_m,_c,options)=>{if(++calls===1){namingSignal=options.signal;return {result:()=>new Promise(()=>{})};}return stream(answer([{type:'text',text:'正常回复'}]));}}});
  runtime.receive({...scope,kind:'name',context:JSON.stringify([{role:'user',text:'修复登录超时'}]),selection:{provider:'test',modelId:'fake'}});await tick();
  runtime.receive({...scope,runId:'real-run',kind:'start',prompt:'继续修复',context:'[]',selection:{provider:'test',modelId:'fake'}});await tick();await tick();
  assert.equal(namingSignal.aborted,true);assert.ok(packets.some(p=>p.type==='run.completed'));assert.equal(packets.some(p=>p.kind==='name.result'),false);
 });

test('Pi exposes Codemode and seven core tools, loads discovered schemas on the next turn, and resets for a new user task',async()=>{
 const packets=[],seen=[];let runtime,finish,turn=0,second=false;
 runtime=createPhoneRuntime(packet=>{
   packets.push(packet);if(packet.kind==='checkpoint'||packet.kind==='tool')queueMicrotask(()=>runtime.receive({...packet,kind:'reply',result:packet.name==='discover_tools'?JSON.stringify({toolNames:['create_session','archive_session']}):'{}'}));
   if(packet.type?.startsWith('run.'))finish(packet);
 },{models:{getModel:()=>model,streamSimple:(_model,context)=>{
   seen.push(getCurrentTools(context.messages).map(tool=>tool.name));turn++;
   if(second)return stream(answer([{type:'text',text:'fresh'}]));
   if(turn===1)return stream(answer([{type:'toolCall',id:'discover',name:'discover_tools',arguments:{group:'sessions'}}],'toolUse'));
   if(turn===2)return stream(answer([{type:'toolCall',id:'create',name:'create_session',arguments:{title:'new'}}],'toolUse'));
   return stream(answer([{type:'text',text:'created'}]));
 }}});
 const first=new Promise(r=>finish=r);runtime.receive({...scope,kind:'start',prompt:'创建空会话',context:'[]',selection:{provider:'test',modelId:'fake'}});assert.equal((await first).type,'run.completed');await tick();
 assert.equal(seen[0].length,8);assert.ok(!seen[0].includes('create_session'));assert.ok(seen[1].includes('create_session'));assert.ok(seen[2].includes('archive_session'));
 assert.equal(packets.filter(p=>p.kind==='tool'&&p.name==='create_session').length,1);
 second=true;const again=new Promise(r=>finish=r);const context=packets.filter(p=>p.kind==='checkpoint').at(-1).context;
 runtime.receive({...scope,runId:'second',kind:'start',prompt:'hello',context,selection:{provider:'test',modelId:'fake'}});await again;assert.equal(seen.at(-1).length,8);
});

test('actual Pi pauses a streaming turn, checkpoints, and resumes without duplicating the prompt', {timeout:10000}, async()=>{
 let runtime,finish,started,attempt=0;const packets=[];const began=new Promise(r=>started=r);
 runtime=createPhoneRuntime(p=>{packets.push(p);if(p.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...p,kind:'reply'}));if(p.type?.startsWith('run.'))finish(p);}, {models:{getModel:()=>model,streamSimple:(_m,ctx,options)=>{attempt++;assert.equal(ctx.messages.filter(m=>m.role==='user').length,1);if(attempt>1)return stream(answer([{type:'text',text:'resumed answer'}]));const s=new AssistantMessageEventStream();options.signal.addEventListener('abort',()=>{const m=answer([],'aborted');s.push({type:'error',reason:'aborted',error:m});s.end(m);},{once:true});started();return s;}}});
 const paused=new Promise(r=>finish=r);runtime.receive({...scope,kind:'start',prompt:'keep working',context:'[]',selection:{provider:'test',modelId:'fake'}});await began;runtime.receive({...scope,kind:'pause'});assert.equal((await paused).type,'run.paused');await tick();const context='[]';const done=new Promise(r=>finish=r);runtime.receive({...scope,runId:'resumed-run',kind:'start',resume:true,requestId:scope.runId,prompt:'keep working',context,selection:{provider:'test',modelId:'fake'}});assert.equal((await done).type,'run.completed');assert.equal(attempt,2);
});

test('pausing the actual HTTP stream seals Durable before transport cancellation can settle the submission', {timeout:10000}, async()=>{
 let runtime, ready, finish, requests=0;
 const started=new Promise(resolve=>ready=resolve), packets=[];
 runtime=createPhoneRuntime(packet=>{
  packets.push(packet);
  if(packet.kind==='checkpoint')queueMicrotask(()=>runtime.receive({...packet,kind:'reply'}));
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
