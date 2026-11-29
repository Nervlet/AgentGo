import test, {beforeEach,afterEach} from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import os from 'node:os';
import {EventEmitter} from 'node:events';
import {normalizeModel,normalizeCredential,CODEX_BASE_URL} from '../src/model.mjs';
import {loadPi,createPiRun} from '../src/pi-adapter.mjs';
import {prepareProviderRuntime} from '../src/provider-runtime.mjs';
import {createWorkerRun} from '../src/worker-runtime.mjs';
import {RunService} from '../src/run-service.mjs';
import {EventStore} from '../src/event-store.mjs';
import {codexCredential,codexSse} from './helpers/codex.mjs';
// These are offline transport fixtures, independent of the host Agent's active proxy.
const proxyKeys=['AGENTGO_NETWORK_PROXY','HTTPS_PROXY','HTTP_PROXY','ALL_PROXY'];
let proxyEnvironment;
beforeEach(()=>{proxyEnvironment=Object.fromEntries(proxyKeys.map(key=>[key,process.env[key]]));for(const key of proxyKeys)delete process.env[key];});
afterEach(()=>{for(const key of proxyKeys){if(proxyEnvironment[key]===undefined)delete process.env[key];else process.env[key]=proxyEnvironment[key];}});
const choice=()=>normalizeModel({provider:'openai-codex',modelId:'gpt-5.6-sol'});
function temporary(t){const root=fs.mkdtempSync(path.join(os.tmpdir(),'agentgo-codex-'));t.after(()=>fs.rmSync(root,{recursive:true,force:true}));return root;}
function files(root){return fs.readdirSync(root,{withFileTypes:true}).flatMap(item=>item.isDirectory()?files(path.join(root,item.name)):[path.join(root,item.name)]);}

test('Codex OAuth routes only to its fixed official endpoint and requires an account-bound unexpired access token',()=>{
 const model=choice(),credential=codexCredential();assert.equal(model.baseUrl,CODEX_BASE_URL);
 assert.equal(normalizeModel({...model,baseUrl:CODEX_BASE_URL+'/'}).baseUrl,CODEX_BASE_URL);
 for(const baseUrl of ['', 'https://api.openai.com/v1','http://127.0.0.1:8080','https://chatgpt.com.evil.example/backend-api','https://chatgpt.com/backend-api/codex'])
  assert.throws(()=>normalizeModel({...model,baseUrl}),{code:'INVALID_MODEL'});
 const normalized=normalizeCredential(model,credential);assert.equal(normalized.apiKey,credential.apiKey);assert.equal(normalized.accountId,credential.accountId);assert.ok(normalized.expiresAt<=credential.expiresAt);
 for(const invalid of [undefined,[],{apiKey:'sk-not-an-oauth-token'}, {...credential,authType:'apiKey'}, {...credential,accountId:'another-account'},
  {...credential,accountId:'account\nheader'}, {...credential,expiresAt:'9999999999999'}, {...credential,refreshToken:'never-forward'}, {...credential,refresh:'never-forward'},
  {...credential,apiKey:credential.apiKey+' '},codexCredential({header:{alg:'none'}}),codexCredential({payload:{exp:0}}),
  codexCredential({payload:{exp:Math.floor(Date.now()/1000)+3600,'https://api.openai.com/auth':{chatgpt_account_id:22}}})])
  assert.throws(()=>normalizeCredential(model,invalid),error=>error.code==='INVALID_CREDENTIAL'&&!error.message.includes(credential.apiKey)&&!error.message.includes('never-forward'));
 assert.throws(()=>normalizeCredential(model,codexCredential({expiresAt:Date.now()-1})),{code:'CREDENTIAL_EXPIRED'});
 const expiredJwt=codexCredential({expiresAt:Date.now()+3600000,payload:{exp:1,'https://api.openai.com/auth':{chatgpt_account_id:credential.accountId}}});
 assert.throws(()=>normalizeCredential(model,expiredJwt),{code:'CREDENTIAL_EXPIRED'});
 assert.throws(()=>normalizeCredential(normalizeModel({provider:'openai',modelId:'gpt-5-mini'}),credential),{code:'INVALID_CREDENTIAL'});
 // OpenAI is API-key only; Sign in with ChatGPT is not accepted.
 assert.throws(()=>normalizeCredential(normalizeModel({provider:'openai',modelId:'gpt-5-mini',baseUrl:'https://api.openai.com/v1'}),{apiKey:'token',authType:'oauth',accountId:'siwc-'+'a'.repeat(43),expiresAt:Date.now()+60000}),{code:'INVALID_CREDENTIAL'});
});

test('invalid Codex credentials fail before loading the SDK or creating task files',async()=>{
 let loaded=false;await assert.rejects(()=>createPiRun({model:choice(),credential:{apiKey:'manual-key'}},{load:async()=>{loaded=true;throw Error('unexpected');}}),{code:'INVALID_CREDENTIAL'});assert.equal(loaded,false);
});

test('real Pi Codex provider sends the brokered bearer/account headers through explicit SSE fetch without remote refresh',{timeout:20000},async()=>{
 const {sdk,ai}=await loadPi(),credential=codexCredential(),requests=[];
 const {modelRuntime,model}=await prepareProviderRuntime(choice(),credential.apiKey,sdk,ai,credential);
 const auth=await modelRuntime.getAuth(model);assert.equal(auth.auth.apiKey,credential.apiKey);
 const answer=await modelRuntime.streamSimple(model,{messages:[{role:'user',content:'fixture',timestamp:1}]},{transport:'websocket',maxRetries:0,
  fetch:async(input,init)=>{requests.push({url:String(input),init,headers:new Headers(init.headers)});return codexSse();}}).result();
 assert.equal(answer.stopReason,'stop',answer.errorMessage);assert.equal(answer.content.find(item=>item.type==='text').text,'Codex fixture answer');
 assert.equal(requests.length,1);const request=requests[0];assert.equal(request.url,CODEX_BASE_URL+'/codex/responses');
 assert.equal(request.headers.get('authorization'),'Bearer '+credential.apiKey);assert.equal(request.headers.get('chatgpt-account-id'),credential.accountId);
 assert.equal(request.headers.get('originator'),'pi');assert.equal(request.headers.get('accept'),'text/event-stream');assert.equal(request.init.redirect,'error');
});

test('Codex expiry between requests fails before network access and asks the phone to refresh',async t=>{
 const now=Date.now(),credential=codexCredential({expiresAt:now+60000}),{sdk,ai}=await loadPi();
 const {modelRuntime,model}=await prepareProviderRuntime(choice(),credential.apiKey,sdk,ai,credential);
 t.mock.method(Date,'now',()=>now+120000);let fetched=false;
 assert.throws(()=>modelRuntime.streamSimple(model,{messages:[]},{fetch:async()=>{fetched=true;return codexSse();}}),error=>error.code==='CREDENTIAL_EXPIRED'&&/手机/.test(error.message));
 assert.equal(fetched,false);
});

test('Codex worker retains no credential files and redacts the access token from streaming and persisted Pi history',{timeout:20000},async t=>{
 const root=temporary(t),credential=codexCredential(),events=[];let requests=0;
 t.mock.method(globalThis,'fetch',async(input,init)=>{requests++;assert.equal(String(input),CODEX_BASE_URL+'/codex/responses');assert.equal(init.redirect,'error');return codexSse('Echo '+credential.apiKey);});
 const worker=createWorkerRun({sessionDir:root,cwd:root,resourceHome:path.join(root,'empty-home'),runId:'codex-fixture',prompt:'Local transport fixture',model:choice(),credential},message=>events.push(message));
 assert.equal(await worker.run(),undefined);assert.ok(requests>=1,'streaming cache warming may issue additional fixture requests');assert.ok(events.some(event=>event.eventType==='message.completed'));
 assert.ok(!JSON.stringify(events).includes(credential.apiKey));assert.ok(JSON.stringify(events).includes('[redacted]'));
 const saved=files(root);assert.ok(saved.some(file=>file.endsWith('.jsonl')));assert.ok(!saved.some(file=>file.endsWith('auth.json')));
 for(const file of saved)assert.ok(!fs.readFileSync(file,'utf8').includes(credential.apiKey),path.basename(file));
});

test('short-lived OAuth metadata crosses private worker IPC only and expired duplicate requests are never rerun',t=>{
 const root=temporary(t),store=new EventStore(root);store.ensure({sessionId:'codex-session',cwd:root,projectId:'p',title:'Codex'});
 class Child extends EventEmitter {sent=[];send(message,done){this.sent.push(message);done?.();}kill(){this.emit('exit');}}
 const child=new Child(),runs=new RunService(store,{sdkReady:()=>true,workerFactory:()=>child});const credential=codexCredential();
 const params={sessionId:'codex-session',requestId:'one',prompt:'fixture',model:choice(),credential};
 const accepted=runs.start(params);assert.deepEqual(child.sent[0].credential,normalizeCredential(params.model,credential));
 assert.equal(runs.start({...params,credential:codexCredential({expiresAt:Date.now()-1})}).duplicate,true);assert.equal(child.sent.length,1);
 for(const file of files(root)){const text=fs.readFileSync(file,'utf8');assert.ok(!text.includes(credential.apiKey));assert.ok(!text.includes(credential.accountId));}
 child.emit('message',{type:'end'});child.emit('exit');
 assert.throws(()=>runs.start({...params,requestId:'two',credential:codexCredential({expiresAt:Date.now()-1})}),{code:'CREDENTIAL_EXPIRED'});
 assert.equal(store.snapshot(params.sessionId).activeRunId,null);assert.ok(accepted.accepted);
});

test('Codex upstream authentication failures give safe phone refresh guidance instead of echoing provider bodies',{timeout:20000},async t=>{
 const root=temporary(t),credential=codexCredential(),events=[];
 t.mock.method(globalThis,'fetch',async()=>new Response(JSON.stringify({error:{message:'upstream body '+credential.apiKey}}),{status:401,headers:{'content-type':'application/json'}}));
 const worker=createWorkerRun({sessionDir:root,cwd:root,resourceHome:path.join(root,'empty-home'),runId:'codex-error',prompt:'Fixture',model:choice(),credential},message=>events.push(message));
 const error=await worker.run();assert.equal(error.code,'AUTH_FAILED');assert.match(error.message,/HTTP 401/);assert.match(error.message,/手机重新登录/);assert.ok(!error.message.includes(credential.apiKey));
 assert.ok(!JSON.stringify(events).includes(credential.apiKey));
 for(const file of files(root))assert.ok(!fs.readFileSync(file,'utf8').includes(credential.apiKey),path.basename(file));
});

for(const status of [403,429])test('Codex HTTP '+status+' survives the real Pi privacy hook without suggesting login',{timeout:30000},async t=>{
 const root=temporary(t),credential=codexCredential(),events=[];
 const providerBodyMarker='fixture-codex-provider-body-only:';
 t.mock.method(globalThis,'fetch',async()=>new Response(JSON.stringify({error:{code:status===429?'usage_limit_reached':'access_denied',message:providerBodyMarker+credential.apiKey}}),{status,headers:{'content-type':'application/json'}}));
 const worker=createWorkerRun({sessionDir:root,cwd:root,resourceHome:path.join(root,'empty-home'),runId:'codex-'+status,prompt:'Fixture',model:choice(),credential},message=>events.push(message));
 const error=await worker.run();assert.equal(error.code,status===429?'PROVIDER_RATE_LIMIT':'PROVIDER_FORBIDDEN');
 assert.doesNotMatch(error.message,/重新登录|刷新授权/);assert.ok(!JSON.stringify(events).includes(credential.apiKey));
 for(const file of files(root)){const saved=fs.readFileSync(file,'utf8');assert.ok(!saved.includes(credential.apiKey));assert.ok(!saved.includes(providerBodyMarker));}
});
