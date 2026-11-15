import assert from 'node:assert/strict';
import {test} from 'node:test';
import {loadEts} from '../helpers/ets-loader.mjs';
import {agentAccountModel} from '../helpers/agent-account-model.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const projection=loadEts('entry/src/main/ets/core/sync/SyncProjection.ets',{
 '../agent/AgentAccount':agentAccountModel,'../workspace/WorkbenchModels':model
});
const presentation=loadEts('entry/src/main/ets/features/settings/model/SyncPresentation.ets');

test('cloud projection omits global chats, local drafts, transcripts, terminal state and runtime directories',()=>{
 const state={...model.emptyWorkbench(),hosts:[{id:'h',name:'server',hostname:'example',port:22,username:'u',authentication:'password',credentialId:'key'}],
 projects:[{id:'p',name:'project',locations:[{id:'l',hostId:'h',directory:'/source',label:''}],defaultLocationId:'l'}],
 tasks:[{id:'s',scope:'project',hostId:'h',projectId:'p',locationId:'l',projectDirectory:'/source',directory:'/private-worktree',title:'Title',
 messages:[{text:'DO_NOT_SYNC_TRANSCRIPT'}],draft:'DO_NOT_SYNC_DRAFT',attachments:[{path:'DO_NOT_SYNC_ATTACHMENT'}],
 workspace:{root:'DO_NOT_SYNC_WORKTREE'},status:'running'},
 {id:'g',scope:'global',title:'DO_NOT_SYNC_GLOBAL',messages:[],draft:''}],
 workspaces:[{tabs:[{command:'DO_NOT_SYNC_TERMINAL'}]}]};
 const items=projection.projectWorkbench(state),serialized=JSON.stringify(items);
 assert.ok(!serialized.includes('DO_NOT_SYNC'));assert.ok(!serialized.includes('private-worktree'));
 const session=JSON.parse(items.find(v=>v.kind==='session').payload);assert.equal(session.directory,'/source');assert.equal(session.id,'s');
 assert.ok(!('projectDirectory' in session));
 assert.ok(!('workspace' in session));assert.ok(!('status' in session));assert.equal(items.some(v=>v.key==='session/g'),false);
});

test('network projection includes secrets and mode but excludes downloaded caches, activation and current line',()=>{
 const withUrl=JSON.parse(projection.projectNetwork({enabled:true,selectedNode:'LOCAL_LINE',subscriptionUrl:'https://example/s?token=SECRET',
 subscriptionContent:'DO_NOT_SYNC_DOWNLOADED_CACHE',mode:'rule',revision:99}));
 assert.deepEqual(withUrl,{subscriptionUrl:'https://example/s?token=SECRET',subscriptionContent:'',mode:'rule'});
 const offline=JSON.parse(projection.projectNetwork({enabled:false,selectedNode:'LOCAL_LINE',subscriptionUrl:'',subscriptionContent:'proxies: [SECRET]',mode:'global'}));
 assert.equal(offline.subscriptionContent,'proxies: [SECRET]');assert.ok(!('enabled' in offline));assert.ok(!('selectedNode' in offline));
});

test('conflict presentation never exposes serialized keys, private keys or subscription tokens',()=>{
 const views=presentation.syncConflictViews([{key:'credential/key',kind:'credential',label:'Saved API key',versions:[
 {id:'v',device:'phone:generated-id',modifiedAt:1,deleted:false,payload:'DO_NOT_SHOW_KEY',parents:[],format:1,key:'credential/key',kind:'credential',label:'Saved API key'}]}]);
 assert.ok(!JSON.stringify(views).includes('DO_NOT_SHOW_KEY'));assert.ok(!('payload' in views[0].versions[0]));
 assert.equal(views[0].versions[0].id,'v');
});

test('two devices creating their first project at the same instant get different sync identities',()=>{
 class FixedDate extends Date{static now(){return 1000;}}
 const a=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets',{}, {Date:FixedDate});
 const b=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets',{}, {Date:FixedDate});
 assert.notEqual(a.newProject('A').id,b.newProject('B').id);
});
