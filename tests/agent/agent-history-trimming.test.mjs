import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventStore} from '../../packages/remote/src/event-store.mjs';
import {loadEts} from '../helpers/ets-loader.mjs';
const {applyAgentEvent}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain=value=>JSON.parse(JSON.stringify(value));

test('long tool-heavy sessions reclaim previews live, replay identically, and can continue',t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-history-'));
 t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const store=new EventStore(root);store.ensure({sessionId:'long',cwd:root});
 let phone=store.snapshot('long');const trims=[];
 store.on('event',event=>{phone=applyAgentEvent(phone,plain(event));if(event.type==='session.toolPreviews')trims.push(event);});
 const model={provider:'deepseek',modelId:'deepseek-flash'};
 const run=store.begin('long','request-1','Keep my original question',model);
 store.append('long',run,'message.completed',{messageId:'intro',text:'Keep this explanation.',content:[{type:'text',text:'Keep this explanation.'}],status:'completed'});
 for(let i=0;i<180;i++) {
  if(i===0)store.append('long',run,'tool.started',{toolCallId:'call-0',toolName:'bash',input:'a'.repeat(7900)});
  store.append('long',run,'tool.completed',{toolCallId:'call-'+i,toolName:'bash',text:'完整输出-'+i+' '+ 'x'.repeat(15950),isError:i===0,
   ...(i===1?{diff:{path:'src/file.ts',patch:'+'.repeat(30000),added:10,removed:5,truncated:false}}:{})});
  assert.ok(Buffer.byteLength(JSON.stringify(store.snapshot('long')))<=2*1024*1024);
 }
 store.append('long',run,'message.completed',{messageId:'answer',text:'Keep the final answer.',content:[{type:'text',text:'Keep the final answer.'}],status:'completed'});
 store.append('long',run,'run.completed',{});
 assert.ok(trims.length>0);
 assert.deepEqual(plain(phone),plain(store.snapshot('long')));
 assert.deepEqual(new EventStore(root).snapshot('long'),store.snapshot('long'));
 assert.equal(phone.messages.find(m=>m.id==='intro').text,'Keep this explanation.');
 assert.equal(phone.messages.find(m=>m.id==='answer').text,'Keep the final answer.');
 const old=phone.messages.flatMap(m=>m.content??[]).find(b=>b.toolCallId==='call-0');
 assert.equal(old.status,'failed');assert.match(old.output,/完整记录保留在远端/);
 assert.ok(old.input.length<640);assert.deepEqual(plain(phone.messages.flatMap(m=>m.content??[]).find(b=>b.toolCallId==='call-1').diff),{path:'src/file.ts',patch:'',added:10,removed:5,truncated:true});
 const latest=phone.messages.flatMap(m=>m.content??[]).find(b=>b.toolCallId==='call-179');
 assert.ok(latest.output.length>15000);
 const journal=fs.readFileSync(path.join(store.directory('long'),'events.jsonl'),'utf8');
 assert.ok(journal.includes('完整输出-0 '+ 'x'.repeat(15950)),'full original output remains durable');
 const next=store.begin('long','request-2','Continue',model);
 store.append('long',next,'message.delta',{messageId:'next',delta:'Continuing normally.',contentIndex:0,contentType:'text'});
 store.append('long',next,'run.completed',{});
 assert.deepEqual(plain(phone),plain(store.snapshot('long')));
 assert.equal(phone.status,'idle');
});

test('invalid preview updates cannot mutate previous phone state or running tool content',()=>{
 const previous={sessionId:'s',cwd:'/work',projectId:'p',title:'t',status:'running',activeRunId:'r',latestSeq:1,updatedAt:'now',messages:[
  {id:'m',role:'assistant',text:'',runId:'r',createdAt:'now',content:[{type:'toolCall',toolCallId:'t',status:'completed',output:'original'}]}
 ]};
 const event=previews=>({sessionId:'s',runId:'r',seq:2,time:'later',type:'session.toolPreviews',data:{previews}});
 const next=applyAgentEvent(previous,event([{messageId:'m',toolCallId:'t',output:'short'}]));
 assert.equal(next.messages[0].content[0].output,'short');assert.equal(previous.messages[0].content[0].output,'original');
 assert.throws(()=>applyAgentEvent(previous,event([{messageId:'m',toolCallId:'t',output:'short'},{messageId:'missing',toolCallId:'t',output:'x'}])));
 assert.equal(previous.messages[0].content[0].output,'original');
 assert.throws(()=>applyAgentEvent(previous,event([{messageId:'m',toolCallId:'t',output:'x'.repeat(641)}])));
 previous.messages[0].content[0].status='running';
 assert.throws(()=>applyAgentEvent(previous,event([{messageId:'m',toolCallId:'t',output:'short'}])));
});
