import fs from 'node:fs';
import { mcpExtensionFactories } from './mcp.mjs';
import { createCodexFailureTracker } from './codex-failure.mjs';
import { agentInstructions } from './instructions.mjs';
import path from 'node:path';
import { privateDirectory } from './paths.mjs';
import { RemoteError, fail } from './errors.mjs';
import { redact } from './secrets.mjs';
import { normalizeModel, normalizeCredential } from './model.mjs';
import { installProviderFetchGuard, prepareProviderRuntime, radiusGateway } from './provider-runtime.mjs';
import {createResourceLoader} from './session-resources.mjs';
import {modelImages} from './image-input.mjs';
import {ARTIFACT_ENTRY, ARTIFACT_INSTRUCTIONS, ARTIFACT_SCAN_LIMIT, artifactTools, deliverArtifact} from './artifacts.mjs';
import {conversationImageRefs} from './conversation-content.mjs';
import {writeToolWithDiff,editToolWithDiff} from './tool-diff.mjs';
import {turnChangesExtension} from './turn-changes.mjs';
import {bindPiQueue} from './pi-queue.mjs';
import {deviceBrowserTool} from './device-browser.mjs';
import {PI_VERSION,dependencyVersion} from './dependencies.mjs';
import { builtinExtensionFactories } from './plugins.mjs';
import {completionTool,worktreeInstructions} from './worktree-completion.mjs';
import { installProxyTransport } from '../../../plugins/packages/network-proxy/src/transport.mjs';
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
// SDK-specific logic is isolated here; the App protocol never forwards Pi internal events.
export async function createPiRun(config, {onEvent,load=loadPi}={}) {
  const selection=normalizeModel(config.model);
  const credential=normalizeCredential(selection,config.credential);
  const apiKey=credential.apiKey;
  const releaseProxy=installProxyTransport();
  let releaseGuard=()=>{};
  const releaseFetch=()=>{releaseGuard();releaseProxy();};
  try {
    const {sdk,ai}=await load();
    releaseGuard=installProviderFetchGuard(selection.provider==='radius' ? radiusGateway(selection) : undefined);
    return await buildPiRun(config,{onEvent,selection,apiKey,credential,sdk,ai,releaseFetch});
  } catch(error) { releaseFetch();throw error; }
}
async function buildPiRun(config,{onEvent,selection,apiKey,credential,sdk,ai,releaseFetch}) {
  let receipt;
  const agentDir=privateDirectory(path.join(config.sessionDir,'runtime'));
  const piDir=privateDirectory(path.join(config.sessionDir,'pi'));
  const settingsManager=sdk.SettingsManager.inMemory({
    cacheWarming:'streaming',compaction:{enabled:true},retry:{enabled:!['continue','retry'].includes(config.operation),maxRetries:1},
    defaultProjectTrust:'never',enableInstallTelemetry:false,packages:[],extensions:[],skills:[],prompts:[],themes:[],
    defaultTools:['read','bash','edit','write','grep','find','ls','codemode',...(config.workspace?['agentgo_finish_task']:[]),...(process.env.AGENTGO_NETWORK_PROXY?['network_proxy_status']:[])]
  });
  const codexFailure=createCodexFailureTracker();let lastCodexFailure;
  const {modelRuntime,model,thinkingLevel}=await prepareProviderRuntime(selection,apiKey,sdk,ai,credential,codexFailure);
  const images=modelImages(model,config.images);
  const privacy={name:'nervlet-credential-privacy',factory(pi){
    pi.on('message_end',event=>{
      let message=event.message;
      if(selection.provider==='openai-codex' && message?.role==='assistant') {
        lastCodexFailure=message.stopReason==='error'?codexFailure.classify(message.errorMessage):undefined;
        if(lastCodexFailure)message={...message,errorMessage:lastCodexFailure.message};
      }
      return {message:redact(message,apiKey)};
    });
  }};
  let sessionManager;
  const presentationTools=artifactTools.map(tool=>({...tool,exposure:'codemode',async execute(_id,args,signal){
    if(signal?.aborted)throw Error('The turn has stopped.');
    const images=[],presented=new Set();
    for(const entry of sessionManager.getBranch().slice(-ARTIFACT_SCAN_LIMIT).reverse()){
      if(entry.customType==='agentgo.run'||entry.message?.role==='user')break;
      if(entry.customType===ARTIFACT_ENTRY)presented.add(entry.data.detailRef);
      const message=entry.message;
      if(message?.role==='toolResult'&&!message.isError)for(const image of conversationImageRefs(message.content,entry.id,message.toolCallId))
        images.push({...image,toolName:message.toolName,label:'Image block '+image.detailRef.split(':').at(-1)});
    }
    const value=await deliverArtifact(tool.name,args,{images,presented,scope:[config.sessionId,config.runId].join(':')},record=>{
      const entryId=sessionManager.appendCustomEntry(ARTIFACT_ENTRY,record);
      onEvent?.({type:'nervlet_artifact',entryId,record});
    },value=>redact(value,apiKey));
    return {content:[{type:'text',text:JSON.stringify(value)}],structuredContent:value,details:{}};
  }}));
  const changes=turnChangesExtension(config,()=>sessionManager,()=>onEvent?.({type:'nervlet_changes'}));
  const resourceLoader=await createResourceLoader(config,sdk,settingsManager,{
    extensionFactories:[privacy,changes.extension,...builtinExtensionFactories(),...await mcpExtensionFactories(config,sdk)],
    agentsFilesOverride:()=>({agentsFiles:agentInstructions(config.cwd,config.resourceHome)}),
    systemPrompt:'',appendSystemPrompt:['You are AgentGo, a coding assistant running on the remote machine. The user interacts from a mobile app. Use the selected project directory. The built-in read, bash, edit, write, grep, find and ls tools execute directly; there is no App tool-approval step. Do not claim an approval gate exists. Report results accurately.',
      ARTIFACT_INSTRUCTIONS,
      ...(config.localBrowser?['Use the Codemode device_browser tool for interactive web tasks in this local HiShell run. It uses the AgentGo ArkWeb pane, not Chrome or Playwright. Do not suggest installing a different browser just because it is absent on the SSH host.']:[]),
      ...(config.workspace?[worktreeInstructions]:[])]
  });
  const loadedExtensions=resourceLoader.getExtensions();
  const privacyHook=loadedExtensions.extensions.find(extension=>extension.path==='<inline:nervlet-credential-privacy>');
  if(!privacyHook?.handlers.get('message_end')?.length)fail('PLUGIN_INIT_FAILED','内置凭据保护未挂载，任务未运行');
  if(loadedExtensions.errors.length)fail('PLUGIN_INIT_FAILED','内置凭据保护组件未正确加载，任务未运行');
  sessionManager=sdk.SessionManager.continueRecent(config.historyCwd??config.cwd,piDir);
  if(config.historyCwd&&config.historyCwd!==config.cwd){
    const file=sessionManager.getSessionFile();
    if(!file||!fs.existsSync(file))fail('HISTORY_INVALID','The existing conversation history could not be found. Reconnect before retrying.');
    sessionManager=sdk.SessionManager.open(file,piDir,config.cwd);
  }
  if (config.replaceEntryId) {
    const latest = sessionManager.getBranch().filter(entry => entry.type === 'message' && entry.message?.role === 'user').at(-1);
    if (!latest || latest.id !== config.replaceEntryId) fail('EDIT_CONFLICT', '最后一条消息已变化，请刷新后重试');
    if (latest.parentId === null) sessionManager.resetLeaf(); else sessionManager.branch(latest.parentId);
  }
  if (['continue','retry'].includes(config.operation)) prepareRecovery(sessionManager);
  sessionManager.appendCustomEntry('agentgo.run',{runId:config.runId});
  if (config.replaceEntryId) onEvent?.({type:'nervlet_session_replaced'});
  const {session}=await sdk.createAgentSession({
    cwd:config.cwd,agentDir,modelRuntime,model,thinkingLevel,settingsManager,resourceLoader,sessionManager,
    // Pi treats `tools` as a registry allowlist. defaultTools preserves the
    // initial loadout while allowing the trusted MCP extension to register tools.
    customTools:[...presentationTools,...(config.localBrowser?[deviceBrowserTool(config.localBrowser)]:[]),
      writeToolWithDiff(sdk,config.cwd,apiKey),editToolWithDiff(sdk,config.cwd,apiKey),...(config.workspace?[completionTool(value=>{receipt=redact(value,apiKey);})]:[])]
  });
  let extensionError=false;
  await session.bindExtensions({mode:'print',onError:()=>{extensionError=true;void session.abort();},abortHandler:()=>{void session.abort();}});
  const requiredTools=['read','bash','edit','write','grep','find','ls'];
  if(requiredTools.some(name=>!session.getActiveToolNames().includes(name))){session.dispose();fail('SDK_INCOMPATIBLE','Pi 编码工具未完整加载，任务未运行');}
  const unsubscribe=session.subscribe(event=>{
    if(event.type==='message_start'&&event.message?.role==='user'||
      ['tool_execution_start','tool_execution_end'].includes(event.type)&&event.toolName!=='agentgo_finish_task')receipt=undefined;
    onEvent?.(event);
    if(event.type==='message_end'){
      queueMicrotask(()=>{
        if(['user','assistant','toolResult'].includes(event.message?.role)){
          const entry=[...sessionManager.getEntries()].reverse().find(item=>item.type==='message'&&item.message===event.message);
          if(entry)onEvent?.({type:'nervlet_message_entry',message:event.message,entryId:entry.id});
        }
        onEvent?.({type:'nervlet_usage',usage:session.getSessionStats()});
      });
    }
  });
  const queue=bindPiQueue(session);
  return {
    completion:()=>receipt,
    async compact(){return session.compact(config.customInstructions);},
    usage:()=>session.getSessionStats(),
    enqueue:(mode,prompt,refs,onQueued)=>queue.enqueue(mode,prompt,modelImages(model,refs),onQueued),
    editQueue:queue.edit,
    async recover(){ return this.prompt(undefined, true); },
    async prompt(input=config.prompt, recovery=false){
      receipt=undefined;
      try {
        if (recovery) { changes.resume(); await session.agent.continue(); }
        else await session.prompt(input,{expandPromptTemplates:true,images:input===config.prompt?images:undefined,source:'rpc'});
      }
      finally { await changes.finish(); }
      if(extensionError)fail('PLUGIN_EXECUTION_FAILED','内置组件执行失败，任务已停止');
      const last=[...session.messages].reverse().find(message=>message.role==='assistant');
      if(last?.stopReason==='error') {
        if(selection.provider==='openai-codex') {
          const failure=lastCodexFailure??codexFailure.classify(last.errorMessage);fail(failure.code,failure.message);
        }
        fail('PROVIDER_ERROR','模型请求失败，请检查凭据、模型名称或远端网络');
      }
      if(last?.stopReason==='aborted')fail('RUN_ABORTED','任务已中断');
    },
    abort:()=>session.abort(),
    async dispose(){try{unsubscribe();await session.extensionRunner.emit({type:'session_shutdown',reason:'quit'});}finally{session.dispose();releaseFetch();}}
  };
}

/** Keep failed attempts in the transcript, excluding them only from model context. */
function prepareRecovery(manager) {
  let messages = manager.buildSessionContext().messages;
  while (messages.at(-1)?.role === 'assistant' && ['error','aborted'].includes(messages.at(-1).stopReason)) {
    const last = messages.at(-1);
    const entry = manager.getBranch().find(entry => entry.type === 'message' && entry.message === last);
    if (!entry) fail('RECOVERY_CONFLICT','The interrupted response could not be located. Refresh the chat.');
    manager.appendContextEdit(entry.id, null);
    messages = manager.buildSessionContext().messages;
  }
  // A process can die between tool calls and their results. Preserve received results;
  // unresolved calls are explicitly unknown and must never be executed again here.
  const pending = new Map();
  for (const message of messages) {
    if (message.role === 'assistant') for (const block of message.content ?? []) if (block.type === 'toolCall') pending.set(block.id, block.name);
    if (message.role === 'toolResult') pending.delete(message.toolCallId);
  }
  for (const [toolCallId, toolName] of pending) manager.appendMessage({ role:'toolResult', toolCallId, toolName,
    content:[{type:'text',text:'Execution was interrupted before a result was recorded. The outcome is unknown. Check the original operation or current state before repeating any mutation.'}], isError:true, timestamp:Date.now() });
  messages = manager.buildSessionContext().messages;
  if (!messages.some(message => message.role !== 'system') || messages.at(-1)?.role === 'assistant') fail('RECOVERY_CONFLICT','This chat has no unfinished model request to recover.');
}
