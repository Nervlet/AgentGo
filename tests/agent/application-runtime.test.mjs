import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const workbench=loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets',{'../workspace/WorkbenchModels':model});
const catalog=loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
const {ApplicationConfiguration: Configuration}=loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets',{
 '../agent/AgentAccount':loadEts('entry/src/main/ets/core/agent/AgentAccount.ets',{'./AgentProviderCatalog':catalog}),
 '../settings/AppAppearance':loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
 '../settings/TerminalPreferences':loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets'),
 '../settings/AppZoom':loadEts('entry/src/main/ets/core/settings/AppZoom.ets')
});
function sharedComposition(trace={}) {
 const capture=name=>class {constructor(context){trace[name]=context;}async detachCredential(){}};
 const vault={list:async()=>[],read(){throw Error('initialization must not read secrets');}};
 return {
  '../core/linux/LinuxSandboxRuntime':{LinuxSandboxRuntime:{setActivity(){},setAllowed(){}}},
  '@kit.ArkTS':{util:{generateRandomUUID:()=> 'fixture-uuid'}},
  '../core/application/ApplicationHosts':{ApplicationHosts:capture('hosts')},
  '../core/application/ApplicationManagement':{ApplicationManagement:capture('management')},
  '../core/application/ApplicationSessions':{ApplicationSessions:capture('sessions')},
  '../core/application/ApplicationWorkspace':{ApplicationWorkspace:capture('workspace')},
  '../core/application/ApplicationForks':{ApplicationForks:capture('forks')},
  '../core/application/ApplicationConfiguration':{ApplicationConfiguration:{configure(context){trace.configuration=context;Configuration.configure(context);},manager:()=>Configuration.manager(),dispose(){trace.disposed=true;Configuration.dispose();}}},
  '../core/application/CapabilityDefinitions':{findCapabilityDefinition:name=>({handler:['get_settings','update_settings'].includes(name)?'configuration':'application'})},
  '../core/credentials/SshKeyService':{SshKeyService:{generate(){throw Error('initialization must not create secrets');},inspect(){throw Error('initialization must not inspect secrets');}}},
  '../core/agent/AgentAccountRuntime':{AgentAccountRuntime:{store:()=>({list:async()=>[]}),logout:async()=>{}}},
  '../core/credentials/CredentialRuntime':{CredentialRuntime:{vault:()=>vault,newId:()=> 'credential-fixture',backgroundExecution(){}}},
  './AppZoomRuntime':{AppZoomRuntime:{percent:()=>100,save(){}}},
  './WorkbenchHistory':{WorkbenchHistory:{}},
  '../features/chat/service/AttachmentFiles':{AttachmentFiles:class{}},
  '../features/terminal/service/TerminalViewStateStore':{TerminalViewStateStore:{remove(){}}},
  '../features/workspace/service/WorkspaceService':{WorkspaceService:class {
   constructor(connection,directory){trace.workspaceService={connection,directory};trace.fileCalls=[];}
   async list(...args){trace.fileCalls.push(['list',...args]);return {entries:[{path:args[0]+'/sample.txt'}]};}
   async file(...args){trace.fileCalls.push(['file',...args]);return {text:'read-only text'};}
   async status(...args){trace.fileCalls.push(['status',...args]);return {branch:'main'};}
   async history(...args){trace.fileCalls.push(['history',...args]);return {commits:[]};}
   async diff(...args){trace.fileCalls.push(['diff',...args]);return 'diff text';}
   async commitFiles(...args){trace.fileCalls.push(['commitFiles',...args]);return {files:[]};}
  }}
 };
}

test('ApplicationRuntime initializes plugin targets from persistence without any mounted page',async()=>{
 const initial={...model.emptyWorkbench(),hosts:[{id:'saved-host',name:'Saved server',hostname:'server',port:22,username:'user',authentication:'password'}]};
 let loads=0,initialized=0,instructionsConfigured=0,instructionsDisposed=0,toolExecutor,localConfigured=false,remoteConfigured=false;const seeded=[],composition={};
 const editorCalls=[],subscriptions=[],stops=[],refreshed=[];
 const filesHandle={connection:{state:{phase:'ready'},subscribe(listener){subscriptions.push(['connection',listener]);return ()=>stops.push('connection');}},
  editor:{state:{phase:'ready',generation:8},async read(...args){editorCalls.push(['read',...args]);return {text:'editable text',revision:'rev-1'};},
   async save(...args){editorCalls.push(['save',...args]);return {revision:'rev-2'};},subscribe(listener){subscriptions.push(['editor',listener]);return ()=>stops.push('editor');},cancel(){editorCalls.push(['cancel']);}},
  controller:{hasFileEdits:()=>true}};
 class WorkbenchStore {async load(){loads++;return initial;}async save(){}}
 class ApplicationService {constructor(context){this.context=context;}async execute(name,args={},source='source'){const result=await this.context.extension?.(name,args,source,'');if(result!==undefined)return result;return {name,ready:this.context.ready(),hosts:this.context.snapshot().hosts.map(host=>host.id)};}}
 class ApplicationSettings {terminal(){return {fontId:'jetbrains-mono',fontSize:14};}previewTerminal(){}saveTerminal(){}}
 const {ApplicationRuntime}=loadEts('entry/src/main/ets/app/ApplicationRuntime.ets',{
  '../core/storage/SettingsDrafts':{SettingsDrafts:memorySettingsDrafts()},
  '../core/forwarding/PortForwardRuntime':{PortForwardRuntime:{configure(){},manager:()=>({setHosts(){}}),foreground(){},dispose(){}}},
  './MembershipRuntime':{MembershipRuntime:{configure(){},assertAccess(){}}},
  './TaskSurfaceRuntime':{TaskSurfaceRuntime:{configure(){},foreground(){},dispose(){}}},
  './TaskPetRuntime':{TaskPetRuntime:{configure(){},foreground(){},dispose(){}}},
  '../core/ssh/SshRuntime':{SshRuntime:{configure(){},manager:()=>({setMembershipPolicy(){}})}},
  './AppAppearanceRuntime':{AppAppearanceRuntime:{preferences:()=>({}),save(){}}},
  '../core/workspace/WorkbenchModels':model,'../core/storage/WorkbenchStore':{WorkbenchStore},'../core/application/ApplicationWorkbench':workbench,'../core/application/ApplicationService':{ApplicationService},'../core/application/ApplicationSettings':{ApplicationSettings},
  '../core/agent/local/LocalAgentRuntime':{LocalAgentRuntime:{configure:()=>{localConfigured=true;},manager:()=>{if(!localConfigured)throw Error('手机 Agent 尚未初始化');return {setTools:fn=>{toolExecutor=fn;},setMembershipPolicy(){},setExecutionPolicy(){},setForeground(){},executionChanged(){},open(){},restoreTasks(){}};}}},
  '../core/agent/AgentRuntime':{AgentRuntime:{foreground(){},configure:()=>{remoteConfigured=true;},manager:()=>({setMembershipPolicy(){},subscribe(){},unsubscribe(){}})}},
  '../core/instructions/MachineInstructionsRuntime':{MachineInstructionsRuntime:{configure:()=>{instructionsConfigured++;},dispose:()=>{instructionsDisposed++;}}},
  '../features/settings/service/FeedbackRuntime':{FeedbackRuntime:{configure(){},dispose(){}}},
  '../core/files/LocalFilesRuntime':{LocalFilesRuntime:{configure(){},dispose(){},store:()=>({execute:async()=>''})}},
  '../features/workspace/service/WorkspaceRuntime':{WorkspaceRuntime:{refreshHost:id=>refreshed.push(id),open:(...args)=>{composition.workspaceOpen=args;return filesHandle;}}},
  '../core/application/BackgroundExecution':{BackgroundExecution:class{constructor(){}allowed(){return true;}foreground(){}activity(){}dispose(){}}},
    '../core/application/DeviceBackgroundDriver':{DeviceBackgroundDriver:class{}},'../core/credentials/CredentialRuntime':{CredentialRuntime:{backgroundExecution(){}}},
  '../core/application/ApplicationJobService':{ApplicationJobService:class{observe(){}dispose(){}setActive(){}}},'../core/application/ApplicationJobStore':{DeviceApplicationJobStore:class{}},'../core/network/NetworkProxyRemote':{NetworkProxyRemote:class{dispose(){}}},
  '../core/application/SessionNamingCoordinator':{SessionNamingCoordinator:class{dispose(){}}},
   '../core/mcp/DeviceMcpRuntime':{DeviceMcpRuntime:{configure(){},setHosts(){},dispose(){}}},
   '../core/mcp/McpService':{McpService:{configure(){}}},
    '../core/application/PluginService':{PluginService:{initialize:()=>{initialized++;},setHosts:hosts=>seeded.push(hosts.map(host=>host.id))}},
    ...sharedComposition(composition)
 });
 ApplicationRuntime.configure({});ApplicationRuntime.configure({});assert.equal(localConfigured,true);assert.equal(remoteConfigured,true);assert.equal(initialized,1);assert.equal(instructionsConfigured,1);
 await ApplicationRuntime.workbench().load();assert.equal(loads,1);assert.deepEqual(seeded,[['saved-host']]);
 for(const name of ['hosts','management','sessions','workspace','forks'])assert.equal(composition[name].ready(),true);
 assert.equal(composition.configuration.hosts()[0].id,'saved-host');
 assert.equal(typeof composition.configuration.detachCredential,'function');assert.equal(typeof composition.configuration.logoutAccount,'function');
 assert.equal(typeof composition.hosts.updated,'function');assert.equal(typeof composition.hosts.removed,'function');
 assert.deepEqual(await composition.hosts.credentials(),[]);
 filesHandle.service = new (sharedComposition(composition)['../features/workspace/service/WorkspaceService'].WorkspaceService)(filesHandle.connection,'~/project');
 const files=composition.workspace.files({id:'saved-task',hostId:initial.hosts[0].id,directory:'~/project'},initial.hosts[0]);
 assert.equal(composition.workspaceOpen[2],model.workspaceKey('saved-host','~/project'));assert.equal(composition.workspaceOpen[3],'~/project');
 assert.equal(composition.workspaceService.connection,filesHandle.connection);assert.equal(composition.workspaceService.directory,'~/project');
 assert.equal(JSON.parse(await files.list('src',20)).entries[0].path,'src/sample.txt');
 assert.equal(JSON.parse(await files.read('src/file.txt',false)).text,'read-only text');
 assert.equal(JSON.parse(await files.read('src/file.txt',true)).revision,'rev-1');
 assert.equal(JSON.parse(await files.write('src/file.txt','rev-1','new text')).revision,'rev-2');assert.deepEqual(refreshed,['saved-host']);
 assert.deepEqual(editorCalls,[['read','src/file.txt'],['save','src/file.txt','rev-1','new text']]);
 assert.equal(JSON.parse(await files.status()).branch,'main');await files.history(10,'main',5);
 assert.equal(JSON.parse(await files.diff('new.txt','staged','old.txt','commit-hash','parent-hash')).text,'diff text');
 await files.commitFiles('commit-hash','parent-hash');
 assert.deepEqual(JSON.parse(JSON.stringify(composition.fileCalls)),[
  ['list','src',20],['file','src/file.txt'],['status'],['history',10,'main',5],
  ['diff',{id:'staged:new.txt',path:'new.txt',previousPath:'old.txt',status:'',scope:'staged'},
   {hash:'commit-hash',parents:['parent-hash'],author:'',timestamp:0,refs:'',subject:''}],
  ['commitFiles',{hash:'commit-hash',parents:['parent-hash'],author:'',timestamp:0,refs:'',subject:''}]
 ]);
 assert.equal(files.hasFileEdits(),true);assert.equal(files.connectionState(false),filesHandle.connection.state);assert.equal(files.connectionState(true),filesHandle.editor.state);
 const listener=()=>{},stopRead=files.subscribe(false,listener),stopEdit=files.subscribe(true,listener);
 assert.deepEqual(subscriptions,[['connection',listener],['editor',listener]]);stopRead();stopEdit();assert.deepEqual(stops,['connection','editor']);
 files.cancelEdit();assert.deepEqual(editorCalls.at(-1),['cancel']);
 const settings=JSON.parse(await toolExecutor('get_settings',{},'source'));assert.equal(settings.zoomPercent,100);assert.equal(settings.terminal.fontId,'jetbrains-mono');
 assert.deepEqual(await toolExecutor('list_hosts',{},'source'),{name:'list_hosts',ready:true,hosts:['saved-host']});
 const current=ApplicationRuntime.workbench().snapshot();ApplicationRuntime.workbench().stage({...current,hosts:[]});assert.deepEqual(seeded,[['saved-host'],[]]);
 ApplicationRuntime.dispose();assert.equal(instructionsDisposed,1);assert.equal(composition.disposed,true);assert.throws(()=>ApplicationRuntime.workbench(),/未初始化/);
 ApplicationRuntime.configure({});await ApplicationRuntime.workbench().load();assert.equal(loads,2);assert.equal(initialized,2);assert.deepEqual(seeded,[['saved-host'],[],['saved-host']]);
});

test('ApplicationRuntime retries failed native or plugin initialization without publishing a partial composition',async()=>{
 for(const failure of ['local','plugin']) {
  let localConfigured=false,localAttempts=0,pluginAttempts=0,toolExecutor,seeded=[];
  const initial={...model.emptyWorkbench(),hosts:[{id:'saved-host',name:'Server'}]};
  class WorkbenchStore {async load(){return initial;}async save(){}}
  class ApplicationSettings {terminal(){return {fontId:'jetbrains-mono',fontSize:14};}previewTerminal(){}saveTerminal(){}}
  class ApplicationService {constructor(context){this.context=context;}execute(){return Promise.resolve(this.context.ready());}}
  const {ApplicationRuntime}=loadEts('entry/src/main/ets/app/ApplicationRuntime.ets',{
  '../core/storage/SettingsDrafts':{SettingsDrafts:memorySettingsDrafts()},
  '../core/forwarding/PortForwardRuntime':{PortForwardRuntime:{configure(){},manager:()=>({setHosts(){}}),foreground(){},dispose(){}}},
  './MembershipRuntime':{MembershipRuntime:{configure(){},assertAccess(){}}},
  './TaskSurfaceRuntime':{TaskSurfaceRuntime:{configure(){},foreground(){},dispose(){}}},
  './TaskPetRuntime':{TaskPetRuntime:{configure(){},foreground(){},dispose(){}}},
  '../core/ssh/SshRuntime':{SshRuntime:{configure(){},manager:()=>({setMembershipPolicy(){}})}},
  './AppAppearanceRuntime':{AppAppearanceRuntime:{preferences:()=>({}),save(){}}},
   '../core/workspace/WorkbenchModels':model,'../core/storage/WorkbenchStore':{WorkbenchStore},'../core/application/ApplicationWorkbench':workbench,'../core/application/ApplicationService':{ApplicationService},'../core/application/ApplicationSettings':{ApplicationSettings},
   '../core/agent/AgentRuntime':{AgentRuntime:{foreground(){},configure:()=>{},manager:()=>({setMembershipPolicy(){},subscribe(){},unsubscribe(){}})}},
   '../core/agent/local/LocalAgentRuntime':{LocalAgentRuntime:{configure:()=>{if(++localAttempts===1&&failure==='local')throw Error('initialization failed');localConfigured=true;},
    manager:()=>{assert.equal(localConfigured,true);return {setTools:fn=>{toolExecutor=fn;},setMembershipPolicy(){},setExecutionPolicy(){},setForeground(){},executionChanged(){},open(){},restoreTasks(){}};}}},
   '../core/instructions/MachineInstructionsRuntime':{MachineInstructionsRuntime:{configure:()=>{},dispose:()=>{}}},
   '../features/settings/service/FeedbackRuntime':{FeedbackRuntime:{configure(){},dispose(){}}},
  '../core/files/LocalFilesRuntime':{LocalFilesRuntime:{configure(){},dispose(){},store:()=>({execute:async()=>''})}},
  '../features/workspace/service/WorkspaceRuntime':{WorkspaceRuntime:{refreshHost(){}}},
  '../core/application/BackgroundExecution':{BackgroundExecution:class{constructor(){}allowed(){return true;}foreground(){}activity(){}dispose(){}}},
    '../core/application/DeviceBackgroundDriver':{DeviceBackgroundDriver:class{}},'../core/credentials/CredentialRuntime':{CredentialRuntime:{backgroundExecution(){}}},
  '../core/application/ApplicationJobService':{ApplicationJobService:class{observe(){}dispose(){}setActive(){}}},'../core/application/ApplicationJobStore':{DeviceApplicationJobStore:class{}},'../core/network/NetworkProxyRemote':{NetworkProxyRemote:class{dispose(){}}},
  '../core/application/SessionNamingCoordinator':{SessionNamingCoordinator:class{dispose(){}}},
   '../core/mcp/DeviceMcpRuntime':{DeviceMcpRuntime:{configure(){},setHosts(){},dispose(){}}},
   '../core/mcp/McpService':{McpService:{configure(){}}},
    '../core/application/PluginService':{PluginService:{initialize:()=>{if(++pluginAttempts===1&&failure==='plugin')throw Error('initialization failed');},setHosts:hosts=>{seeded=hosts.map(host=>host.id);}}},
    ...sharedComposition()
  });
  assert.throws(()=>ApplicationRuntime.configure({}),/initialization failed/);
  assert.throws(()=>ApplicationRuntime.workbench(),/未初始化/);assert.throws(()=>ApplicationRuntime.service(),/未初始化/);assert.equal(toolExecutor,undefined);
  ApplicationRuntime.configure({});await ApplicationRuntime.workbench().load();assert.deepEqual(seeded,['saved-host']);assert.equal(await toolExecutor('list_hosts',{},'source'),true);
 }
});
