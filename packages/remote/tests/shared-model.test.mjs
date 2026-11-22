import assert from 'node:assert/strict';
import {test} from 'node:test';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import {EventEmitter} from 'node:events';
import {EventStore} from '../src/event-store.mjs';
import {RunService} from '../src/run-service.mjs';
import {normalizeModel,oauthAccountSubject} from '../src/model.mjs';
const model=()=>normalizeModel({provider:'deepseek',modelId:'deepseek-flash',thinkingLevel:'low',fastMode:false});
function fixture(t){
 const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-model-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));
 const store=new EventStore(root);store.ensure({sessionId:'chat',cwd:root,title:'Chat'});
 class Child extends EventEmitter{sent=[];send(value){this.sent.push(value);}kill(){this.emit('exit');}}
 const children=[];const runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>{const child=new Child();children.push(child);return child;}});
 return {root,store,runs,children};
}
test('session model is persisted with a CAS revision and two clients cannot overwrite a newer selection',t=>{
 const {root,store}=fixture(t);const one=store.setModel({sessionId:'chat',modelRevision:0,model:model()}).snapshot;
 assert.equal(one.modelRevision,1);
 const changed={...model(),thinkingLevel:'high'};store.setModel({sessionId:'chat',modelRevision:1,model:changed});
 assert.throws(()=>store.setModel({sessionId:'chat',modelRevision:1,model:model()}),{code:'MODEL_CONFLICT'});
 const reopened=new EventStore(root);assert.deepEqual(reopened.snapshot('chat').model,changed);
 assert.equal(reopened.snapshot('chat').modelRevision,2);
});
test('running model is captured once; stale starts do not launch workers and accepted IDs still reconcile',t=>{
 const {store,runs,children}=fixture(t);const params={sessionId:'chat',requestId:'one',prompt:'Hello',model:model(),credential:{apiKey:'private-key'}};
 const first=runs.start(params);assert.equal(children.length,1);assert.deepEqual(store.snapshot('chat').activeModel,model());
 assert.throws(()=>store.setModel({sessionId:'chat',modelRevision:1,model:{...model(),thinkingLevel:'high'}}),{code:'RUN_ACTIVE'});
 children[0].emit('exit');assert.equal(store.snapshot('chat').activeModel,undefined);
 const next={...model(),thinkingLevel:'high'};store.setModel({sessionId:'chat',modelRevision:1,model:next});
 assert.equal(runs.start({...params,credential:{apiKey:'expired-now'},modelRevision:0}).duplicate,true);
 assert.throws(()=>runs.start({...params,requestId:'stale',modelRevision:1}),{code:'MODEL_CONFLICT'});
 assert.equal(children.length,1);assert.equal(store.record('chat').requests.has('stale'),false);
 assert.equal(runs.start({...params,requestId:'next',model:next,modelRevision:2}).accepted,true);
 assert.equal(children.length,2);assert.equal(first.accepted,true);children[1].emit('exit');
});
test('OAuth model identity is a one-way fingerprint, never a persisted account ID or token',t=>{
 const {store,runs,children}=fixture(t);const accountId='organization-private-identifier';
 const payload={exp:Math.floor(Date.now()/1000)+3600,'https://api.openai.com/auth':{chatgpt_account_id:accountId}};
 const apiKey=Buffer.from('{"alg":"RS256"}').toString('base64url')+'.'+Buffer.from(JSON.stringify(payload)).toString('base64url')+'.sig';
 const choice={provider:'openai-codex',modelId:'gpt-5.4',baseUrl:'https://chatgpt.com/backend-api'};
 runs.start({sessionId:'chat',requestId:'oauth',prompt:'Hello',model:choice,credential:{apiKey,authType:'oauth',accountId,expiresAt:payload.exp*1000}});
 const snapshot=store.snapshot('chat');assert.equal(snapshot.model.accountSubject,oauthAccountSubject(accountId));
 assert.ok(!JSON.stringify(snapshot).includes(accountId));assert.ok(!JSON.stringify(snapshot).includes(apiKey));
 children[0].emit('exit');
});
