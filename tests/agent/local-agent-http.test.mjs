import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { credentialReference } from '../helpers/local-credential-reference.mjs';
const origins=loadEts('entry/src/main/ets/core/agent/local/LocalModelOrigins.ets');
const policy=loadEts('entry/src/main/ets/core/agent/local/LocalModelPolicy.ets',{'./LocalModelOrigins':origins});
const account={provider:'deepseek',baseUrl:'https://model.example/v1'};
const packet={taskId:'global-1',runId:'run-1',id:'run-1-http-1',url:'https://model.example/v1/chat/completions',method:'POST',headers:{authorization:'Bearer agentgo-key-run-1'},body:'{}'};
const bytes=s=>new TextEncoder().encode(s).buffer;
function harness(fetcher, acquire=async()=>({proxy:'no-proxy',release(){}})){
 const calls=[],events=[];let closed=0,cancelled=0;
 const session={fetch:async request=>{calls.push(request);return fetcher(request.options.tracing.httpEventsHandler);},cancel(){cancelled++;},close(){closed++;}};
 class Request {constructor(url,method,headers,body,_a,_b,options){Object.assign(this,{url,method,headers,body,options});}}
 const {LocalAgentHttp}=loadEts('entry/src/main/ets/core/agent/local/LocalAgentHttp.ets',{'@kit.RemoteCommunicationKit':{rcp:{createSession:()=>session,Request}},'@kit.ArkTS':{util:{Base64Helper:class{encodeToStringSync(v){return Buffer.from(v).toString('base64');}},TextEncoder:class{encodeInto(v){return new TextEncoder().encode(v);}},TextDecoder:class{decodeToString(v){return new TextDecoder().decode(v);}}}},'./LocalModelPolicy':policy,'./LocalCredentialReference':credentialReference,'../../network/NetworkProxyRuntime':{NetworkProxyRuntime:{acquireLocal:acquire}}});
 const http=new LocalAgentHttp();return {http,calls,events,get closed(){return closed;},get cancelled(){return cancelled;},send:value=>events.push(value)};
}
test('native stream delivers partial output before fetch finishes, injects key only at allowed origin and disables redirects',async()=>{
 let finish;const done=new Promise(r=>finish=r);
 const h=harness(async events=>{events.onStatusCodeReceive(200);events.onHeaderReceive({'content-type':'text/event-stream','set-cookie':'secret-cookie'});events.onDataReceive(bytes('data: hello\n\n'));await done;return {statusCode:200};});
 const work=h.http.request(packet,account,{apiKey:'private-key'},h.send);await new Promise(setImmediate);
 assert.equal(h.calls[0].headers.authorization,'Bearer private-key');assert.equal(h.calls[0].options.transfer.autoRedirect,false);
 assert.equal(h.events[0].kind,'http.headers');assert.equal(h.events[1].kind,'http.chunk');
 assert.ok(!JSON.stringify(h.events).includes('private-key'));assert.ok(!JSON.stringify(h.events).includes('secret-cookie'));
 finish();await work;assert.equal(h.events.at(-1).kind,'http.end');assert.equal(h.closed,1);
});

test('OpenAI ChatGPT requests use the exact public Responses endpoint and account model allowlist',async()=>{
 const openai={provider:'openai',authType:'oauth',baseUrl:'https://api.openai.com/v1',oauth:{accountId:'siwc-test',models:['gpt-5.4']}};
 const credential={apiKey:'chatgpt-native-secret',authType:'oauth',accountId:'siwc-test',expiresAt:Date.now()+60000};
 const request={...packet,url:'https://api.openai.com/v1/responses',body:JSON.stringify({model:'gpt-5.4',store:true,stream:false})};
 const h=harness(async events=>{events.onStatusCodeReceive(200);events.onHeaderReceive({'content-type':'text/event-stream'});return {statusCode:200};});
 await h.http.request(request,openai,credential,h.send);
 assert.equal(h.calls[0].headers.authorization,'Bearer chatgpt-native-secret');assert.equal(JSON.parse(h.calls[0].body).store,false);assert.equal(JSON.parse(h.calls[0].body).stream,true);
 for(const change of [{url:'https://api.openai.com/v1/chat/completions'},{url:request.url+'?next=other'},{body:'{"model":"not-authorized"}'},{method:'GET'}])await assert.rejects(h.http.request({...request,...change},openai,credential,h.send));
 await assert.rejects(h.http.request(request,openai,{...credential,accountId:'other'},h.send));
 assert.equal(h.calls.length,1);assert.ok(!JSON.stringify(h.events).includes('chatgpt-native-secret'));
});
test('native error responses preserve HTTP status but redact provider bodies that can echo credentials',async()=>{
 for(const reportStatus of [true,false]){
  const h=harness(async events=>{if(reportStatus)events.onStatusCodeReceive(401);events.onHeaderReceive({'content-type':'text/plain'});events.onDataReceive(bytes('invalid private-key'));return {statusCode:401};});
  await h.http.request(packet,account,{apiKey:'private-key'},h.send);
  assert.equal(h.events[0].status,401);const body=h.events.filter(e=>e.kind==='http.chunk').map(e=>Buffer.from(e.data,'base64').toString()).join('');
  assert.match(body,/HTTP 401/);assert.ok(!body.includes('private-key'));
 }
});
test('native cancellation ignores late data and completion, and blocked origins never open a connection',async()=>{
 let handler,finish;const done=new Promise(r=>finish=r);const h=harness(async events=>{handler=events;await done;return {statusCode:200};});
 await assert.rejects(h.http.request({...packet,url:'https://model.example.attacker.invalid/v1'},account,{apiKey:'private-key'},h.send),/配置/);assert.equal(h.calls.length,0);
 const work=h.http.request(packet,account,{apiKey:'private-key'},h.send);await new Promise(setImmediate);h.http.cancelRun('run-1');handler.onStatusCodeReceive(200);handler.onDataReceive(bytes('late'));finish();await work;
 assert.equal(h.events.length,0);assert.equal(h.cancelled,1);assert.equal(h.closed,1);
});
test('provider origin policy rejects userinfo and ambiguous addresses while allowing explicit local endpoints',()=>{
 for(const url of ['https://model.example@attacker.invalid','https://model.example\\@attacker.invalid','https://model.example.invalid','https://model.example/\nsecret'])assert.equal(policy.modelRequestAllowed(url,account),false,url);
 assert.equal(policy.modelRequestAllowed('http://192.168.1.10:11434/v1/chat/completions',{provider:'openai',baseUrl:'http://192.168.1.10:11434/v1'}),true);
 assert.equal(policy.modelRequestAllowed('https://api.deepseek.com/chat/completions',{provider:'deepseek',baseUrl:''}),true);
 assert.equal(policy.supportsLocalProvider('openai-codex'),true);
});

test('model request waits for proxy and forwards explicit native proxy settings, releasing after transfer',async()=>{
 let ready; let released=0; const proxy={url:'http://127.0.0.1:19090',security:{serverAuthentication:{credential:{username:'u',password:'p'}}}};
 const h=harness(async()=>({statusCode:200}),()=>new Promise(r=>ready=r));
 const work=h.http.request(packet,account,{apiKey:'private-key'},h.send);assert.equal(h.calls.length,0);
 ready({proxy,release(){released++;}});await work;assert.deepEqual(h.calls[0].options.proxy,proxy);assert.equal(released,1);
 assert.ok(!JSON.stringify(h.events).includes('19090'));
});
test('cancelling while proxy initializes never starts the model request or leaks a proxy lease',async()=>{
 let ready;let released=0;const h=harness(async()=>({statusCode:200}),()=>new Promise(r=>ready=r));
 const work=h.http.request(packet,account,{apiKey:'private-key'},h.send);h.http.cancelRun('run-1');
 ready({proxy:'no-proxy',release(){released++;}});await work;assert.equal(h.calls.length,0);assert.equal(h.events.length,0);assert.equal(released,1);assert.equal(h.closed,1);
});
test('enabled proxy failure does not silently fall back to direct model transport',async()=>{
 const h=harness(async()=>({statusCode:200}),async()=>{throw new Error('private subscription token');});
 await h.http.request(packet,account,{apiKey:'private-key'},h.send);assert.equal(h.calls.length,0);assert.equal(h.events.length,1);
 assert.equal(h.events[0].kind,'http.error');assert.ok(!JSON.stringify(h.events).includes('private'));assert.equal(h.closed,1);
});

test('Codex exchanges a public account reference for native-only access credentials',async()=>{
 const codex={provider:'openai-codex',authType:'oauth',baseUrl:'https://chatgpt.com/backend-api',oauth:{accountId:'account-123'}};
 const credential={apiKey:'native-only-access-token',authType:'oauth',accountId:'account-123',expiresAt:Date.now()+60000};
 const reference=credentialReference.localCredentialReference(packet.runId,credential.accountId);
 assert.equal(JSON.parse(Buffer.from(reference.split('.')[1],'base64')).run,packet.runId);
 const request={...packet,url:'https://chatgpt.com/backend-api/codex/responses',headers:{authorization:'Bearer '+reference,'chatgpt-account-id':credential.accountId}};
 const h=harness(async events=>{events.onStatusCodeReceive(200);events.onHeaderReceive({'content-type':'text/event-stream'});return {statusCode:200};});
 await h.http.request(request,codex,credential,h.send);
 assert.equal(h.calls[0].headers.Authorization,'Bearer native-only-access-token');
 assert.equal(h.calls[0].headers['chatgpt-account-id'],'account-123');
 assert.ok(!JSON.stringify(h.events).includes('native-only-access-token'));
 for(const bad of [{url:'https://chatgpt.com/backend-api/other'},{url:'https://chatgpt.com/backend-api/codex/responses?redirect=1'},
   {headers:{authorization:'Bearer agentgo-key-'+packet.runId}},
   {headers:{authorization:'Bearer '+reference,'chatgpt-account-id':'other'}}]){
   await assert.rejects(h.http.request({...request,...bad},codex,credential,h.send));
 }
 await assert.rejects(h.http.request(request,{...codex,baseUrl:'https://evil.invalid'},credential,h.send));
 await assert.rejects(h.http.request(request,codex,{...credential,expiresAt:0},h.send));
 await assert.rejects(h.http.request(request,codex,{...credential,accountId:'different'},h.send));
 assert.equal(h.calls.length,1);
});


test('proxy success headers cannot mask the final model HTTP error', async()=>{
 for (const statusCallback of [true,false]) {
  const h=harness(async events=>{
   events.onStatusCodeReceive(200);events.onHeaderReceive({});
   events.onHeaderReceive({'Content-Type':'application/json'});
   if(statusCallback)events.onStatusCodeReceive(400);
   events.onDataReceive(bytes(JSON.stringify({error:{message:'Unsupported model parameter'}})));
   return {statusCode:400};
  });
  await h.http.request(packet,account,{apiKey:'private-key'},h.send);
  assert.deepEqual(h.events.filter(e=>e.kind==='http.headers').map(e=>e.status),[400]);
  const body=h.events.filter(e=>e.kind==='http.chunk').map(e=>Buffer.from(e.data,'base64').toString()).join('');
  assert.match(body,/HTTP 400.*Unsupported model parameter/);
  assert.equal(h.events.at(-1).kind,'http.end');
 }
});

test('SSE body streams after proxy negotiation while deferred responses keep every byte',async()=>{
 for (const statusKnown of [true,false]) {
  let finish;const done=new Promise(r=>finish=r);
  const h=harness(async events=>{
   if(statusKnown){events.onStatusCodeReceive(200);events.onHeaderReceive({});}
   events.onHeaderReceive({'Content-Type':'text/event-stream; charset=utf-8'});
   events.onDataReceive(bytes('data: first\n\n'));await done;
   events.onDataReceive(bytes('data: last\n\n'));return {statusCode:200};
  });
  const work=h.http.request(packet,account,{apiKey:'private-key'},h.send);await new Promise(setImmediate);
  assert.equal(h.events.some(e=>e.kind==='http.chunk'),statusKnown);
  finish();await work;
  assert.equal(h.events[0].status,200);
  assert.equal(h.events[0].headers['content-type'],'text/event-stream; charset=utf-8');
  assert.equal(h.events.filter(e=>e.kind==='http.chunk').map(e=>Buffer.from(e.data,'base64').toString()).join(''),'data: first\n\ndata: last\n\n');
  assert.equal(h.events.at(-1).kind,'http.end');
 }
});

test('provider error details are bounded, decoded across chunks and redact secrets before forwarding',async()=>{
 const message='参数无效 private-key agentgo-key-run-1 Bearer another-secret sk-examplecredential123 https://example.com/?token=secret';
 const body=bytes(JSON.stringify({error:{message},debug:'raw internal body'}));
 const h=harness(async events=>{
  events.onStatusCodeReceive(400);events.onHeaderReceive({'content-type':'application/json'});
  for(let offset=0;offset<body.byteLength;offset+=2)events.onDataReceive(body.slice(offset,offset+2));
  return {statusCode:400};
 });
 await h.http.request(packet,account,{apiKey:'private-key'},h.send);
 const text=h.events.filter(e=>e.kind==='http.chunk').map(e=>Buffer.from(e.data,'base64').toString()).join('');
 assert.match(text,/参数无效/);assert.match(text,/redacted/);
 for(const secret of ['private-key','agentgo-key-run-1','another-secret','sk-examplecredential123','token=secret','raw internal body'])assert.ok(!text.includes(secret),secret);
 const oversized=harness(async events=>{events.onDataReceive(bytes(JSON.stringify({error:{message:'x'.repeat(20000)}})));return {statusCode:400};});
 await oversized.http.request(packet,account,{apiKey:'private-key'},oversized.send);
 assert.ok(oversized.events.filter(e=>e.kind==='http.chunk').map(e=>Buffer.from(e.data,'base64').toString()).join('').length<600);
});

test('a final HTTP error after SSE started fails the body rather than reporting a clean stream end',async()=>{
 const h=harness(async events=>{
  events.onStatusCodeReceive(200);events.onHeaderReceive({'content-type':'text/event-stream'});
  events.onDataReceive(bytes('data: partial\n\n'));return {statusCode:502};
 });
 await h.http.request(packet,account,{apiKey:'private-key'},h.send);
 assert.equal(h.events.at(-1).kind,'http.error');assert.match(h.events.at(-1).error,/HTTP 502/);
 assert.equal(h.events.some(e=>e.kind==='http.end'),false);
});
