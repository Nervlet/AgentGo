import assert from 'node:assert/strict';
import {test} from 'node:test';
import {harness,plain} from '../helpers/workbench-harness.mjs';

test('first entry and restore have a dedicated surface; background expiration does not replace an entered workbench',()=>{
 const h=harness();h.open();const p=h.index;
 p.appIdentity={phase:'signedOut',failure:'',entry:'welcome'};assert.equal(p.identityPageVisible(),true);
 p.appIdentity={phase:'checking',failure:'',entry:'restoring'};assert.equal(p.identityPageVisible(),true);
 p.appIdentity={phase:'signedIn',failure:'',entry:'workbench'};p.identityChanged();assert.equal(p.identityPageVisible(),false);
 p.appIdentity={phase:'signedOut',failure:'network',entry:'workbench'};p.identityChanged();assert.equal(p.identityPageVisible(),false);
 p.appIdentity={phase:'signedOut',failure:'',entry:'welcome'};p.identityChanged();assert.equal(p.identityPageVisible(),true);
});
test('AI action requests login without changing selection, drafts, tools, settings routes or SSH sessions',async()=>{
 let cancelled=0;
 const h=harness(false,{'../core/identity/AppIdentityRuntime':{AppIdentityRuntime:{signedIn:()=>false,restoreForSend:async()=>'signIn',cancelSignIn:()=>cancelled++}}});
 h.open();const p=h.index;p.appIdentity={phase:'signedOut',failure:'',entry:'workbench'};
 p.setDraft('Do not submit this draft',p.selectedTaskId);
 const before=plain(p.snapshot());
 await p.send();assert.equal(p.identityLoginOpen,true);assert.equal(h.calls.agentSends.length,0);
 assert.deepEqual(plain(p.snapshot()),before);
 for(const width of [390,1100,390]){p.updateViewportWidth(width);assert.equal(p.identityPageVisible(),true);}
 assert.equal(p.onBackPress(),true);assert.equal(p.identityLoginOpen,false);assert.equal(cancelled,1);
 assert.equal(p.task().draft,'Do not submit this draft');assert.equal(h.calls.disconnects.length,0);
 assert.equal(h.calls.agentDisconnects.length,0);
});
test('successful reauthorization returns to the existing page and never automatically sends a captured action',async()=>{
 const h=harness(false,{'../core/identity/AppIdentityRuntime':{AppIdentityRuntime:{signedIn:()=>false,restoreForSend:async()=>'signIn',cancelSignIn(){}}}});
 h.open();const p=h.index;p.appIdentity={phase:'signedOut',failure:'',entry:'workbench'};p.setDraft('Keep my text',p.selectedTaskId);
 await p.send();const selected=p.selectedTaskId;
 p.appIdentity={phase:'signedIn',failure:'',entry:'workbench'};p.identityChanged();
 assert.equal(p.identityPageVisible(),false);assert.equal(p.selectedTaskId,selected);assert.equal(p.task().draft,'Keep my text');
 assert.equal(h.calls.agentSends.length,0);
});
function awaitingSend() {
 let resolve, requests=0;
 const h=harness(true,{'../core/identity/AppIdentityRuntime':{AppIdentityRuntime:{signedIn:()=>false,restoreForSend:()=>{
  requests++;return new Promise(r=>{resolve=r;});
 }}}});
 const state=h.open(),p=h.index;
 p.appIdentity={phase:'checking',failure:'',entry:'workbench'};
 p.setDraft('Keep this draft',state.selectedTaskId);
 return {h,p,state,finish:result=>resolve(result),requests:()=>requests};
}

test('send waits for silent authorization and dispatches the original draft only once',async()=>{
 const f=awaitingSend();
 const first=f.p.send();await f.p.send();
 assert.equal(f.requests(),1);assert.equal(f.h.calls.agentSends.length,0);
 assert.equal(f.p.identityPageVisible(),false);assert.equal(f.p.identitySendTask,f.state.selectedTaskId);
 f.finish('ready');await first;
 assert.equal(f.p.identitySendTask,'');
 assert.equal(f.h.calls.agentSends.length,1);assert.equal(f.h.calls.agentSends[0][0].draft,'Keep this draft');
});

test('network errors stay at the composer and leave the draft available for retry',async()=>{
 const f=awaitingSend(), first=f.p.send();
 f.finish('network');await first;
 assert.equal(f.p.identitySendFailure,'network');assert.equal(f.p.identityPageVisible(),false);
 assert.equal(f.p.task().draft,'Keep this draft');assert.equal(f.h.calls.agentSends.length,0);
 const retry=f.p.send();f.finish('ready');await retry;
 assert.equal(f.p.identitySendFailure,'');assert.equal(f.h.calls.agentSends.length,1);
});

test('edits, switching away and back, and backgrounding cancel a send waiting for login',async()=>{
 const change=[f=>{f.p.setDraft('changed');f.p.setDraft('Keep this draft');}, f=>{
  f.p.selectedTaskId=f.state.tasks.find(task=>task.id!==f.state.selectedTaskId).id;f.p.onSelectedTaskChanged();
  f.p.selectedTaskId=f.state.selectedTaskId;f.p.onSelectedTaskChanged();
 },f=>{f.p.workbenchForeground=false;f.p.onForegroundChanged();f.p.workbenchForeground=true;f.p.onForegroundChanged();}];
 for(const invalidate of change){
  const f=awaitingSend(), first=f.p.send();invalidate(f);f.finish('ready');await first;
  assert.equal(f.h.calls.agentSends.length,0);assert.equal(f.p.identityPageVisible(),false);
  assert.equal(f.p.task().draft,'Keep this draft');assert.equal(f.p.identitySendTask,'');
 }
});

test('a queued follow-up cannot target a different run after silent authorization',async()=>{
 const f=awaitingSend();
 f.p.agentView={...f.p.agentView,snapshot:{activeRunId:'previous'}};
 const first=f.p.enqueueAgent('followUp');
 f.p.agentView={...f.p.agentView,snapshot:{activeRunId:'another'}};
 f.h.application.sessions.enqueue=()=>assert.fail('do not enqueue on a different run');
 f.finish('ready');await first;
 assert.equal(f.p.task().draft,'Keep this draft');
});

test('privacy back returns to login before dismissing reauthorization; welcome does not navigate the hidden workbench',()=>{
 const h=harness();h.open();const p=h.index;p.appIdentity={phase:'signedOut',failure:'',entry:'workbench'};
 p.openIdentityLogin();p.identityNoticeOpen=true;assert.equal(p.onBackPress(),true);
 assert.equal(p.identityNoticeOpen,false);assert.equal(p.identityLoginOpen,true);
 assert.equal(p.onBackPress(),true);assert.equal(p.identityLoginOpen,false);
 p.appIdentity={phase:'signedOut',failure:'',entry:'welcome'};p.settingsPages=['overview','accounts'];
 assert.equal(p.onBackPress(),false);assert.deepEqual(plain(p.settingsPages),['overview','accounts']);
});
