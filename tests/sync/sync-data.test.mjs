import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import {test} from 'node:test';
import {randomUUID} from 'node:crypto';
import {loadEts,compileEts,runEts} from '../helpers/ets-loader.mjs';
import {readFileSync} from 'node:fs';
import {models as networkModels} from '../helpers/network-proxy-harness.mjs';
import {agentAccountModel} from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const credential=loadEts('entry/src/main/ets/core/credentials/Credential.ets');
const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':model});
const application=loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets',{'../workspace/WorkbenchModels':model});
const {ApplicationWorkbench}=application;
const projection=loadEts('entry/src/main/ets/core/sync/SyncProjection.ets',{'../agent/AgentAccount':agentAccountModel,'../workspace/WorkbenchModels':model});
const navigation=loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets',{'../../../core/workspace/WorkbenchModels':model});
const storeSource=readFileSync(new URL('../../entry/src/main/ets/core/storage/WorkbenchStore.ets',import.meta.url),'utf8');
const storeModule={exports:{}};
runEts(compileEts(storeSource+'\nexport {validState,persistedCopy};','sync-store-validator.ts'),{exports:storeModule.exports,require(name){
 if(name==='@kit.ArkData')return{};
 if(name==='../workspace/WorkbenchModels')return model;
 if(name==='../workspace/Onboarding')return loadEts('entry/src/main/ets/core/workspace/Onboarding.ets',{'./WorkbenchModels':model});
 if(name==='../workspace/TaskAttachment')return loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
 if(name==='../agent/AgentWorkspace')return loadEts('entry/src/main/ets/core/agent/AgentWorkspace.ets');
 if(name==='../agent/AgentState')return loadEts('entry/src/main/ets/core/agent/AgentState.ets');
 throw Error('unexpected validator dependency '+name);
}});
const host={id:'host-1',name:'Server',hostname:'example',port:22,username:'user',authentication:'password',credentialId:'credential-1'};
const project={id:'project-1',name:'Project',locations:[{id:'location-1',hostId:host.id,directory:'/code',label:''}],defaultLocationId:'location-1'};
async function harness(initial=model.emptyWorkbench()){
 const h={busy:false,localView:{busy:false,accountId:''},keys:[],enabled:new Set(),selections:[],saved:[],accounts:[]};
 h.vault={list:async()=>h.keys};
 const manager={view:()=>({connected:h.busy,busy:false}),isEnabled:id=>h.enabled.has(id),syncSelection:()=>({accountId:''}),
  rememberSyncSession:id=>h.enabled.add(id),applySyncSelection:async(...args)=>{h.selections.push(args);return true;}};
 const {DeviceSyncData}=loadEts('entry/src/main/ets/core/sync/DeviceSyncData.ets',{
  '../agent/AgentModelPreferences':{AgentModelPreferences:{get:()=>h.preference?structuredClone(h.preference):undefined,
   save:choice=>{h.preference=choice?structuredClone(choice):undefined;}}},
  '../application/ApplicationWorkbench':application,
  '@kit.ArkTS':{util:{generateRandomUUID:()=>randomUUID()}},'../agent/AgentAccountRuntime':{AgentAccountRuntime:{store:()=>({list:async()=>h.accounts})}},
  '../agent/local/LocalAgentRuntime':{LocalAgentRuntime:{manager:()=>({view:()=>h.localView})}},
  '../agent/AgentAccount':agentAccountModel,'../agent/AgentRuntime':{AgentRuntime:{manager:()=>manager}},
  '../network/NetworkProxyModels':networkModels,'../network/NetworkProxyRuntime':{NetworkProxyRuntime:{load:async()=>h.network??new networkModels.NetworkProxyConfig()}},
  '../credentials/CredentialRuntime':{CredentialRuntime:{vault:()=>h.vault}},'../credentials/Credential':credential,
  '../ssh/SshRuntime':{SshRuntime:{manager:()=>({state:()=>({phase:'idle'})})}},
  '../../features/workspace/service/WorkspaceRuntime':{WorkspaceRuntime:{hasFileEdits:()=>false}},
  '../ssh/HostProfile':loadEts('entry/src/main/ets/core/ssh/HostProfile.ets'),'../workspace/WorkbenchModels':model,
  '../workspace/WorkbenchManagement':management,'./SyncProjection':projection
 });
 h.state=new ApplicationWorkbench({load:async()=>structuredClone(initial),save:async state=>{assert.equal(storeModule.exports.validState(state),true,'synced state must pass the real device persistence validator');h.saved.push(JSON.parse(JSON.stringify(state)));}});
 await h.state.load();h.data=new DeviceSyncData(h.state,()=>h.syncAccess);return h;
}

test('importing remote chat entries preserves the local selection and drafts and never creates a model run',async()=>{
 const global=model.newGlobalTask();global.draft='local unsent text';const h=await harness({...model.emptyWorkbench(),tasks:[global],selectedTaskId:global.id});
 const task={id:'task-remote',scope:'project',hostId:host.id,projectId:project.id,locationId:'location-1',
  directory:'/private-worktree',projectDirectory:'/code',project:'Project',title:'Remote title',
  workspace:{mode:'worktree',sourceCwd:'/code',sourceRoot:'/code',root:'/private-worktree',branch:'agent/task',targetBranch:'main',
   baseCommit:'a'.repeat(40),autoMerge:false,state:'ready',message:''},
  titleSource:'auto',titleRevision:0,status:'idle',agent:'pi',draft:'',
  messages:[{id:'message-1',role:'user',text:'remote transcript is excluded',time:'10:00'}],reviewed:true};
 const source={...model.emptyWorkbench(),hosts:[host],projects:[project],tasks:[task]};
 assert.equal(storeModule.exports.validState(source),true);
 const items=projection.projectWorkbench(source).filter(i=>i.kind!=='order');
 for(const item of items)assert.equal(await h.data.apply(item),true);
 const state=h.state.snapshot();assert.equal(state.selectedTaskId,global.id);assert.equal(state.tasks.find(t=>t.id===global.id).draft,'local unsent text');
 const imported=state.tasks.find(t=>t.id===task.id);assert.equal(imported.title,'Remote title');assert.equal(imported.messages.length,0);
 assert.equal(imported.directory,'/code');assert.equal(imported.projectDirectory,undefined);assert.equal(imported.workspace,undefined);
 assert.equal(model.isTaskDraft(imported),false,'a remote history locator must remain visible before downloading messages');
 const restored=storeModule.exports.persistedCopy(state,true);
 assert.equal(model.isTaskDraft(restored.tasks.find(t=>t.id===task.id)),false,'restart must preserve the remote history identity');
 const rows=navigation.sidebarNavigationRows(restored.hosts,restored.projects,restored.tasks,{collapsedHostIds:[],collapsedProjectIds:[]});
 assert.ok(rows.some(row=>row.kind==='task'&&row.task.id===task.id),'the actual sidebar must expose the imported session');
 assert.equal(model.reusableProjectDraft(restored.tasks,project,project.locations[0]),undefined,
  'starting a new chat must not reuse an imported conversation as an unsent draft');
 const captured=await h.data.capture();assert.ok(captured.items.some(i=>i.key==='session/'+task.id),'imported empty reading windows must not become deletion markers');
 assert.equal(captured.items.find(i=>i.key==='session/'+task.id).payload,items.find(i=>i.kind==='session').payload,
  'import and restart must not manufacture another session revision');
 assert.equal(h.selections.length,0,'cloud session metadata must not replace remote model state');
});

test('incoming host changes are deferred while connected and cannot replace a newer local edit',async()=>{
 const task={id:'task-1',scope:'project',hostId:host.id,projectId:project.id,locationId:'location-1',directory:'/code',project:'Project',title:'Title',titleSource:'auto',titleRevision:0,reviewed:true,agent:'pi',draft:'',messages:[],status:'idle'};
 const h=await harness({...model.emptyWorkbench(),hosts:[host],projects:[project],tasks:[task]});
 const original=projection.syncItem('host',host.id,host.name,projection.projectHost(host));
 const incoming={...original,payload:projection.projectHost({...host,hostname:'updated.example'})};const receipt={...original,heads:['old']};
 h.busy=true;assert.equal(await h.data.apply(incoming,receipt),false);assert.equal(h.state.snapshot().hosts[0].hostname,'example');
 h.busy=false;assert.equal(await h.data.apply(incoming,receipt),true);assert.equal(h.state.snapshot().hosts[0].hostname,'updated.example');
 assert.equal(await h.data.apply(original,receipt),false,'old expected payload must not overwrite a new saved host');
});

test('synced ordering applies without changing the selected conversation or configuration records',async()=>{
 const second={...host,id:'host-2',name:'Second'};
 const h=await harness({...model.emptyWorkbench(),hosts:[host,second]});
 const old=projection.syncItem('order','workspace','',JSON.stringify({hosts:[host.id,second.id],projects:[]}));
 const next={...old,payload:JSON.stringify({hosts:[second.id,host.id],projects:[]})};
 assert.equal(await h.data.apply(next,{...old,heads:['base']}),true);
 assert.deepEqual(Array.from(h.state.snapshot().hosts,h=>h.id),[second.id,host.id]);
});

test('device-only connections, projects and chats survive persistence but stay out of cloud data and ordering', async () => {
 const hiShell={...host,id:'hishell',name:'HiShell',hostname:'127.0.0.1',port:8022,username:'ohos',authentication:'privateKey',
  localEnvironment:'hishell',credentialId:undefined};
 const linux={...host,id:'linux',name:'Fusion',hostname:'127.0.0.1',port:8023,localEnvironment:'linux',credentialId:'credential-device'};
 const ordinaryLoopback={...host,id:'ordinary-loopback',name:'Tunnel',hostname:'127.0.0.1',port:8023,credentialId:undefined};
 const localProject=model.bindProjectLocation(model.newProject('On-device project'),linux,'/device-src');
 const localTask=model.newProjectTask(localProject,localProject.locations[0],linux,'On-device chat');
 const state={...model.emptyWorkbench(),hosts:[host,hiShell,linux,ordinaryLoopback],projects:[project,localProject],tasks:[localTask],
  selectedTaskId:localTask.id};
 const restored=storeModule.exports.persistedCopy(state,true);
 assert.deepEqual(Array.from(restored.hosts,h=>h.localEnvironment),[undefined,'hishell','linux',undefined]);
 assert.equal(storeModule.exports.validState(restored),true);
 assert.equal(storeModule.exports.validState({...state,hosts:[host,{...hiShell,hostname:'device.lan'},linux,ordinaryLoopback]}),false);
 const h=await harness(restored);h.enabled.add(localTask.id);h.syncAccess=()=>{};
 h.network={...new networkModels.NetworkProxyConfig(),subscriptionUrl:'https://example.test/shared'};
 const protectedIds=[],readIds=[];
 const fullInfo={name:'Key',kind:'password',algorithm:'',fingerprint:'',publicKey:'',encryptedKey:false,createdAt:1};
 h.keys.push({...fullInfo,id:'credential-device',deviceOnly:true},{...fullInfo,id:'credential-1'});
 h.vault.protectForSync=async ids=>protectedIds.push(...ids);
 h.vault.readForSync=async id=>{readIds.push(id);return {kind:'password',secret:'fixture',passphrase:''};};
 h.vault.applySynced=async()=>assert.fail('the host record must never bind a device-only credential');
 const {items}=await h.data.capture();
 assert.deepEqual(Array.from(items,item=>item.key),[
  'host/host-1','host/ordinary-loopback','project/project-1','order/workspace','credential/credential-1',
  'network/local','network/host-1','network/ordinary-loopback'
 ]);
 assert.deepEqual(protectedIds,['credential-1']);assert.deepEqual(readIds,['credential-1']);
 const original=items.find(i=>i.kind==='order');
 assert.deepEqual(JSON.parse(original.payload),{hosts:[host.id,ordinaryLoopback.id],projects:[project.id]});
 for (const [kind,id] of [['host',linux.id],['project',localProject.id],['session',localTask.id],['network',linux.id]]) {
  const deletion={...projection.syncItem(kind,id,'',''),deleted:true};
  assert.equal(await h.data.apply(deletion),false);
 }
 for (const item of [
  projection.syncItem('host','inbound','Incompatible',projection.projectHost({...host,id:'inbound',credentialId:'credential-device'})),
  projection.syncItem('project','foreign-project','',JSON.stringify({...localProject,id:'foreign-project'})),
  projection.syncItem('session','foreign-session','',JSON.stringify({...localTask,id:'foreign-session'}))
 ]) assert.equal(await h.data.apply(item),false);
 const incoming={...original,payload:JSON.stringify({hosts:[linux.id,ordinaryLoopback.id,host.id],projects:[localProject.id,project.id]})};
 assert.equal(await h.data.apply(incoming,{...original,heads:['base']}),true);
 assert.deepEqual(Array.from(h.state.snapshot().hosts,h=>h.id),[ordinaryLoopback.id,hiShell.id,linux.id,host.id]);
 assert.equal(h.state.snapshot().selectedTaskId,localTask.id);
 const sidebar=navigation.sidebarNavigationRows(restored.hosts,restored.projects,restored.tasks,
  {collapsedHostIds:[],collapsedProjectIds:[],remoteCollapsed:true});
 assert.ok(sidebar.some(row=>row.kind==='local-environments'));
 assert.ok(sidebar.some(row=>row.kind==='host'&&row.group.host.id===hiShell.id));
 assert.ok(sidebar.some(row=>row.kind==='host'&&row.group.host.id===linux.id));
 assert.ok(!sidebar.some(row=>row.kind==='host'&&row.group.host.id===ordinaryLoopback.id));
});

test('a device with only local development environments contributes no cloud ordering', () => {
 const local={...host,id:'local-engine',hostname:'127.0.0.1',localEnvironment:'linux'};
 const localProject=model.bindProjectLocation(model.newProject('Device project'),local,'/device');
 assert.equal(projection.projectWorkbench({...model.emptyWorkbench(),hosts:[local],projects:[localProject]}).length,0);
});

test('removing the selected remote entry waits for the user to leave it and preserves the local global draft',async()=>{
 const global=model.newGlobalTask();global.draft='keep this draft';
 const task={id:'task-1',scope:'project',hostId:host.id,projectId:project.id,locationId:'location-1',directory:'/code',project:'Project',
  title:'Title',titleSource:'auto',titleRevision:0,reviewed:true,agent:'pi',draft:'',messages:[],status:'idle'};
 const h=await harness({...model.emptyWorkbench(),hosts:[host],projects:[project],tasks:[global,task],selectedTaskId:task.id});h.enabled.add(task.id);
 const original=(await h.data.capture()).items.find(i=>i.key==='session/'+task.id),receipt={...original,heads:['base']};
 const deletion={...original,payload:'',deleted:true};assert.equal(await h.data.apply(deletion,receipt),false);
 const before=h.state.snapshot(),next=h.state.snapshot();next.selectedTaskId=global.id;await h.state.commit(before,next);
 assert.equal(await h.data.apply(deletion,receipt),true);assert.equal(h.state.snapshot().selectedTaskId,global.id);
 assert.equal(h.state.snapshot().tasks[0].draft,'keep this draft');
});

test('retiring a host updates its project binding atomically so the persisted graph remains valid',async()=>{
 const h=await harness({...model.emptyWorkbench(),hosts:[host],projects:[project]});
 const original=projection.syncItem('host',host.id,host.name,projection.projectHost(host));
 const retired={...original,payload:projection.projectHost({...host,removed:true,credentialId:undefined})};
 assert.equal(await h.data.apply(retired,{...original,heads:['base']}),true);
 assert.equal(h.state.snapshot().projects[0].locations[0].retired,true);assert.equal(h.state.snapshot().projects[0].defaultLocationId,'');
});

test('incoming model configuration cannot change credentials underneath a running global chat',async()=>{
 const global=model.newGlobalTask(),h=await harness({...model.emptyWorkbench(),tasks:[global],selectedTaskId:global.id});
 const account={id:'model-1',provider:'deepseek',baseUrl:'https://example.test/v1',credentialId:'key-1',createdAt:1,updatedAt:1,validatedAt:0,validation:'unverified'};
 h.accounts.push(account);h.localView={accountId:account.id,busy:true};
 const original=projection.syncItem('model','deepseek','DeepSeek',projection.projectModel(account));
 const next={...original,payload:projection.projectModel({...account,credentialId:'key-2'})};
 assert.equal(await h.data.apply(next,{...original,heads:['base']}),false);assert.equal(h.accounts[0].credentialId,'key-1');
});

test('partial cloud delivery cannot replace a working SSH credential with a missing key',async()=>{
 const h=await harness({...model.emptyWorkbench(),hosts:[host]});h.keys.push({id:host.credentialId,kind:'password'});
 const original=projection.syncItem('host',host.id,host.name,projection.projectHost(host));
 const next={...original,payload:projection.projectHost({...host,credentialId:'credential-new'})};
 assert.equal(await h.data.apply(next,{...original,heads:['base']}),false);assert.equal(h.data.waitingForCredentials,true);
 assert.equal(h.state.snapshot().hosts[0].credentialId,host.credentialId);
 h.keys.push({id:'credential-new',kind:'password'});assert.equal(await h.data.apply(next,{...original,heads:['base']}),true);
 assert.equal(h.state.snapshot().hosts[0].credentialId,'credential-new');
});

test('a new device imports structural records and their ordering without manufacturing a local conflict',async()=>{
 const h=await harness();
 const second={...host,id:'host-2',name:'Second'};
 const source={...model.emptyWorkbench(),hosts:[second,host],projects:[project]};
 const rows=projection.projectWorkbench(source).sort((a,b)=>a.key.localeCompare(b.key)).map(item=>({...item,
  format:1,id:randomUUID(),parents:[],device:'phone:source',modifiedAt:1}));
 let receipts=[];
 const repository={revisions:async()=>rows,receipts:async()=>receipts,synchronize:async()=>{},
  commit:async(additions,next)=>{rows.push(...additions);receipts=next;}};
 const models=loadEts('entry/src/main/ets/core/sync/SyncModels.ets');
 const {SyncEngine}=loadEts('entry/src/main/ets/core/sync/SyncEngine.ets',{'./SyncModels':models});
 const engine=new SyncEngine(repository,h.data,'pc:receiver',()=>randomUUID());
 assert.equal((await engine.synchronize()).length,0);assert.equal(engine.pending,0);
 assert.deepEqual(Array.from(h.state.snapshot().hosts,item=>item.id),[second.id,host.id]);
 assert.equal(await engine.stage(),false,'imports must not create a competing local order revision');
 assert.equal(rows.filter(row=>row.kind==='order').length,1);
});

test('tracking order changes caused by imports still preserves a concurrent user reorder',async()=>{
 const second={...host,id:'host-2',name:'Second'},third={...host,id:'host-3',name:'Third'};
 const h=await harness({...model.emptyWorkbench(),hosts:[host,second]});
 const original=projection.projectWorkbench(h.state.snapshot()).find(item=>item.kind==='order');
 const receipt={...original,heads:['base']};h.data.beginMerge([receipt]);
 assert.equal(await h.data.apply(projection.syncItem('host',third.id,third.name,projection.projectHost(third))),true);
 const before=h.state.snapshot(),next=h.state.snapshot();next.hosts=[second.id,host.id,third.id].map(id=>next.hosts.find(item=>item.id===id));
 await h.state.commit(before,next);
 const incoming={...original,payload:JSON.stringify({hosts:[third.id,host.id,second.id],projects:[]})};
 assert.equal(await h.data.apply(incoming,receipt),false);
 assert.deepEqual(Array.from(h.state.snapshot().hosts,item=>item.id),[second.id,host.id,third.id]);
});


test('authorized sensitive capture and import use the real vault while credential management stays locked',async()=>{
 const h=await harness(),{CredentialVault}=loadEts('entry/src/main/ets/core/credentials/CredentialVault.ets',{'./Credential':credential});
 let records=[],authentications=0,decryptions=0;
 const cipher={seal:async(_id,text)=>({nonce:'fixture',ciphertext:Buffer.from(text).toString('base64')}),
  open:async record=>{decryptions++;return Buffer.from(record.ciphertext,'base64').toString();}};
 h.vault=new CredentialVault({read:async()=>structuredClone(records),write:async rows=>{records=structuredClone(rows);}},
  cipher,{authenticate:async()=>{authentications++;}});
 const info={id:'credential-sync',name:'Fixture key',kind:'apiKey',algorithm:'',publicKey:'',fingerprint:'',encryptedKey:false,createdAt:1};
 const secret={kind:'apiKey',secret:'fixture-sync-key',passphrase:''};
 await h.vault.save(info,secret);h.vault.lock();await h.vault.authorizeSync();
 h.syncAccess=()=>{};
 h.network={...new networkModels.NetworkProxyConfig(),enabled:true,selectedNode:'local-node',subscriptionUrl:'https://example.test/sub'};
 const captured=await h.data.capture();assert.ok(captured.complete.includes('credential'));assert.ok(captured.complete.includes('network'));
 assert.equal(JSON.parse(captured.items.find(i=>i.kind==='credential').payload).secret.secret,secret.secret);
 const network=JSON.parse(captured.items.find(i=>i.kind==='network').payload);
 assert.equal(network.subscriptionUrl,h.network.subscriptionUrl);assert.equal('enabled' in network,false);assert.equal('selectedNode' in network,false);
 const other={...info,id:'credential-other'};
 assert.equal(await h.data.apply(projection.syncItem('credential',other.id,other.name,JSON.stringify({info:other,secret}))),true);
 assert.equal((await h.vault.readForSync(other.id,'apiKey',h.syncAccess)).secret,secret.secret);
 assert.equal(h.vault.isUnlocked(),false);assert.equal(authentications,2);await assert.rejects(h.vault.read(other.id,'apiKey',false),{message:zh('settings_core_credential_store_is_locked_unlock_to_continue_17')});
 h.syncAccess=undefined;const count=decryptions,withoutSecrets=await h.data.capture();
 assert.equal(withoutSecrets.complete.includes('credential'),false);assert.equal(withoutSecrets.complete.includes('network'),false);
 assert.equal(decryptions,count);assert.equal(await h.data.apply(projection.syncItem('credential',other.id,other.name,'',true)),false);
 assert.equal(records.length,2);
});

test('public default preferences sync while a remote conversation is connected, without changing session or OAuth ownership',async()=>{
 const h=await harness();h.busy=true;
 const choice={provider:'openai-codex',modelId:'gpt-5.4',baseUrl:'https://chatgpt.com/backend-api',
  thinkingLevel:'high',fastMode:true,accountSubject:'a'.repeat(64)};
 const item=projection.syncItem('preference','model','',JSON.stringify(choice));
 assert.equal(await h.data.apply(item),true);assert.deepEqual(h.preference,choice);
 const capture=await h.data.capture();assert.equal(capture.items.find(i=>i.key==='preference/model').payload,item.payload);
 assert.equal(h.accounts.length,0,'importing a preference must not create a login');assert.equal(h.selections.length,0);
 h.preference={...choice,thinkingLevel:'low'};
 assert.equal(await h.data.apply({...item,payload:JSON.stringify({...choice,thinkingLevel:'off'})},{...item,heads:['base']}),false);
 assert.equal(h.preference.thinkingLevel,'low');
 const bad=projection.syncItem('preference','model','',JSON.stringify({...choice,refresh:'private-refresh'}));
 const current={...item,payload:JSON.stringify(h.preference),heads:['current']};
 await assert.rejects(h.data.apply(bad,current),/SYNC_INVALID/);assert.equal(h.preference.refresh,undefined);
});
