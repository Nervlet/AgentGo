import { sqliteBridge } from './sqlite-bridge.mjs';
import { codemodePlugin } from '../browser-build.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { build } from 'esbuild';
import { createContext, runInContext } from 'node:vm';
import { fileURLToPath } from 'node:url';
test('browser bundle completes a real Pi tool loop without Node globals or dynamic code generation', {timeout:15000}, async()=>{
 const {outputFiles}=await build({plugins:[codemodePlugin],loader:{'.wasm':'binary'},entryPoints:[fileURLToPath(new URL('../src/index.mjs',import.meta.url))],bundle:true,platform:'browser',format:'iife',target:'es2022',minify:true,write:false});
 const storage=sqliteBridge();
 const packets=[];let turns=0,context,finish;const done=new Promise(r=>finish=r);
 const scope={taskId:'global-browser',runId:'browser-run'};
 const deliver=packet=>context.agentgo.receive({...scope,...packet});
 const sandbox={console};
 for(const name of ['TextEncoder','TextDecoder','ReadableStream','WritableStream','TransformStream','Request','Response','Headers','AbortController','AbortSignal','URL','URLSearchParams','DOMException','FormData','Blob','crypto','setTimeout','clearTimeout','queueMicrotask','structuredClone','atob','btoa'])sandbox[name]=globalThis[name];
 sandbox.navigator={userAgent:'ArkWeb'};sandbox.window=sandbox;sandbox.self=sandbox;
 sandbox.agentgoNative={post(raw){const p=JSON.parse(raw);packets.push(p);
  if(['storage','projection','tool.lookup','durable.ready'].includes(p.kind))queueMicrotask(()=>{try{deliver({kind:'reply',id:p.id,result:p.kind==='storage'?storage(p):p.kind==='tool.lookup'?'null':''});}catch(error){deliver({kind:'reply',id:p.id,error:error.message});}});
  if(p.kind==='checkpoint'||p.kind==='tool')queueMicrotask(()=>deliver({kind:'reply',id:p.id,result:p.name==='discover_tools'?JSON.stringify({toolNames:['rename_session']}):p.kind==='tool'?'已重命名':''}));
  if(p.kind==='http')queueMicrotask(()=>{
   const tool=++turns<=2;
   const delta=turns===1?{role:'assistant',tool_calls:[{index:0,id:'discover-1',type:'function',function:{name:'discover_tools',arguments:'{"group":"sessions"}'}}]}:tool?{role:'assistant',tool_calls:[{index:0,id:'rename-1',type:'function',function:{name:'rename_session',arguments:'{"sessionId":"target-session","title":"新名称"}'}}]}:{role:'assistant',content:'已完成'};
   const chunk={id:'c1',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta,finish_reason:null}]};
   const end={...chunk,choices:[{index:0,delta:{},finish_reason:tool?'tool_calls':'stop'}]};
   deliver({kind:'http.headers',id:p.id,status:200,headers:{'content-type':'text/event-stream'}});
   deliver({kind:'http.chunk',id:p.id,data:Buffer.from('data: '+JSON.stringify(chunk)+'\n\ndata: '+JSON.stringify(end)+'\n\ndata: [DONE]\n\n').toString('base64')});
   deliver({kind:'http.end',id:p.id});
  });
  if(p.type?.startsWith('run.'))finish(p);
 }};
 context=createContext(sandbox,{codeGeneration:{strings:false,wasm:false}});// Native structuredClone creates objects in its own realm; model that behavior for JSON tool arguments.
 runInContext('globalThis.structuredClone = value => JSON.parse(JSON.stringify(value))',context);
 runInContext(outputFiles[0].text,context,{timeout:5000});
 assert.equal(packets[0].kind,'ready');assert.equal(context.process,undefined);assert.equal(context.Buffer,undefined);
 deliver({kind:'start',prompt:'给指定会话改名',context:'[]',selection:{provider:'deepseek',modelId:'deepseek-flash',thinkingLevel:'off'}});
 const end=await done;assert.equal(end.type,'run.completed',JSON.stringify(end));assert.equal(turns,3);
 const tool=packets.find(p=>p.kind==='tool'&&p.name==='rename_session');assert.ok(tool,JSON.stringify(packets.filter(p=>p.type==='tool.completed')));assert.equal(tool.name,'rename_session');assert.equal(tool.args.sessionId,'target-session');
 assert.ok(packets.some(p=>p.kind==='projection'&&p.context.includes('已完成')));
});
