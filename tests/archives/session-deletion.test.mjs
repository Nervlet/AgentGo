import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':model});
const fresh=()=>loadEts('entry/src/main/ets/core/workspace/SessionDeletion.ets',{'./WorkbenchModels':model,'./WorkbenchManagement':management});
const deletion=fresh();
function setup(global=false){
 const host={id:'h',hostname:'original.local',port:22,username:'me'};
 const project=model.bindProjectLocation(model.newProject('App'),host,'/code');
 const task=global?model.newGlobalTask():model.newProjectTask(project,project.locations[0],host,'Work');task.archived=true;
 let state={...model.emptyWorkbench(),hosts:[host],projects:[project],tasks:[task]};const calls=[];
 const effects={snapshot:()=>state,commit:async(b,n)=>{calls.push(n.tasks.length?'progress:'+n.tasks[0].deletion?.stage:'commit');state=n;},
  eraseRemote:async()=>{calls.push('remote');},eraseLocal:async()=>{calls.push('local');},release:()=>calls.push('release')};
 return {task,effects,calls,get:()=>state};
}
test('durable intent and acknowledgement precede local cleanup; global deletion stays local',async()=>{
 for(const global of [false,true]){const f=setup(global);await deletion.deleteSessionEverywhere(f.task.id,f.effects);
 assert.deepEqual(f.calls,global?['progress:local_pending','local','commit','release']:['progress:remote_pending','remote','progress:local_pending','local','commit','release']);
 assert.equal(f.get().tasks.length,0);assert.equal(f.get().projects.length,global?1:0);}
});
test('failure to save intent performs no destructive effects',async()=>{
 const f=setup();f.effects.commit=async()=>{throw Error('disk');};await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/disk/);
 assert.deepEqual(f.calls,[]);assert.equal(f.get().tasks[0].deletion,undefined);
});
test('lost reply retains durable intent after a process restart and retries the same remote ID',async()=>{
 const f=setup();const ids=[];f.effects.eraseRemote=async(task)=>{ids.push(task.id);throw Error('lost reply');};
 await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/lost reply/);
 assert.equal(f.get().tasks[0].deletion.stage,'remote_pending');assert.equal(deletion.sessionDeletionPending(f.task.id,f.get().tasks[0]),true);
 assert.throws(()=>management.setTaskArchived(f.get(),f.task.id,false),/继续清理/);
 f.effects.eraseRemote=async(task)=>ids.push(task.id);await fresh().deleteSessionEverywhere(f.task.id,f.effects);
 assert.deepEqual(ids,[f.task.id,f.task.id]);assert.equal(f.get().tasks.length,0);
});
test('local cleanup and final save failures keep continuation; acknowledged deletion never recontacts remote',async()=>{
 for(const failed of ['local','final-save']){const f=setup();const save=f.effects.commit;
 if(failed==='local')f.effects.eraseLocal=async()=>{throw Error('local failure');};
 else f.effects.commit=async(b,n)=>{if(!n.tasks.length)throw Error('disk');await save(b,n);};
 await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects));assert.equal(f.get().tasks[0].deletion.stage,'local_pending');
 f.effects.eraseLocal=async()=>f.calls.push('local-retry');f.effects.commit=save;await fresh().deleteSessionEverywhere(f.task.id,f.effects);
 assert.equal(f.calls.filter(x=>x==='remote').length,1);assert.equal(f.get().tasks.length,0);}
});
test('failed acknowledgement save repeats only an idempotent remote request and preserves local data',async()=>{
 const f=setup();const save=f.effects.commit;f.effects.commit=async(b,n)=>{if(n.tasks[0]?.deletion?.stage==='local_pending')throw Error('disk');await save(b,n);};
 await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/disk/);assert.equal(f.get().tasks[0].deletion.stage,'remote_pending');
 assert.equal(f.calls.includes('local'),false);f.effects.commit=save;await deletion.deleteSessionEverywhere(f.task.id,f.effects);
 assert.equal(f.calls.filter(x=>x==='remote').length,2);
});
test('a definite RUN_ACTIVE rejection leaves the archive recoverable to stop the run',async()=>{
 const f=setup();f.effects.eraseRemote=async()=>{throw Object.assign(Error('worker active'),{code:'RUN_ACTIVE'});};
 await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/worker active/);assert.equal(f.get().tasks[0].deletion,undefined);
 assert.equal(management.setTaskArchived(f.get(),f.task.id,false).tasks[0].archived,false);
});
test('removed or absent connections clean only phone data and preserve unrelated sessions',async()=>{
 for(const removed of [true,false]){const f=setup();if(removed)f.get().hosts[0].removed=true;else f.get().hosts=[];
 const other={...f.task,id:'other',hostId:'another-host',projectId:'other-project'};f.get().tasks.push(other);
 await deletion.deleteSessionEverywhere(f.task.id,f.effects);assert.equal(f.calls.includes('remote'),false);assert.deepEqual(f.get().tasks,[other]);}
});
test('unarchived records, preflight failures, and concurrent deletions cannot reach destructive effects',async()=>{
 const f=setup();f.task.archived=false;await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/先归档/);assert.deepEqual(f.calls,[]);
 f.task.archived=true;f.effects.assertIdle=()=>{throw Error('pending send');};await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/pending send/);assert.deepEqual(f.calls,[]);
 f.effects.assertIdle=()=>{};let finish;f.effects.eraseRemote=()=>new Promise(r=>finish=r);const first=deletion.deleteSessionEverywhere(f.task.id,f.effects);
 await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects),/正在删除/);await new Promise(r=>setImmediate(r));finish();await first;
});
test('continuation refuses a replacement SSH address',async()=>{
 const f=setup();f.effects.eraseRemote=async()=>{throw Error('lost reply');};await assert.rejects(deletion.deleteSessionEverywhere(f.task.id,f.effects));
 f.get().hosts[0].hostname='replacement.local';f.calls.length=0;await assert.rejects(fresh().deleteSessionEverywhere(f.task.id,f.effects),/原 SSH 地址/);assert.deepEqual(f.calls,[]);
});
test('batch deletion retains each failure, preserves ordinary sessions and drafts, and retries only remaining records',async()=>{
 const f=setup(true);const failed={...f.task,id:'failed',title:'Failed'},last={...f.task,id:'last'},ordinary={...f.task,id:'ordinary',archived:false},draft={...f.task,id:'draft',archived:false,draft:'keep'};
 f.get().tasks.push(failed,last,ordinary,draft);const ids=[f.task.id,failed.id,last.id];const tried=[];
 f.effects.eraseLocal=async(task)=>{tried.push(task.id);if(task.id===failed.id)throw Error('disk');};
 await assert.rejects(deletion.deleteArchivedSessions(ids,f.effects),/已删除 2 个，1 个未完成.*\n.*Failed.*disk/);
 assert.deepEqual(f.get().tasks.map(x=>x.id),['failed','ordinary','draft']);assert.equal(f.get().tasks[0].deletion.stage,'local_pending');
 f.effects.eraseLocal=async(task)=>tried.push(task.id);await fresh().deleteArchivedSessions(ids,f.effects);
 assert.deepEqual(tried,[...ids,'failed']);assert.deepEqual(f.get().tasks,[ordinary,draft]);
});
