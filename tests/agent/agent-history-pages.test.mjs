import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {conversationContent} from '../../packages/remote/src/conversation-content.mjs';
import {EventStore} from '../../packages/remote/src/event-store.mjs';
import {nativeHistory} from '../../packages/remote/tests/native-history-fixture.mjs';
import {loadEts} from '../helpers/ets-loader.mjs';
const {applyAgentEvent,mergeAgentHistory}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const plain=value=>JSON.parse(JSON.stringify(value));

test('native checkpoints bound the server cache without removing displayed phone history or original tool details',t=>{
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
  assert.equal(phone.status,'running');assert.equal(phone.messages.length,i+2);
  assert.ok(store.snapshot('long').messages.length<100);
 }
 const id=native.assistant([{type:'text',text:'Finished'}]);
 store.append('long',run,'message.completed',{messageId:'final',text:'Finished',content:[{type:'text',text:'Finished'}],status:'completed'});
 store.append('long',run,'message.context',{messageId:'final',piEntryId:id});store.append('long',run,'run.completed',{});
 assert.equal(phone.messages.length,182);assert.equal(phone.history.before,undefined);assert.equal(phone.messages[0].id,'user-'+run);
 assert.deepEqual(plain(phone.messages.slice(-40).map(message=>({...message,id:'pi-'+message.piEntryId}))),plain(store.snapshot('long').messages));
 assert.equal(phone.messages.at(-1).text,'Finished');assert.match(store.detail('long',{detailRef:first+':0'}).text,/Original output 0/);
 assert.deepEqual(new EventStore(root).snapshot('long').messages,store.snapshot('long').messages);
});

test('history checkpoints and streaming updates preserve an older reading window',()=>{
 const snapshot={sessionId:'s',cwd:'/work',projectId:'p',title:'t',status:'running',activeRunId:'r',latestSeq:1,updatedAt:'now',
  messages:[{id:'pi-old',role:'user',text:'Old question',runId:'old',createdAt:'now'}],history:{after:'old',total:80}};
 const checkpoint={sessionId:'s',runId:null,seq:2,time:'later',type:'session.history',data:{messages:[],history:{before:'recent',total:82}}};
 const retained=applyAgentEvent(snapshot,checkpoint);assert.equal(retained.messages,snapshot.messages);
 assert.equal(retained.history.after,'old');assert.equal(retained.history.total,82);
 const delta={sessionId:'s',runId:'r',seq:3,time:'later',type:'message.delta',data:{messageId:'new',contentType:'text',contentIndex:0,delta:'new output'}};
 const next=applyAgentEvent(retained,delta);assert.deepEqual(next.messages,snapshot.messages);assert.equal(next.latestSeq,3);
});

const nativeMessage=(entry,role='user')=>({id:'pi-'+entry,piEntryId:entry,role,text:entry,runId:'run-'+entry,createdAt:'now',
 ...(role==='assistant'?{content:[{type:'text',text:entry}],status:'completed'}:{})});
const historySnapshot=(messages,history)=>({sessionId:'s',cwd:'/work',projectId:'p',title:'t',status:'idle',activeRunId:null,
 latestSeq:10,updatedAt:'now',messages,history});

test('a distant around window never fabricates continuity and retains overlapping transport aliases',()=>{
 const retained={...nativeMessage('same'),id:'transport-user'};
 const previous=historySnapshot([nativeMessage('old'),retained],{before:'old',after:'same',total:200,revision:'r1'});
 const incoming=historySnapshot([nativeMessage('new'),nativeMessage('same')],{before:'new',after:'same',total:200,revision:'r2'});
 const jumped=mergeAgentHistory(previous,incoming,'around');
 assert.deepEqual(plain(jumped.messages.map(message=>message.id)),['pi-new','transport-user']);
 assert.deepEqual(plain(jumped.history),incoming.history);assert.equal(jumped.messages.some(message=>message.piEntryId==='old'),false);
 const refreshed=mergeAgentHistory(jumped,historySnapshot([nativeMessage('latest')],{before:'latest',total:201,revision:'r3'}),'refresh');
 assert.equal(refreshed.messages,jumped.messages);assert.equal(refreshed.history.revision,'r3');
});

test('adjacent history pages accumulate, deduplicate overlap and retain the outermost cursors',()=>{
 const latest=historySnapshot([nativeMessage('c'),nativeMessage('d','assistant')],{before:'c',total:100});
 const older=historySnapshot([nativeMessage('a'),nativeMessage('b','assistant'),nativeMessage('c')],{before:'a',after:'c',total:100});
 const merged=mergeAgentHistory(latest,older,'before');
 assert.deepEqual(plain(merged.messages.map(m=>m.id)),['pi-a','pi-b','pi-c','pi-d']);
 assert.deepEqual(plain(merged.history),{before:'a',total:100});assert.equal(latest.messages.length,2);
 const newer=historySnapshot([nativeMessage('d','assistant'),nativeMessage('e')],{before:'d',after:'e',total:101});
 const extended=mergeAgentHistory({...merged,history:{...merged.history,after:'d'}},newer,'after');
 assert.deepEqual(plain(extended.messages.map(m=>m.id)),['pi-a','pi-b','pi-c','pi-d','pi-e']);
 assert.deepEqual(plain(extended.history),{before:'a',after:'e',total:101});
});

test('native checkpoints preserve transport row IDs, attachments, loaded pages and live updates',()=>{
 const live={...nativeMessage('b','assistant'),id:'live-answer',text:'partial',status:'streaming'};
 const previous=historySnapshot([nativeMessage('a'),live],{before:'a',total:80});previous.status='running';previous.activeRunId=live.runId;
 const page=historySnapshot([nativeMessage('b','assistant'),nativeMessage('c')],{before:'b',total:81});
 const merged=mergeAgentHistory(previous,{...page,status:'running',activeRunId:live.runId},'refresh');
 assert.deepEqual(plain(merged.messages.map(m=>m.id)),['pi-a','live-answer','pi-c']);assert.equal(merged.history.before,'a');
 const next=applyAgentEvent(merged,{sessionId:'s',runId:live.runId,seq:11,time:'later',type:'message.delta',
  data:{messageId:'live-answer',contentType:'text',contentIndex:0,delta:'!'}});
 assert.equal(next.messages.length,3);assert.equal(next.messages[1].text,'b!');assert.equal(live.text,'partial');
 const user={...nativeMessage('image'),id:'user-live',images:[{path:'/image.png',mimeType:'image/png'}]};
 const checkpoint=mergeAgentHistory(historySnapshot([user],{total:1}),historySnapshot([nativeMessage('image')],{total:1}),'refresh');
 assert.equal(checkpoint.messages[0].id,'user-live');assert.equal(checkpoint.messages[0].images,user.images);
});

test('a native row arriving before its live context event is reconciled once at the native chronological position',()=>{
 const live={id:'live-answer',role:'assistant',text:'partial',content:[{type:'text',text:'partial'}],status:'streaming',runId:'run-b',createdAt:'now'};
 const previous={...historySnapshot([nativeMessage('a'),live],{total:2}),status:'running',activeRunId:'run-b'};
 const page={...previous,messages:[nativeMessage('a'),nativeMessage('b','assistant'),nativeMessage('c'),live],history:{total:3}};
 const merged=mergeAgentHistory(previous,page,'refresh');
 const completed=applyAgentEvent(merged,{sessionId:'s',runId:'run-b',seq:11,time:'later',type:'message.completed',
  data:{messageId:'live-answer',text:'Full answer',content:[{type:'text',text:'Full answer'}],status:'completed'}});
 const committed=applyAgentEvent(completed,{sessionId:'s',runId:'run-b',seq:12,time:'later',type:'message.context',
  data:{messageId:'live-answer',piEntryId:'b'}});
 assert.deepEqual(plain(committed.messages.map(m=>m.id)),['pi-a','live-answer','pi-c']);
 assert.equal(committed.messages[1].text,'Full answer');assert.equal(committed.messages[1].piEntryId,'b');
 assert.equal(previous.messages.length,2);assert.equal(previous.messages[1].piEntryId,undefined);
});

test('refresh retains a continuous reading window across a gap; explicit latest can jump over it',()=>{
 const previous=historySnapshot([nativeMessage('old')],{before:'old',total:100});
 const recent=historySnapshot([nativeMessage('new')],{before:'new',total:120});
 const refreshed=mergeAgentHistory(previous,recent,'refresh');
 assert.equal(refreshed.messages,previous.messages);assert.deepEqual(plain(refreshed.history),{before:'old',after:'old',total:120});
 const latest=mergeAgentHistory(refreshed,recent,'latest');assert.equal(latest,recent);
 const adjacent=mergeAgentHistory(previous,historySnapshot([nativeMessage('old'),nativeMessage('new')],{before:'new',total:120}),'latest');
 assert.equal(adjacent.messages.length,2);assert.equal(adjacent.history.before,'old');
});

test('remote reset and conflicting native identities cannot silently stitch unrelated history',()=>{
 const previous=historySnapshot([nativeMessage('a')],{total:2}),reset=historySnapshot([],{total:0});reset.latestSeq=0;
 assert.equal(mergeAgentHistory(previous,reset,'refresh'),reset);
 const conflict=historySnapshot([{...nativeMessage('a'),runId:'another-run'}],{total:2});
 assert.throws(()=>mergeAgentHistory(previous,conflict,'before'),/标识冲突/);assert.equal(previous.messages[0].runId,'run-a');
});

test('invalid history messages cannot replace phone content and committed assistant anchors are accepted',()=>{
 const previous={sessionId:'s',cwd:'/work',projectId:'p',title:'t',status:'running',activeRunId:'r',latestSeq:1,updatedAt:'now',
  messages:[{id:'a',role:'assistant',text:'Hello',content:[{type:'text',text:'Hello'}],status:'completed',runId:'r',createdAt:'now'}]};
 assert.throws(()=>applyAgentEvent(previous,{sessionId:'s',runId:null,seq:2,time:'later',type:'session.history',data:{messages:[{}],history:{total:1}}}));
 assert.equal(previous.messages[0].text,'Hello');
 const next=applyAgentEvent(previous,{sessionId:'s',runId:'r',seq:2,time:'later',type:'message.context',data:{messageId:'a',piEntryId:'native'}});
 assert.equal(next.messages[0].piEntryId,'native');assert.equal(previous.messages[0].piEntryId,undefined);
});
