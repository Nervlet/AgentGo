import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':model});
const onboarding=loadEts('entry/src/main/ets/core/workspace/Onboarding.ets',{'./WorkbenchModels':model});
const terminalHandoff=loadEts('entry/src/main/ets/core/workspace/TerminalHandoff.ets',{'./WorkbenchModels':model});
const {ApplicationManagement}=loadEts('entry/src/main/ets/core/application/ApplicationManagement.ets',{
 '../workspace/WorkbenchModels':model,'../workspace/WorkbenchManagement':management,
 '../workspace/Onboarding':onboarding,'../workspace/TerminalHandoff':terminalHandoff
});
const appearanceModel=loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');
const terminalModel=loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets');
const {ApplicationConfiguration}=loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets',{
 '../agent/AgentAccount':agentAccountModel,'../settings/AppAppearance':appearanceModel,'../settings/TerminalPreferences':terminalModel,
 '../settings/AppZoom':loadEts('entry/src/main/ets/core/settings/AppZoom.ets')
});
const hostsModule=loadEts('entry/src/main/ets/core/application/ApplicationHosts.ets',{
 '../workspace/Onboarding':onboarding,
 '../ssh/HostProfile':loadEts('entry/src/main/ets/core/ssh/HostProfile.ets'),
 '../ssh/HostRemoval':loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets')
});
const plain=v=>JSON.parse(JSON.stringify(v));
const definitions=loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets');
const discovery=loadEts('entry/src/main/ets/core/application/ToolDiscovery.ets',{'./CapabilityDefinitions':definitions});
const validation=loadEts('entry/src/main/ets/core/application/CapabilityValidation.ets',{'./CapabilityDefinitions':definitions});
const workbenchModel=loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets',{'../workspace/WorkbenchModels':model});
const instructionsModel=loadEts('entry/src/main/ets/core/instructions/MachineInstructionsModels.ets');
function harness(localFiles, prepareFeedback){
 let state=model.emptyWorkbench(),ready=true,appearance=appearanceModel.defaultAppAppearance(),terminal=terminalModel.defaultTerminalPreferences(),zoom=100;
 const jobs=[],sent=[],calls=[],views=new Map(),pluginCalls=[],instructionCalls=[];let revision=1;
 const pluginConfig={enabled:false,mode:'rule',subscriptionUrl:'https://subscription.invalid/secret-token',subscriptionContent:'private-node-password'};
 const publicPlugin=()=>({pluginId:'network-proxy',targetId:'local',revision:'proxy-'+revision,config:{enabled:pluginConfig.enabled,mode:pluginConfig.mode,hasSubscription:true},status:{state:pluginConfig.enabled?'running':'disabled',nodes:[{name:'Node A',type:'http'}]}});
 const pluginGet=async(pluginId,targetId)=>{if(pluginId!=='network-proxy')throw Error('找不到插件');if(targetId!=='local'&&!state.hosts.some(h=>h.id===targetId&&!h.removed))throw Error('找不到机器');return {...publicPlugin(),targetId};};
 const pluginMutate=async(name,pluginId,targetId,args,expectedRevision)=>{
  pluginCalls.push({name,pluginId,targetId,args:plain(args),expectedRevision});const before=await pluginGet(pluginId,targetId);
  if(expectedRevision!==undefined&&expectedRevision!==before.revision)throw Object.assign(Error('配置已更新'),{code:'REVISION_CONFLICT',snapshot:before});
  if(name==='configure')for(const [key,value] of Object.entries(args))if(value!==undefined)pluginConfig[key]=value;
  revision++;return {message:'已完成',snapshot:{...publicPlugin(),targetId}};
 };
 const plugins={PluginService:{list:async()=>[{id:'network-proxy',name:'网络代理',targets:[{targetId:'local',name:'此手机'},...state.hosts.filter(host=>!host.removed).map(host=>({targetId:host.id,name:host.name}))]}],get:pluginGet,
  configure:(id,target,patch,expected)=>pluginMutate('configure',id,target,patch,expected),update:(id,target,expected)=>pluginMutate('update',id,target,{},expected),
  selectNode:(id,target,node,expected)=>pluginMutate('select',id,target,{node},expected),test:(id,target)=>pluginMutate('test',id,target,{},undefined)}};
 let instructions={path:'/home/dev/.pi/agent/AGENTS.md',content:'# Original',revision:'sha256:'+'1'.repeat(64),exists:true};
 const machineInstructions={MachineInstructionsRuntime:{read:async target=>{instructionCalls.push({name:'read',target:plain(target)});return plain(instructions);},write:async(target,content,expectedRevision)=>{
  instructionCalls.push({name:'write',target:plain(target),content,expectedRevision});instructionsModel.validateInstructionsRevision(expectedRevision);instructionsModel.instructionsContentBytes(content);
  if(expectedRevision!==instructions.revision)throw Error('REVISION_CONFLICT: 指令已更新');instructions={...instructions,content,revision:'sha256:'+'2'.repeat(64)};return plain(instructions);
 }}};
 const manager={assertCanForget(){},assertCanArchive(){},view:id=>views.get(id)||{busy:false,connected:false},open:task=>manager.view(task.id),send:async(task,host,preserve)=>sent.push({task:plain(task),host:plain(host),preserve}),stop:async id=>calls.push(id),selectModel:async(...args)=>calls.push(args)};
 const accounts=[{id:'account-1',provider:'deepseek',baseUrl:'https://api.deepseek.com',credentialId:'private-credential',apiKey:'private-key'}];
 const configuration=new ApplicationConfiguration({accounts:{list:async()=>accounts},hosts:()=>state.hosts,
  appearance:()=>plain(appearance),saveAppearance:v=>{appearance=plain(v);},terminal:()=>plain(terminal),saveTerminal:v=>{terminal=plain(v);},zoom:()=>zoom,saveZoom:v=>{zoom=v;}});
 const mcp={McpService:{manager:()=>({list:async()=>[]})}};
 const integration=loadEts('entry/src/main/ets/core/application/ApplicationIntegrations.ets',{'../mcp/DeviceMcpRuntime':{DeviceMcpRuntime:{list:async target=>{if(target!=='local')throw Error('找不到设备');return [];}}},'./PluginService':plugins});
 const context={snapshot:()=>plain(state),commit:async(base,next)=>{state=plain(workbenchModel.mergeWorkbench(base,next,state));},ready:()=>ready};
 const records=new ApplicationManagement({...context,deleteSessions:async()=>{throw Error('deletion is not configured in this fixture');}});
 const applicationModule=loadEts('entry/src/main/ets/core/application/ApplicationService.ets',{
 './ApplicationIntegrations':integration,'./ApplicationHosts':hostsModule,
 '../linux/LinuxSandboxRuntime': { LinuxSandboxRuntime: { configure() {}, subscribe: () => () => {}, assertIdle() {}, cancelSession: async () => {}, view: () => ({enabled:true, revision:0, state:'idle', installed:false, activeJobs:0, message:''}) } },
    '../plugins/CuratedPluginRuntime':{CuratedPluginRuntime:{}},
 '../mcp/McpService':mcp,
 '../workspace/SessionDeletion':{sessionDeletionPending:()=>false},
 './ToolDiscovery':discovery,'./CapabilityValidation':validation,'./PluginService':plugins,'../instructions/MachineInstructionsRuntime':machineInstructions,'../instructions/MachineInstructionsModels':instructionsModel,
 '../agent/AgentRuntime':{AgentRuntime:{manager:()=>manager}},'../agent/local/LocalAgentRuntime':{LocalAgentRuntime:{manager:()=>manager}},
 '../agent/AgentAccountRuntime':{AgentAccountRuntime:{store:()=>({list:async()=>accounts})}},'../agent/AgentAccount':agentAccountModel,
 '../agent/local/LocalModelPolicy':{supportsLocalProvider:()=>true},'../workspace/WorkbenchModels':model,'../workspace/WorkbenchManagement':management,
 '../settings/AppAppearance':appearanceModel,'../settings/TerminalPreferences':terminalModel
 });
 const application=new applicationModule.ApplicationService({...context,management:records,prepareFeedback,localFiles,extension:async(name,args)=>definitions.findCapabilityDefinition(name)?.handler==='configuration'?configuration.execute(name,args):undefined,
  jobs:{execute:async(name,args,source,operation)=>{jobs.push({name,args,source,operation});return JSON.stringify({jobId:'job-1',received:true,accepted:false,status:'queued'});}}});
 const service=application;
 return {service,application,jobs,views,sent,calls,pluginCalls,instructionCalls,state:()=>state,replace:v=>{state=plain(v);},notReady:()=>{ready=false;},appearance:()=>appearance,terminal:()=>terminal};
}
test('App tools create independent global sessions with zero hosts and preserve the currently selected draft',async()=>{
 const h=harness();const source=model.newGlobalTask();source.draft='未发送';h.replace({...model.emptyWorkbench(),tasks:[source],selectedTaskId:source.id});
 const created=JSON.parse(await h.service.execute('create_session',{title:'规划'},source.id));const saved=h.state().tasks.find(t=>t.id===created.sessionId);
 assert.equal(saved.scope,'global');for(const k of ['hostId','projectId','locationId','directory'])assert.equal(saved[k],'');
 assert.equal(h.state().selectedTaskId,source.id);assert.equal(h.state().tasks.find(t=>t.id===source.id).draft,'未发送');assert.equal(h.sent.length,0);
 await h.service.execute('rename_session',{sessionId:saved.id,title:'新规划'},source.id);assert.equal(h.state().tasks[0].title,'新规划');
 await h.service.execute('archive_session',{sessionId:saved.id,archived:true},source.id);assert.equal(h.state().tasks[0].archived,true);
});
test('feedback tool uses the requested session, validates the description, and never dispatches a message', async () => {
 const calls=[]; const h=harness(undefined,(content,taskId)=>{calls.push({content,taskId});return JSON.stringify({saved:true,sent:false});});
 const source=model.newGlobalTask(), other=model.newGlobalTask();
 h.replace({...model.emptyWorkbench(),tasks:[source,other]});
 assert.deepEqual(JSON.parse(await h.service.execute('prepare_feedback',{content:'  请反馈卡顿  '},source.id)),{saved:true,sent:false});
 await h.service.execute('prepare_feedback',{content:'连接失败',sessionId:other.id},source.id);
 assert.deepEqual(calls,[{content:'请反馈卡顿',taskId:source.id},{content:'连接失败',taskId:other.id}]);
 await assert.rejects(h.service.execute('prepare_feedback',{content:' '},source.id),/反馈描述无效/);
 await assert.rejects(h.service.execute('prepare_feedback',{content:'x'.repeat(1801)},source.id),/参数/);
 await assert.rejects(h.service.execute('prepare_feedback',{content:'issue',sessionId:'missing'},source.id),/不存在/);
 assert.equal(calls.length,2); assert.equal(h.sent.length,0); assert.equal(h.jobs.length,0);
});
test('App tools route to explicit project session without changing its draft, attachments, bindings or current selection',async()=>{
 const h=harness();const source=model.newGlobalTask();const host={id:'h',name:'server',hostname:'example.test',port:22,username:'dev',credentialId:'ssh-private'};
 const project=model.bindProjectLocation(model.newProject('app'),host,'/work/app');const target=model.newProjectTask(project,project.locations[0],host,'work');target.draft='用户草稿';target.attachments=[{id:'upload'}];
 h.replace({...model.emptyWorkbench(),hosts:[host],projects:[project],tasks:[source,target],selectedTaskId:source.id});
 const result=JSON.parse(await h.application.execute('send_message',{sessionId:target.id,prompt:'查找问题'},source.id,'send-1'));
 assert.equal(result.jobId,'job-1');assert.equal(result.accepted,false);assert.equal(h.sent.length,0);
 assert.deepEqual(h.jobs,[{name:'send_message',args:{sessionId:target.id,prompt:'查找问题'},source:source.id,operation:'send-1'}]);
 assert.equal(h.state().tasks[1].draft,'用户草稿');assert.equal(h.state().tasks[1].attachments.length,1);assert.equal(h.state().selectedTaskId,source.id);
 assert.ok(!(await h.service.execute('list_hosts',{},source.id)).includes('ssh-private'));
});

test('shared pin capability retains selection and is queryable, and archive refuses busy sessions before clearing pin', async () => {
 const h=harness(); const first=model.newGlobalTask(); const other=model.newGlobalTask();
 first.messages=[{id:'u',role:'user',text:'work',time:'now'}]; first.draft='unsent';
 h.replace({...model.emptyWorkbench(),tasks:[first,other],selectedTaskId:other.id});
 await h.service.execute('pin_session',{sessionId:first.id,pinned:true},other.id);
 assert.equal(h.state().tasks[0].pinned,true);assert.equal(h.state().selectedTaskId,other.id);assert.equal(h.state().tasks[0].draft,'unsent');
 const pinned=JSON.parse(await h.service.execute('list_sessions',{pinned:true},other.id));assert.deepEqual(pinned.map(t=>t.id),[first.id]);assert.equal(pinned[0].pinned,true);
 h.views.set(first.id,{busy:true});await assert.rejects(h.service.execute('archive_session',{sessionId:first.id,archived:true},other.id),/正在运行/);
 assert.equal(h.state().tasks[0].pinned,true);assert.notEqual(h.state().tasks[0].archived,true);
 await h.service.execute('pin_session',{sessionId:first.id,pinned:false},other.id);assert.equal(h.state().tasks[0].pinned,false);
 h.views.delete(first.id);await h.service.execute('pin_session',{sessionId:first.id,pinned:true},other.id);
 await h.service.execute('archive_session',{sessionId:first.id,archived:true},other.id);assert.equal(h.state().tasks[0].pinned,false);
 await assert.rejects(h.service.execute('pin_session',{sessionId:first.id,pinned:true},other.id),/未归档/);
 h.views.set(first.id,{busy:true,snapshot:{activeRunId:'old-run'}});
 await h.service.execute('archive_session',{sessionId:first.id,archived:false},other.id);assert.equal(h.state().tasks[0].pinned,false);
 assert.equal(h.state().tasks[0].archived,false,'restoring visibility must not be blocked by an old run snapshot');
 await assert.rejects(h.service.execute('pin_session',{sessionId:first.id,pinned:'true'},other.id),/参数/);
});
test('model tools expose public account metadata and bounded paginated model choices only',async()=>{
 const h=harness();const metadata=await h.service.execute('list_models',{},'source');assert.ok(!metadata.includes('private'));const list=JSON.parse(metadata);assert.equal(list[0].models,undefined);assert.ok(list[0].modelCount>1);
 const first=JSON.parse(await h.service.execute('list_models',{accountId:'account-1',limit:1},'source'))[0];assert.equal(first.models.length,1);assert.equal(first.nextOffset,1);
 const second=JSON.parse(await h.service.execute('list_models',{accountId:'account-1',limit:1,offset:1},'source'))[0];assert.notEqual(first.models[0].id,second.models[0].id);
});
test('settings tools update only requested values and require initialized application state',async()=>{
 const h=harness();await h.service.execute('update_settings',{fontSize:18},'source');assert.equal(h.appearance().fontSize,18);assert.equal(h.appearance().theme,'system');assert.equal(h.terminal().fontSize,14);
 for (const size of [7,99]) await assert.rejects(h.service.execute('update_settings',{terminalFontSize:size},'source'),/无效/);assert.equal(h.terminal().fontSize,14);
 await h.service.execute('update_settings',{terminalFontSize:8},'source');assert.equal(h.terminal().fontSize,8);assert.equal(h.appearance().fontSize,18);
 h.notReady();await assert.rejects(h.service.execute('update_settings',{theme:'dark'},'source'),/尚未就绪/);assert.equal(h.appearance().theme,'system');await assert.rejects(h.service.execute('get_settings',{},'source'),/尚未就绪/);
});

test('plugin tools route explicit IDs and string revisions through the shared service without secret readback',async()=>{
 const h=harness();const host={id:'ssh-1',name:'Saved host',hostname:'example.test',port:22,username:'dev',credentialId:'ssh-secret'};
 h.replace({...model.emptyWorkbench(),hosts:[host]});
 const listed=JSON.parse(await h.service.execute('list_plugins',{},'source'));assert.deepEqual(listed.targets.map(target=>target.id),['local','ssh-1']);
 const before=JSON.parse(await h.service.execute('get_plugin_config',{targetId:'local',pluginId:'network-proxy'},'source'));assert.equal(before.revision,'proxy-1');
 const configured=await h.service.execute('configure_plugin',{targetId:'local',pluginId:'network-proxy',enabled:true,subscriptionUrl:'https://subscription.invalid/user-secret',expectedRevision:before.revision},'source');
 assert.equal(JSON.parse(configured).snapshot.config.enabled,true);assert.equal(h.pluginCalls[0].expectedRevision,'proxy-1');
 assert.equal(h.pluginCalls[0].args.subscriptionUrl,'https://subscription.invalid/user-secret');
 const publicRead=await h.service.execute('get_plugin_config',{targetId:'local',pluginId:'network-proxy'},'source');
 for(const output of [configured,publicRead,JSON.stringify(listed)])for(const secret of ['user-secret','secret-token','private-node-password','ssh-secret'])assert.ok(!output.includes(secret));
 await assert.rejects(h.service.execute('configure_plugin',{targetId:'local',pluginId:'network-proxy',enabled:false,expectedRevision:'proxy-1'},'source'),error=>error.code==='REVISION_CONFLICT'&&error.snapshot.revision==='proxy-2');
 const selected=JSON.parse(await h.service.execute('select_plugin_node',{targetId:'local',pluginId:'network-proxy',node:'Node A',expectedRevision:'proxy-2'},'source'));assert.equal(selected.snapshot.revision,'proxy-3');
 assert.equal(JSON.parse(await h.service.execute('test_plugin_connection',{targetId:'ssh-1',pluginId:'network-proxy'},'source')).snapshot.targetId,'ssh-1');
 assert.equal(JSON.parse(await h.service.execute('update_plugin_subscription',{targetId:'local',pluginId:'network-proxy'},'source')).snapshot.revision,'proxy-5');
 await assert.rejects(h.service.execute('get_plugin_config',{targetId:'guessed-host',pluginId:'network-proxy'},'source'),/找不到机器/);
});

test('machine instruction tools resolve a host without a project and require the current string revision',async()=>{
 const h=harness();const host={id:'ssh-1',name:'Saved host',hostname:'example.test',port:22,username:'dev',credentialId:'ssh-secret'};
 h.replace({...model.emptyWorkbench(),hosts:[host]});
 const before=JSON.parse(await h.service.execute('read_machine_instructions',{targetId:host.id},'source'));
 assert.equal(before.path,'/home/dev/.pi/agent/AGENTS.md');assert.equal(h.instructionCalls[0].target.host.id,'ssh-1');assert.equal(h.instructionCalls[0].target.directory,undefined);
 const result=JSON.parse(await h.service.execute('write_machine_instructions',{targetId:host.id,content:'# Updated',expectedRevision:before.revision},'source'));
 assert.equal(result.content,'# Updated');assert.notEqual(result.revision,before.revision);assert.equal(h.instructionCalls[1].expectedRevision,before.revision);
 await assert.rejects(h.service.execute('write_machine_instructions',{targetId:host.id,content:'stale',expectedRevision:before.revision},'source'),/REVISION_CONFLICT/);
 await assert.rejects(h.service.execute('read_machine_instructions',{targetId:'guessed-host'},'source'),/不存在/);
 await h.service.execute('read_machine_instructions',{targetId:'local'},'source');assert.equal(h.instructionCalls.at(-1).target.host,undefined);
 await assert.rejects(h.service.execute('read_machine_instructions',{projectId:'project-1'},'source'),/参数/);
 assert.ok(!JSON.stringify(result).includes('ssh-secret'));
});

test('native capability validation rejects wrong revisions and unknown fields before domain dispatch',async()=>{
 const h=harness();
 for(const args of [{targetId:'local',pluginId:'network-proxy',expectedRevision:3},{targetId:'local',pluginId:'network-proxy',config:{enabled:true}},{targetId:'local',pluginId:'unexpected'}])
  await assert.rejects(h.service.execute('configure_plugin',args,'source'),/参数/);
 await assert.rejects(h.service.execute('write_machine_instructions',{targetId:'local',content:'replacement'},'source'),/expectedRevision/);
 await assert.rejects(h.service.execute('unknown_tool',{},'source'),/不支持/);
 assert.equal(h.pluginCalls.length,0);assert.equal(h.instructionCalls.length,0);
});


test('phone file tools use the native workspace gateway and validate revisions before mutation', async () => {
 const calls=[];const h=harness(async(name,args)=>{calls.push({name,args});return JSON.stringify({path:args.path??'/workspace'});});
 const discovered=JSON.parse(await h.service.execute('discover_tools',{group:'files'},'source'));
 assert.ok(discovered.toolNames.includes('read_file'));assert.ok(discovered.toolNames.includes('edit_file'));
 await h.service.execute('list_directory',{},'source');
 await h.service.execute('write_file',{path:'notes.txt',content:'hello',expectedRevision:'missing'},'source');
 assert.deepEqual(calls.map(call=>call.name),['list_directory','write_file']);
 await assert.rejects(h.service.execute('write_file',{path:'notes.txt',content:'bad'},'source'),/expectedRevision/);
 await assert.rejects(h.service.execute('edit_file',{path:'notes.txt',oldText:'',newText:'bad',expectedRevision:'missing'},'source'),/oldText/);
 await assert.rejects(h.service.execute('read_file',{path:'notes.txt',hostId:'server'},'source'),/hostId/);
 assert.equal(calls.length,2);
 for(const name of ['list_directory','read_file','search_files'])assert.equal(definitions.findCapabilityDefinition(name).readOnly,true);
 for(const name of ['write_file','edit_file','create_directory'])assert.equal(definitions.findCapabilityDefinition(name).readOnly,false);
});


test('UI and tool archive operations share pending-input and durable-deletion guards without changing siblings', async () => {
 const h = harness(), first = model.newGlobalTask(), second = model.newGlobalTask();
 h.replace({...model.emptyWorkbench(),tasks:[first,second],selectedTaskId:first.id});
 h.service.setArchiveInputGuard(id=>{if(id===second.id)throw Error('voice input active');});
 await assert.rejects(h.service.archiveSessions([first.id,second.id],true),/voice input active/);
 assert.equal(h.state().tasks.some(task=>task.archived),false);
 await assert.rejects(h.service.execute('archive_session',{sessionId:second.id,archived:true},first.id),/voice input active/);
 h.service.setArchiveInputGuard(()=>{}); await h.service.archiveSessions([first.id],true);
 assert.equal(h.state().tasks[0].archived,true); assert.equal(h.state().tasks[1].archived,undefined);
 h.state().tasks[0].deletion={stage:'local_pending'};
 await assert.rejects(h.service.execute('archive_session',{sessionId:first.id,archived:false},second.id),/继续清理/);
 const listed = JSON.parse(await h.service.execute('list_sessions',{},second.id)); assert.equal(listed[0].deletionStage,'local_pending');
});
