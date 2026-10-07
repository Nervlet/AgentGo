import assert from 'node:assert/strict';
import test from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
const {readConversationImage}=loadEts('entry/src/main/ets/features/chat/service/ConversationImage.ets');
const {validAgentContent}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
const {updateComposerAttachments}=loadEts('entry/src/main/ets/features/chat/model/ComposerAttachmentState.ets',{}, {Observed:value=>value});
const page=(field,text,offset,hasMore=false,extra={})=>({detailRef:'entry:1',field,text,nextOffset:offset+text.length,hasMore,mimeType:'image/png',...extra});

test('tool image events survive late assistant envelopes, stay outside collapsed execution steps and do not duplicate',()=>{
 const {applyAgentEvent}=loadEts('entry/src/main/ets/core/agent/AgentState.ets');
 const {conversationDisplayMessages}=loadEts('entry/src/main/ets/features/chat/model/ConversationPresentation.ets', { '../../../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets') });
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
 assert.deepEqual(Array.from(shown,message=>message.kind),['process','message','message']);
 assert.equal(shown[0].items.some(item=>item.block.type==='image'),false);
 assert.deepEqual(JSON.parse(JSON.stringify(shown[1].content)),[image]);assert.equal(shown[2].text,'Scan this code');
 assert.equal(JSON.stringify(state.messages),before);
 assert.throws(()=>send('tool.completed',{toolCallId:'picture',content:[{...image,toolCallId:'other'}]}),/工具内容无效/);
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
