import { zh } from '../helpers/localization.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import {loadEts} from '../helpers/ets-loader.mjs';
const model=loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':model});
const wait=async()=>{for(let i=0;i<6;i++)await new Promise(resolve=>setTimeout(resolve,0));};
function harness(scope='global') {
 let current={...model.emptyWorkbench(),projects:[{id:'p'}],tasks:[{...model.newGlobalTask(),id:'task',scope,projectId:'p',title:'修复登录超时',titleSource:'fallback',titleRevision:0}]};
 let saved=current;
 let config={enabled:true,revision:0},resolveTitle,calls=0;const listeners=new Set(),states=new Set(),configs=new Set();
 const view={taskId:'task',connected:true,busy:false,capabilities:['session.title'],snapshot:{title:'新会话',titleRevision:0,activeRunId:null,messages:[{id:'u',runId:'r',role:'user',text:'修复登录超时',status:'completed'},{id:'a',runId:'r',role:'assistant',text:'已修复',status:'completed'}]}};
 const runtime={cancelTitle(){resolveTitle?.(null);},subscribe:l=>listeners.add(l),unsubscribe:l=>listeners.delete(l),async syncTitle(task){view.snapshot.title=task.title;view.snapshot.titleRevision=task.titleRevision;emit();},generateTitle(){calls++;return new Promise(r=>resolveTitle=r);}};
 const state={durableSnapshot:()=>saved,subscribePersistence:l=>{states.add(l);return ()=>states.delete(l);},isReady:()=>true,snapshot:()=>current,subscribe:l=>{states.add(l);return ()=>states.delete(l);},async commit(_base,next){current=next;saved=next;for(const l of states)l();}};
 const {SessionNamingCoordinator}=loadEts('entry/src/main/ets/core/application/SessionNamingCoordinator.ets',{
  './SessionNamingPreferences':{SessionNamingPreferences:{view:()=>({...config}),subscribe:l=>{configs.add(l);return ()=>configs.delete(l);}}},
  '../agent/AgentRuntime':{AgentRuntime:{manager:()=>runtime}},'../agent/local/LocalAgentRuntime':{LocalAgentRuntime:{manager:()=>runtime}},
  '../workspace/WorkbenchModels':model,'../workspace/WorkbenchManagement':management,'../workspace/SessionDeletion':{sessionDeletionPending:()=>false}
 },{setTimeout,clearTimeout});
 const coordinator=new SessionNamingCoordinator(state);function emit(){for(const l of listeners)l({...view});}
 return {coordinator,view,emit,get calls(){return calls;},get task(){return current.tasks[0];},resolve:title=>resolveTitle(title),
  change(patch){current={...current,tasks:[{...current.tasks[0],...patch}]};saved=current;for(const l of states)l();},
  stage(patch){current={...current,tasks:[{...current.tasks[0],...patch}]};for(const l of states)l();},persist(){saved=current;for(const l of states)l();},disable(){config={enabled:false,revision:1};for(const l of configs)l();}};
}
for(const scope of ['global','project'])test(scope+' names once, syncs title, preserves selected session and manual ownership',async()=>{
 const h=harness(scope);h.emit();await wait();assert.equal(h.calls,1);h.resolve('修复会话登录超时');await wait();
 assert.equal(h.task.title,'修复会话登录超时');assert.equal(h.task.titleSource,'auto');assert.equal(h.task.titleRevision,1);assert.equal(h.view.snapshot.title,h.task.title);
 h.emit();await wait();assert.equal(h.calls,1);h.coordinator.dispose();
});
for(const scenario of ['rename','archive','disable','newTurn','disconnect'])test('late title cannot overwrite '+scenario,async()=>{
 const h=harness();h.emit();await wait();assert.equal(h.calls,1);
 if(scenario==='rename')h.change({title:'我的名称',titleSource:'manual',titleRevision:1});
 if(scenario==='archive')h.change({archived:true});if(scenario==='disable')h.disable();
 if(scenario==='disconnect')h.view.connected=false;
 if(scenario==='newTurn')h.view.snapshot.messages.push({id:'u2',runId:'r2',role:'user',text:'下一步',status:'completed'});
 h.emit();h.resolve('迟到的标题');await wait();assert.notEqual(h.task.title,'迟到的标题');h.coordinator.dispose();
});
test('old titles and manual default-looking names are not automatically rewritten',async()=>{
 for(const titleSource of [undefined,'manual','auto']){const h=harness();h.change({titleSource});h.emit();await wait();assert.equal(h.calls,0);h.coordinator.dispose();}
});
test('failed generation is not retried on every view update',async()=>{
 const h=harness();h.emit();await wait();h.resolve(null);await wait();for(let i=0;i<5;i++)h.emit();await wait();assert.equal(h.calls,1);assert.equal(h.task.titleSource,'fallback');h.coordinator.dispose();
});
test('explicit regeneration replaces manual title only while original revision is unchanged',async()=>{
 const h=harness();h.change({titleSource:'manual'});h.emit();await wait();const pending=h.coordinator.regenerate('task');h.resolve('用户请求的新标题');assert.equal(await pending,'用户请求的新标题');assert.equal(h.task.titleSource,'manual');h.coordinator.dispose();
});
for (const scope of ['global', 'project']) {
  for (const status of ['failed', 'interrupted']) {
    test(scope + ' allows manual naming after ' + status + ' turns without starting automatic naming', async t => {
      const h = harness(scope);
      t.after(() => h.coordinator.dispose());
      const snapshot = h.view.snapshot;
      snapshot.status = status;
      snapshot.latestSeq = 42;
      if (status === 'failed') snapshot.lastError = { code: 'NETWORK', message: 'timeout' };
      snapshot.messages.push(
        { id: 'u2', runId: 'r2', role: 'user', text: '登陆好了' },
        { id: 'a2', runId: 'r2', role: 'assistant', text: '', status }
      );
      h.change({ forkOrigin: { sourceTaskId: 'parent', contextReady: true }, lastSentOrder: 2 });
      h.emit();
      await wait();
      assert.equal(h.calls, 0);
      const pending = h.coordinator.regenerate('task');
      if (h.calls) h.resolve('登录超时排查');
      assert.equal(await pending, '登录超时排查');
      await wait();
      assert.equal(h.calls, 1);
      assert.equal(h.task.titleSource, 'manual');
      assert.equal(snapshot.status, status);
      assert.equal(snapshot.messages.length, 4);
    });
  }
}

test('manual naming can use the first user request even if the first reply failed, but rejects a stale result', async t => {
  const h = harness('project');
  t.after(() => h.coordinator.dispose());
  h.view.snapshot.messages.pop();
  h.view.snapshot.lastError = { code: 'NETWORK', message: 'timeout' };
  h.view.snapshot.latestSeq = 30;
  h.emit();
  const pending = h.coordinator.regenerate('task');
  h.view.snapshot.latestSeq++;
  h.view.snapshot.messages.push({ id: 'u2', runId: 'r2', role: 'user', text: '换个项目' });
  h.emit();
  if (h.calls) h.resolve('迟到的标题');
  await assert.rejects(pending, /会话或标题已变化/);
  assert.equal(h.task.titleRevision, 0);
});

test('an SSH tail containing only tool calls can use the original question on the server', async t => {
  const h = harness('project');
  t.after(() => h.coordinator.dispose());
  h.view.snapshot.history = { before: 'earlier', revision: '4' };
  h.view.snapshot.messages = [{ id: 'tool', runId: 'r', role: 'assistant', status: 'completed', text: '' }];
  h.emit();
  const pending = h.coordinator.regenerate('task');
  if (h.calls) h.resolve('原始问题');
  assert.equal(await pending, '原始问题');
});

test('blank prompts and failed reply fragments alone are not usable naming context', async t => {
  const h = harness();
  t.after(() => h.coordinator.dispose());
  h.view.snapshot.messages = [{ id: 'u', runId: 'r', role: 'user', text: '   ' },
    { id: 'a', runId: 'r', role: 'assistant', text: 'partial', status: 'failed' }];
  h.emit();
  await assert.rejects(h.coordinator.regenerate('task'), e => e.message === zh('application_not_enough_chat_content_to_generate_a_title_yet'));
  assert.equal(h.calls, 0);
});

test('manual rename of an unchanged fallback still establishes ownership',()=>{
 const task={...model.newGlobalTask(),title:'新会话'};const renamed=management.renameTask({...model.emptyWorkbench(),tasks:[task]},task.id,'新会话').tasks[0];assert.equal(renamed.titleSource,'manual');assert.equal(renamed.titleRevision,1);
});

test('one sidebar request reconnects offscreen and owns the first ready event, even with automatic naming on', async () => {
  const h = harness('project');
  h.view.connected = false;
  h.emit();
  let finish;
  const sessions = { prepareTitle: async id => {
    assert.equal(id, 'task');
    await new Promise(resolve => { finish = resolve; });
    h.view.connected = true;
    h.emit();
    await wait();
    return h.view;
  } };
  const pending = h.coordinator.regenerate('task', sessions);
  await assert.rejects(h.coordinator.regenerate('task', sessions), /正在生成/);
  assert.equal(h.calls, 0);
  finish();
  await wait(); await wait();
  assert.equal(h.calls, 1);
  h.resolve('离线会话的新标题');
  assert.equal(await pending, '离线会话的新标题');
  await wait();
  assert.equal(h.task.titleSource, 'manual');
  assert.equal(h.view.snapshot.title, h.task.title);
  assert.equal(h.calls, 1);
  h.coordinator.dispose();
});

test('a manual request can use a previously unseen chat with auto naming off', async () => {
  const h = harness('project');
  h.disable();
  const pending = h.coordinator.regenerate('task', { prepareTitle: async () => h.view });
  await wait();
  assert.equal(h.calls, 1);
  h.resolve('点一次即可');
  assert.equal(await pending, '点一次即可');
  h.coordinator.dispose();
});

test('connection failures preserve the original name, expose the cause and release the request', async () => {
  const h = harness('project');
  const original = h.task.title;
  await assert.rejects(h.coordinator.regenerate('task', { prepareTitle: async () => { throw Error('SSH trust required'); } }), /SSH trust/);
  assert.equal(h.task.title, original);
  assert.equal(h.calls, 0);
  h.view.snapshot.activeRunId = 'busy';
  await assert.rejects(h.coordinator.regenerate('task', { prepareTitle: async () => h.view }), /当前回复/);
  h.view.snapshot.activeRunId = null;
  h.view.capabilities = [];
  await assert.rejects(h.coordinator.regenerate('task', { prepareTitle: async () => h.view }), /不支持生成标题/);
  assert.equal(h.calls, 0);
  h.coordinator.dispose();
});

for (const change of [{ title: '我的新标题', titleSource: 'manual', titleRevision: 1 }, { archived: true }, { hostId: 'changed' }]) {
  test('a reconnect cannot generate against a changed target: ' + Object.keys(change)[0], async () => {
    const h = harness('project');
    h.disable();
    await assert.rejects(h.coordinator.regenerate('task', { prepareTitle: async () => {
      h.change(change);
      return h.view;
    } }), /会话或标题已变化/);
    assert.equal(h.calls, 0);
    assert.equal(h.task.title, change.title ?? '修复登录超时');
    h.coordinator.dispose();
  });
}

test('a new fork waits for its own sent turn, then gets one automatic title', async () => {
  const h = harness('project');
  h.change({ forkOrigin: { sourceTaskId: 'other', contextReady: true }, title: '原会话 · 分叉' });
  h.emit();
  await wait();
  assert.equal(h.calls, 0, 'copied history is not a turn on the fork');
  h.view.snapshot.messages.push({ role: 'user', id: 'new', runId: 'fork', text: '检查分支差异' });
  h.change({ lastSentOrder: 4 });
  h.emit();
  await wait();
  assert.equal(h.calls, 0);
  h.view.snapshot.messages.push({ role: 'assistant', id: 'reply', runId: 'fork', text: '检查完成', status: 'completed' });
  h.emit();
  await wait();
  assert.equal(h.calls, 1);
  h.resolve('检查分支差异');
  await wait();
  assert.equal(h.task.titleSource, 'auto');
  assert.equal(h.task.title, '检查分支差异');
  h.coordinator.dispose();
});

 test('automatic generation waits for fallback persistence before starting its background request',async()=>{
  const h=harness();h.stage({title:'刚生成的首条消息摘要'});h.emit();await wait();assert.equal(h.calls,0);
  h.persist();await wait();assert.equal(h.calls,1);h.resolve('概括真实任务');await wait();assert.equal(h.task.titleSource,'auto');h.coordinator.dispose();
 });
 test('older remote without title capability stays idle rather than looping on synchronization',async()=>{
  const h=harness('project');h.view.capabilities=[];h.emit();await wait();assert.equal(h.calls,0);assert.equal(h.view.snapshot.title,zh('application_new_chat'));h.coordinator.dispose();
 });

 test('deferred vague turns cannot exhaust automatic naming before a concrete request',async()=>{
  const h=harness();for(let i=0;i<4;i++){h.view.snapshot.messages=[{id:'u'+i,runId:'r'+i,role:'user',text:i<3?'你好':'修复登录超时',status:'completed'},{id:'a'+i,runId:'r'+i,role:'assistant',text:'回复',status:'completed'}];h.emit();await wait();assert.equal(h.calls,i+1);h.resolve(i<3?null:'修复登录超时');await wait();}
  assert.equal(h.task.titleSource,'auto');h.coordinator.dispose();
 });
