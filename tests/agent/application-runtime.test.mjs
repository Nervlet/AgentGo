import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const workbench=loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets',{'../workspace/WorkbenchModels':model});

test('ApplicationRuntime initializes plugin targets from persistence without any mounted page',async()=>{
 const initial={...model.emptyWorkbench(),hosts:[{id:'saved-host',name:'Saved server',hostname:'server',port:22,username:'user',authentication:'password'}]};
 let loads=0,initialized=0,instructionsConfigured=0,instructionsDisposed=0,toolExecutor,localConfigured=false,remoteConfigured=false;const seeded=[];
 class WorkbenchStore {async load(){loads++;return initial;}async save(){}}
 class ApplicationService {constructor(context){this.context=context;}async execute(name){return {name,ready:this.context.ready(),hosts:this.context.snapshot().hosts.map(host=>host.id)};}}
 class ApplicationSettings {terminal(){return {fontId:'default',fontSize:14};}saveTerminal(){}}
 const {ApplicationRuntime}=loadEts('entry/src/main/ets/app/ApplicationRuntime.ets',{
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
  '../features/workspace/service/LocalWorkspaceRuntime':{LocalWorkspaceRuntime:{configure(){},dispose(){},store:()=>({execute:async()=>''})}},
  '../features/workspace/service/RemoteWorkspaceRuntime':{RemoteWorkspaceRuntime:{refreshHost(){}}},
  '../core/application/BackgroundExecution':{BackgroundExecution:class{constructor(){}allowed(){return true;}foreground(){}activity(){}dispose(){}}},
    '../core/application/DeviceBackgroundDriver':{DeviceBackgroundDriver:class{}},'../core/credentials/CredentialRuntime':{CredentialRuntime:{backgroundExecution(){}}},
  '../core/application/ApplicationJobService':{ApplicationJobService:class{observe(){}dispose(){}setActive(){}}},'../core/application/ApplicationJobStore':{DeviceApplicationJobStore:class{}},'../core/network/NetworkProxyRemote':{NetworkProxyRemote:class{dispose(){}}},
  '../core/application/SessionNamingCoordinator':{SessionNamingCoordinator:class{dispose(){}}},
   '../core/mcp/McpService':{McpService:{configure(){}}},
    '../core/application/PluginService':{PluginService:{initialize:()=>{initialized++;},setHosts:hosts=>seeded.push(hosts.map(host=>host.id))}}
 });
 ApplicationRuntime.configure({});ApplicationRuntime.configure({});assert.equal(localConfigured,true);assert.equal(remoteConfigured,true);assert.equal(initialized,1);assert.equal(instructionsConfigured,1);
 await ApplicationRuntime.workbench().load();assert.equal(loads,1);assert.deepEqual(seeded,[['saved-host']]);
 assert.deepEqual(await toolExecutor('list_hosts',{},'source'),{name:'list_hosts',ready:true,hosts:['saved-host']});
 const current=ApplicationRuntime.workbench().snapshot();ApplicationRuntime.workbench().stage({...current,hosts:[]});assert.deepEqual(seeded,[['saved-host'],[]]);
 ApplicationRuntime.dispose();assert.equal(instructionsDisposed,1);assert.throws(()=>ApplicationRuntime.workbench(),/未初始化/);
 ApplicationRuntime.configure({});await ApplicationRuntime.workbench().load();assert.equal(loads,2);assert.equal(initialized,2);assert.deepEqual(seeded,[['saved-host'],[],['saved-host']]);
});

test('ApplicationRuntime retries failed native or plugin initialization without publishing a partial composition',async()=>{
 for(const failure of ['local','plugin']) {
  let localConfigured=false,localAttempts=0,pluginAttempts=0,toolExecutor,seeded=[];
  const initial={...model.emptyWorkbench(),hosts:[{id:'saved-host',name:'Server'}]};
  class WorkbenchStore {async load(){return initial;}async save(){}}
  class ApplicationSettings {terminal(){return {fontId:'default',fontSize:14};}saveTerminal(){}}
  class ApplicationService {constructor(context){this.context=context;}execute(){return Promise.resolve(this.context.ready());}}
  const {ApplicationRuntime}=loadEts('entry/src/main/ets/app/ApplicationRuntime.ets',{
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
  '../features/workspace/service/LocalWorkspaceRuntime':{LocalWorkspaceRuntime:{configure(){},dispose(){},store:()=>({execute:async()=>''})}},
  '../features/workspace/service/RemoteWorkspaceRuntime':{RemoteWorkspaceRuntime:{refreshHost(){}}},
  '../core/application/BackgroundExecution':{BackgroundExecution:class{constructor(){}allowed(){return true;}foreground(){}activity(){}dispose(){}}},
    '../core/application/DeviceBackgroundDriver':{DeviceBackgroundDriver:class{}},'../core/credentials/CredentialRuntime':{CredentialRuntime:{backgroundExecution(){}}},
  '../core/application/ApplicationJobService':{ApplicationJobService:class{observe(){}dispose(){}setActive(){}}},'../core/application/ApplicationJobStore':{DeviceApplicationJobStore:class{}},'../core/network/NetworkProxyRemote':{NetworkProxyRemote:class{dispose(){}}},
  '../core/application/SessionNamingCoordinator':{SessionNamingCoordinator:class{dispose(){}}},
   '../core/mcp/McpService':{McpService:{configure(){}}},
    '../core/application/PluginService':{PluginService:{initialize:()=>{if(++pluginAttempts===1&&failure==='plugin')throw Error('initialization failed');},setHosts:hosts=>{seeded=hosts.map(host=>host.id);}}}
  });
  assert.throws(()=>ApplicationRuntime.configure({}),/initialization failed/);
  assert.throws(()=>ApplicationRuntime.workbench(),/未初始化/);assert.throws(()=>ApplicationRuntime.service(),/未初始化/);assert.equal(toolExecutor,undefined);
  ApplicationRuntime.configure({});await ApplicationRuntime.workbench().load();assert.deepEqual(seeded,['saved-host']);assert.equal(await toolExecutor('list_hosts',{},'source'),true);
 }
});
