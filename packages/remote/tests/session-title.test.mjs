import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';import os from 'node:os';import path from 'node:path';import {EventEmitter} from 'node:events';
import {nativeHistory} from './native-history-fixture.mjs';
import {EventStore} from '../src/event-store.mjs';
import { controlText } from './helpers/control.mjs';import {SessionTitleService} from '../src/session-title-service.mjs';
class Child extends EventEmitter {sent=[];killed=false;send(m,cb){this.sent.push(m);cb?.();}kill(){this.killed=true;this.emit('exit',0);}}
function fixture(t,timeoutMs=1000){const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-title-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));const store=new EventStore(root);store.ensure({sessionId:'s',cwd:root,projectId:'p',title:'原名称'});const children=[];const service=new SessionTitleService(store,{timeoutMs,workerFactory:()=>{const child=new Child();children.push(child);return child;}});t.after(()=>service.close());return {root,store,service,children};}
const params={sessionId:'s',model:{provider:'deepseek',modelId:'deepseek-flash'},credential:{apiKey:'not-a-real-secret'}};
test('generation is read-only and one job per session; only explicit set persists',async t=>{
 const h=fixture(t);const first=h.service.generate(params),second=h.service.generate(params);assert.equal(h.children.length,1);h.children[0].emit('message',{title:'修复登录超时'});assert.deepEqual(await first,{title:'修复登录超时'});assert.deepEqual(await second,{title:'修复登录超时'});assert.equal(h.store.snapshot('s').title,'原名称');
 h.store.setTitle({sessionId:'s',title:'修复登录超时',titleRevision:1});const reopened=new EventStore(h.root);assert.equal(reopened.snapshot('s').title,'修复登录超时');assert.equal(reopened.snapshot('s').titleRevision,1);assert.equal(reopened.setTitle({sessionId:'s',title:'旧标题',titleRevision:0}).updated,false);
 assert.ok(!controlText(h.root).includes('not-a-real-secret'));
});
test('suggestions require the current completed run and cancel independently of a title', async t => {
 const h=fixture(t);
 const run=h.store.begin('s','req','Fix the editor',params.model);
 assert.deepEqual(await h.service.generate({...params,runId:run},'suggestion'),{suggestion:null});
 h.store.append('s',run,'message.completed',{messageId:'answer',text:'Ready to verify',content:[{type:'text',text:'Ready to verify'}],status:'completed'});
 h.store.append('s',run,'run.completed',{});
 assert.deepEqual(await h.service.generate({...params,runId:'stale'},'suggestion'),{suggestion:null});
 const title=h.service.generate(params);
 const pending=h.service.generate({...params,runId:run},'suggestion');
 assert.equal(h.children.length,2);
 assert.equal(h.children[1].sent[0].purpose,'suggestion');
 assert.equal(h.children[1].sent[0].messages.at(-1).text,'Ready to verify');
 h.service.cancel('s','suggestion');
 assert.deepEqual(await pending,{suggestion:null});
 assert.equal(h.children[0].killed,false);
 h.children[0].emit('message',{title:'Editor repair'});
 assert.deepEqual(await title,{title:'Editor repair'});
 const next=h.service.generate({...params,runId:run},'suggestion');
 h.children[2].emit('message',{suggestion:'Run the tests'});
 assert.deepEqual(await next,{suggestion:'Run the tests'});
 assert.equal(h.store.snapshot('s').title,'原名称');
 assert.ok(!controlText(h.root).includes('Run the tests'));
});
test('saving a parallel title does not invalidate a suggestion for the same completed reply', async t=>{
 const h=fixture(t);
 const run=h.store.begin('s','req','Review the editor',params.model);
 h.store.append('s',run,'message.completed',{messageId:'answer',text:'Ready to verify',content:[{type:'text',text:'Ready to verify'}],status:'completed'});
 h.store.append('s',run,'run.completed',{});
 const title=h.service.generate(params);
 const suggestion=h.service.generate({...params,runId:run},'suggestion');
 h.children[0].emit('message',{title:'Editor review'});
 h.store.setTitle({sessionId:'s',title:(await title).title,titleRevision:1});
 h.children[1].emit('message',{suggestion:'Run the tests'});
 assert.deepEqual(await suggestion,{suggestion:'Run the tests'});
 assert.equal(h.store.snapshot('s').title,'Editor review');
 const stale=h.service.generate({...params,runId:run},'suggestion');
 h.store.begin('s','next','Do something else',params.model);
 h.children[2].emit('message',{suggestion:'Run the tests'});
 assert.deepEqual(await stale,{suggestion:null});
});
test('late result after newer title revision is discarded',async t=>{const h=fixture(t);const pending=h.service.generate(params);h.store.setTitle({sessionId:'s',title:'用户名称',titleRevision:1});h.children[0].emit('message',{title:'旧结果'});assert.deepEqual(await pending,{title:null});assert.equal(h.store.snapshot('s').title,'用户名称');});
test('timeouts, cancellation and worker errors settle without affecting the session',async t=>{
 const h=fixture(t,10);assert.deepEqual(await h.service.generate(params),{title:null});assert.equal(h.children[0].killed,true);
 const pending=h.service.generate(params);h.service.cancel('s');assert.deepEqual(await pending,{title:null});h.children[1].emit('message',{title:'迟到'});assert.equal(h.store.snapshot('s').title,'原名称');
 const failed=h.service.generate(params);h.children[2].emit('error',Error('offline'));assert.deepEqual(await failed,{title:null});
});

 test('real isolated Pi worker generates a title through a local provider fixture',{timeout:20000},async t=>{
  const {createServer}=await import('node:http');let requestBody,auth;
  const server=createServer((req,res)=>{auth=req.headers.authorization;let body='';req.on('data',d=>body+=d);req.on('end',()=>{requestBody=JSON.parse(body);res.writeHead(200,{'content-type':'text/event-stream'});
   res.end('data: '+JSON.stringify({id:'title-test',object:'chat.completion.chunk',created:1,model:'deepseek-flash',choices:[{index:0,delta:{role:'assistant',content:'修复登录超时'},finish_reason:null}]})+'\n\ndata: '+JSON.stringify({id:'title-test',object:'chat.completion.chunk',choices:[{index:0,delta:{},finish_reason:'stop'}]})+'\n\ndata: [DONE]\n\n');});});
  await new Promise(r=>server.listen(0,'127.0.0.1',r));t.after(()=>new Promise(r=>{server.closeAllConnections();server.close(r);}));
  const h=fixture(t);const run=h.store.begin('s','req','修复登录超时',params.model);h.store.append('s',run,'message.completed',{messageId:'assistant',text:'已完成修复',content:[{type:'text',text:'已完成修复'}],status:'completed'});h.store.append('s',run,'run.completed',{});
  const service=new SessionTitleService(h.store);t.after(()=>service.close());
  const result=await service.generate({...params,model:{...params.model,baseUrl:'http://127.0.0.1:'+server.address().port+'/v1'}});
  assert.equal(result.title,'修复登录超时');assert.equal(auth,'Bearer not-a-real-secret');assert.equal(requestBody.tools,undefined);assert.match(JSON.stringify(requestBody.messages),/修复登录超时/);assert.equal(h.store.snapshot('s').title,'原名称');
 });


test('a title keeps the original user question even after it leaves the latest history page',async t=>{
 const h=fixture(t),native=nativeHistory(h.store.directory('s'),h.root);native.user('Original objective');
 for(let i=0;i<50;i++){native.user('Follow up '+i);native.assistant([{type:'text',text:'Answer '+i}]);}
 const pending=h.service.generate(params),sent=h.children[0].sent[0];
 assert.equal(sent.messages.length,6);assert.equal(sent.messages[0].text,'Original objective');assert.equal(sent.messages.at(-1).text,'Answer 49');
 h.children[0].emit('message',{title:'Summary'});await pending;
});
