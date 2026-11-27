import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {builtinProviders} from '@earendil-works/pi-ai/providers/all';
import {AGENT_PROVIDERS} from '../src/provider-catalog.mjs';
import {normalizeModel,providerRequestEnv} from '../src/model.mjs';
import {installProviderFetchGuard,prepareProviderRuntime,radiusGateway} from '../src/provider-runtime.mjs';
import {loadPi} from '../src/pi-adapter.mjs';
import {codexSse} from './helpers/codex.mjs';

const key='synthetic-api-key-never-billed';
const profile=id=>AGENT_PROVIDERS.find(item=>item.id===id);
function selection(id,overrides={}) {
  const item=profile(id);
  return normalizeModel({provider:id,modelId:item.defaultModel,baseUrl:item.baseUrlRequired?'https://unit.openai.azure.com':item.baseUrl,
    ...(id.startsWith('cloudflare-')?{config:{cloudflareAccountId:'a'.repeat(32),...(id==='cloudflare-ai-gateway'?{cloudflareGatewayId:'test-gateway'}:{})}}:{}),...overrides});
}
const radiusModel={id:'service-model',name:'Service Model',reasoning:false,input:['text'],cost:{input:0,output:0,cacheRead:0,cacheWrite:0},contextWindow:8192,maxTokens:2048};
const radiusConfig=()=>new Response(JSON.stringify({baseUrl:'https://radius.example/v1',models:[radiusModel]}),{headers:{'content-type':'application/json'}});
function mockFetch(t,implementation) {const original=globalThis.fetch;globalThis.fetch=implementation;t.after(()=>{globalThis.fetch=original;});return globalThis.fetch;}
function headers(input,init) {
  const value=new Headers(input instanceof Request?input.headers:undefined);
  new Headers(init?.headers).forEach((item,name)=>value.set(name,item));
  return value;
}
async function infer(runtime,model) {
  return runtime.streamSimple(model,{messages:[{role:'user',content:'synthetic request',timestamp:1}]},{maxTokens:32,maxRetries:0}).result();
}

test('catalog covers all 41 chat API Key providers and the explicit OAuth-only Codex profile',async t=>{
  // Pi also has classifier-only providers (TypeSafe); those cannot run a chat session.
  const chatProviders=builtinProviders().filter(item=>item.auth.apiKey && item.getModels().length>0);
  assert.deepEqual(AGENT_PROVIDERS.filter(item=>item.authType!=='oauth').map(item=>item.id).sort(),chatProviders.map(item=>item.id).sort());
  assert.equal(AGENT_PROVIDERS.length,42);assert.equal(profile('openai-codex').authType,'oauth');
  mockFetch(t,async()=>radiusConfig());const release=installProviderFetchGuard('https://radius.pi.dev');t.after(release);
  const {sdk,ai}=await loadPi();
  for (const item of AGENT_PROVIDERS.filter(item=>item.authType!=='oauth')) {
    const choice=selection(item.id);
    const prepared=await prepareProviderRuntime(choice,key,sdk,ai);
    assert.ok(prepared.model.contextWindow>0,item.id);assert.ok(prepared.model.maxTokens>0,item.id);
    const auth=await prepared.modelRuntime.getAuth(item.id,{env:providerRequestEnv(choice)});
    assert.ok(auth,item.id+' resolves explicit API Key auth');
    assert.ok(auth.auth.apiKey===key || auth.auth.headers?.['cf-aig-authorization']==='Bearer '+key,item.id);
  }
});

test('cloud configuration is validated, normalized, and changes durable model request identity',()=>{
  assert.throws(()=>selection('azure',{baseUrl:''}),{code:'INVALID_MODEL'});
  assert.throws(()=>selection('cloudflare-workers-ai',{config:{}}),{code:'INVALID_MODEL'});
  assert.throws(()=>selection('cloudflare-ai-gateway',{config:{cloudflareAccountId:'a'.repeat(32)}}),{code:'INVALID_MODEL'});
  assert.throws(()=>selection('cloudflare-workers-ai',{config:{cloudflareAccountId:'bad/account'}}),{code:'INVALID_MODEL'});
  assert.throws(()=>selection('amazon-bedrock',{config:{region:'us-east-1\nAuthorization:x'}}),{code:'INVALID_MODEL'});
  assert.throws(()=>selection('deepseek',{config:{region:'us-east-1'}}),{code:'INVALID_MODEL'});
  assert.throws(()=>selection('google-vertex',{config:{GOOGLE_APPLICATION_CREDENTIALS:'/secret/file'}}),{code:'INVALID_MODEL'});
  assert.equal(selection('amazon-bedrock').config.region,'us-east-1');
  assert.equal(selection('azure').config.azureApiVersion,'v1');
  assert.equal(selection('google-vertex').baseUrl,'');
  assert.notDeepEqual(selection('amazon-bedrock'),selection('amazon-bedrock',{config:{region:'eu-west-1'}}));
});

test('automatic endpoints preserve each native API route for multi-API providers',async()=>{
  const {sdk,ai}=await loadPi();
  for (const id of ['opencode','opencode-go','openrouter','fireworks','cloudflare-ai-gateway']) {
    assert.equal(profile(id).baseUrl,'');
    const {modelRuntime}=await prepareProviderRuntime(selection(id),key,sdk,ai);
    assert.ok(new Set(modelRuntime.getModels(id).map(model=>model.baseUrl)).size>1,id);
  }
});

for (const id of ['google','google-vertex','azure','cloudflare-workers-ai','cloudflare-ai-gateway','qwen-token-plan-individual-cn']) {
  test(id+' reaches its real SDK transport with scoped configuration and safe credentials',async t=>{
    const requests=[];
    mockFetch(t,async(input,init)=>{
      requests.push({url:typeof input==='string'||input instanceof URL?String(input):input.url,headers:headers(input,init),init});
      return new Response(JSON.stringify({error:{message:'synthetic error',status:'INVALID_ARGUMENT'}}),{status:400,headers:{'content-type':'application/json'}});
    });
    const release=installProviderFetchGuard();t.after(release);
    const {sdk,ai}=await loadPi();
    const choice=selection(id,id==='azure'?{config:{azureDeployment:'deployment-prod',azureApiVersion:'2025-04-01-preview'}}:{});
    const {modelRuntime,model}=await prepareProviderRuntime(choice,key,sdk,ai);
    const answer=await infer(modelRuntime,model);
    assert.equal(answer.stopReason,'error');assert.ok(requests.length>0,answer.errorMessage);
    assert.ok(!answer.errorMessage?.includes('Custom fetch is not supported'));
    assert.ok(requests.every(request=>request.init?.redirect==='error'));
    const request=requests[0];
    if(id==='qwen-token-plan-individual-cn') {
      assert.equal(request.url,'https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1/chat/completions');
      assert.equal(request.headers.get('authorization'),'Bearer '+key);
      assert.equal(JSON.parse(request.init.body).model,'qwen3.8-max');
    }
    if(id.startsWith('google')) assert.equal(request.headers.get('x-goog-api-key'),key);
    if(id==='azure') {
      assert.equal(request.headers.get('api-key'),key);
      assert.ok(request.url.includes('api-version=2025-04-01-preview'));
      assert.equal(JSON.parse(request.init.body).model,'deployment-prod');
    }
    if(id==='cloudflare-workers-ai') {
      assert.ok(request.url.includes('/accounts/'+'a'.repeat(32)+'/ai/v1/'));
      assert.equal(request.headers.get('authorization'),'Bearer '+key);
    }
    if(id==='cloudflare-ai-gateway') {
      assert.ok(request.url.includes('/'+'a'.repeat(32)+'/test-gateway/'));
      assert.equal(request.headers.get('cf-aig-authorization'),'Bearer '+key);
      assert.equal(request.headers.get('authorization'),null);assert.equal(request.headers.get('x-api-key'),null);
    }
  });
}

for (const id of ['google','google-vertex']) {
  test(id+' honors an explicit request transport without falling back to global fetch',async t=>{
    mockFetch(t,async()=>{assert.fail('Provider must use the supplied request transport');});
    const {sdk,ai}=await loadPi();
    const {modelRuntime,model}=await prepareProviderRuntime(selection(id),key,sdk,ai);
    let requests=0;
    const answer=await modelRuntime.streamSimple(model,{messages:[{role:'user',content:'synthetic request',timestamp:1}]},{
      maxTokens:32,maxRetries:0,fetch:async(input,init)=>{
        requests++;assert.equal(init.redirect,'error');assert.equal(headers(input,init).get('x-goog-api-key'),key);
        return new Response(JSON.stringify({error:{message:'synthetic error',status:'INVALID_ARGUMENT'}}),{status:400});
      }
    }).result();
    assert.equal(answer.stopReason,'error');assert.ok(requests>0,answer.errorMessage);
  });
}

test('retired saved model IDs fail explicitly without substituting provider defaults',async t=>{
  mockFetch(t,async()=>{assert.fail('A retired selection must not make a model request');});
  const {sdk,ai}=await loadPi();
  for (const [id,modelId] of [['groq','llama-3.1-8b-instant'],['together','MiniMaxAI/MiniMax-M3'],['qwen-token-plan-cn','deepseek-v3.2'],['openai','gpt-5-chat-latest']]) {
    const choice=selection(id,{modelId}),saved=structuredClone(choice);
    await assert.rejects(prepareProviderRuntime(choice,key,sdk,ai),{code:'MODEL_NOT_FOUND'});
    assert.deepEqual(choice,saved,'saved selection is unchanged');
  }
});

test('fetch guard covers asynchronous SDK calls and restores the previous function only after all runs release',t=>{
  const original=mockFetch(t,async()=>new Response('ok'));
  const first=installProviderFetchGuard(),guard=globalThis.fetch,second=installProviderFetchGuard();
  assert.notEqual(guard,original);first();assert.equal(globalThis.fetch,guard);
  second();assert.equal(globalThis.fetch,original);second();assert.equal(globalThis.fetch,original);
});

test('Radius blank gateway uses the configured default and discovers real models using the API Key',async t=>{
  const requests=[];
  mockFetch(t,async(input,init)=>{requests.push({url:String(input),init});return radiusConfig();});
  const choice=selection('radius',{baseUrl:'',thinkingLevel:'off'});
  const release=installProviderFetchGuard(radiusGateway(choice));t.after(release);
  const {sdk,ai}=await loadPi();
  const result=await prepareProviderRuntime(choice,key,sdk,ai);
  assert.equal(requests[0].url,'https://radius.pi.dev/v1/config');
  assert.equal(new Headers(requests[0].init.headers).get('authorization'),'Bearer '+key);
  assert.equal(requests[0].init.redirect,'error');
  assert.equal(result.model.id,'service-model');assert.equal(result.model.baseUrl,'https://radius.example/v1');
});

test('Radius custom gateway, directory bounds and returned inference endpoint are enforced',async t=>{
  const choice=selection('radius',{baseUrl:'https://private-radius.example'});
  let response=radiusConfig();
  mockFetch(t,async input=>{assert.equal(String(input),'https://private-radius.example/v1/config');return response;});
  const release=installProviderFetchGuard(radiusGateway(choice));t.after(release);
  const {sdk,ai}=await loadPi();
  assert.equal((await prepareProviderRuntime(choice,key,sdk,ai)).model.id,'service-model');
  response=new Response('x'.repeat(1024*1024+1));
  await assert.rejects(()=>prepareProviderRuntime(choice,key,sdk,ai),{code:'MODEL_CATALOG_UNAVAILABLE'});
  response=new Response(JSON.stringify({baseUrl:'https://upstream.example/v1?api_key=do-not-accept',models:[radiusModel]}));
  await assert.rejects(()=>prepareProviderRuntime(choice,key,sdk,ai),{code:'INVALID_MODEL'});
});

test('Radius auto chooses a supported real-model thinking level after discovery',async t=>{
  mockFetch(t,async()=>new Response(JSON.stringify({baseUrl:'https://radius.example/v1',models:[{...radiusModel,reasoning:true,thinkingLevelMap:{off:null,low:'low',medium:null,high:null,xhigh:null,max:null,minimal:null}}]})));
  const choice=selection('radius',{thinkingLevel:'off'}),release=installProviderFetchGuard(radiusGateway(choice));t.after(release);
  const {sdk,ai}=await loadPi(),result=await prepareProviderRuntime(choice,key,sdk,ai);
  assert.equal(result.thinkingLevel,'low');
});

test('Bedrock bearer key reaches the SDK HTTP request with configured region and does not follow redirects',async t=>{
  let sourceRequests=0,targetRequests=0,authorization='';
  const target=http.createServer((request,response)=>{targetRequests++;response.end();});
  await new Promise((resolve,reject)=>{target.once('error',reject);target.listen(0,'127.0.0.1',resolve);});
  const source=http.createServer((request,response)=>{
    sourceRequests++;authorization=request.headers.authorization;
    response.writeHead(302,{location:'http://127.0.0.1:'+target.address().port+'/stolen'});response.end();
  });
  await new Promise((resolve,reject)=>{source.once('error',reject);source.listen(0,'127.0.0.1',resolve);});
  t.after(async()=>{source.closeAllConnections();target.closeAllConnections();await Promise.all([new Promise(resolve=>source.close(resolve)),new Promise(resolve=>target.close(resolve))]);});
  const {sdk,ai}=await loadPi();
  const choice=selection('amazon-bedrock',{baseUrl:'http://127.0.0.1:'+source.address().port,config:{region:'eu-west-1'}});
  const {modelRuntime,model}=await prepareProviderRuntime(choice,key,sdk,ai);
  assert.equal(providerRequestEnv(choice).AWS_REGION,'eu-west-1');
  const answer=await infer(modelRuntime,model);
  assert.equal(answer.stopReason,'error');assert.ok(sourceRequests>0);assert.equal(targetRequests,0);assert.equal(authorization,'Bearer '+key);
});
