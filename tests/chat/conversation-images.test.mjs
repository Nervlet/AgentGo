import assert from 'node:assert/strict';
import test from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
import { conversationListModel, conversationPresentation, presentationModel } from '../helpers/conversation-list-model.mjs';
const {readConversationImage}=loadEts('entry/src/main/ets/features/chat/service/ConversationImage.ets');
const {validAgentContent}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const {updateComposerAttachments}=loadEts('entry/src/main/ets/features/chat/model/ComposerAttachmentState.ets',{}, {Observed:value=>value});
const page=(field,text,offset,hasMore=false,extra={})=>({detailRef:'entry:1',field,text,nextOffset:offset+text.length,hasMore,mimeType:'image/png',...extra});

test('tool image events survive late assistant envelopes, stay in execution steps and do not duplicate',()=>{
 const {applyAgentEvent}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
 const {conversationDisplayMessages}=conversationPresentation;
 let state={sessionId:'s',cwd:'/work',projectId:'p',title:'Images',status:'running',activeRunId:'r',latestSeq:0,updatedAt:'',messages:[]};
 const send=(type,data)=>{state=applyAgentEvent(state,{sessionId:'s',runId:'r',seq:state.latestSeq+1,type,time:'2026-10-06T11:25:00Z',data});};
 const image={type:'image',mimeType:'image/png',detailRef:'result:1',toolCallId:'picture'};
 send('tool.started',{toolCallId:'picture',toolName:'codemode',input:{code:'screenshot'}});
 send('tool.completed',{toolCallId:'picture',toolName:'codemode',text:'Screenshot',isError:false,content:[image]});
 send('tool.completed',{toolCallId:'picture',toolName:'codemode',text:'Screenshot',isError:false,content:[image]});
 assert.equal(state.messages[0].content.filter(block=>block.type==='image').length,1);
 send('message.completed',{messageId:'assistant',text:'',status:'completed',content:[{type:'toolCall',toolCallId:'picture',toolName:'codemode',status:'running'}]});
 assert.equal(state.messages.length,1);assert.equal(state.messages[0].content[0].status,'completed');
 assert.equal(state.messages[0].content[1].detailRef,'result:1');
 send('message.completed',{messageId:'answer',text:'Scan this code',status:'completed',content:[{type:'text',text:'Scan this code'}]});
 const before=JSON.stringify(state.messages),shown=conversationDisplayMessages(state.messages);
 assert.deepEqual(Array.from(shown,message=>message.kind),['process','message']);
 assert.deepEqual(Array.from(shown[0].items, item => item.block.type), ['toolCall', 'image']);
 assert.deepEqual(JSON.parse(JSON.stringify(shown[0].items[1].block)), image);
 assert.equal(shown[1].text,'Scan this code');
 assert.equal(JSON.stringify(state.messages),before);
 assert.throws(()=>send('tool.completed',{toolCallId:'picture',content:[{...image,toolCallId:'other'}]}),/工具内容无效/);
});

test('tool images follow the process disclosure without hiding final reply images or uploaded images', () => {
  const { ConversationListData } = conversationListModel();
  const { updateChatMessages } = presentationModel;
  const screenshot = { type: 'image', mimeType: 'image/png', detailRef: 'tool:1', toolCallId: 'screenshot' };
  const finalImage = { type: 'image', mimeType: 'image/png', detailRef: 'final:3' };
  const uploaded = { type: 'image', mimeType: 'image/png', detailRef: 'user:1' };
  const source = [
    { id: 'user', role: 'user', text: '', time: '', content: [uploaded] },
    { id: 'final', role: 'assistant', text: '', time: '', runId: 'run', status: 'completed', content: [
      { type: 'toolCall', toolName: 'browser_screenshot', toolCallId: 'screenshot', status: 'completed' },
      { type: 'text', text: 'Result' }, screenshot, finalImage
    ] }
  ];
  const data = new ConversationListData();
  const display = running => conversationPresentation.conversationDisplayMessages(source, running, 'run');
  const rows = () => Array.from({ length: data.totalCount() }, (_, index) => data.getData(index));
  const images = () => rows().filter(row => row.content?.type === 'image').map(row => row.content.detailRef);
  const live = updateChatMessages([], display(true));
  const process = live.find(message => message.kind === 'process');
  assert.deepEqual(Array.from(process.items, item => item.type), ['toolCall', 'text', 'image', 'image']);
  process.expanded = false;
  data.update('task', live);
  assert.deepEqual(images(), [], 'a screenshot arriving while folded does not create a standalone row');
  process.expanded = true;
  data.update('task', live);
  assert.deepEqual(images(), ['tool:1', 'final:3']);
  const settled = updateChatMessages(live, display(false));
  process.expanded = false;
  data.update('task', settled);
  assert.deepEqual(images(), ['final:3']);
  assert.equal(rows().find(row => row.message.role === 'user').message.attachments[0].detailRef, 'user:1');
  process.expanded = true;
  data.update('task', settled);
  assert.deepEqual(images(), ['tool:1', 'final:3']);
  assert.equal(rows().find(row => row.content?.detailRef === 'tool:1').message.kind, 'process');
});

const bubble = (id, role, runId, content, status = 'completed') => ({ id, role, runId, content, status, time: '', text: '' });
const blockText = text => ({ type: 'text', text });
const artifact = (ref, call) => ({ type: 'image', mimeType: 'image/png', detailRef: ref, toolCallId: call });

const presented = (ref, mode, caption) => ({ type: 'image', mimeType: 'image/png', detailRef: ref, artifactMode: mode, text: caption });

test('an action card appears during a running turn without expanding or duplicating tool images', () => {
  const { ConversationListData } = conversationListModel();
  const { updateChatMessages } = presentationModel;
  const source = [bubble('user', 'user', 'run', [blockText('Show the QR code')]),
    bubble('tool', 'assistant', 'run', [artifact('qr:1', 'screenshot'), artifact('inspection:1', 'inspection')]),
    bubble('card', 'assistant', 'run', [presented('qr:1', 'action', 'Scan the login code')]),
    bubble('answer', 'assistant', 'run', [blockText('Continue when ready')])];
  const before = JSON.stringify(source);
  const data = new ConversationListData();
  const display = running => conversationPresentation.conversationDisplayMessages(source, running, 'run');
  const rows = () => Array.from({ length: data.totalCount() }, (_, i) => data.getData(i));
  const imageRefs = () => rows().map(row => row.content).filter(block => block?.type === 'image').map(block => block.detailRef);
  const live = updateChatMessages([], display(true));
  const process = live.find(row => row.kind === 'process');
  process.expanded = false; data.update('task', live);
  assert.deepEqual(imageRefs(), ['qr:1']);
  assert.equal(rows().find(row => row.content?.detailRef === 'qr:1').message.kind, 'artifact');
  process.expanded = true; data.update('task', live);
  assert.deepEqual(imageRefs(), ['inspection:1', 'qr:1']);
  const settled = updateChatMessages(live, display(false));
  const card = settled.find(row => row.kind === 'artifact');
  assert.equal(card, live.find(row => row.kind === 'artifact'), 'the live QR should not remount on completion');
  assert.equal(card.blocks[0].text, 'Scan the login code');
  assert.equal(settled.at(-1).text, 'Continue when ready');
  assert.equal(JSON.stringify(source), before, 'delivery does not rewrite the transcript or copy bytes');
});

test('ordinary result cards wait for settlement; text and file paths do not present a tool result', () => {
  const { conversationDisplayMessages } = conversationPresentation;
  const source = [bubble('user', 'user', 'run', [blockText('A new request')]),
    bubble('tool', 'assistant', 'run', [artifact('diagram:1', 'draw')]),
    bubble('card', 'assistant', 'run', [presented('diagram:1', 'result', 'Diagram')]),
    bubble('answer', 'assistant', 'run', [blockText('![Path](file:///private/photo.png)')])];
  const live = conversationDisplayMessages(source, true, 'run');
  assert.ok(!live.some(row => row.kind === 'artifact'));
  const after = conversationDisplayMessages(source);
  assert.equal(after.filter(row => row.kind === 'artifact').length, 1);
  assert.equal(after.at(-1).content[0].type, 'text');
  assert.ok(!(after.find(row => row.kind === 'process')?.items ?? []).some(item => item.block.type === 'image'));
});

test('the live event is run-scoped, validates image metadata, and reconciles with a replayed card ID', () => {
  const { applyAgentEvent } = loadEts('entry/src/main/ets/core/agent/AgentState.ets');
  const state = {sessionId:'s',cwd:'/work',projectId:'p',title:'Images',status:'running',activeRunId:'r',latestSeq:0,updatedAt:'',messages:[]};
  const block = presented('png:1','action','Scan');
  const event = { sessionId:'s', runId:'r', seq:1, time:'2026-10-06T11:25:00Z', type:'artifact.presented',
    data:{ messageId:'pi-capture', piEntryId:'capture', content:[block] } };
  const first = applyAgentEvent(state,event);
  assert.equal(first.messages.length,1);assert.equal(first.messages[0].content[0].artifactMode,'action');
  const second = applyAgentEvent(first,{...event,seq:2});
  assert.equal(second.messages.length,1);
  assert.throws(()=>applyAgentEvent(state,{...event,runId:'other'}),/任务标识|编号|不一致|不匹配/);
  for(const malformed of [{...block,detailRef:'/private/img.png'},{...block,data:'aaa'},{...block,artifactMode:'invalid'}])
    assert.throws(()=>applyAgentEvent(state,{...event,data:{...event.data,content:[malformed]}}));
});

test('a bounded thumbnail is read once; the full image is fetched only by an explicit preview request',async()=>{
  const requests=[];
  const read=async(ref,field,offset)=>{requests.push([ref,field,offset]);return page(field,field==='thumbnail'?'cGlj':offset?'Yg==':'YWFh',offset,field==='output'&&offset===0);};
  assert.equal(await readConversationImage(read,'entry:1',true,()=>true),'data:image/png;base64,cGlj');
  assert.deepEqual(requests,[['entry:1','thumbnail',0]]);
  assert.equal(await readConversationImage(read,'entry:1',false,()=>true),'data:image/png;base64,YWFhYg==');
  assert.deepEqual(requests.slice(1),[['entry:1','output',0],['entry:1','output',4]]);
});
test('closing a preview or switching tasks stops paging and rejects malformed or oversized image responses',async()=>{
  let active=true,calls=0;
  assert.equal(await readConversationImage(async()=>{calls++;active=false;return page('output','data',0,true);},'entry:1',false,()=>active),'');
  assert.equal(calls,1);
  for(const bad of [page('thumbnail','x',0,false,{mimeType:'text/html'}),page('thumbnail','x',0,false,{detailRef:'other:1'}),
    page('thumbnail','',0,true),page('thumbnail','x'.repeat(32769),0)])
    await assert.rejects(readConversationImage(async()=>bad,'entry:1',true,()=>true),/图片响应无效/);
});
test('history image references are valid without embedding the original bytes in snapshots',()=>{
  assert.equal(validAgentContent([{type:'image',mimeType:'image/png',detailRef:'entry:1'}]),true);
  assert.equal(validAgentContent([{type:'image',mimeType:'image/png'}]),false);
  assert.equal(validAgentContent([{type:'image',mimeType:'text/html',detailRef:'entry:1'}]),false);
});

test('upload progress and retry update the same attachment tile so preview state survives',()=>{
  const file={id:'photo',name:'很长的截图文件名.jpg',size:100,status:'uploading',transferred:0,remotePath:'',
    target:'host',error:'',mimeType:'image/jpeg',localPath:'/app/chat-attachments/photo'};
  const before=JSON.stringify(file);let items=updateComposerAttachments([],[file]);const retained=items[0];
  for(const transferred of [10,40,99]){
    items=updateComposerAttachments(items,[{...file,transferred}]);
    assert.equal(items[0],retained);assert.equal(retained.transferred,transferred);
  }
  items=updateComposerAttachments(items,[{...file,status:'error',error:'网络断开'}]);
  assert.equal(items[0],retained);assert.equal(retained.error,'网络断开');
  items=updateComposerAttachments(items,[{...file,status:'ready',transferred:100,remotePath:'/upload/photo.jpg'}]);
  assert.equal(items[0],retained);assert.equal(retained.status,'ready');assert.equal(retained.error,'');
  assert.equal(updateComposerAttachments(items,[]).length,0);assert.equal(JSON.stringify(file),before);
});
