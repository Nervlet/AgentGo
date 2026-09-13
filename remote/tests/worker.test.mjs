import test from 'node:test';
import assert from 'node:assert/strict';
import {createWorkerRun} from '../src/worker-runtime.mjs';
const config={runId:'r1',credential:{apiKey:'test-secret-123'},prompt:'test'};
test('worker publishes normalized output and waits for explicit approval',async()=>{
 const output=[];let hooks;const worker=createWorkerRun(config,m=>output.push(m),{createRun:async(_,handlers)=>{hooks=handlers;return {
  async prompt(){hooks.onEvent({type:'message_start',message:{role:'assistant'}});for(const delta of ['hello test-','secret-123 world'])hooks.onEvent({type:'message_update',assistantMessageEvent:{type:'text_delta',delta}});hooks.onEvent({type:'message_end',message:{role:'assistant',content:[{type:'text',text:'hello test-secret-123 world'}]}});assert.equal(await hooks.requestApproval({toolCallId:'tc',toolName:'bash',input:{command:'pwd'}}),'deny');},abort:async()=>{},dispose(){}
 };}});
 const run=worker.run();await new Promise(resolve=>setImmediate(resolve));const approval=output.find(m=>m.type==='approval');assert.ok(approval);worker.respond({...approval,decision:'deny'});assert.equal(await run,undefined);
 const completed=output.find(m=>m.eventType==='message.completed');assert.equal(completed.data.text,'hello [redacted] world');assert.ok(!JSON.stringify(output).includes(config.credential.apiKey));
});
test('worker stop while SDK initializes prevents prompt execution',async()=>{
 let release,called=false;const worker=createWorkerRun(config,()=>{},{createRun:()=>new Promise(resolve=>{release=()=>resolve({prompt:async()=>{called=true;},abort:async()=>{},dispose(){}});})});
 const result=worker.run();await worker.stop();release();await result;assert.equal(called,false);
});
