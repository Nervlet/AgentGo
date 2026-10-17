import { fail } from './errors.mjs';
import { normalizeServiceUrl, providerRequestEnv, normalizeCredential } from './model.mjs';
import { findAgentProvider } from './provider-catalog.mjs';
import { fastModeOptions } from './fast-mode.mjs';

export function radiusGateway(selection) { return selection.baseUrl || findAgentProvider('radius').baseUrl; }

let fetchGuard;
// Google SDK adapters require the exact global fetch function. The guard holds
// no key/account state and lives for the entire worker run, including streams.
export function installProviderFetchGuard(radiusGateway) {
  if (!fetchGuard || globalThis.fetch !== fetchGuard.guarded) {
    const original=globalThis.fetch;
    const state={original,references:0,catalogs:new Map(),guarded:undefined};
    state.guarded=async(input,init)=>{
      const address=typeof input==='string' || input instanceof URL ? String(input) : input.url;
      const response=await original(input,{...init,redirect:'error'});
      if (!state.catalogs.has(address) || !response.body) return response;
      const reader=response.body.getReader(),chunks=[];let bytes=0;
      while (true) {
        const part=await reader.read();if (part.done) break;
        bytes+=part.value.length;
        if (bytes>1024*1024) {await reader.cancel();fail('MODEL_CATALOG_UNAVAILABLE','Radius 模型目录响应过大');}
        chunks.push(part.value);
      }
      return new Response(Buffer.concat(chunks),{status:response.status,statusText:response.statusText,headers:response.headers});
    };
    fetchGuard=state;globalThis.fetch=state.guarded;
  }
  const state=fetchGuard;state.references++;
  const catalog=radiusGateway ? new URL('/v1/config',radiusGateway).href : undefined;
  if (catalog) state.catalogs.set(catalog,(state.catalogs.get(catalog) ?? 0)+1);
  let released=false;
  return ()=>{
    if (released) return;released=true;
    if (catalog) {const count=state.catalogs.get(catalog)-1;if(count)state.catalogs.set(catalog,count);else state.catalogs.delete(catalog);}
    state.references--;
    if (!state.references && globalThis.fetch===state.guarded) globalThis.fetch=state.original;
    if (!state.references && fetchGuard===state) fetchGuard=undefined;
  };
}

export async function prepareProviderRuntime(selection, apiKey, sdk, ai, credential, codexFailure) {
  if (credential?.authType === 'oauth') normalizeCredential(selection,credential);
  const modelsStore=new ai.InMemoryModelsStore();
  const modelRuntime=await sdk.ModelRuntime.create({credentials:new ai.InMemoryCredentialStore(),
    modelsStore,modelsPath:null,allowModelNetwork:false,refreshOnCreate:false});
  const provider=selection.provider;
  if (provider==='openai-codex') {
    // Pi's OAuth-only provider intentionally ignores setRuntimeApiKey on its own.
    // Adapt only the already-validated phone token; no env lookup, key login or refresh.
    const native=modelRuntime.getProvider(provider);
    const brokered=()=>normalizeCredential(selection,credential);
    modelRuntime.registerNativeProvider({...native,auth:{...native.auth,apiKey:{
      name:'App OAuth access token',
      check:async({credential:stored,signal})=>{
        signal.throwIfAborted();
        if (!stored?.key) return undefined;
        if (stored.key !== brokered().apiKey) fail('INVALID_CREDENTIAL','Codex 登录授权不匹配');
        return {type:'oauth',source:'App OAuth broker'};
      },
      resolve:async({credential:stored,signal})=>{
        signal.throwIfAborted();
        if (!stored?.key) return undefined;
        const token=brokered();
        if (stored.key !== token.apiKey) fail('INVALID_CREDENTIAL','Codex 登录授权不匹配');
        return {auth:{apiKey:token.apiKey},source:'App OAuth broker'};
      }
    }}});
  } else if (provider==='radius') {
    const {radiusProvider}=await import('@earendil-works/pi-ai/providers/radius');
    modelRuntime.registerNativeProvider(radiusProvider({gateway:radiusGateway(selection)}));
  } else if (selection.baseUrl && provider !== 'openai-codex') {
    // Empty keeps model-specific native routing (OpenCode/OpenRouter/Cloudflare).
    modelRuntime.registerProvider(provider,{baseUrl:selection.baseUrl});
  }
  await modelRuntime.setRuntimeApiKey(provider,apiKey);
  if (provider==='radius') {
    const result=await modelRuntime.refresh({allowNetwork:true,providers:[provider],signal:AbortSignal.timeout(12000)});
    if (result.aborted || result.errors.has(provider)) fail('MODEL_CATALOG_UNAVAILABLE','无法读取 Radius 模型目录，请检查 Key、网关地址和远端网络');
  }
  const discovered=provider==='radius' ? await modelsStore.read(provider) : undefined;
  let model=provider==='radius' && selection.modelId==='auto' ? discovered?.models[0] : modelRuntime.getModel(provider,selection.modelId);
  if (!model) fail('MODEL_NOT_FOUND',provider==='radius' ? 'Radius 没有返回可用模型，请检查账号权限' : '当前 Pi 内置目录中没有此模型，请选择推荐模型或检查模型名称');
  if (provider==='radius') model={...model,baseUrl:normalizeServiceUrl(model.baseUrl)};
  const requested=provider==='radius' && selection.modelId==='auto' && selection.thinkingLevel==='off' ? undefined : selection.thinkingLevel;
  const thinkingLevel=requested ?? ai.clampThinkingLevel(model,'off');
  if (!ai.getSupportedThinkingLevels(model).includes(thinkingLevel)) fail('INVALID_MODEL','当前模型不支持此推理强度，请重新选择');
  const env=providerRequestEnv({...selection,modelId:model.id});
  const nativeStreamSimple=modelRuntime.streamSimple.bind(modelRuntime);
  modelRuntime.streamSimple=(requestModel,context,options={})=>{
    const scoped={...options,env:{...options.env,...proxyProviderEnvironment(),...env}};
    if (provider === 'openai-codex') {
      codexFailure?.reset();
      normalizeCredential(selection,credential);
      scoped.transport='sse';
      scoped.onResponse=async(metadata,requestModel)=>{
        codexFailure?.response(metadata.status);
        await options.onResponse?.(metadata,requestModel);
      };
    }
    if (requestModel.api==='google-generative-ai' || requestModel.api==='google-vertex') {
      // These SDKs reject any custom options.fetch, then use globalThis.fetch.
      delete scoped.fetch;
    } else {
      const fetchImpl=options.fetch ?? globalThis.fetch;
      scoped.fetch=(input,init)=>fetchImpl(input,{...init,redirect:'error'});
    }
    if (provider === 'openai' && credential?.authType === 'oauth') {
      normalizeCredential(selection,credential);
      if (requestModel.api !== 'openai-responses') fail('INVALID_MODEL','ChatGPT 登录只支持 Responses API');
      scoped.transport='sse';
      const guarded=scoped.fetch;
      scoped.fetch=(input,init)=>{
        const url=typeof input==='string'||input instanceof URL?String(input):input.url;
        if(url!=='https://api.openai.com/v1/responses')fail('INVALID_CREDENTIAL','ChatGPT 授权不能发送到其他地址');
        const body=JSON.parse(init.body);body.store=false;body.stream=true;
        return guarded(input,{...init,body:JSON.stringify(body)});
      };
    }
    return nativeStreamSimple(requestModel,context,fastModeOptions(requestModel,selection.fastMode,scoped));
  };
  return {modelRuntime,model,thinkingLevel};
}
import { proxyProviderEnvironment } from '../../../plugins/packages/network-proxy/src/transport.mjs';
