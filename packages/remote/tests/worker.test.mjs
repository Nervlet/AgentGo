import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkerRun} from '../src/worker-runtime.mjs';
const config={runId:'r1',credential:{apiKey:'test-secret-123'},prompt:'test'};
test('worker publishes redacted messages and direct tool output',async()=>{
 const output=[];let hooks;const worker=createWorkerRun(config,m=>output.push(m),{createRun:async(_,handlers)=>{hooks=handlers;return {
  async prompt(){hooks.onEvent({type:'message_start',message:{role:'assistant'}});for(const delta of ['hello test-','secret-123 world'])hooks.onEvent({type:'message_update',assistantMessageEvent:{type:'text_delta',delta}});hooks.onEvent({type:'message_end',message:{role:'assistant',content:[{type:'text',text:'hello test-secret-123 world'}]}});hooks.onEvent({type:'tool_execution_start',toolCallId:'tc',toolName:'bash',args:{command:'pwd'}});hooks.onEvent({type:'tool_execution_end',toolCallId:'tc',toolName:'bash',result:{content:[{type:'text',text:'/project'}]},isError:false});},abort:async()=>{},dispose(){}
 };}});
 assert.equal(await worker.run(),undefined);assert.deepEqual(Object.keys(hooks),['onEvent']);assert.deepEqual(output.filter(m=>m.eventType.startsWith('tool.')).map(m=>m.eventType),['tool.started','tool.completed']);
 const completed=output.find(m=>m.eventType==='message.completed');assert.equal(completed.data.text,'hello [redacted] world');assert.ok(!JSON.stringify(output).includes(config.credential.apiKey));
});
test('worker stop while SDK initializes prevents prompt execution',async()=>{
 let release,called=false;const worker=createWorkerRun(config,()=>{},{createRun:()=>new Promise(resolve=>{release=()=>resolve({prompt:async()=>{called=true;},abort:async()=>{},dispose(){}});})});
 const result=worker.run();await worker.stop();release();await result;assert.equal(called,false);
});

test('tool pictures are published only after Pi commits them, using references instead of image bytes',async()=>{
 const output=[],data=Buffer.alloc(700000).toString('base64');
 const result={role:'toolResult',toolCallId:'picture',toolName:'codemode',isError:false,
  content:[{type:'text',text:'Screenshot'},{type:'image',mimeType:'image/png',data}]};
 const worker=createWorkerRun(config,m=>output.push(m),{createRun:async(_,hooks)=>({
  async prompt(){
   hooks.onEvent({type:'tool_execution_end',toolCallId:'picture',toolName:'codemode',result,isError:false});
   assert.equal(output.some(item=>item.data?.content),false);
   hooks.onEvent({type:'nervlet_message_entry',message:result,entryId:'saved-result'});
  },dispose(){},usage(){return undefined;}
 })});
 assert.equal(await worker.run(),undefined);
 assert.deepEqual(output.at(-1).data.content,[{type:'image',mimeType:'image/png',detailRef:'saved-result:1',toolCallId:'picture'}]);
 assert.ok(JSON.stringify(output).length<2000);assert.ok(!JSON.stringify(output).includes(data));
});

test('recovery dispatches a context continuation and publishes the first actual queued user normally', async()=>{
 const output=[];let prompts=0,recovered=0,queued;
 const worker=createWorkerRun({...config,operation:'continue',prompt:''},m=>output.push(m),{createRun:async(_,hooks)=>({
  async enqueue(_mode,prompt,_images,capture){queued={role:'user',content:prompt};capture(queued);},
  async prompt(){prompts++;},async recover(){recovered++;hooks.onEvent({type:'message_start',message:queued});},dispose(){}
 })});
 await worker.enqueue({requestId:'queued',messageId:'user-queued',mode:'followUp',prompt:'Queued guidance'});
 assert.equal(await worker.run(),undefined);assert.equal(prompts,0);assert.equal(recovered,1);
 assert.equal(output.filter(m=>m.eventType==='message.user').length,1);
});
