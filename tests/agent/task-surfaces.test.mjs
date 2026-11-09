import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { loadEts } from '../helpers/ets-loader.mjs';

const plain = value => JSON.parse(JSON.stringify(value));
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const surface = loadEts('entry/src/main/ets/core/application/TaskSurfaceModels.ets', {
  '../workspace/WorkbenchModels': model,
  '../workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets')
});
const navigation = loadEts('entry/src/main/ets/core/application/TaskSurfaceNavigation.ets');
const now = 1000000;
function fixture() {
  const host = { id: 'server', name: 'Remote server', hostname: 'private-host', port: 22, username: 'secret-user', authentication: 'password' };
  const project = model.bindProjectLocation(model.newProject('Project'), host, '/private/path');
  const state = model.emptyWorkbench(); state.hosts = [host]; state.projects = [project];
  state.tasks = ['One', 'Two'].map(title => {
    const task = model.newProjectTask(project, project.locations[0], host, title);
    task.pinned = true; task.messages = [{ id: 'user', role: 'user', text: 'secret-prompt', time: '' }]; return task;
  });
  state.selectedTaskId = state.tasks[0].id; state.projectNavigation = { recentTaskIds: state.tasks.map(task => task.id) }; return state;
}
function observation(task, overrides = {}, age = 0) {
  return { taskId: task.id, observedAt: now - age, view: { taskId: task.id, connected: true, busy: false,
    sshState: { phase: 'ready' }, error: '', snapshot: { status: 'running', activeRunId: 'run', messages: [] }, ...overrides } };
}

test('cards show live activity but never infer success from a finished assistant turn', () => {
  const state = fixture(), task = state.tasks[0]; task.status = 'running';
  const snapshot = { status: 'running', activeRunId: 'run', messages: [
    { role: 'assistant', runId: 'old', content: [{ type: 'toolCall', toolName: 'write', status: 'running' }] },
    { role: 'assistant', runId: 'run', content: [{ type: 'thinking', text: 'secret-thinking' }] }
  ] };
  assert.equal(surface.buildTaskSurface(state, [observation(task, { snapshot })], now).primary.state, 'thinking');
  snapshot.messages[1].content.push({ type: 'toolCall', toolName: 'bash', status: 'running', arguments: { command: 'secret-command' }, output: 'secret-output' });
  let value = surface.buildTaskSurface(state, [observation(task, { snapshot })], now);
  assert.equal(value.primary.state, 'tool'); assert.equal(value.primary.detail, zh('application_run_command'));
  assert.doesNotMatch(JSON.stringify(value), /secret-|private-host|private\/path/);
  snapshot.messages[1].content[1].status = 'completed'; snapshot.messages[1].content.push({ type: 'text', text: 'secret-answer' });
  assert.equal(surface.buildTaskSurface(state, [observation(task, { snapshot })], now).primary.state, 'running');
  snapshot.status = 'idle'; snapshot.activeRunId = null; snapshot.messages[1].status = 'completed';
  value = surface.buildTaskSurface(state, [observation(task, { snapshot })], now);
  assert.equal(value.primary.state, 'idle'); assert.equal(value.runningCount, 0);
  const followed = surface.taskSurfaceFormData(value, now, 2, 'pinned');
  assert.equal(followed.primary.state, 'finished'); assert.equal(followed.primary.label, zh('application_turn_finished'));
  snapshot.messages[1].status = 'interrupted';
  assert.equal(surface.buildTaskSurface(state, [observation(task, { snapshot })], now).items[0].state, 'stopped');
});

test('stored running flags, disconnected sessions and stale live observations never attest that a task is executing', () => {
  const state = fixture(), task = state.tasks[0]; task.status = 'running';
  assert.equal(surface.buildTaskSurface(state, [], now).primary.state, 'syncing');
  assert.equal(surface.buildTaskSurface(state, [observation(task, { connected: false })], now).primary.state, 'syncing');
  assert.equal(surface.buildTaskSurface(state, [observation(task, { synchronizing: true })], now).primary.state, 'syncing');
  const live = surface.buildTaskSurface(state, [observation(task)], now);
  assert.equal(live.runningCount, 1);
  const expired = surface.buildTaskSurface(state, [observation(task, {}, surface.TASK_SURFACE_FRESH_MS)], now);
  assert.equal(expired.primary.state, 'syncing'); assert.equal(expired.runningCount, 0); assert.equal(expired.syncingCount, 1);
  const card = surface.taskSurfaceFormData(live, now + surface.TASK_SURFACE_FRESH_MS);
  assert.equal(card.primary.state, 'syncing'); assert.equal(card.countLabel, zh('application_running'));
});

test('active remote work remains visible when an idle task is selected, and archives and drafts cannot leak into counts', () => {
  const state = fixture(), task = state.tasks[1]; task.status = 'running';
  let value = surface.buildTaskSurface(state, [observation(task)], now);
  assert.equal(value.primary.taskId, task.id); assert.equal(value.totalCount, 2);
  task.archived = true; value = surface.buildTaskSurface(state, [observation(task)], now);
  assert.equal(value.primary.taskId, ''); assert.equal(value.totalCount, 1);
  state.tasks.forEach(task => { task.archived = true; });
  assert.equal(surface.buildTaskSurface(state, [observation(task)], now).totalCount, 0);
  state.tasks.forEach(task => { task.archived = false; }); state.tasks[0].messages = []; task.messages = []; task.status = 'idle';
  assert.equal(surface.buildTaskSurface(state, [], now).totalCount, 0);
});

test('local background pause and SSH confirmation produce actionable states without a fake progress percentage', () => {
  const state = fixture(), local = model.newGlobalTask(); local.messages = [{ role: 'user', text: 'secret', id: 'u' }];
  state.tasks.push(local); state.selectedTaskId = local.id;
  const paused = observation(local, { paused: true, connected: false, snapshot: { status: 'idle', activeRunId: null, messages: [] } });
  assert.equal(surface.buildTaskSurface(state, [paused], now).primary.state, 'paused');
  const remote = state.tasks[0]; state.selectedTaskId = remote.id;
  assert.equal(surface.buildTaskSurface(state, [observation(remote, { sshState: { phase: 'verify', requiresInteraction: true } })], now).primary.state, 'attention');
});

test('external card routes accept only bounded task identifiers and decode copies only display fields', () => {
  for (const value of [undefined, null, 42, '../task', 'task;command', 'x'.repeat(161)]) assert.equal(navigation.taskSurfaceRequestId({ params: JSON.stringify({ taskSurfaceTaskId: value }) }), '');
  assert.equal(navigation.taskSurfaceRequestId({ params: JSON.stringify({ taskSurfaceTaskId: 'task_a-12', prompt: 'execute' }) }), 'task_a-12');
  const value = surface.emptyTaskSurface(); value.credentials = 'secret'; value.primary.outputs = 'secret';
  assert.doesNotMatch(JSON.stringify(surface.decodeTaskSurface(JSON.stringify(value))), /secret/);
  for (const invalid of [{ ...value, version: 1 }, { ...value, runningCount: -1 }, { ...value, items: [{ ...value.primary, state: 'invented' }] }])
    assert.throws(() => surface.decodeTaskSurface(JSON.stringify(invalid)), /无法读取/);
  assert.equal(navigation.taskSurfaceRequestId({ params: JSON.stringify({ taskSurfaceTaskId: 'task_123' }) }), 'task_123');
  assert.equal(navigation.taskSurfaceEditRequestId({ params: JSON.stringify({ taskSurfaceEditFormId: '123' }) }), '123');
  assert.equal(navigation.taskSurfaceEditRequestId({ formId: '123' }), '123');
  for (const params of ['{bad', 'null', '[]', JSON.stringify({ taskSurfaceTaskId: '../private' }), ' '.repeat(2049)]) {
    assert.equal(navigation.taskSurfaceRequestId({ params }), '');
    assert.equal(navigation.taskSurfaceEditRequestId({ params, formId: '123' }), '');
  }
});

test('shared card storage survives interrupted replacement and independent form registrations without losing earlier records', t => {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-task-surfaces-')); t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  let failRename = false;
  class Encoder { encodeInto(value) { return new TextEncoder().encode(value); } }
  const fileIo = { OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 }, accessSync: fs.existsSync, statSync: fs.statSync,
    readTextSync: p => fs.readFileSync(p, 'utf8'), mkdirSync: fs.mkdirSync, listFileSync: fs.readdirSync, unlinkSync: fs.unlinkSync,
    openSync: (p, flags) => ({ fd: fs.openSync(p, flags & 4 ? 'w' : 'a+', 0o600) }), writeSync: (fd, buffer) => fs.writeSync(fd, Buffer.from(buffer)),
    fsyncSync: fs.fsyncSync, closeSync: file => fs.closeSync(file.fd), renameSync: (from, to) => { if (failRename) throw Error('disk full'); fs.renameSync(from, to); } };
  const { TaskSurfaceStore } = loadEts('entry/src/main/ets/core/application/TaskSurfaceStore.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: Encoder } }, './TaskSurfaceModels': surface
  });
  const app = new TaskSurfaceStore(dir), extension = new TaskSurfaceStore(dir), first = surface.emptyTaskSurface();
  app.write(first); app.registerForm('11', 2); extension.registerForm('22', 3);
  assert.equal(app.formDimension('22'), 2); app.registerForm('22'); assert.equal(extension.formDimension('22'), 2);
  app.removeForm('11');
  assert.deepEqual(plain(extension.forms()), ['22']); assert.throws(() => extension.registerForm('../22'), /无效/);
  failRename = true; const second = { ...first, generatedAt: now };
  assert.throws(() => app.write(second), /disk full/); assert.deepEqual(plain(extension.read()), plain(first));
  const file = path.join(dir, 'task-surfaces/summary.json'); fs.writeFileSync(file, '{bad');
  assert.equal(extension.read().primary.label, zh('application_awaiting_sync')); assert.equal(fs.readFileSync(file, 'utf8'), '{bad');
  failRename = false;
  extension.registerForm('22', 3, true); app.saveFormList('22', 'pinned'); extension.registerForm('22', undefined, false);
  assert.deepEqual(plain(app.formSettings('22')), { formId: '22', dimension: 2, list: 'pinned', temporary: false });
  app.registerForm('33', 2, false); app.saveFormList('33', 'recent');
  failRename = true; assert.throws(() => app.saveFormList('22', 'recent'), /disk full/);
  assert.equal(extension.formSettings('22').list, 'pinned'); assert.equal(extension.formSettings('33').list, 'recent');
  extension.removeForm('22'); assert.throws(() => app.saveFormList('22', 'recent'), /移除/);
});

test('pinned cards retain history while running cards exclude finished, stale and archived sessions', () => {
  const state = fixture(), original = state.tasks[0];
  state.tasks = Array.from({ length: 12 }, (_, i) => ({ ...original, id: 'task_' + i, title: 'Task ' + i,
    lastSentOrder: i, pinned: i % 2 === 0, status: 'completed', unreadReplyId: '' }));
  state.projectNavigation.recentTaskIds = ['task_8', 'task_2', 'task_11', 'task_4', 'task_1'];
  let value = surface.buildTaskSurface(state, [], now);
  assert.deepEqual(plain(value.pinnedTaskIds), ['task_0', 'task_2', 'task_4', 'task_6', 'task_8', 'task_10']);
  assert.deepEqual(plain(value.recentTaskIds), []);
  assert.equal(value.primary.state, 'idle'); assert.equal(value.activeCount, 0);
  const pinned = surface.taskSurfaceFormData(value, now, 2, 'pinned');
  assert.equal(pinned.items[0].state, 'finished'); assert.equal(pinned.totalCount, 6);
  const observations = [observation(state.tasks[2]), observation(state.tasks[8])];
  value = surface.buildTaskSurface(state, observations, now);
  assert.deepEqual(plain(value.recentTaskIds), ['task_8', 'task_2']);
  const running = surface.taskSurfaceFormData(value, now, 2, 'recent');
  assert.equal(running.totalCount, 2); assert.equal(running.items.every(item => surface.surfaceRunning(item.state)), true);
  state.tasks[0].unreadReplyId = 'reply'; state.selectedTaskId = state.tasks[0].id;
  state.projectNavigation.recentTaskIds.reverse();
  assert.deepEqual(plain(surface.buildTaskSurface(state, observations, now).recentTaskIds), ['task_8', 'task_2']);
  state.tasks[8].archived = true; state.tasks[2].pinned = false;
  value = surface.buildTaskSurface(state, observations, now);
  assert.deepEqual(plain(value.recentTaskIds), ['task_2']);
  assert.deepEqual(plain(value.pinnedTaskIds), ['task_0', 'task_4', 'task_6', 'task_10']);
  assert.deepEqual(plain(surface.buildTaskSurface(state, observations, now + surface.TASK_SURFACE_FRESH_MS).recentTaskIds), []);
  state.tasks = [];
  assert.equal(surface.taskSurfaceFormData(surface.buildTaskSurface(state, [], now), now, 2, 'pinned').primary.title, zh('application_no_pinned_tasks_yet'));
});

test('card list and background refresh routes reject malformed or unbounded inputs', () => {
  assert.equal(navigation.taskSurfaceListRequest({ params: JSON.stringify({ taskSurfaceList: 'pinned' }) }), 'pinned');
  assert.equal(navigation.taskSurfaceListRequest({ taskSurfaceList: 'follow' }), '');
  assert.equal(navigation.taskCardRefreshRequest(JSON.stringify({ formId: '1234', prompt: 'ignored' })), '1234');
  for (const value of ['null', '[]', '{bad', '{"formId":"../x"}', ' '.repeat(2049)]) assert.equal(navigation.taskCardRefreshRequest(value), '');
});

test('form-only refresh reprojects cached app text after a system-language change without starting app runtime', async () => {
  const state = fixture();
  state.hosts[0].name = '此手机'; state.projects[0].name = '手机助手';
  state.tasks[0].status = 'completed'; state.tasks[0].title = '用户命名'; state.tasks[0].titleSource = 'manual';
  const local = model.newGlobalTask(); local.messages = [{ role: 'user', text: 'private request' }];
  local.pinned = true; state.tasks.push(local);
  const tool = model.newProjectTask(state.projects[0], state.projects[0].locations[0], state.hosts[0], '模型生成标题');
  tool.pinned = true; tool.titleSource = 'auto'; tool.status = 'running'; tool.messages = [{ role: 'user', text: 'private request' }]; state.tasks.push(tool);
  state.projectNavigation.recentTaskIds = state.tasks.map(task => task.id);
  const cached = surface.buildTaskSurface(state, [
    observation(local, { paused: true, connected: false, snapshot: { status: 'idle', activeRunId: null, messages: [] } }),
    observation(tool, { snapshot: { status: 'running', activeRunId: 'run', messages: [
      { role: 'assistant', runId: 'run', content: [{ type: 'toolCall', toolName: 'read', status: 'running', output: 'private output' }] }
    ] } })
  ], now);
  assert.equal(cached.items.find(item => item.taskId === local.id).label, zh('application_paused'));
  const serialized = JSON.stringify(cached);
  const locale = { language: 'en' };
  const englishModel = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets', {}, { __testLocaleState: locale });
  const formSurface = loadEts('entry/src/main/ets/core/application/TaskSurfaceModels.ets', {
    '../workspace/WorkbenchModels': englishModel,
    '../workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets', {}, { __testLocaleState: locale })
  }, { __testLocaleState: locale });
  const updated = []; let configured = 0;
  class FormStore {
    read() { return formSurface.decodeTaskSurface(serialized); }
    formSettings() { return { dimension: 2, list: 'pinned' }; }
  }
  class Clock extends Date { static now() { return now + 1; } }
  const FormAbility = loadEts('entry/src/main/ets/forms/TaskFormAbility.ets', {
    '../app/LanguageRuntime': { LanguageRuntime: { configureForm: () => { configured++; } } },
    '@kit.FormKit': { FormExtensionAbility: class {}, formBindingData: { createFormBindingData: value => value },
      formProvider: { updateForm: (id, data) => { updated.push(data.card); return Promise.resolve(); } } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn() {} } },
    '../core/application/TaskSurfaceStore': { TaskSurfaceStore: FormStore },
    '../core/application/TaskSurfaceModels': formSurface
  }, { __testLocaleState: locale, Date: Clock }).default;
  const ability = new FormAbility(); ability.context = { filesDir: '/cached-form-only' };
  ability.onUpdateForm('123'); await Promise.resolve();
  assert.equal(configured, 1); assert.equal(updated.length, 1);
  const card = updated[0]; const byId = id => card.items.find(item => item.taskId === id);
  assert.equal(byId(state.tasks[0].id).label, 'Turn finished');
  assert.equal(byId(state.tasks[0].id).detail, 'Tap to view reply');
  assert.equal(byId(state.tasks[1].id).label, 'Waiting to start');
  assert.equal(byId(state.tasks[1].id).detail, 'Open task to continue');
  assert.equal(byId(local.id).label, 'Paused'); assert.equal(byId(local.id).detail, 'Return to the app to continue');
  assert.equal(byId(local.id).project, 'Phone assistant'); assert.equal(byId(local.id).location, 'This device');
  assert.equal(byId(local.id).title, 'New session');
  assert.equal(byId(tool.id).label, 'Executing'); assert.equal(byId(tool.id).detail, 'Read file');
  assert.equal(byId(tool.id).title, '模型生成标题'); assert.equal(byId(state.tasks[0].id).title, '用户命名');
  assert.equal(byId(state.tasks[0].id).location, zh('application_this_phone')); assert.equal(byId(state.tasks[0].id).project, zh('application_phone_assistant'));
  assert.equal(JSON.stringify(cached), serialized);
  assert.doesNotMatch(JSON.stringify(card), /private request|private output/);
});

test('cached presentation keys preserve unmarked custom details and reject unknown resource identifiers', () => {
  const locale = { language: 'en' };
  const api = loadEts('entry/src/main/ets/core/application/TaskSurfaceModels.ets', {
    '../workspace/WorkbenchModels': model, '../workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets')
  }, { __testLocaleState: locale });
  const snapshot = surface.buildTaskSurface(fixture(), [], now);
  snapshot.items[0].detail = '原始用户或工具详情'; delete snapshot.items[0].detailKey;
  const card = api.taskSurfaceFormData(api.decodeTaskSurface(JSON.stringify(snapshot)), now, 2, 'pinned');
  assert.equal(card.items[0].detail, '原始用户或工具详情');
  assert.equal(card.items[0].title, snapshot.items[0].title);
  snapshot.items[0].detailKey = 'arbitrary_resource_name';
  assert.throws(() => api.decodeTaskSurface(JSON.stringify(snapshot)), /Task status is unavailable/);
});
