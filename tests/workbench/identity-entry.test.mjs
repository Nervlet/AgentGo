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
 const h=harness(false,{'../core/identity/AppIdentityRuntime':{AppIdentityRuntime:{signedIn:()=>false,cancelSignIn:()=>cancelled++}}});
 h.open();const p=h.index;p.appIdentity={phase:'signedOut',failure:'',entry:'workbench'};
 p.setDraft('Do not submit this draft',p.selectedTaskId);p.settingsPages=['overview','accounts'];
 const before=plain(p.snapshot());const settings=plain(p.settingsPages);
 await p.send();assert.equal(p.identityLoginOpen,true);assert.equal(h.calls.agentSends.length,0);
 assert.deepEqual(plain(p.snapshot()),before);assert.deepEqual(plain(p.settingsPages),settings);
 for(const width of [390,1100,390]){p.updateViewportWidth(width);assert.equal(p.identityPageVisible(),true);}
 assert.equal(p.onBackPress(),true);assert.equal(p.identityLoginOpen,false);assert.equal(cancelled,1);
 assert.equal(p.task().draft,'Do not submit this draft');assert.equal(h.calls.disconnects.length,0);
 assert.equal(h.calls.agentDisconnects.length,0);
});
test('successful reauthorization returns to the existing page and never automatically sends a captured action',async()=>{
 const h=harness(false,{'../core/identity/AppIdentityRuntime':{AppIdentityRuntime:{signedIn:()=>false,cancelSignIn(){}}}});
 h.open();const p=h.index;p.appIdentity={phase:'signedOut',failure:'',entry:'workbench'};p.setDraft('Keep my text',p.selectedTaskId);
 await p.send();const selected=p.selectedTaskId;
 p.appIdentity={phase:'signedIn',failure:'',entry:'workbench'};p.identityChanged();
 assert.equal(p.identityPageVisible(),false);assert.equal(p.selectedTaskId,selected);assert.equal(p.task().draft,'Keep my text');
 assert.equal(h.calls.agentSends.length,0);
});
test('privacy back returns to login before dismissing reauthorization; welcome does not navigate the hidden workbench',()=>{
 const h=harness();h.open();const p=h.index;p.appIdentity={phase:'signedOut',failure:'',entry:'workbench'};
 p.openIdentityLogin();p.identityNoticeOpen=true;assert.equal(p.onBackPress(),true);
 assert.equal(p.identityNoticeOpen,false);assert.equal(p.identityLoginOpen,true);
 assert.equal(p.onBackPress(),true);assert.equal(p.identityLoginOpen,false);
 p.appIdentity={phase:'signedOut',failure:'',entry:'welcome'};p.settingsPages=['overview','accounts'];
 assert.equal(p.onBackPress(),false);assert.deepEqual(plain(p.settingsPages),['overview','accounts']);
});
