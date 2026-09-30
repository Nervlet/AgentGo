import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {conversationContent} from '../../packages/remote/src/conversation-content.mjs';
import {EventStore} from '../../packages/remote/src/event-store.mjs';
import {nativeHistory} from '../../packages/remote/tests/native-history-fixture.mjs';
import {loadEts} from '../helpers/ets-loader.mjs';
const {applyAgentEvent}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain=value=>JSON.parse(JSON.stringify(value));

test('native checkpoints bound phone history while long runs continue and original tool details remain readable',t=>{
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-pages-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const store=new EventStore(root);store.ensure({sessionId:'long',cwd:root});let phone=store.snapshot('long');
 store.on('event',event=>{phone=applyAgentEvent(phone,plain(event));});
 const run=store.begin('long','req','Original question',{provider:'deepseek',modelId:'deepseek-flash'});
 const native=nativeHistory(store.directory('long'),root,run),user=native.user('Original question');
 store.append('long',run,'message.context',{messageId:'user-'+run,piEntryId:user});
 let first;
 for(let i=0;i<180;i++){
  const content=[{type:'toolCall',id:'call-'+i,name:'bash',arguments:{command:'echo '+i}}];
  const id=native.assistant(content);first??=id;
  store.append('long',run,'message.completed',{messageId:'a-'+i,text:'',content:conversationContent(content),status:'completed'});
  store.append('long',run,'message.context',{messageId:'a-'+i,piEntryId:id});
  native.result('call-'+i,'Original output '+i+' '+ 'x'.repeat(16000));
  store.append('long',run,'tool.completed',{toolCallId:'call-'+i,toolName:'bash',text:'live preview',isError:false});
  assert.equal(phone.status,'running');assert.ok(phone.messages.length<100);
 }
 const id=native.assistant([{type:'text',text:'Finished'}]);
 store.append('long',run,'message.completed',{messageId:'final',text:'Finished',content:[{type:'text',text:'Finished'}],status:'completed'});
 store.append('long',run,'message.context',{messageId:'final',piEntryId:id});store.append('long',run,'run.completed',{});
 assert.deepEqual(plain(phone),plain(store.snapshot('long')));assert.ok(phone.history.before);
 assert.equal(phone.messages.at(-1).text,'Finished');assert.match(store.detail('long',{detailRef:first+':0'}).text,/Original output 0/);
 assert.deepEqual(new EventStore(root).snapshot('long').messages,store.snapshot('long').messages);
});

test('history checkpoints and streaming updates preserve an older reading window',()=>{
 const snapshot={sessionId:'s',cwd:'/work',projectId:'p',title:'t',status:'running',activeRunId:'r',latestSeq:1,updatedAt:'now',
  messages:[{id:'pi-old',role:'user',text:'Old question',runId:'old',createdAt:'now'}],history:{after:'old',total:80}};
 const checkpoint={sessionId:'s',runId:null,seq:2,time:'later',type:'session.history',data:{messages:[],history:{before:'recent',total:82}}};
 const retained=applyAgentEvent(snapshot,checkpoint);assert.equal(retained.messages,snapshot.messages);assert.equal(retained.history,snapshot.history);
 const delta={sessionId:'s',runId:'r',seq:3,time:'later',type:'message.delta',data:{messageId:'new',contentType:'text',contentIndex:0,delta:'new output'}};
 const next=applyAgentEvent(retained,delta);assert.deepEqual(next.messages,snapshot.messages);assert.equal(next.latestSeq,3);
});

test('invalid history messages cannot replace phone content and committed assistant anchors are accepted',()=>{
 const previous={sessionId:'s',cwd:'/work',projectId:'p',title:'t',status:'running',activeRunId:'r',latestSeq:1,updatedAt:'now',
  messages:[{id:'a',role:'assistant',text:'Hello',content:[{type:'text',text:'Hello'}],status:'completed',runId:'r',createdAt:'now'}]};
 assert.throws(()=>applyAgentEvent(previous,{sessionId:'s',runId:null,seq:2,time:'later',type:'session.history',data:{messages:[{}],history:{total:1}}}));
 assert.equal(previous.messages[0].text,'Hello');
 const next=applyAgentEvent(previous,{sessionId:'s',runId:'r',seq:2,time:'later',type:'message.context',data:{messageId:'a',piEntryId:'native'}});
 assert.equal(next.messages[0].piEntryId,'native');assert.equal(previous.messages[0].piEntryId,undefined);
});
