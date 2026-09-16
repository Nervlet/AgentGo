import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':model});
const appearanceModel=loadEts('entry/src/main/ets/features/settings/model/AppAppearance.ets');
const terminalModel=loadEts('entry/src/main/ets/features/terminal/model/TerminalPreferences.ets');
const plain=v=>JSON.parse(JSON.stringify(v));
function harness(){
 let state=model.emptyWorkbench(),writable=true,appearance=appearanceModel.defaultAppAppearance(),terminal=terminalModel.defaultTerminalPreferences();
 const sent=[],calls=[],views=new Map();
 const manager={view:id=>views.get(id)||{busy:false,connected:false},open:task=>manager.view(task.id),send:async(task,host,preserve)=>sent.push({task:plain(task),host:plain(host),preserve}),stop:async id=>calls.push(id),selectModel:async(...args)=>calls.push(args)};
 const accounts=[{id:'account-1',provider:'deepseek',baseUrl:'https://api.deepseek.com',credentialId:'private-credential',apiKey:'private-key'}];
 const {AppToolService}=loadEts('entry/src/main/ets/features/workbench/service/AppToolService.ets',{
 '../../../core/agent/AgentRuntime':{AgentRuntime:{manager:()=>manager}},'../../../core/agent/local/LocalAgentRuntime':{LocalAgentRuntime:{manager:()=>manager}},
 '../../../core/agent/AgentAccountRuntime':{AgentAccountRuntime:{store:()=>({list:async()=>accounts})}},'../../../core/agent/AgentAccount':agentAccountModel,
 '../../../core/agent/local/LocalModelPolicy':{supportsLocalProvider:()=>true},'../../../core/workspace/WorkbenchModels':model,'../../../core/workspace/WorkbenchManagement':management,
 '../../settings/model/AppAppearance':appearanceModel,'../../settings/service/AppAppearanceRuntime':{AppAppearanceRuntime:{preferences:()=>plain(appearance),save:v=>{appearance=plain(v);}}},'../../terminal/model/TerminalPreferences':terminalModel
 });
 const service=new AppToolService({snapshot:()=>plain(state),commit:async value=>{state=plain(value);},canMutate:()=>writable,terminal:()=>plain(terminal),saveTerminal:v=>{terminal=plain(v);}});
 return {service,views,sent,calls,state:()=>state,replace:v=>{state=plain(v);},lock:()=>{writable=false;},appearance:()=>appearance,terminal:()=>terminal};
}
test('App tools create independent global sessions with zero hosts and preserve the currently selected draft',async()=>{
 const h=harness();const source=model.newGlobalTask();source.draft='未发送';h.replace({...model.emptyWorkbench(),tasks:[source],selectedTaskId:source.id});
 const created=JSON.parse(await h.service.execute('create_session',{title:'规划'},source.id));const saved=h.state().tasks.find(t=>t.id===created.sessionId);
 assert.equal(saved.scope,'global');for(const k of ['hostId','projectId','locationId','directory'])assert.equal(saved[k],'');
 assert.equal(h.state().selectedTaskId,source.id);assert.equal(h.state().tasks.find(t=>t.id===source.id).draft,'未发送');assert.equal(h.sent.length,0);
 await h.service.execute('rename_session',{sessionId:saved.id,title:'新规划'},source.id);assert.equal(h.state().tasks[0].title,'新规划');
 await h.service.execute('archive_session',{sessionId:saved.id,archived:true},source.id);assert.equal(h.state().tasks[0].archived,true);
});
test('App tools route to explicit project session without changing its draft, attachments, bindings or current selection',async()=>{
 const h=harness();const source=model.newGlobalTask();const host={id:'h',name:'server',hostname:'example.test',port:22,username:'dev',credentialId:'ssh-private'};
 const project=model.bindProjectLocation(model.newProject('app'),host,'/work/app');const target=model.newProjectTask(project,project.locations[0],host,'work');target.draft='用户草稿';target.attachments=[{id:'upload'}];
 h.replace({...model.emptyWorkbench(),hosts:[host],projects:[project],tasks:[source,target],selectedTaskId:source.id});
 await h.service.execute('send_message',{sessionId:target.id,prompt:'查找问题'},source.id);assert.equal(h.sent.length,1);assert.equal(h.sent[0].task.id,target.id);assert.equal(h.sent[0].task.draft,'查找问题');assert.deepEqual(h.sent[0].task.attachments,[]);assert.equal(h.sent[0].preserve,true);
 assert.equal(h.state().tasks[1].draft,'用户草稿');assert.equal(h.state().tasks[1].attachments.length,1);assert.equal(h.state().selectedTaskId,source.id);
 await assert.rejects(h.service.execute('send_message',{sessionId:source.id,prompt:'递归'},source.id),/不绑定机器/);
 await assert.rejects(h.service.execute('send_message',{sessionId:'unknown',prompt:'任务'},source.id),/不存在/);
 h.views.set(target.id,{busy:true});await assert.rejects(h.service.execute('send_message',{sessionId:target.id,prompt:'再发'},source.id),/正在运行/);assert.equal(h.sent.length,1);
 assert.ok(!(await h.service.execute('list_hosts',{},source.id)).includes('ssh-private'));
});
test('model tools expose public account metadata and bounded paginated model choices only',async()=>{
 const h=harness();const metadata=await h.service.execute('list_models',{},'source');assert.ok(!metadata.includes('private'));const list=JSON.parse(metadata);assert.equal(list[0].models,undefined);assert.ok(list[0].modelCount>1);
 const first=JSON.parse(await h.service.execute('list_models',{accountId:'account-1',limit:1},'source'))[0];assert.equal(first.models.length,1);assert.equal(first.nextOffset,1);
 const second=JSON.parse(await h.service.execute('list_models',{accountId:'account-1',limit:1,offset:1},'source'))[0];assert.notEqual(first.models[0].id,second.models[0].id);
});
test('settings tools update only requested values, validate ranges and refuse mutation during form editing',async()=>{
 const h=harness();await h.service.execute('update_settings',{fontSize:18},'source');assert.equal(h.appearance().fontSize,18);assert.equal(h.appearance().theme,'system');assert.equal(h.terminal().fontSize,14);
 await assert.rejects(h.service.execute('update_settings',{terminalFontSize:99},'source'),/无效/);assert.equal(h.terminal().fontSize,14);
 h.lock();await assert.rejects(h.service.execute('update_settings',{theme:'dark'},'source'),/正在编辑/);assert.equal(h.appearance().theme,'system');assert.ok(await h.service.execute('get_settings',{},'source'));
});
