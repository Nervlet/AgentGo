import fs from 'node:fs';
import path from 'node:path';
import { privateDirectory } from './paths.mjs';
import { RemoteError, fail } from './errors.mjs';
import { approvalExtension } from './plugins.mjs';
import { redact } from './secrets.mjs';
import { normalizeModel, apiKeyFrom } from './model.mjs';
import {PI_VERSION,dependencyVersion} from './dependencies.mjs';
export {PI_VERSION};

export async function loadPi() {
  try {
    for(const name of ['@earendil-works/pi-coding-agent','@earendil-works/pi-ai'])if(dependencyVersion(name)!==PI_VERSION)fail('SDK_INCOMPATIBLE','Pi 组件版本不匹配，请重新准备远端组件');
    const [sdk, ai] = await Promise.all([import('@earendil-works/pi-coding-agent'),import('@earendil-works/pi-ai')]);
    if (!sdk.ModelRuntime?.create || !sdk.createAgentSession || !sdk.DefaultResourceLoader || !sdk.SessionManager?.continueRecent || !sdk.SettingsManager?.inMemory || !ai.InMemoryCredentialStore) fail('SDK_INCOMPATIBLE','Pi 组件版本不兼容，请重新安装远端组件');
    return {sdk,ai};
  } catch(error) {
    if(error instanceof RemoteError)throw error;
    fail(['ERR_MODULE_NOT_FOUND','MODULE_NOT_FOUND'].includes(error.code)?'SDK_MISSING':'SDK_INCOMPATIBLE','Pi 运行组件未完整安装或版本不兼容，请重新准备远端组件');
  }
}
function projectContext(cwd) {
  const file=path.join(cwd,'AGENTS.md');
  try {const stat=fs.lstatSync(file);if(!stat.isFile()||stat.size>128*1024)return [];return [{path:file,content:fs.readFileSync(file,'utf8')}];}
  catch{return [];}
}
// SDK-specific logic is isolated here; the App protocol never forwards Pi internal events.
export async function createPiRun(config, {requestApproval,onEvent,load=loadPi}={}) {
  const selection=normalizeModel(config.model);
  const apiKey=apiKeyFrom(config.credential);
  const {sdk,ai}=await load();
  const agentDir=privateDirectory(path.join(config.sessionDir,'runtime'));
  const loaderDir=privateDirectory(path.join(agentDir,'empty-project'));
  const piDir=privateDirectory(path.join(config.sessionDir,'pi'));
  const settingsManager=sdk.SettingsManager.inMemory({
    compaction:{enabled:true},retry:{enabled:true,maxRetries:1},
    defaultProjectTrust:'never',enableInstallTelemetry:false,packages:[],extensions:[],skills:[],prompts:[],themes:[]
  });
  const modelRuntime=await sdk.ModelRuntime.create({credentials:new ai.InMemoryCredentialStore(),modelsPath:null,allowModelNetwork:false});
  const provider=selection.provider;
  // Override only the address of a Pi built-in provider. Its protocol, model
  // catalog, reasoning support and limits continue to come from the pinned SDK.
  modelRuntime.registerProvider(provider,{baseUrl:selection.baseUrl});
  const model=modelRuntime.getModel(provider,selection.modelId);
  if(!model)fail('MODEL_NOT_FOUND','当前 Pi 内置目录中没有此模型，请选择推荐模型或检查模型名称');
  await modelRuntime.setRuntimeApiKey(provider,apiKey);
  // Pi owns the protocol and payload. Only constrain its supported HTTP fetch
  // option so credentials never follow endpoint/domain redirects implicitly.
  const nativeStreamSimple=modelRuntime.streamSimple.bind(modelRuntime);
  modelRuntime.streamSimple=(model,context,options={})=>{
    const fetchImpl=options.fetch ?? fetch;
    return nativeStreamSimple(model,context,{
      ...options,fetch:(input,init)=>fetchImpl(input,{...init,redirect:'error'})
    });
  };
  const privacy={name:'nervlet-credential-privacy',factory(pi){
    pi.on('message_end',event=>({message:redact(event.message,apiKey)}));
  }};
  const resourceLoader=new sdk.DefaultResourceLoader({
    cwd:loaderDir,agentDir,settingsManager,
    noExtensions:true,noSkills:true,noPromptTemplates:true,noThemes:true,noContextFiles:true,
    extensionFactories:[approvalExtension(requestApproval),privacy],
    agentsFilesOverride:()=>({agentsFiles:projectContext(config.cwd)}),
    systemPrompt:'',appendSystemPrompt:['You are Nervlet, a coding assistant running on the remote machine. The user interacts from a mobile app. Use the selected project directory. Commands and file changes require the approval tool hook. If approval is denied, do not retry the same operation. Report results accurately.']
  });
  await resourceLoader.reload();
  const loadedExtensions=resourceLoader.getExtensions();
  const approvalHook=loadedExtensions.extensions.find(extension=>extension.path==='<inline:nervlet-approval>');
  const privacyHook=loadedExtensions.extensions.find(extension=>extension.path==='<inline:nervlet-credential-privacy>');
  if(!approvalHook?.handlers.get('tool_call')?.length || !privacyHook?.handlers.get('message_end')?.length)fail('PLUGIN_INIT_FAILED','内置审批或凭据保护未挂载，任务未运行');
  if(loadedExtensions.errors.length)fail('PLUGIN_INIT_FAILED','内置执行确认组件未正确加载，任务未运行');
  const sessionManager=sdk.SessionManager.continueRecent(config.cwd,piDir);
  const {session}=await sdk.createAgentSession({
    cwd:config.cwd,agentDir,modelRuntime,model,thinkingLevel:'off',settingsManager,resourceLoader,sessionManager,
    tools:['read','bash','edit','write','grep','find','ls']
  });
  let extensionError=false;
  await session.bindExtensions({mode:'print',onError:()=>{extensionError=true;void session.abort();},abortHandler:()=>{void session.abort();}});
  if(typeof session.agent?.beforeToolCall!=='function'){session.dispose();fail('PLUGIN_INIT_FAILED','执行确认未连接到工具，任务未运行');}
  const requiredTools=['read','bash','edit','write','grep','find','ls'];
  if(requiredTools.some(name=>!session.getActiveToolNames().includes(name))){session.dispose();fail('SDK_INCOMPATIBLE','Pi 编码工具未完整加载，任务未运行');}
  const unsubscribe=session.subscribe(onEvent);
  return {
    async prompt(){
      await session.prompt(config.prompt,{expandPromptTemplates:false,source:'rpc'});
      if(extensionError)fail('PLUGIN_EXECUTION_FAILED','内置组件执行失败，任务已停止');
      const last=[...session.messages].reverse().find(message=>message.role==='assistant');
      if(last?.stopReason==='error')fail('PROVIDER_ERROR','模型请求失败，请检查凭据、模型名称或远端网络');
      if(last?.stopReason==='aborted')fail('RUN_ABORTED','任务已中断');
    },
    abort:()=>session.abort(),
    dispose(){unsubscribe();session.dispose();}
  };
}
