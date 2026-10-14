import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync, readdirSync } from 'node:fs';
import { loadEts } from '../helpers/ets-loader.mjs';
const state={language:'en'};
const messages=loadEts('entry/src/main/ets/core/agent/RemoteAgentMessages.ets',{}, {__testLocaleState:state});
test('all fixed runtime Chinese rejection templates are localized at the client boundary',()=>{
 const directory=new URL('../../packages/remote/src/',import.meta.url);
 let count=0;
 for(const file of readdirSync(directory).filter(file=>file.endsWith('.mjs'))){
  const source=readFileSync(new URL(file,directory),'utf8');
  for(const match of source.matchAll(/(?:fail|RemoteError)\(\s*'([A-Z_0-9]+)'\s*,\s*'([^'\n]*[\u4e00-\u9fff][^'\n]*)'\s*\)/g)){
   assert.doesNotMatch(messages.remoteErrorMessage(match[1],match[2]),/[\u4e00-\u9fff]/,file+': '+match[1]); count++;
  }
 }
 assert.ok(count>=230);
});
test('unrecognized codes, provider errors and model/tool/user output remain byte-for-byte unchanged',()=>{
 const raw='模型回答：请稍后重试\nHTTP 503 upstream detail';
 assert.equal(messages.remoteErrorMessage('PROVIDER_ERROR',raw),raw);
 assert.equal(messages.remoteErrorMessage('CUSTOM_SERVICE','任务已中断'),'任务已中断');
 assert.equal(messages.remoteAuthoredMessage(raw),raw);
 assert.equal(messages.remoteErrorMessage('NETWORK_ERROR','prefix 模型服务暂时无法验证凭据（HTTP 503）'),'prefix 模型服务暂时无法验证凭据（HTTP 503）');
});
test('known dynamic HTTP and worktree branch parameters are preserved without broad replacements',()=>{
 assert.match(messages.remoteErrorMessage('NETWORK_ERROR','模型服务暂时无法验证凭据（HTTP 503）'),/HTTP 503/);
 assert.doesNotMatch(messages.remoteErrorMessage('PROVIDER_UNAVAILABLE','Codex 服务暂时不可用（HTTP 502），请稍后重试'),/[\u4e00-\u9fff]/);
 const branch='feature/中文', workspace={state:'queued',targetBranch:branch,message:'等待合入 '+branch};
 assert.equal(messages.remoteWorkspaceMessage(workspace),'Waiting to merge into '+branch+'…');
 assert.equal(workspace.message,'等待合入 '+branch);
 assert.equal(messages.remoteWorkspaceMessage({...workspace,state:'attention',message:'模型自定义总结'}),'模型自定义总结');
});
test('RPC errors retain original diagnostics and error codes while visible copy is localized',()=>{
 const {AgentRemoteError}=loadEts('entry/src/main/ets/core/agent/AgentRpcClient.ets',{}, {__testLocaleState:state});
 const error=new AgentRemoteError('NETWORK_ERROR','无法访问模型服务，请检查地址和远端网络');
 assert.equal(error.code,'NETWORK_ERROR');assert.equal(error.originalMessage,'无法访问模型服务，请检查地址和远端网络');
 assert.match(error.message,/cannot be reached/);
 state.language='zh-CN';assert.equal(messages.remoteErrorMessage(error.code,error.originalMessage),error.originalMessage);state.language='en';
});
