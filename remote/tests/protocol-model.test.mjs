import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import {codexCredential} from './helpers/codex.mjs';
import {AGENT_PROVIDERS} from '../src/provider-catalog.mjs';
import {JsonLineDecoder} from '../src/jsonl.mjs';
import {normalizeModel,checkCredentials,normalizeProviderConfig} from '../src/model.mjs';
import {workerEnvironment} from '../src/environment.mjs';
import {SecretSafeText,redact} from '../src/secrets.mjs';
test('JSONL handles fragmented UTF-8 and rejects oversized frames',()=>{
 const values=[],errors=[],decoder=new JsonLineDecoder(v=>values.push(v),e=>errors.push(e));
 const bytes=Buffer.from(JSON.stringify({prompt:'折叠手机😀'})+'\n');for(const byte of bytes)decoder.push(Buffer.from([byte]));
 assert.deepEqual(values,[{prompt:'折叠手机😀'}]);decoder.push(Buffer.alloc(1024*1024+1,97));assert.equal(errors.at(-1).code,'FRAME_TOO_LARGE');
});
function selection(provider){return {provider:provider.id,modelId:provider.defaultModel,baseUrl:provider.baseUrlRequired?'https://resource.openai.azure.com':provider.baseUrl,config:provider.id.startsWith('cloudflare-')?{cloudflareAccountId:'a'.repeat(32),...(provider.id==='cloudflare-ai-gateway'?{cloudflareGatewayId:'test-gateway'}:{})}:undefined};}
test('model selection accepts API Key providers plus OAuth Codex and rejects unknown providers',()=>{
 assert.equal(AGENT_PROVIDERS.length,40);
 for(const provider of AGENT_PROVIDERS){const normalized=normalizeModel(selection(provider));assert.equal(normalized.provider,provider.id);assert.equal(normalized.modelId,provider.defaultModel);assert.deepEqual(normalized.config,normalizeProviderConfig(provider,selection(provider).config));}
 for(const provider of ['openai-compatible','unknown',undefined])assert.throws(()=>normalizeModel({provider,modelId:'m'}),{code:'INVALID_MODEL'});
});
test('provider address rejects embedded credentials and unsafe schemes while allowing secure gateways',()=>{
 for(const baseUrl of ['http://example.com/v1','https://user:key@example.com/v1','https://example.com/v1?key=test','https://example.com/v1#key','file:///tmp/key'])assert.throws(()=>normalizeModel({provider:'deepseek',modelId:'deepseek-v4-flash',baseUrl}),{code:'INVALID_MODEL'});
 for(const baseUrl of ['https://gateway.example/v1/','http://127.0.0.1:1234/v1','http://localhost:1234','http://[::1]:1234/v1'])assert.equal(normalizeModel({provider:'deepseek',modelId:'deepseek-v4-flash',baseUrl}).baseUrl,baseUrl.replace(/\/+$/,''));
});
test('credential checks use the catalog endpoint and protocol without a generation request',async()=>{
 for(const provider of AGENT_PROVIDERS.filter(p=>p.validationApi!=='none')){
  let options;const result=await checkCredentials({model:selection(provider),credential:{apiKey:'test-only-key'}},async(url,o)=>{
   assert.equal(url,provider.baseUrl+provider.modelsPath);options=o;
   return new Response(JSON.stringify(provider.validationApi==='google'?{models:[{name:'models/'+provider.defaultModel}]}:{data:[{id:provider.defaultModel}]}));
  });
  assert.equal(options.method,'GET');assert.equal(options.body,undefined);assert.equal(options.redirect,'error');
  if(provider.validationApi==='anthropic'){assert.equal(options.headers['x-api-key'],'test-only-key');assert.equal(options.headers['anthropic-version'],'2023-06-01');assert.equal(options.headers.Authorization,undefined);}
  else if(provider.validationApi==='google'){assert.equal(options.headers['x-goog-api-key'],'test-only-key');assert.equal(options.headers.Authorization,undefined);}
  else{assert.equal(options.headers.Authorization,'Bearer test-only-key');assert.equal(options.headers['x-api-key'],undefined);}
  assert.equal(result.valid,true);assert.equal(result.modelAvailable,true);assert.ok(!JSON.stringify(result).includes('test-only-key'));
 }
});
test('providers without a verified non-generating endpoint never send the credential',async()=>{
 const providers=AGENT_PROVIDERS.filter(p=>p.validationApi==='none');assert.ok(providers.length>0);
 for(const provider of providers){
  let requested=false;
  await assert.rejects(()=>checkCredentials({model:selection(provider),credential:provider.authType==='oauth'?codexCredential():{apiKey:'test-only-key'}},async()=>{requested=true;throw Error('must not send');}),{code:'UNSUPPORTED_VALIDATION'});
  assert.equal(requested,false);
 }
});
test('valid credentials remain valid when the model list omits a working alias',async()=>{
 const result=await checkCredentials({model:{provider:'deepseek',modelId:'deepseek-v4-flash'},credential:{apiKey:'test-only-key'}},async()=>new Response(JSON.stringify({data:[{id:'deepseek-flash'}]})));
 assert.equal(result.valid,true);assert.equal(result.modelAvailable,false);
});
test('credential check errors do not expose keys or upstream response bodies',async()=>{
 const key='test-only-key';const params={model:{provider:'deepseek',modelId:'deepseek-v4-flash'},credential:{apiKey:key}};
 for(const [status,code] of [[401,'AUTH_FAILED'],[403,'AUTH_FAILED'],[404,'UNSUPPORTED_VALIDATION'],[405,'UNSUPPORTED_VALIDATION'],[501,'UNSUPPORTED_VALIDATION'],[500,'NETWORK_ERROR'],[429,'NETWORK_ERROR']]){
  await assert.rejects(()=>checkCredentials(params,async()=>new Response('upstream '+key,{status})),error=>error.code===code&&!error.message.includes(key)&&!error.message.includes('upstream'));
 }
 await assert.rejects(()=>checkCredentials(params,async()=>{throw Error('network '+key);}),error=>error.code==='NETWORK_ERROR'&&!error.message.includes(key));
 for(const body of ['null','{}','{"data":null}','not json','x'.repeat(1024*1024+1)])await assert.rejects(()=>checkCredentials(params,async()=>new Response(body)),{code:'UNSUPPORTED_VALIDATION'});
 let requested=false;await assert.rejects(()=>checkCredentials({...params,credential:{apiKey:'key\nheader'}},async()=>{requested=true;}),{code:'INVALID_CREDENTIAL'});assert.equal(requested,false);
});
test('credential validation does not follow real HTTP redirects with a key',async t=>{
 let sourceRequests=0,targetRequests=0;
 const target=http.createServer((request,response)=>{targetRequests++;response.end('{"data":[]}');});
 await new Promise(resolve=>target.listen(0,'127.0.0.1',resolve));
 const source=http.createServer((request,response)=>{sourceRequests++;response.writeHead(302,{location:'http://127.0.0.1:'+target.address().port+'/models'});response.end();});
 await new Promise(resolve=>source.listen(0,'127.0.0.1',resolve));
 t.after(async()=>{source.closeAllConnections();target.closeAllConnections();await Promise.all([new Promise(resolve=>source.close(resolve)),new Promise(resolve=>target.close(resolve))]);});
 await assert.rejects(()=>checkCredentials({model:{provider:'deepseek',modelId:'deepseek-v4-flash',baseUrl:'http://127.0.0.1:'+source.address().port},credential:{apiKey:'test-only-key'}}),{code:'NETWORK_ERROR'});
 assert.equal(sourceRequests,1);assert.equal(targetRequests,0);
});
test('worker environment excludes inherited model keys and executable Node options',()=>{const env=workerEnvironment({HOME:'/tmp/home',PATH:'/bin',OPENAI_API_KEY:'secret',ANTHROPIC_API_KEY:'secret',NODE_OPTIONS:'--import bad.mjs',PI_CODING_AGENT_DIR:'/tmp/old'});assert.equal(env.HOME,'/tmp/home');assert.equal(env.OPENAI_API_KEY,undefined);assert.equal(env.ANTHROPIC_API_KEY,undefined);assert.equal(env.NODE_OPTIONS,undefined);assert.equal(env.PI_CODING_AGENT_DIR,undefined);});
test('credential redaction handles keys split across streamed tokens',()=>{
 const secret='secret-token-12345',input='prefix '+secret+' suffix '+secret,emitted=[];
 const stream=new SecretSafeText(secret,text=>emitted.push(text));for(const char of input)stream.push(char);stream.flush();
 assert.equal(emitted.join(''),'prefix [redacted] suffix [redacted]');assert.ok(!emitted.join('').includes(secret));assert.deepEqual(redact({nested:[secret]},secret),{nested:['[redacted]']});
});

test('reasoning level is a validated optional model field and old payloads retain their shape',()=>{
 const base={provider:'deepseek',modelId:'deepseek-v4-flash'};
 assert.equal(Object.hasOwn(normalizeModel(base),'thinkingLevel'),false);
 for(const level of ['off','minimal','low','medium','high','xhigh','max'])assert.equal(normalizeModel({...base,thinkingLevel:level}).thinkingLevel,level);
 for(const level of ['',null,'ultra',1,{},'high\n'])assert.throws(()=>normalizeModel({...base,thinkingLevel:level}),{code:'INVALID_MODEL'});
});
