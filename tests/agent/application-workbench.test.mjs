import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const { ApplicationWorkbench, mergeWorkbench } = loadEts('entry/src/main/ets/core/application/ApplicationWorkbench.ets', {'../workspace/WorkbenchModels':model});
const plain = value => JSON.parse(JSON.stringify(value));
const tick = () => new Promise(resolve => setImmediate(resolve));
const deferred = () => { let resolve, reject; const promise=new Promise((yes,no)=>{resolve=yes;reject=no;}); return {promise,resolve,reject}; };
function state() { const task=model.newGlobalTask();task.title='Original';return {...model.emptyWorkbench(),tasks:[task],selectedTaskId:task.id}; }
function editTask(value, id, changes) { return {...value,tasks:value.tasks.map(task=>task.id===id?{...task,...changes}:task)}; }
function harness(initial=state()) {
  const writes=[];let active=0,maxActive=0;
  const workbench=new ApplicationWorkbench({load:async()=>plain(initial),save:value=>{
    const gate=deferred();active++;maxActive=Math.max(active,maxActive);writes.push({state:plain(value),gate});
    return gate.promise.finally(()=>{active--;});
  }});
  return {workbench,writes,maxActive:()=>maxActive};
}

test('application state loads once without a page and retries initialization after failure',async()=>{
 const loading=deferred();let count=0;const app=new ApplicationWorkbench({load:()=>{count++;return loading.promise;},save:async()=>{}});
 assert.equal(app.isReady(),false);assert.throws(()=>app.stage(state()),/尚未就绪/);
 const first=app.load(),second=app.load();assert.equal(count,1);loading.resolve(state());await Promise.all([first,second]);assert.equal(app.isReady(),true);
 await app.load();assert.equal(count,1);
 let attempts=0;const retry=new ApplicationWorkbench({load:async()=>{if(++attempts===1)throw Error('load failed');return state();},save:async()=>{}});
 await assert.rejects(retry.load(),/load failed/);assert.equal(retry.isReady(),false);await retry.load();assert.equal(retry.isReady(),true);
});

test('UI saves and Agent commits share one durable queue and preserve the latest user draft',async()=>{
 const h=harness();await h.workbench.load();const base=h.workbench.snapshot(),id=base.tasks[0].id;
 const first=h.workbench.commit(base,editTask(base,id,{title:'Agent rename'}));await tick();assert.equal(h.writes.length,1);
 const ui=h.workbench.save(editTask(h.workbench.snapshot(),id,{draft:'new user draft'}));
 const secondBase=h.workbench.snapshot();const second=h.workbench.commit(secondBase,editTask(secondBase,id,{title:'Next rename'}));
 await tick();assert.equal(h.writes.length,1);assert.equal(h.maxActive(),1);
 h.writes[0].gate.resolve();await first;await tick();assert.equal(h.writes.length,2);assert.equal(h.writes[1].state.tasks[0].draft,'new user draft');
 h.writes[1].gate.resolve();await ui;await tick();assert.equal(h.writes.length,3);assert.equal(h.writes[2].state.tasks[0].title,'Next rename');assert.equal(h.writes[2].state.tasks[0].draft,'new user draft');
 h.writes[2].gate.resolve();await second;assert.equal(h.maxActive(),1);
});

test('stale same-field commands conflict while a different task or field can still merge',async()=>{
 const initial=state();const other=model.newGlobalTask();other.title='Other';initial.tasks.push(other);let writes=0;
 const app=new ApplicationWorkbench({load:async()=>initial,save:async()=>{writes++;}});await app.load();const base=app.snapshot();const id=base.tasks[0].id;
 await app.commit(base,editTask(base,id,{title:'First rename'}));
 await assert.rejects(app.commit(base,editTask(base,id,{title:'Stale rename'})),/其他操作更新/);assert.equal(writes,1);
 await app.commit(base,editTask(base,other.id,{title:'Other rename'}));assert.equal(writes,2);
 assert.equal(app.snapshot().tasks.find(task=>task.id===id).title,'First rename');assert.equal(app.snapshot().tasks.find(task=>task.id===other.id).title,'Other rename');
 const removedBase=app.snapshot();app.stage({...removedBase,tasks:removedBase.tasks.filter(task=>task.id!==id)});
 await assert.rejects(app.commit(removedBase,editTask(removedBase,id,{title:'Deleted target'})),/已被移除/);assert.equal(writes,2);
});

test('Agent rename merges over newer composer, stream, attachments and navigation state',()=>{
 const base=state(),id=base.tasks[0].id;const next=editTask(base,id,{title:'Renamed by Agent'});
 const other=model.newGlobalTask();
 const current={...editTask(base,id,{draft:'typing now',messages:[{id:'stream',role:'assistant',text:'partial answer'}],attachments:[{id:'new-file'}]}),selectedTaskId:other.id};
 current.tasks=[...current.tasks,other];
 const merged=mergeWorkbench(base,next,current);
 assert.equal(merged.tasks[0].title,'Renamed by Agent');assert.equal(merged.tasks[0].draft,'typing now');assert.equal(merged.tasks[0].messages[0].text,'partial answer');
 assert.deepEqual(plain(merged.tasks[0].attachments),[{id:'new-file'}]);assert.equal(merged.selectedTaskId,other.id);assert.equal(merged.tasks.length,2);
});

test('failed Agent persistence rolls back only its own field and retains later stream and UI changes',async()=>{
 for(const userRenames of [false,true]) {
  const h=harness();await h.workbench.load();const base=h.workbench.snapshot(),id=base.tasks[0].id;
  const pending=h.workbench.commit(base,editTask(base,id,{title:'Agent rename'}));const rejected=assert.rejects(pending,/disk failed/);await tick();
  h.workbench.stage(editTask(h.workbench.snapshot(),id,{draft:'fresh draft',messages:[{id:'answer',role:'assistant',text:'new tokens'}],...(userRenames?{title:'User rename'}:{})}));
  h.writes[0].gate.reject(Error('disk failed'));await rejected;
  const after=h.workbench.snapshot().tasks[0];assert.equal(after.title,userRenames?'User rename':'Original');assert.equal(after.draft,'fresh draft');assert.equal(after.messages[0].text,'new tokens');
  // Rejection must not poison the shared queue.
  const saved=h.workbench.save(h.workbench.snapshot());await tick();h.writes[1].gate.resolve();await saved;
 }
});

test('rollback removes an untouched new session but preserves a newly created session already edited by the user',async()=>{
 for(const edited of [false,true]) {
  const h=harness();await h.workbench.load();const base=h.workbench.snapshot();const created=model.newGlobalTask();created.title='New session';
  const pending=h.workbench.commit(base,{...base,tasks:[created,...base.tasks]});const rejected=assert.rejects(pending,/save failed/);await tick();
  const later=model.newGlobalTask();later.title='Unrelated UI session';
  let current=h.workbench.snapshot();if(edited)current=editTask(current,created.id,{draft:'keep this unsent text',messages:[{id:'live',role:'assistant',text:'keep output'}]});
  h.workbench.stage({...current,tasks:[...current.tasks,later],selectedTaskId:later.id});
  h.writes[0].gate.reject(Error('save failed'));await rejected;
  const after=h.workbench.snapshot();const retained=after.tasks.find(task=>task.id===created.id);
  assert.equal(Boolean(retained),edited);if(edited){assert.equal(retained.draft,'keep this unsent text');assert.equal(retained.messages[0].text,'keep output');}
  assert.ok(after.tasks.some(task=>task.id===later.id));assert.equal(after.selectedTaskId,later.id);assert.ok(after.tasks.some(task=>task.id===base.tasks[0].id));
 }
});

test('subscribers observe UI, command and rollback changes and detach without a mounted page',async()=>{
 const h=harness();await h.workbench.load();const events=[],second=[];
 const detach=h.workbench.subscribe((value,source)=>events.push({source,title:value.tasks[0].title}));
 h.workbench.subscribe(()=>{throw Error('listener failed');});const detachSecond=h.workbench.subscribe((_value,source)=>second.push(source));
 const base=h.workbench.snapshot(),id=base.tasks[0].id;h.workbench.stage(editTask(base,id,{draft:'typing'}));
 const pending=h.workbench.commit(base,editTask(base,id,{title:'temporary'}));const rejected=assert.rejects(pending,/failed/);await tick();h.writes[0].gate.reject(Error('failed'));await rejected;
 assert.deepEqual(events.map(item=>item.source),['ui','command','rollback']);assert.deepEqual(second,['ui','command','rollback']);
 detach();detachSecond();h.workbench.stage(editTask(h.workbench.snapshot(),id,{draft:'after detach'}));assert.equal(events.length,3);assert.equal(second.length,3);
});

test('merging multiple additions preserves their declared order',()=>{
 const base=state(),first=model.newGlobalTask(),second=model.newGlobalTask();const next={...base,tasks:[first,second,...base.tasks]};
 assert.deepEqual(plain(mergeWorkbench(base,next,base).tasks.map(task=>task.id)),next.tasks.map(task=>task.id));
});

test('successful initial load publishes saved hosts once to headless subscribers before resolving',async()=>{
 const initial=state();initial.hosts=[{id:'saved-host',name:'Saved server',hostname:'server',port:22,username:'user',authentication:'password'}];
 const app=new ApplicationWorkbench({load:async()=>initial,save:async()=>{}});const events=[];
 app.subscribe((value,source)=>events.push({ready:app.isReady(),source,hosts:value.hosts.map(host=>host.id)}));
 await Promise.all([app.load(),app.load()]);await app.load();
 assert.deepEqual(events,[{ready:true,source:'load',hosts:['saved-host']}]);
});

test('failed project creation preserves the project when a newer UI session depends on it',async()=>{
 const initial=state();const host={id:'host-test',name:'Server',hostname:'server',port:22,username:'user',authentication:'password'};initial.hosts=[host];
 const h=harness(initial);await h.workbench.load();const base=h.workbench.snapshot();
 const project=model.bindProjectLocation(model.newProject('Created project'),host,'/srv/repo');
 const pending=h.workbench.commit(base,{...base,projects:[project]});const rejected=assert.rejects(pending,/disk failed/);await tick();
 const task=model.newProjectTask(project,project.locations[0],host,'New UI session');task.draft='Keep this draft';
 const current=h.workbench.snapshot();h.workbench.stage({...current,tasks:[task,...current.tasks],selectedTaskId:task.id});
 h.writes[0].gate.reject(Error('disk failed'));await rejected;
 const after=h.workbench.snapshot();const retained=after.tasks.find(item=>item.id===task.id);assert.equal(retained.draft,'Keep this draft');
 const retainedProject=after.projects.find(item=>item.id===retained.projectId);assert.ok(retainedProject,'a retained session must retain its project');
 assert.equal(retainedProject.name,retained.project);assert.equal(after.selectedTaskId,task.id);
});

test('project rename rollback keeps newer session bindings consistent with the restored project',async()=>{
 const initial=state();const host={id:'host-test',name:'Server',hostname:'server',port:22,username:'user',authentication:'password'};initial.hosts=[host];
 const project=model.bindProjectLocation(model.newProject('Original project'),host,'/srv/repo');initial.projects=[project];
 const h=harness(initial);await h.workbench.load();const base=h.workbench.snapshot();const renamed={...base.projects[0],name:'Renamed project'};
 const pending=h.workbench.commit(base,{...base,projects:[renamed]});const rejected=assert.rejects(pending,/disk failed/);await tick();
 const task=model.newProjectTask(renamed,renamed.locations[0],host,'New UI session');task.draft='Keep this draft';
 const current=h.workbench.snapshot();h.workbench.stage({...current,tasks:[task,...current.tasks]});
 h.writes[0].gate.reject(Error('disk failed'));await rejected;
 const after=h.workbench.snapshot();const retained=after.tasks.find(item=>item.id===task.id);assert.equal(retained.draft,'Keep this draft');
 assert.equal(after.projects.find(item=>item.id===retained.projectId).name,retained.project,'project display metadata must not invalidate a surviving session');
});

 test('background effects observe durable state only after successful persistence',async()=>{
 const h=harness();await h.workbench.load();const seen=[];const off=h.workbench.subscribePersistence(()=>seen.push(h.workbench.durableSnapshot().tasks[0].title));
 const original=h.workbench.snapshot(),id=original.tasks[0].id;
 const pending=h.workbench.commit(original,editTask(original,id,{title:'Generated',titleSource:'auto',titleRevision:1}));await tick();
 assert.equal(h.workbench.snapshot().tasks[0].title,'Generated');assert.equal(h.workbench.durableSnapshot().tasks[0].title,'Original');assert.deepEqual(seen,[]);
 h.writes[0].gate.reject(Error('disk full'));await assert.rejects(pending,/disk full/);assert.equal(h.workbench.durableSnapshot().tasks[0].title,'Original');assert.deepEqual(seen,[]);
 const base=h.workbench.snapshot();const saved=h.workbench.commit(base,editTask(base,id,{title:'Manual',titleSource:'manual',titleRevision:1}));await tick();h.writes[1].gate.resolve();await saved;
 assert.deepEqual(seen,['Manual']);assert.equal(h.workbench.durableSnapshot().tasks[0].title,'Manual');off();
 });
