import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const plain = value => JSON.parse(JSON.stringify(value));
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const surfaces = loadEts('entry/src/main/ets/core/application/TaskSurfaceModels.ets', {
  '../workspace/WorkbenchModels': model, '../workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets')
});

test('runtime updates every registered card without a mounted task page, coalesces stream events, ages uncertain work and disposes subscriptions', async () => {
  let now = Date.now(), sequence = 0, ready = false, workbenchListener, saved = surfaces.emptyTaskSurface();
  const timers = new Map(), storage = new Map(), writes = [], updates = [], remote = new Set(), local = new Set();
  const host = { id: 'server', name: 'Server', hostname: 'private-host', username: 'secret-user', port: 22, authentication: 'password' };
  const project = model.bindProjectLocation(model.newProject('Project'), host, '/private/path');
  const task = model.newProjectTask(project, project.locations[0], host, 'Remote task'); task.status = 'running';
  task.messages = [{ id: 'u', role: 'user', text: 'secret-prompt', time: '' }];
  const state = { ...model.emptyWorkbench(), hosts: [host], projects: [project], tasks: [task], selectedTaskId: task.id, projectNavigation: { recentTaskIds: [task.id] } };
  class Clock extends Date { static now() { return now; } }
  class Store {
    read() { return saved; } write(value) { saved = plain(value); writes.push(saved); } forms() { return ['11', '22']; }
    formDimension(id) { return id === '22' ? 3 : 2; }
    formSettings(id) { return { formId: id, dimension: this.formDimension(id), list: lists.get(id) ?? 'recent', temporary: false }; }
    saveFormList(id, list) { if (!this.forms().includes(id)) throw Error('missing card'); lists.set(id, list); }
  }
  const lists = new Map([['11', 'pinned']]);
  const manager = listeners => ({ subscribe: fn => listeners.add(fn), unsubscribe: fn => listeners.delete(fn) });
  const { TaskSurfaceRuntime } = loadEts('entry/src/main/ets/app/TaskSurfaceRuntime.ets', {
    '@kit.FormKit': { formBindingData: { createFormBindingData: value => plain(value) }, formProvider: { updateForm: async (id, value) => updates.push([id, value]) } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn() {}, info() {} } },
    '../core/agent/AgentRuntime': { AgentRuntime: { manager: () => manager(remote) } },
    '../core/agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => manager(local) } },
    '../core/application/TaskSurfaceStore': { TaskSurfaceStore: Store }, '../core/application/TaskSurfaceModels': surfaces
  }, { Date: Clock, AppStorage: { setOrCreate: (key, value) => storage.set(key, value), get: key => storage.get(key) },
    setTimeout: (fn, delay) => { timers.set(++sequence, { fn, at: now + delay }); return sequence; }, clearTimeout: id => timers.delete(id),
    setInterval: (fn, delay) => { timers.set(++sequence, { fn, at: now + delay, delay }); return sequence; }, clearInterval: id => timers.delete(id) });
  const advance = async delay => {
    const target = now + delay;
    for (;;) {
      const [id, timer] = [...timers].filter(([, timer]) => timer.at <= target).sort((a, b) => a[1].at - b[1].at)[0] ?? [];
      if (!timer) break; now = timer.at;
      if (timer.delay) timer.at += timer.delay; else timers.delete(id);
      timer.fn(); for (let count = 0; count < 6; count++) await Promise.resolve();
    }
    now = target; for (let count = 0; count < 6; count++) await Promise.resolve();
  };
  TaskSurfaceRuntime.configure({ filesDir: '/unused' }, { isReady: () => ready, snapshot: () => state,
    subscribe: fn => { workbenchListener = fn; return () => { workbenchListener = undefined; }; } });
  assert.equal(remote.size, 1); assert.equal(local.size, 1); await advance(250); assert.equal(writes.length, 0);
  ready = true; workbenchListener();
  const view = { taskId: task.id, connected: true, busy: false, sshState: { phase: 'ready' }, error: '',
    snapshot: { status: 'running', activeRunId: 'run', messages: [{ role: 'assistant', runId: 'run', content: [{ type: 'thinking', text: 'secret-thinking' }] }] } };
  for (let index = 0; index < 50; index++) [...remote][0](view);
  await advance(250); assert.equal(writes.length, 1); assert.deepEqual(updates.map(([id]) => id), ['11', '22']);
  assert.deepEqual(updates.map(([, data]) => data.card.dimension), [2, 3]);
  assert.equal(storage.get('taskSurfaceSnapshot').primary.state, 'thinking'); assert.doesNotMatch(JSON.stringify(saved), /secret-|private-host|private\/path/);
  [...remote][0]({ ...view, connected: false }); await advance(250);
  assert.equal(saved.primary.state, 'syncing'); assert.equal(updates.length, 2);
  await advance(4750); assert.equal(updates.length, 4); assert.equal(updates.at(-1)[1].card.primary.state, 'syncing');
  [...remote][0](view); await advance(250); assert.equal(saved.primary.state, 'thinking');
  TaskSurfaceRuntime.foreground(false);
  assert.equal([...timers.values()].filter(timer => timer.delay).length, 0);
  await advance(15000);
  TaskSurfaceRuntime.foreground(true);
  assert.equal([...timers.values()].filter(timer => timer.delay).length, 1);
  await advance(surfaces.TASK_SURFACE_FRESH_MS + 15000);
  assert.equal(saved.primary.state, 'syncing'); assert.equal(saved.runningCount, 0);
  task.status = 'completed';
  [...remote][0]({ ...view, snapshot: { status: 'idle', activeRunId: null, messages: [] } }); await advance(5250);
  assert.equal(updates.at(-1)[1].card.items.length, 1);
  TaskSurfaceRuntime.setList('22', 'pinned'); await advance(0);
  assert.equal(updates.at(-1)[1].card.items.length, 0); assert.equal(updates.at(-1)[1].card.mode, 'pinned');
  TaskSurfaceRuntime.setList('11', 'recent'); await advance(0);
  assert.equal(updates.at(-2)[1].card.primary.label, '本轮已结束'); assert.equal(updates.at(-2)[1].card.mode, 'recent');
  assert.throws(() => TaskSurfaceRuntime.setList('99', 'recent'), /missing card/);
  TaskSurfaceRuntime.dispose(); assert.equal(remote.size, 0); assert.equal(local.size, 0); assert.equal(workbenchListener, undefined);
  assert.equal(timers.size, 0); const count = writes.length; await advance(100000); assert.equal(writes.length, count);
});


test('manual card refresh reports connected, disconnected and stopped-app states without falsifying timestamps', async () => {
  const now = Date.now(), updates = [], remoteReads = [], listeners = new Set();
  const base = model.emptyWorkbench();
  const local = { ...model.newGlobalTask(), id: 'local', messages: [{ id: 'u', role: 'user', text: 'private' }], status: 'completed' };
  const remote = { ...local, id: 'remote', scope: 'project', projectId: 'p', status: 'running' };
  base.tasks = [local, remote]; base.projects = [{ id: 'p', name: 'Project', archived: false }];
  base.projectNavigation = { recentTaskIds: ['remote', 'local'] };
  const localView = { taskId: 'local', connected: true, busy: false, sshState: { phase: 'idle' },
    snapshot: { status: 'idle', activeRunId: null, messages: [] } };
  const remoteView = { ...localView, taskId: 'remote' };
  let saved = surfaces.buildTaskSurface(base, [], now), connected = true, removed = false, ready = true, release;
  class Store {
    read() { return saved; } write(value) { saved = value; } forms() { return removed ? [] : ['11']; }
    formSettings() { return { formId: '11', list: 'recent', dimension: 3, temporary: false }; }
  }
  const storage = new Map(), timers = new Map(); let timerId = 0;
  const { TaskSurfaceRuntime } = loadEts('entry/src/main/ets/app/TaskSurfaceRuntime.ets', {
    '@kit.FormKit': { formBindingData: { createFormBindingData: value => plain(value) },
      formProvider: { updateForm: async (id, value) => updates.push(value.card) } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn() {}, info() {} } },
    '../core/agent/AgentRuntime': { AgentRuntime: { manager: () => ({ subscribe: fn => listeners.add(fn), unsubscribe: fn => listeners.delete(fn),
      refreshStatus: async id => { remoteReads.push(id); if (release) await new Promise(resolve => { release = resolve; }); return connected; }, view: () => remoteView }) } },
    '../core/agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => ({ subscribe() {}, unsubscribe() {}, view: () => localView }) } },
    '../core/application/TaskSurfaceStore': { TaskSurfaceStore: Store }, '../core/application/TaskSurfaceModels': surfaces
  }, { AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, value) },
    setTimeout: fn => { timers.set(++timerId, fn); return timerId; }, clearTimeout: id => timers.delete(id),
    setInterval: fn => { timers.set(++timerId, fn); return timerId; }, clearInterval: id => timers.delete(id) });
  await TaskSurfaceRuntime.refreshCard('/files', 'unowned'); assert.equal(updates.length, 0);
  await TaskSurfaceRuntime.refreshCard('/files', '11');
  assert.equal(updates.at(-1).refreshLabel, '打开 App 同步'); assert.equal(saved.generatedAt, now); assert.equal(remoteReads.length, 0);
  TaskSurfaceRuntime.configure({ filesDir: '/files' }, { isReady: () => ready, snapshot: () => base, subscribe: () => () => {} });
  await TaskSurfaceRuntime.refreshCard('/files', '11');
  assert.equal(updates.at(-1).refreshLabel, '已刷新'); assert.deepEqual(remoteReads, ['remote']);
  assert.equal(updates.at(-1).items[0].state, 'idle');
  connected = false; await TaskSurfaceRuntime.refreshCard('/files', '11');
  assert.equal(updates.at(-1).refreshLabel, '部分状态待同步');
  release = true; const pending = TaskSurfaceRuntime.refreshCard('/files', '11'); await new Promise(setImmediate);
  const count = remoteReads.length; await TaskSurfaceRuntime.refreshCard('/files', '11'); assert.equal(remoteReads.length, count);
  removed = true; const updateCount = updates.length; release(); await pending; assert.equal(updates.length, updateCount);
  TaskSurfaceRuntime.dispose();
});
