import test from 'node:test';
import assert from 'node:assert/strict';
import {conversationForTitle,cleanSessionTitle,generateSessionTitle,TITLE_LIMIT} from '../src/core.mjs';
const conversation=[{role:'user',text:'修复登录'},{role:'assistant',text:'已修复登录超时问题',status:'completed'}];
test('only bounded user-visible messages are summarized',()=>{
 const text=conversationForTitle([...conversation,{role:'toolResult',text:'secret-token'},{role:'assistant',content:[{type:'thinking',text:'private'},{type:'toolCall',arguments:{key:'secret'}},{type:'text',text:'可见回复'}]}]);
 assert.match(text,/修复登录/);assert.match(text,/可见回复/);assert.doesNotMatch(text,/secret|private/);
 assert.ok(conversationForTitle(Array.from({length:30},(_,i)=>({role:i%2?'assistant':'user',text:String(i)+'x'.repeat(5000)}))).length<5000);
 assert.equal(conversationForTitle([{role:'user',text:'你好'},{role:'assistant',text:'有什么可以帮忙？'}]),'');
});
test('normalizes title wrappers, suppresses generic answers, preserves Unicode',()=>{
 assert.equal(cleanSessionTitle('标题：“修复登录超时”。'),'修复登录超时');
 for(const value of ['','SKIP','新会话',null,'title: NONE'])assert.equal(cleanSessionTitle(value),null);
 assert.equal([...cleanSessionTitle('😀'.repeat(80))].length,TITLE_LIMIT);
});
test('errors, timeout and external abort keep the fallback without hanging',async()=>{
 assert.equal(await generateSessionTitle(conversation,{complete:async()=>{throw Error('offline');}}),null);
 let cancelled;assert.equal(await generateSessionTitle(conversation,{timeoutMs:10,complete:(_prompt,signal)=>{cancelled=signal;return new Promise(()=>{});}}),null);assert.equal(cancelled.aborted,true);
 const controller=new AbortController();controller.abort();let called=false;
 assert.equal(await generateSessionTitle(conversation,{signal:controller.signal,complete:()=>{called=true;}}),null);assert.equal(called,false);
});
test('successful generation uses the task language prompt and no tools',async()=>{
 assert.equal(await generateSessionTitle(conversation,{complete:async(prompt,signal)=>{assert.match(prompt,/Use the language of the user's task/);assert.match(prompt,/修复登录/);assert.equal(signal.aborted,false);return '修复登录超时';}}),'修复登录超时');
});
