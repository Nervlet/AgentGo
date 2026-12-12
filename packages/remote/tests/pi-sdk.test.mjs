import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import {AGENT_PROVIDERS} from '../src/provider-catalog.mjs';
import {createPiRun,loadPi} from '../src/pi-adapter.mjs';
import {workerEnvironment} from '../src/environment.mjs';
import {createWorkerRun} from '../src/worker-runtime.mjs';
// This release gate uses the installed SDK, never a simulated SDK and never a provider generation.
test('installed Pi owns nested execution records and the worker exposes only their parent call', {timeout:20000}, async t => {
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-pi-nested-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 let requests=0;const nativeEvents=[],wire=[];
 const server=http.createServer(async(req,res)=>{
  for await(const _ of req){};requests++;res.writeHead(200,{'content-type':'text/event-stream'});
  const chunk=(delta,finish_reason=null)=>res.write('data: '+JSON.stringify({id:'fixture',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason}]})+'\n\n');
  chunk({role:'assistant'});
  if(requests===1){chunk({tool_calls:[{index:0,id:'script',type:'function',function:{name:'codemode',arguments:JSON.stringify({code:'text(await tools.bash({command:"printf nested-ok"}));'})}}]});chunk({},'tool_calls');}
  else {chunk({content:'Finished'});chunk({},'stop');}
  res.end('data: [DONE]\n\n');
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
 const {sdk,ai}=await loadPi();
 const worker=createWorkerRun({runId:'nested-run',sessionDir:root,cwd:root,resourceHome:root,prompt:'Run fixture',
  model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'},credential:{apiKey:'fixture-key'}},
  event=>wire.push(event),{createRun:(config,hooks)=>createPiRun(config,{
   onEvent:event=>{nativeEvents.push(event);hooks.onEvent(event);},
   load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{
    const result=await sdk.createAgentSession(options);
    result.session.setActiveToolsByName([...result.session.getActiveToolNames(),'codemode']);
    return result;
   }}})
  })});
 await worker.run();
 const nested=nativeEvents.find(event=>event.type==='tool_execution_start'&&event.parentToolCallId==='script');
 assert.ok(nested,'real Pi must emit a nested bash call: '+JSON.stringify(nativeEvents.filter(event=>event.type==='tool_execution_end'||event.type==='nervlet_message_entry')));
 const committed=nativeEvents.find(event=>event.type==='nervlet_message_entry'&&event.message.nestedCalls);
 assert.equal(committed.message.nestedCalls.calls[0].id,nested.toolCallId);
 assert.equal(committed.message.nestedCalls.calls[0].name,'bash');
 assert.equal(committed.message.nestedCalls.calls[0].status,'ok');
 assert.ok(wire.filter(event=>event.eventType?.startsWith('tool.')).every(event=>event.data.toolCallId==='script'));
 assert.match(wire.filter(event=>event.eventType==='tool.completed').at(-1).data.text,/子步骤 · 1[\s\S]*完成 · bash/);
 assert.equal(requests,2);
});

test('installed Pi presents a committed image from Codemode before the final response',{timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-pi-image-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const png='iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAFElEQVR4nGP4TyJgGNUwqmH4agAAr639H708R/EAAAAASUVORK5CYII=';
 fs.writeFileSync(path.join(root,'capture.png'),Buffer.from(png,'base64'));
 let requests=0;const events=[];
 const server=http.createServer(async(req,res)=>{
  for await(const _ of req){};requests++;res.writeHead(200,{'content-type':'text/event-stream'});
  const chunk=(delta,finish_reason=null)=>res.write('data: '+JSON.stringify({id:'fixture',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason}]})+'\n\n');
  chunk({role:'assistant'});
  if(requests===1){chunk({tool_calls:[{index:0,id:'capture',type:'function',function:{name:'read',arguments:JSON.stringify({path:'capture.png'})}}]});chunk({},'tool_calls');}
  else if(requests===2){
   const code='const x=await tools.list_tool_artifacts({}); const id=x.artifacts[0].artifactId; ' +
     'text(await tools.present_artifact({artifactId:id,caption:"Scan fixture",mode:"action"})); ' +
     'text(await tools.present_artifact({artifactId:id,caption:"Duplicate",mode:"action"}));';
   chunk({tool_calls:[{index:0,id:'present-script',type:'function',function:{name:'codemode',arguments:JSON.stringify({code})}}]});chunk({},'tool_calls');
  }else {chunk({content:'Captured fixture'});chunk({},'stop');}
  res.end('data: [DONE]\n\n');
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
 const {PiHistory}=await import('../src/pi-history.mjs');
 let liveImage;
 const run=await createPiRun({sessionId:'image-session',runId:'image-fixture',sessionDir:root,cwd:root,resourceHome:root,prompt:'Read fixture image',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'},credential:{apiKey:'test-only-image-key'}},{onEvent:event=>{
  events.push(event);
  if(event.type==='nervlet_artifact')liveImage=new PiHistory(root,root).detail({detailRef:event.record.detailRef});
 }});
 t.after(()=>run.dispose());await run.prompt();
 const result=events.find(event=>event.type==='nervlet_message_entry'&&event.message.role==='toolResult');
 assert.ok(result);assert.equal(result.message.toolCallId,'capture');assert.ok(result.message.content.some(block=>block.type==='image'),JSON.stringify(result.message));
 const file=fs.readdirSync(path.join(root,'pi')).find(name=>name.endsWith('.jsonl'));
 const entries=fs.readFileSync(path.join(root,'pi',file),'utf8').trim().split('\n').map(line=>JSON.parse(line));
 assert.deepEqual(entries.find(entry=>entry.id===result.entryId).message,JSON.parse(JSON.stringify(result.message)));
 const presentations=events.filter(event=>event.type==='nervlet_artifact');assert.equal(presentations.length,1);
 const shown=presentations[0];assert.match(shown.record.detailRef,new RegExp('^'+result.entryId+':\\d+$'));
 assert.equal(shown.record.caption,'Scan fixture');assert.equal(shown.record.mode,'action');
 assert.ok(events.indexOf(shown)<events.findIndex(event=>event.type==='message_end'&&event.message?.role==='assistant'&&event.message.content.some(b=>b.text==='Captured fixture')));
 assert.equal(entries.find(entry=>entry.id===shown.entryId).customType,'agentgo.artifact');
 assert.equal(liveImage.text,png,'the original is already readable when the live card is published');
 const history=new PiHistory(root,root), image=history.page().messages.find(message=>message.piEntryId===shown.entryId).content[0];
 assert.equal(image.detailRef,shown.record.detailRef);assert.equal(image.artifactMode,'action');assert.equal(image.data,undefined);
});
test('installed Pi loads direct tools and only the explicitly registered built-in extensions',{timeout:20000},async t=>{
 process.env=workerEnvironment();
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-pi-test-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 fs.mkdirSync(path.join(root,'.pi/agent'),{recursive:true});fs.writeFileSync(path.join(root,'.pi/agent/AGENTS.md'),'machine test rules');fs.writeFileSync(path.join(root,'AGENTS.md'),'project test rules');
 const {sdk,ai}=await loadPi();let session,loader,settings;
 const run=await createPiRun({sessionDir:root,cwd:root,resourceHome:root,prompt:'unused',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:1/v1'},credential:{apiKey:'test-only-never-sent'}},{
  load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{const result=await sdk.createAgentSession(options);session=result.session;loader=options.resourceLoader;settings=options.settingsManager;return result;}}}),
  onEvent:()=>{}
 });t.after(()=>run.dispose());
 assert.equal(settings.getCacheWarmingMode(),'streaming');
 assert.ok(session.getActiveToolNames().includes('bash'));assert.ok(session.getActiveToolNames().includes('write'));
 const extensions=loader.getExtensions().extensions;
 assert.deepEqual(extensions.map(extension=>extension.path),['<inline:nervlet-credential-privacy>','<inline:agentgo-turn-changes>','<inline:agentgo-codemode>','<inline:agentgo-tool-search>','<inline:agentgo-mcp>']);
 assert.ok(extensions[0].handlers.get('message_end')?.length);
 for(const name of ['read','bash','edit','write','grep','find','ls']) {
  assert.ok(session.getActiveToolNames().includes(name));
  const decision=await session.agent.beforeToolCall?.({toolCall:{name,id:'direct-'+name},args:{path:'file.txt',command:'pwd'}});
  assert.equal(decision?.block,undefined);
 }
 assert.match(loader.getAppendSystemPrompt().join("\n"),/tools execute directly/);
 assert.deepEqual(loader.getAgentsFiles().agentsFiles.map(file=>file.content),['machine test rules','project test rules']);
 assert.match(session.systemPrompt,/machine test rules/);assert.match(session.systemPrompt,/project test rules/);
 assert.match(session.systemPrompt,/present_artifact/);
 assert.ok(session.getActiveToolNames().includes('codemode'));
 assert.ok(!session.getActiveToolNames().includes('present_artifact'));
 assert.ok(session.getAllTools().some(tool=>tool.name==='present_artifact'&&tool.exposure==='codemode'));
 assert.equal(fs.existsSync(path.join(root,'runtime','auth.json')),false);
});

test('every maintained provider resolves a real Pi model and preserves native capabilities when changing gateways',{timeout:20000},async()=>{
 const {sdk,ai}=await loadPi();
 const runtime=await sdk.ModelRuntime.create({credentials:new ai.InMemoryCredentialStore(),modelsPath:null,allowModelNetwork:false});
 const apis=new Set();
 for(const provider of AGENT_PROVIDERS.filter(item=>item.id!=='radius')){
  const original=runtime.getModel(provider.id,provider.defaultModel);
  assert.ok(original,provider.id+' default missing from installed Pi');
  assert.equal(original.provider,provider.id);if(provider.baseUrl)assert.equal(original.baseUrl,provider.baseUrl);
  assert.ok(original.contextWindow>0);assert.ok(original.maxTokens>0);apis.add(original.api);
  if (provider.authType==='oauth') continue;
  const baseUrl='http://127.0.0.1:1/'+provider.id;
  runtime.registerProvider(provider.id,{baseUrl});
  const overridden=runtime.getModel(provider.id,provider.defaultModel);
  assert.deepEqual(overridden,{...original,baseUrl});
 }
 assert.ok(apis.has('anthropic-messages'));assert.ok(apis.has('openai-completions'));
});
test('Pi adapter rejects unknown providers before SDK loading and never synthesizes unknown models',{timeout:20000},async t=>{
 let loaded=false;
 for(const provider of ['openai-compatible','unknown'])await assert.rejects(()=>createPiRun({model:{provider,modelId:'m'},credential:{apiKey:'test-only-key'}},{load:async()=>{loaded=true;throw Error('must not load');}}),{code:'INVALID_MODEL'});
 assert.equal(loaded,false);
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-pi-model-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 await assert.rejects(()=>createPiRun({sessionDir:root,cwd:root,prompt:'unused',model:{provider:'deepseek',modelId:'model-not-in-pi'},credential:{apiKey:'test-only-key'}},{onEvent:()=>{}}),{code:'MODEL_NOT_FOUND'});
});
test('native Kimi and Anthropic providers keep their wire authentication and return a safe generation error',{timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-pi-auth-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const requests=[],key='test-only-anthropic-protocol-key';
 const server=http.createServer(async(request,response)=>{
  const chunks=[];for await(const chunk of request)chunks.push(chunk);
  requests.push({path:request.url,headers:request.headers,body:JSON.parse(Buffer.concat(chunks))});
  response.writeHead(401,{'content-type':'application/json'});response.end(JSON.stringify({type:'error',error:{type:'authentication_error',message:'upstream '+key}}));
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
 for(const id of ['kimi-coding','minimax-cn']){
  const provider=AGENT_PROVIDERS.find(item=>item.id===id);
  const sessionDir=path.join(root,id);fs.mkdirSync(sessionDir);
  const run=await createPiRun({sessionDir,cwd:root,prompt:'unused local auth test',model:{provider:id,modelId:provider.defaultModel,baseUrl:'http://127.0.0.1:'+server.address().port+'/'+id},credential:{apiKey:key}},{onEvent:()=>{}});
  try{await assert.rejects(()=>run.prompt(),error=>error.code==='PROVIDER_ERROR'&&!error.message.includes(key)&&!error.message.includes('upstream'));}
  finally{run.dispose();}
  const endpoint=id==='kimi-coding'?'/chat/completions':'/v1/messages';
  const request=requests.find(item=>new URL(item.path,'http://localhost').pathname==='/'+id+endpoint);assert.ok(request,id+' did not use its native endpoint: '+requests.map(item=>item.path).join(','));
  if(id==='kimi-coding') {assert.equal(request.headers.authorization,'Bearer '+key);assert.equal(request.headers['x-api-key'],undefined);}
  else {assert.equal(request.headers['x-api-key'],key);assert.equal(request.headers.authorization,undefined);assert.equal(request.headers['anthropic-version'],'2023-06-01');}
  assert.equal(request.body.model,provider.defaultModel);
 }
});

test('native generation transports never forward credentials across HTTP redirects',{timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-pi-redirect-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 let targetRequests=0;const sourceRequests=[],key='test-only-redirect-key';
 const target=http.createServer((request,response)=>{targetRequests++;response.end();});
 await new Promise(resolve=>target.listen(0,'127.0.0.1',resolve));
 const source=http.createServer((request,response)=>{sourceRequests.push({path:request.url,headers:request.headers});response.writeHead(302,{location:'http://127.0.0.1:'+target.address().port+'/redirect-target'});response.end();});
 await new Promise(resolve=>source.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{source.closeAllConnections();target.closeAllConnections();await Promise.all([new Promise(resolve=>source.close(resolve)),new Promise(resolve=>target.close(resolve))]);});
 const {sdk,ai}=await loadPi();
 for(const id of ['deepseek','minimax-cn']){
  const provider=AGENT_PROVIDERS.find(item=>item.id===id);let runtime,model,customFetchCalls=0;
  const sessionDir=path.join(root,id);fs.mkdirSync(sessionDir);
  const run=await createPiRun({sessionDir,cwd:root,prompt:'unused',model:{provider:id,modelId:provider.defaultModel,baseUrl:'http://127.0.0.1:'+source.address().port+'/'+id},credential:{apiKey:key}},{
   load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{runtime=options.modelRuntime;model=options.model;return sdk.createAgentSession(options);}}}),onEvent:()=>{}
  });
  try{
   const options={maxRetries:0,maxTokens:16};
   if(id==='deepseek')options.fetch=(input,init)=>{customFetchCalls++;assert.equal(init.redirect,'error');return fetch(input,init);};
   const result=await runtime.streamSimple(model,{messages:[{role:'user',content:'local synthetic test',timestamp:Date.now()}]},options).result();
   assert.equal(result.stopReason,'error');assert.equal(JSON.stringify(result).includes(key),false);
   if(id==='deepseek')assert.equal(customFetchCalls,1);
  }finally{run.dispose();}
  const request=sourceRequests.find(item=>item.path.startsWith('/'+id+'/'));assert.ok(request);
  if(id==='deepseek')assert.equal(request.headers.authorization,'Bearer '+key);
  else assert.equal(request.headers['x-api-key'],key);
 }
 assert.equal(sourceRequests.length,2);assert.equal(targetRequests,0);
});

test('selected reasoning effort reaches the installed Pi session and the provider request, including after resume',{timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-thinking-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const requests=[];
 const server=http.createServer(async(req,res)=>{const chunks=[];for await(const chunk of req)chunks.push(chunk);requests.push(JSON.parse(Buffer.concat(chunks)));res.writeHead(401,{'content-type':'application/json'});res.end(JSON.stringify({error:{message:'synthetic fixture'}}));});
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
 const {sdk,ai}=await loadPi();
 for(const level of ['high','off','max','low']){
  let session;const run=await createPiRun({sessionDir:root,cwd:root,prompt:'Local request fixture',model:{provider:'deepseek',modelId:'deepseek-flash',thinkingLevel:level,baseUrl:'http://127.0.0.1:'+server.address().port},credential:{apiKey:'synthetic-fixture-key'}},{load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{const result=await sdk.createAgentSession(options);session=result.session;return result;}}}),onEvent:()=>{}});
  try{assert.equal(session.thinkingLevel,level);await assert.rejects(()=>run.prompt(),{code:'PROVIDER_ERROR'});}finally{run.dispose();}
  const body=requests.at(-1);assert.equal(body.model,'deepseek-flash');
  if(level==='off')assert.equal(body.thinking?.type,'disabled');
  else {assert.equal(body.thinking?.type,'enabled');assert.equal(body.reasoning_effort,level);}
 }
});

test('a model cannot silently accept unsupported reasoning effort',{timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'nervlet-thinking-invalid-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 for(const [provider,modelId,thinkingLevel] of [['deepseek','deepseek-flash','medium'],['ant-ling','Ling-3.2-flash','medium']]){
  await assert.rejects(()=>createPiRun({sessionDir:root,cwd:root,prompt:'unused',model:{provider,modelId,thinkingLevel},credential:{apiKey:'unused-fixture'}},{onEvent:()=>{}}),{code:'INVALID_MODEL'});
 }
});


test('Pi resumes provider context from native entries and keeps edits out of raw history', {timeout:20000}, async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-context-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const {sdk,ai}=await loadPi();const manager=sdk.SessionManager.create(root,path.join(root,'pi'));
 const raw=manager.appendMessage({role:'user',content:'original historic question',timestamp:Date.now()});
 manager.appendMessage({role:'assistant',content:[{type:'text',text:'historic answer'}],api:'openai-completions',provider:'deepseek',model:'deepseek-flash',stopReason:'stop',timestamp:Date.now(),usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}});
 manager.appendContextEdit(raw,{content:'edited provider question'});
 let captured;const events=[];
 const run=await createPiRun({sessionDir:root,cwd:root,resourceHome:root,prompt:'continue here',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'local-fixture-key'}},{
  onEvent:e=>events.push(e),load:async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{
   const result=await sdk.createAgentSession(options);
   result.session.agent.streamFunction=(model,context)=>{
    captured=structuredClone(context);const stream=new ai.AssistantMessageEventStream();
    const message={role:'assistant',content:[{type:'text',text:'resumed'}],api:model.api,provider:model.provider,model:model.id,stopReason:'stop',timestamp:Date.now(),usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}};
    queueMicrotask(()=>stream.push({type:'done',reason:'stop',message}));return stream;
   };return result;
  }}})
 });try{await run.prompt();}finally{run.dispose();}
 const input=JSON.stringify(captured.messages);assert.ok(input.includes('edited provider question'));assert.ok(input.includes('historic answer'));assert.ok(input.includes('continue here'));assert.ok(!input.includes('original historic question'));
 assert.ok(ai.getCurrentTools(captured.messages).some(tool=>tool.name==='bash'));assert.ok(ai.getCurrentSystemPrompt(captured.messages).includes('AgentGo'));
 const restored=sdk.SessionManager.continueRecent(root,path.join(root,'pi'));assert.equal(restored.getEntry(raw).message.content,'original historic question');
 assert.ok(events.some(e=>e.type==='nervlet_message_entry'&&e.message.role==='user'&&e.entryId));assert.ok(events.some(e=>e.type==='turn_end'));assert.ok(events.some(e=>e.type==='agent_end'));
});

test('editing the latest prompt branches the installed Pi session before that input and persists the new leaf', {timeout:20000}, async t => {
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-edit-sdk-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const {sdk,ai}=await loadPi(), pi=path.join(root,'pi');
 const source=sdk.SessionManager.create(root,pi);
 const user=text=>source.appendMessage({role:'user',content:text,timestamp:Date.now()});
 const answer=text=>source.appendMessage({role:'assistant',content:[{type:'text',text}],api:'openai-completions',provider:'deepseek',model:'deepseek-flash',stopReason:'stop',timestamp:Date.now(),usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}});
 const first=user('keep');answer('keep answer');const last=user('replace');answer('exclude answer');
 let context, manager; const events=[];
 const config={sessionDir:root,cwd:root,resourceHome:root,runId:'edited-run',replaceEntryId:last,prompt:'new question',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:1/v1'},credential:{apiKey:'test-only-never-sent'}};
 const load=async()=>({ai,sdk:{...sdk,createAgentSession:async options=>{manager=options.sessionManager;context=manager.buildSessionContext();return sdk.createAgentSession(options);}}});
 const run=await createPiRun(config,{load,onEvent:event=>events.push(event)});await run.dispose();
 assert.deepEqual(context.messages.map(message=>message.role),['user','assistant']);
 assert.equal(context.messages[0].content,'keep');assert.ok(!JSON.stringify(context.messages).includes('exclude answer'));
 const reopened=sdk.SessionManager.continueRecent(root,pi);assert.equal(reopened.getSessionId(),source.getSessionId());
 assert.equal(reopened.getEntry(last).message.content,'replace');assert.ok(!reopened.getBranch().some(entry=>entry.id===last));
 assert.equal(events.filter(event=>event.type==='nervlet_session_replaced').length,1);
 const second=await createPiRun({...config,replaceEntryId:first},{load,onEvent:()=>{}});await second.dispose();
 assert.deepEqual(context.messages,[]);
 assert.deepEqual(sdk.SessionManager.continueRecent(root,pi).buildSessionContext().messages,[]);
 await assert.rejects(createPiRun(config,{load,onEvent:()=>{}}),{code:'EDIT_CONFLICT'});
});

test('remote recovery preserves completed tool results and failed history without a new user input',{timeout:30000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-pi-recovery-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 let requests=0, failing=true;const bodies=[];
 const server=http.createServer(async(req,res)=>{
  let body='';for await(const chunk of req)body+=chunk;bodies.push(JSON.parse(body));requests++;
  if(requests>1&&failing){res.writeHead(400,{'content-type':'application/json'});res.end(JSON.stringify({error:{message:'fixture invalid response'}}));return;}
  res.writeHead(200,{'content-type':'text/event-stream'});
  const chunk=(delta,finish_reason=null)=>res.write('data: '+JSON.stringify({id:'fixture',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason}]})+'\n\n');
  chunk({role:'assistant'});
  if(requests===1){chunk({tool_calls:[{index:0,id:'mutation',type:'function',function:{name:'bash',arguments:JSON.stringify({command:'printf executed >> mutation.txt'})}}]});chunk({},'tool_calls');}
  else {chunk({content:'Recovered from existing results'});chunk({},'stop');}
  res.end('data: [DONE]\n\n');
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
 const config={runId:'original',sessionDir:root,cwd:root,resourceHome:root,prompt:'Run fixture',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'},credential:{apiKey:'fixture-key'}};
 let run=await createPiRun(config);await assert.rejects(run.prompt(),{code:'PROVIDER_ERROR'});await run.dispose();
 const file=path.join(root,'pi',fs.readdirSync(path.join(root,'pi')).find(n=>n.endsWith('.jsonl')));
 const entries=()=>fs.readFileSync(file,'utf8').trim().split('\n').map(JSON.parse);
 const before=entries();assert.ok(before.some(e=>e.message?.stopReason==='error'));
 failing=false;const count=requests;
 run=await createPiRun({...config,runId:'recovery',operation:'retry',prompt:''});
 try{await run.recover();}finally{await run.dispose();}
 assert.equal(requests,count+1);assert.equal(fs.readFileSync(path.join(root,'mutation.txt'),'utf8'),'executed');
 assert.equal(entries().filter(e=>e.message?.role==='user').length,1);
 assert.ok(bodies.at(-1).messages.some(m=>m.role==='tool'));
 for(const entry of before)assert.ok(entries().some(e=>e.id===entry.id));
 assert.ok(entries().some(e=>Array.isArray(e.message?.content)&&e.message.content.some(b=>b.text==='Recovered from existing results')));
});

test('interrupted remote tool rounds retain completed results and mark missing outcomes without replay',{timeout:20000},async t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-pi-interrupted-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 let sent;const server=http.createServer(async(req,res)=>{
  let body='';for await(const chunk of req)body+=chunk;sent=JSON.parse(body);
  res.writeHead(200,{'content-type':'text/event-stream'});
  for(const [delta,finish_reason] of [[{role:'assistant',content:'Inspect the unknown operation'},null],[{},'stop']])res.write('data: '+JSON.stringify({id:'fixture',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason}]})+'\n\n');
  res.end('data: [DONE]\n\n');
 });
 await new Promise(resolve=>server.listen(0,'127.0.0.1',resolve));t.after(async()=>{server.closeAllConnections();await new Promise(resolve=>server.close(resolve));});
 const {sdk}=await loadPi();const pi=path.join(root,'pi');fs.mkdirSync(pi);const manager=sdk.SessionManager.create(root,pi);
 manager.appendMessage({role:'user',content:'Run both operations',timestamp:Date.now()});
 manager.appendMessage({role:'assistant',content:['completed','unknown'].map(id=>({type:'toolCall',id,name:'bash',arguments:{command:'printf repeated >> must-not-exist'}})),stopReason:'toolUse',api:'openai-completions',provider:'deepseek',model:'deepseek-flash',timestamp:Date.now(),usage:{input:1,output:1,cacheRead:0,cacheWrite:0,totalTokens:2,cost:{input:0,output:0,cacheRead:0,cacheWrite:0,total:0}}});
 manager.appendMessage({role:'toolResult',toolCallId:'completed',toolName:'bash',content:[{type:'text',text:'Existing completed result'}],isError:false,timestamp:Date.now()});
 const run=await createPiRun({runId:'resume',sessionDir:root,cwd:root,resourceHome:root,operation:'continue',prompt:'',model:{provider:'deepseek',modelId:'deepseek-flash',baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'},credential:{apiKey:'fixture-key'}});
 try{await run.recover();}finally{await run.dispose();}
 assert.equal(sent.messages.filter(m=>m.role==='user').length,1);
 assert.match(JSON.stringify(sent.messages.find(m=>m.tool_call_id==='completed')),/Existing completed result/);
 assert.match(JSON.stringify(sent.messages.find(m=>m.tool_call_id==='unknown')),/outcome is unknown/);
 assert.equal(fs.existsSync(path.join(root,'must-not-exist')),false);
});
