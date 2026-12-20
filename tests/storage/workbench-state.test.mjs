import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { runEts } from '../helpers/ets-loader.mjs';
import { loadEts, compileEts } from '../helpers/ets-loader.mjs';

const hostRemoval = loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets');

const root = resolve(dirname(fileURLToPath(import.meta.url)), '../..');
function compile(relativePath) {
  return compileEts(readFileSync(join(root, relativePath), 'utf8'), relativePath.replace(/\.ets$/, '.ts'));
}

// Execute the actual model/store sources; only the native Preferences API is mocked.
const modelCode = compile('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const fixtureCode = compile('tests/fixtures/CurrentWorkbench.fixture.ts');
const storeCode = compile('entry/src/main/ets/core/storage/WorkbenchStore.ets');
const onboardingCode = compile('entry/src/main/ets/core/workspace/Onboarding.ets');
const normalize = value => JSON.parse(JSON.stringify(value));

function harness() {
  let values = new Map();
  let durable = new Map();
  let failAfterFlushes = 0;
  const preferences = {
    async getAll() { return Object.fromEntries(values); },
    async get(key, defaultValue) {
      return values.has(key) ? values.get(key) : defaultValue;
    },
    async put(key, value) {
      assert.ok(key.length <= 80, 'Preferences keys must fit the SDK limit');
      assert.ok(typeof value !== 'string' || value.length <= 8192,
        'Preferences strings must fit the SDK limit');
      values.set(key, value);
    },
    async delete(key) {
      values.delete(key);
    },
    async flush() {
      if (failAfterFlushes > 0) {
        failAfterFlushes -= 1;
        if (failAfterFlushes === 0) throw new Error('Simulated disk write failure');
      }
      durable = new Map(values);
    }
  };
  const modelModule = { exports: {} };
  runEts(modelCode, { exports: modelModule.exports });
  const model = modelModule.exports;
  const fixtureModule = { exports: {} };
  runEts(fixtureCode, { exports: fixtureModule.exports, require() { return model; } });
  Object.assign(model, fixtureModule.exports);
  const onboardingModule = { exports: {} };
  runEts(onboardingCode, { exports: onboardingModule.exports,
    require(specifier) {
      if (specifier === './WorkbenchModels') return model;
      throw new Error(specifier);
    }
  });
  const onboarding = onboardingModule.exports;
  const storeModule = { exports: {} };
  runEts(storeCode, {
    exports: storeModule.exports,
    require(specifier) {
      if (specifier === '@kit.ArkData') {
        return { preferences: { getPreferences: async () => preferences } };
      }
      if (specifier === '../workspace/TaskAttachment') return loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
      if (specifier === '../agent/AgentWorkspace') return loadEts('entry/src/main/ets/core/agent/AgentWorkspace.ets');
      if (specifier === '../agent/AgentState') return loadEts('entry/src/main/ets/core/agent/AgentState.ets');
      if (specifier === '../workspace/WorkbenchModels') return model;
      if (specifier === '../workspace/Onboarding') return onboarding;
      throw new Error(`Unexpected runtime dependency: ${specifier}`);
    }
  });
  const makeStore = () => new storeModule.exports.WorkbenchStore({});
  return {
    model, onboarding,
    store: makeStore(),
    seed(raw) {
      const chunks = raw.match(/[\s\S]{1,2000}/g) || [];
      const manifest = { format: 'chunks-v1', generation: '100-1', count: chunks.length };
      values = new Map([['workbench_v1', JSON.stringify(manifest)], ...chunks.map((chunk,index) => ['workbench_v1_100-1_' + index, chunk])]);
      durable = new Map(values);
    },
    failFlush(number) { failAfterFlushes = number; },
    restart() {
      values = new Map(durable);
      return makeStore();
    },
    savedValues() { return Array.from(durable.values()); },
    savedEntries() { return new Map(durable); },
    seedEntries(entries) { values = new Map(entries); durable = new Map(values); }
  };
}

test('sidebar disclosure and unread runs survive restart while obsolete active-section preferences are discarded', async () => {
  const h = harness(), state = h.model.currentWorkbench();
  state.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], pinnedCollapsed: true, activeCollapsed: true, recentCollapsed: false };
  const task = state.tasks[0]; task.status = 'running'; task.agentRunId = 'run-current';
  task.messages.push({ id: 'last-reply', role: 'assistant', text: 'Done', status: 'completed', content: [{ type: 'text', text: 'Done' }], time: '12:00' }); task.unreadReplyId = 'last-reply';
  task.sessionActivity = 'running';
  await h.store.save(state); const restored = await h.restart().load();
  assert.equal(restored.projectNavigation.pinnedCollapsed, true); assert.equal(restored.projectNavigation.activeCollapsed, undefined); assert.equal(restored.tasks[0].unreadReplyId, 'last-reply');
  assert.equal(restored.tasks[0].agentRunId, 'run-current'); assert.equal(restored.tasks[0].sessionActivity, undefined);
  const acknowledged = normalize(restored); acknowledged.tasks[0].unreadReplyId = undefined;
  h.failFlush(1); await assert.rejects(h.store.save(acknowledged));
  assert.equal((await h.restart().load()).tasks[0].unreadReplyId, 'last-reply');
  await h.store.save(acknowledged); assert.equal((await h.restart().load()).tasks[0].unreadReplyId, undefined);
});

test('malformed sidebar preferences and unread references fail without overwriting valid saved data', async () => {
  const h = harness(), state = h.model.currentWorkbench(); await h.store.save(state);
  const previous = normalize(await h.store.load());
  const cases = [s => { s.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], pinnedCollapsed: 'true' }; },
    s => { s.tasks[0].unreadReplyId = 'missing'; }, s => { s.tasks[0].unreadReplyId = ''; },
    s => { s.tasks[0].unreadReplyId = true; }, s => { s.tasks[0].agentRunId = 1; }, s => { s.tasks[0].agentRunId = ''; }];
  for (const change of cases) { const invalid = normalize(state); change(invalid); await assert.rejects(h.store.save(invalid));
    assert.deepEqual(normalize(await h.restart().load()), previous); }
});

test('local restart does not claim a disconnected run is executing or fabricate unread markers', async () => {
  const h = harness(), state = h.model.currentWorkbench(), global = h.model.newGlobalTask();
  global.status = 'running'; global.agentRunId = 'interrupted-local'; state.tasks.push(global);
  await h.store.save(state); const restored = await h.restart().load();
  const local = restored.tasks.find(task => task.id === global.id);
  assert.equal(local.status, 'idle');
  assert.equal(local.agentRunId, 'interrupted-local', 'last observed run is completion bookkeeping, not a live running claim');
  assert.equal(restored.tasks.every(task => task.unreadReplyId === undefined), true);
});

test('global display cache stays bounded while drafts and unread Pi anchors survive outside it', async () => {
  const h = harness(), state = h.model.currentWorkbench(), global = h.model.newGlobalTask();
  const messages = Array.from({length:150}, (_, i) => ({id:'agent-durable-entry-' + (i + 1) + '-0', piEntryId:String(i + 1), role:'assistant',text:'reply-' + i,content:[{type:'text',text:'reply-' + i}],time:'12:00',status:'completed'}));
  global.messages = messages; global.unreadReplyId = messages[0].id; global.draft = 'unsent draft'; state.tasks.push(global);
  state.tasks[0].messages = messages; await h.store.save(state);
  const restored = await h.restart().load(), local = restored.tasks.at(-1);
  assert.equal(global.messages.length, 150, 'saving must not truncate the visible in-memory conversation');
  assert.equal(local.messages.length, 40); assert.equal(local.messages[0].text, 'reply-110');
  assert.equal(local.draft, 'unsent draft'); assert.equal(local.unreadReplyId, messages[0].id); assert.equal(restored.tasks[0].messages.length, 150);
});

test('send-order, frozen run-start and newest-message metadata round-trip without sorting the backing array', async () => {
  const h = harness(), state = h.model.currentWorkbench();
  const global = h.model.newGlobalTask(); global.lastSentOrder = 50; global.agentRunStartedAt = 1790590000000; global.lastMessageAt = 1790590500000;
  state.tasks.push(global); state.tasks[0].lastSentOrder = 12; state.tasks[0].agentRunStartedAt = 1790580000000;
  state.tasks[0].lastMessageAt = 1790580100000;
  state.tasks[1].lastSentOrder = 40;
  await h.store.save(state); const restored = await h.restart().load();
  assert.deepEqual(normalize(restored.tasks.map(task => task.id)), normalize(state.tasks.map(task => task.id)));
  assert.equal(restored.tasks[0].lastSentOrder, 12); assert.equal(restored.tasks[0].agentRunStartedAt, 1790580000000);
  assert.equal(restored.tasks[0].lastMessageAt, 1790580100000);
  assert.equal(restored.tasks[1].lastSentOrder, 40);
  assert.equal(restored.tasks.at(-1).lastSentOrder, 50); assert.equal(restored.tasks.at(-1).agentRunStartedAt, 1790590000000);
  assert.equal(restored.tasks.at(-1).lastMessageAt, 1790590500000);
});

test('invalid sorting metadata cannot replace valid history and unsent tasks have no send time', async () => {
  const h = harness(), state = h.model.currentWorkbench(); await h.store.save(state);
  const previous = normalize(await h.store.load());
  for (const field of ['lastSentOrder', 'agentRunStartedAt', 'lastMessageAt']) for (const value of [0, -1, 1.5, NaN, Infinity, '1', null, Number.MAX_SAFE_INTEGER + 1]) {
    const invalid = normalize(state); invalid.tasks[0][field] = value;
    await assert.rejects(h.store.save(invalid)); assert.deepEqual(normalize(await h.restart().load()), previous);
  }
  for (const task of (await h.restart().load()).tasks) {
    assert.equal(task.lastSentOrder, undefined); assert.equal(task.agentRunStartedAt, undefined); assert.equal(task.lastMessageAt, undefined);
  }
});

test('first launch is empty and the current v5 workbench round-trips', async () => {
  const { model, store } = harness();
  assert.deepEqual(normalize(await store.load()), normalize(model.emptyWorkbench()));
  const sample = model.currentWorkbench();
  assert.equal(sample.hosts[0].credentialId, 'saved-ssh-key');
  assert.equal(sample.tasks.length, 2);
  assert.equal(sample.workspaces.length, 1);
  assert.deepEqual(normalize(sample.workspaces[0].tabs.map(tab => tab.kind)),
    ['diff', 'terminal', 'terminal', 'git', 'tree']);
  await store.save(sample);
  assert.deepEqual(normalize(await store.load()), normalize(sample));
});

test('an empty selection remains empty after restart without losing saved history', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  state.tasks[0].draft = '退出后继续保留的草稿';
  state.workspaces[0].tabs[1].label = 'Saved terminal';
  state.selectedTaskId = '';
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.selectedTaskId, '', 'Loading saved history must not change the explicit empty selection');
  assert.deepEqual(normalize(restored), normalize(state));
  restored.selectedTaskId = restored.tasks[0].id;
  await h.store.save(restored);
  const reopened = await h.restart().load();
  assert.equal(reopened.selectedTaskId, state.tasks[0].id);
  assert.equal(reopened.tasks[0].draft, state.tasks[0].draft);
  assert.equal(reopened.workspaces[0].tabs[1].label, 'Saved terminal');
});

test('ports selection round-trips without opening extra tools or losing the remembered terminal', async () => {
  const h = harness(); const state = h.model.currentWorkbench();
  const original = state.workspaces[0];
  state.workspaces[0] = h.model.addTool(original, 'ports');
  state.workspaces[0] = h.model.addTool(state.workspaces[0], 'ports');
  assert.equal(state.workspaces[0].tabs.filter(tab => tab.kind === 'ports').length, 1);
  await h.store.save(state); const restored = await h.restart().load();
  assert.equal(h.model.activeWorkspaceTool(restored.workspaces[0]).kind, 'ports');
  assert.equal(h.model.rememberedTerminalId(restored.workspaces[0]), h.model.rememberedTerminalId(original));
});

test('tasks keep independent drafts while the same project shares terminal state', async () => {
  const { model, store } = harness();
  const state = model.currentWorkbench();
  state.tasks[0].draft = '第一项任务的草稿';
  state.tasks[1].draft = '第二项任务的草稿';
  const firstKey = model.workspaceKey(state.tasks[0].hostId, state.tasks[0].directory);
  const secondKey = model.workspaceKey(state.tasks[1].hostId, state.tasks[1].directory);
  assert.equal(firstKey, secondKey);
  const terminal = state.workspaces[0].tabs.find(tab => tab.kind === 'terminal');
  terminal.label = 'Repository terminal';
  state.selectedTaskId = state.tasks[1].id;
  await store.save(state);
  const restored = await store.load();
  assert.equal(restored.selectedTaskId, state.tasks[1].id);
  assert.equal(restored.tasks[0].draft, '第一项任务的草稿');
  assert.equal(restored.tasks[1].draft, '第二项任务的草稿');
  assert.equal(restored.workspaces[0].id, secondKey);
  assert.equal(restored.workspaces[0].tabs.find(tab => tab.id === terminal.id).label, 'Repository terminal');
  assert.equal(restored.workspaces[0].tabs.find(tab => tab.id === terminal.id).output, undefined);
});

test('terminals can multiply; other tool kinds activate the existing tab without mutating the input', () => {
  const { model } = harness();
  const initial = model.newWorkspace('host-1', '~/project');
  let workspace = model.addTool(initial, 'terminal');
  workspace = model.addTool(workspace, 'terminal');
  assert.equal(initial.tabs.length, 1);
  assert.equal(model.activeWorkspaceTool(initial).kind, 'tree');
  assert.deepEqual(normalize(workspace.tabs.map(tab => tab.label)), ['文件树', '终端 1', '终端 2']);
  for (const kind of ['diff', 'git', 'tree', 'file']) {
    workspace = model.addTool(workspace, kind);
    const existingId = workspace.activeTabId;
    const existingCount = workspace.tabs.length;
    workspace = model.addTool(workspace, kind);
    assert.equal(workspace.activeTabId, existingId);
    assert.equal(workspace.tabs.length, existingCount);
  }
  assert.equal(new Set(workspace.tabs.map(tab => tab.id)).size, workspace.tabs.length);
});

test('a long Unicode conversation and workspace selection survive the SDK string limit', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  state.tasks[0].draft = '长文本🙂'.repeat(12000);
  state.tasks[0].messages[0].text = '用户要求🧑‍💻'.repeat(5000);
  await h.store.save(state);
  assert.deepEqual(normalize(await h.restart().load()), normalize(state));
  for (const value of h.savedValues()) {
    assert.ok(value.length <= 8192);
    assert.ok(!/[\uD800-\uDBFF]$/.test(value), 'Chunk must not end inside a surrogate pair');
    assert.ok(!/^[\uDC00-\uDFFF]/.test(value), 'Chunk must not start inside a surrogate pair');
  }
});

test('only known fields are persisted, excluding extra SSH credential fields', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  state.hosts[0].password = 'test-password-sentinel';
  state.hosts[0].privateKey = 'test-private-key-sentinel';
  state.hosts[0].passphrase = 'test-passphrase-sentinel';
  await h.store.save(state);
  const loaded = await h.store.load();
  assert.equal(loaded.hosts[0].password, undefined);
  assert.equal(loaded.hosts[0].privateKey, undefined);
  assert.equal(loaded.hosts[0].passphrase, undefined);
  for (const value of h.savedValues()) assert.ok(!value.includes('-sentinel'));
});

test('save takes a snapshot immediately and serializes concurrent draft writes', async () => {
  const { model, store } = harness();
  const state = model.currentWorkbench();
  state.tasks[0].draft = 'snapshot';
  const save = store.save(state);
  state.tasks[0].draft = 'later mutation';
  await save;
  assert.equal((await store.load()).tasks[0].draft, 'snapshot');
  const first = normalize(state);
  first.tasks[0].draft = 'first';
  const second = normalize(state);
  second.tasks[0].draft = 'last';
  await Promise.all([store.save(first), store.save(second)]);
  assert.equal((await store.load()).tasks[0].draft, 'last');
});

test('malformed, dangling, duplicate and incomplete snapshots fail safely without overwriting history', async () => {
  const h = harness();
  const base = normalize(h.model.currentWorkbench());
  const invalid = [
    'null', '{}', 'invalid-json', '[]',
    JSON.stringify({ ...base, version: 999 }),
    JSON.stringify({ ...base, selectedTaskId: 'missing' }),
    JSON.stringify({ ...base, hosts: [null] }),
    JSON.stringify({ ...base, hosts: [] }),
    JSON.stringify({ ...base, tasks: [base.tasks[0], base.tasks[0]] }),
    JSON.stringify({ ...base, workspaces: [{ ...base.workspaces[0], activeTabId: 'missing' }] }),
    JSON.stringify({ format: 'chunks-v1', generation: '1-1', count: 2 }),
    JSON.stringify({ format: 'chunks-v1', generation: '../bad', count: 1 })
  ];
  for (const snapshot of invalid) {
    h.seed(snapshot);
    const before = h.savedEntries();
    await assert.rejects(h.store.load(), /原有记录已保留/);
    await assert.rejects(h.store.save(h.model.emptyWorkbench()), /阻止覆盖/);
    assert.deepEqual(h.savedEntries(), before);
  }
  h.seed(JSON.stringify(base));
  await h.store.load();
  await h.store.save(base);
});

test('current v5 tasks without a persisted tool workspace round-trip without synthesizing resources', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  state.workspaces = [];
  h.seed(JSON.stringify(state));
  const restored = await h.store.load();
  assert.equal(restored.tasks.length, 2);
  assert.equal(restored.workspaces.length, 0);
  await h.store.save(restored);
  assert.deepEqual(normalize(await h.restart().load()), normalize(restored));
});

for (const failingFlush of [1, 2]) {
  test(`interruption at snapshot flush ${failingFlush} preserves the previously durable workbench`, async () => {
    const h = harness();
    const state = h.model.currentWorkbench();
    state.tasks[0].draft = 'durable draft';
    await h.store.save(state);
    state.tasks[0].draft = 'interrupted draft';
    h.failFlush(failingFlush);
    await assert.rejects(h.store.save(state), /Simulated disk write failure/);
    assert.equal((await h.restart().load()).tasks[0].draft, 'durable draft');
  });
}

test('a rejected save does not prevent later valid saves', async () => {
  const { model, store } = harness();
  const state = model.currentWorkbench();
  await assert.rejects(store.save({ ...normalize(state), selectedTaskId: 'missing' }));
  await store.save(state);
  assert.equal((await store.load()).selectedTaskId, state.selectedTaskId);
});

test('new SSH tasks and terminals start empty without synthetic output', () => {
  const { model } = harness();
  const host = {
    id: 'real-host', name: 'my-host', hostname: 'example.local', port: 22,
    username: 'dev', authentication: 'privateKey'
  };
  const task = model.newTask(host, 'My task', 'project', '~/project');
  assert.equal(task.status, 'idle');
  assert.equal(task.messages.length, 0);
  assert.equal(model.newWorkspace(host.id, task.directory).tabs[0].output, undefined);
});


test('each project binds one directory while separate projects retain isolated terminal history', async () => {
  const h = harness();
  const host = { id: 'mac', name: 'Mac', hostname: 'mac.local', port: 22, username: 'dev', authentication: 'privateKey' };
  const linux = { ...host, id: 'linux', name: 'Linux', hostname: 'linux.local' };
  const state = h.model.emptyWorkbench(); state.hosts = [host, linux];
  state.projects = [[host, '~/web'], [host, '~/api'], [linux, '~/web']].map(([machine, path]) =>
    h.model.bindProjectLocation(h.model.newProject('Product'), machine, path));
  assert.ok(state.projects.every(project => project.locations.length === 1));
  assert.throws(() => h.model.bindProjectLocation(state.projects[0], linux, '~/web'), /一个项目/);
  assert.throws(() => h.model.bindProjectLocation(state.projects[0], host, '~/api'), /一个项目/);
  state.tasks = state.projects.map((project, index) => h.model.newProjectTask(project, project.locations[0],
    state.hosts.find(item => item.id === project.locations[0].hostId), 'Task ' + index));
  state.workspaces = state.tasks.map((task, index) => {
    const workspace = h.model.newWorkspace(task.hostId, task.directory);
    workspace.tabs[0].label = 'Terminal ' + index; return workspace;
  });
  state.selectedTaskId = state.tasks[2].id;
  await h.store.save(state);
  assert.deepEqual(normalize(await h.restart().load()), normalize(state));
});

test('same path binding is idempotent and a second machine must use another project', () => {
  const { model } = harness();
  const host = model.currentWorkbench().hosts[0];
  let project = model.newProject('Project');
  project = model.bindProjectLocation(project, host, ' ~/app/ ', 'App');
  const duplicate = model.bindProjectLocation(project, host, '~/app', 'Another label');
  assert.equal(duplicate.locations.length, 1);
  assert.equal(duplicate.defaultLocationId, project.defaultLocationId);
  assert.equal(project.locations[0].label, 'App');
  assert.throws(() => model.bindProjectLocation(project, { ...host, id: 'second' }, '~/app'), /一个项目/);
  for (const badPath of ['relative/path', '', '~/app\ncommand', '/app\0x']) {
    assert.throws(() => model.bindProjectLocation(project, host, badPath));
  }
  assert.equal(model.normalizeDirectory('/'), '/');
  assert.equal(model.normalizeDirectory('~/'), '~/');
});

test('project rename preserves execution address for both existing and new sessions', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  const taskBefore = normalize(state.tasks[0]);
  const tabsBefore = normalize(state.workspaces);
  const project = normalize(state.projects[0]); project.name = 'Renamed';
  state.projects = [project];
  state.tasks.forEach(task => { task.project = project.name; });
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.tasks[0].projectId, taskBefore.projectId);
  assert.equal(restored.tasks[0].locationId, taskBefore.locationId);
  assert.equal(restored.tasks[0].hostId, taskBefore.hostId);
  assert.equal(restored.tasks[0].directory, taskBefore.directory);
  assert.deepEqual(normalize(restored.workspaces), tabsBefore);
  const next = h.model.newProjectTask(project, project.locations[0], state.hosts[0], 'Next');
  assert.equal(next.directory, taskBefore.directory);
});

test('project validation rejects dangling and cross-project execution bindings', async () => {
  const h = harness();
  const valid = normalize(h.model.currentWorkbench());
  const changes = [
    state => { state.tasks[0].projectId = 'missing'; },
    state => { state.tasks[0].locationId = 'missing'; },
    state => { state.tasks[0].directory = '/different'; },
    state => { state.projects[0].defaultLocationId = 'missing'; },
    state => { state.projects[0].locations[0].hostId = 'missing'; },
    state => { state.tasks[0].scope = undefined; },
    state => { state.tasks[0].titleSource = undefined; },
    state => { state.tasks[0].titleRevision = undefined; },
    state => { state.projects.push(normalize(state.projects[0])); },
    state => { state.projects[0].locations.push(normalize(state.projects[0].locations[0])); }
  ];
  for (const mutate of changes) {
    const state = normalize(valid); mutate(state);
    await assert.rejects(h.store.save(state));
    h.seed(JSON.stringify(state));
    await assert.rejects(h.store.load(), /原有记录已保留/);
  }
  const project = valid.projects[0], host = valid.hosts[0];
  assert.throws(() => h.model.newProjectTask(project, { ...project.locations[0], directory: '/wrong' }, host, 'Bad'));
  assert.throws(() => h.model.bindProjectLocation(project, { ...host }, '/real'));
});

test('a project without sessions and projects with equal names retain separate identities', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  let another = h.model.newProject(state.projects[0].name);
  another = h.model.bindProjectLocation(another, state.hosts[0], '~/another');
  state.projects.push(another);
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.projects.length, 2);
  assert.notEqual(restored.projects[0].id, restored.projects[1].id);
  assert.equal(restored.tasks.filter(task => task.projectId === another.id).length, 0);
});

test('new sessions use the built-in pi identity and retired agent identities are rejected without rewriting history', async () => {
  for(const agent of ['Codex','Claude Code','OpenCode']){
    const h=harness();const state=h.model.currentWorkbench();
    assert.ok(state.tasks.every(task=>task.agent==='pi'));
    state.tasks[0].agent=agent;state.tasks[0].draft='Retain unsent draft';
    h.seed(JSON.stringify(state));const before=h.savedEntries();
    await assert.rejects(h.store.load(),/原有记录已保留/);
    await assert.rejects(h.store.save(h.model.emptyWorkbench()),/阻止覆盖/);
    assert.deepEqual(h.savedEntries(),before);
  }
});



test('the rail keeps permanent destinations while all terminal sessions retain their own data', () => {
  const { model } = harness();
  let workspace = model.currentWorkbench().workspaces[0];
  for (let i = 0; i < 4; i += 1) workspace = model.addTool(workspace, 'terminal');
  const original = normalize(workspace.tabs);
  const rail = model.toolRailEntries();
  assert.equal(rail.filter(entry => entry.kind === 'terminal').length, 1);
  assert.equal(rail.at(-1).id, model.TERMINAL_GROUP_ID);
  assert.equal(rail.at(-1).label, '终端');
  assert.equal(workspace.tabs.filter(tab => tab.kind === 'terminal').length, 6);
  assert.deepEqual(normalize(workspace.tabs), original);
  assert.deepEqual(normalize(rail.map(entry => entry.kind)), ['tree', 'side-chat', 'diff', 'git', 'ports', 'terminal']);
});

test('the normal workbench store restores the selected side chat tab without storing its contents', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  const workspace = h.model.addTool(state.workspaces[0], 'side-chat');
  state.workspaces = [workspace];
  await h.store.save(state);
  const restored = await h.restart().load();
  const tab = h.model.activeWorkspaceTool(restored.workspaces[0]);
  assert.equal(tab.kind, 'side-chat');
  assert.deepEqual(Object.keys(tab).sort(), ['id', 'kind', 'label']);
});

test('returning to the terminal group restores the last terminal after other tools and restart', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  const first = state.workspaces[0].tabs.find(tab => tab.kind === 'terminal');
  const second = state.workspaces[0].tabs.filter(tab => tab.kind === 'terminal')[1];
  first.label = 'Shell'; second.label = 'Git';
  let workspace = h.model.activateTool(state.workspaces[0], second.id);
  workspace = h.model.activateTool(workspace, workspace.tabs.find(tab => tab.kind === 'tree').id);
  state.workspaces = [workspace];
  await h.store.save(state);
  const restored = await h.restart().load();
  const selected = h.model.activateTool(restored.workspaces[0], h.model.TERMINAL_GROUP_ID);
  assert.equal(selected.activeTabId, second.id);
  assert.equal(selected.activeTerminalId, second.id);
  assert.equal(selected.tabs.find(tab => tab.id === first.id).label, 'Shell');
  assert.equal(selected.tabs.find(tab => tab.id === second.id).label, 'Git');
  assert.equal(selected.tabs.find(tab => tab.id === second.id).output, undefined);
});

test('closing terminals stays inside their group; closing the last leaves a persistent empty group', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  let workspace = state.workspaces[0];
  const terminals = workspace.tabs.filter(tab => tab.kind === 'terminal');
  const otherTools = normalize(workspace.tabs.filter(tab => tab.kind !== 'terminal'));
  workspace = h.model.activateTool(workspace, terminals[0].id);
  workspace = h.model.removeTool(workspace, terminals[0].id);
  assert.equal(workspace.activeTabId, terminals[1].id);
  workspace = h.model.removeTool(workspace, terminals[1].id);
  assert.equal(workspace.activeTabId, h.model.TERMINAL_GROUP_ID);
  assert.equal(workspace.activeTerminalId, '');
  assert.deepEqual(normalize(workspace.tabs), otherTools);
  assert.equal(h.model.toolRailEntries().filter(entry => entry.kind === 'terminal').length, 1);
  state.workspaces = [workspace];
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.deepEqual(normalize(restored.workspaces[0]), normalize(workspace));
  const reopened = h.model.addTool(restored.workspaces[0], 'terminal');
  assert.equal(reopened.tabs.filter(tab => tab.kind === 'terminal').length, 1);
  assert.equal(reopened.activeTabId, reopened.activeTerminalId);
  assert.equal(reopened.tabs.find(tab => tab.id === reopened.activeTabId).output, undefined);
});

test('closing an inactive terminal preserves the visible tool and other sessions', () => {
  const { model } = harness();
  let workspace = model.currentWorkbench().workspaces[0];
  const terminals = workspace.tabs.filter(tab => tab.kind === 'terminal');
  workspace = model.activateTool(workspace, terminals[1].id);
  const tree = workspace.tabs.find(tab => tab.kind === 'tree');
  workspace = model.activateTool(workspace, tree.id);
  workspace = model.removeTool(workspace, terminals[1].id);
  assert.equal(workspace.activeTabId, tree.id);
  assert.equal(workspace.activeTerminalId, terminals[0].id);
  assert.deepEqual(normalize(workspace.tabs.find(tab => tab.id === terminals[0].id)), normalize(terminals[0]));
  assert.equal(model.activateTool(workspace, model.TERMINAL_GROUP_ID).activeTabId, terminals[0].id);
  assert.equal(model.removeTool(workspace, model.TERMINAL_GROUP_ID), workspace);
});

test('terminal selection is scoped to its workspace and cannot point at a different tool kind', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  const other = h.model.addTool(h.model.newWorkspace(state.hosts[0].id, '~/another'), 'terminal');
  state.workspaces.push(other);
  const firstRemembered = h.model.rememberedTerminalId(state.workspaces[0]);
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(h.model.activateTool(restored.workspaces[0], h.model.TERMINAL_GROUP_ID).activeTabId, firstRemembered);
  assert.equal(h.model.activateTool(restored.workspaces[1], h.model.TERMINAL_GROUP_ID).activeTabId, other.activeTerminalId);
  for (const badId of ['missing', other.activeTerminalId, state.workspaces[0].tabs.find(tab => tab.kind === 'git').id]) {
    const bad = normalize(state); bad.workspaces[0].activeTerminalId = badId;
    await assert.rejects(h.store.save(bad));
  }
});

// Exercise the same overlay routes used by Index, including nested form returns.
const overlayModule = { exports: {} };
runEts(compile('entry/src/main/ets/app/navigation/OverlayNavigation.ets'), { exports: overlayModule.exports });
const overlay = overlayModule.exports;
const overlayHome = () => ({ active: '', parents: [] });

test('opening and cancelling a project keeps the task drawer as its parent', () => {
  const drawer = overlay.openOverlayRoute(overlayHome(), 'tasks');
  const project = overlay.openOverlayRoute(drawer, 'project');
  assert.deepEqual(normalize(project), { active: 'project', parents: ['tasks'] });
  assert.deepEqual(normalize(overlay.closeOverlayRoute(project)), normalize(drawer));
  assert.deepEqual(normalize(overlay.openOverlayRoute(project, 'tasks')), normalize(drawer));
  assert.deepEqual(normalize(drawer), { active: 'tasks', parents: [] });
});

test('nested project settings return to the task form before the drawer', () => {
  let route = overlay.openOverlayRoute(overlayHome(), 'tasks');
  route = overlay.openOverlayRoute(route, 'new-task');
  route = overlay.openOverlayRoute(route, 'project');
  assert.deepEqual(normalize(route.parents), ['tasks', 'new-task']);
  route = overlay.closeOverlayRoute(route);
  assert.deepEqual(normalize(route), { active: 'new-task', parents: ['tasks'] });
  route = overlay.closeOverlayRoute(route);
  assert.deepEqual(normalize(route), { active: 'tasks', parents: [] });
  assert.deepEqual(normalize(overlay.closeOverlayRoute(route)), overlayHome());
});

test('saving a project into a task form does not create a back navigation loop', () => {
  let route = overlay.openOverlayRoute(overlayHome(), 'tasks');
  route = overlay.openOverlayRoute(route, 'new-task');
  route = overlay.openOverlayRoute(route, 'project');
  route = overlay.openOverlayRoute(route, 'new-task', true);
  assert.deepEqual(normalize(route), { active: 'new-task', parents: ['tasks'] });
  assert.deepEqual(normalize(overlay.closeOverlayRoute(route)), { active: 'tasks', parents: [] });
});

test('first-project setup replaces the finished form and respects where it started', () => {
  for (const parent of ['', 'tasks']) {
    let route = overlay.openOverlayRoute(overlayHome(), parent);
    route = overlay.openOverlayRoute(route, 'project');
    route = overlay.openOverlayRoute(route, 'new-task', true);
    assert.equal(route.active, 'new-task');
    assert.deepEqual(normalize(overlay.closeOverlayRoute(route)),
      parent ? { active: 'tasks', parents: [] } : overlayHome());
  }
});

test('leaving the flow clears old parents before opening another dialog', () => {
  let route = overlay.openOverlayRoute(overlayHome(), 'tasks');
  route = overlay.openOverlayRoute(route, 'project');
  route = overlay.openOverlayRoute(route, '');
  route = overlay.openOverlayRoute(route, 'new-task');
  assert.deepEqual(normalize(route), { active: 'new-task', parents: [] });
  assert.deepEqual(normalize(overlay.closeOverlayRoute(route)), overlayHome());
});

test('reopening the active form does not duplicate its drawer parent', () => {
  let route = overlay.openOverlayRoute(overlayHome(), 'tasks');
  route = overlay.openOverlayRoute(route, 'new-task');
  route = overlay.openOverlayRoute(route, 'new-task');
  assert.deepEqual(normalize(route), { active: 'new-task', parents: ['tasks'] });
  assert.deepEqual(normalize(overlay.closeOverlayRoute(route)), { active: 'tasks', parents: [] });
});


const settingsPageModule = { exports: {} };
runEts(compile('entry/src/main/ets/features/settings/model/SettingsNavigation.ets'), { exports: settingsPageModule.exports });
const settingsNav = settingsPageModule.exports;

test('settings pages return through connection list and overview before leaving settings', () => {
  let pages = settingsNav.openSettingsPage([], 'overview');
  pages = settingsNav.openSettingsPage(pages, 'connections');
  pages = settingsNav.openSettingsPage(pages, 'host');
  assert.deepEqual(normalize(pages), ['overview', 'connections', 'host']);
  pages = settingsNav.backSettingsPage(pages);
  assert.deepEqual(normalize(pages), ['overview', 'connections']);
  pages = settingsNav.backSettingsPage(pages);
  assert.deepEqual(normalize(pages), ['overview']);
  assert.deepEqual(normalize(settingsNav.backSettingsPage(pages)), []);
});

test('direct connection onboarding returns to its origin without introducing settings pages', () => {
  const origin = [];
  const editor = settingsNav.openSettingsPage(origin, 'host');
  assert.deepEqual(normalize(editor), ['host']);
  assert.deepEqual(normalize(settingsNav.backSettingsPage(editor)), origin);
  assert.deepEqual(origin, [], 'Opening the editor must not mutate the saved origin');
});

test('returning to an existing settings category drops the finished editor without a back loop', () => {
  const editor = ['overview', 'connections', 'host'];
  const list = settingsNav.openSettingsPage(editor, 'connections');
  assert.deepEqual(normalize(list), ['overview', 'connections']);
  assert.deepEqual(normalize(settingsNav.backSettingsPage(list)), ['overview']);
  assert.deepEqual(editor, ['overview', 'connections', 'host']);
  assert.deepEqual(normalize(settingsNav.openSettingsPage(list, 'connections')), normalize(list));
});


test('unfinished setup survives restart, only known draft fields are saved', async () => {
  const h = harness();
  const state = h.model.emptyWorkbench();
  state.setupDraft = { ...h.onboarding.emptySetup(), hostname: 'dev.local', username: 'dev',
    directory: '~/projects/app', prompt: '检查当前改动', password: 'never-store-this', privateKey: 'never-store-key' };
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.setupDraft.hostname, 'dev.local');
  assert.equal(restored.setupDraft.prompt, '检查当前改动');
  assert.equal(restored.setupDraft.step, 1);
  assert.equal(restored.tasks.length, 0);
  assert.equal(restored.selectedTaskId, '');
  assert.ok(!JSON.stringify(h.savedValues()).includes('never-store'));
});

test('malformed optional setup does not discard existing tasks or reopen onboarding', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  state.setupDraft = { step: 99, hostname: 'bad' };
  h.seed(JSON.stringify(state));
  const restored = await h.store.load();
  assert.equal(restored.tasks.length, state.tasks.length);
  assert.equal(restored.selectedTaskId, state.selectedTaskId);
  assert.equal(restored.setupDraft, undefined);
});

test('setup completion reuses project location and workspace, preserves tasks and creates an unsent pi draft', async () => {
  const h = harness();
  const state = h.model.currentWorkbench();
  const host = { id: 'real', name: 'Dev', hostname: 'dev.local', port: 22, username: 'dev', authentication: 'privateKey' };
  state.hosts.push(host);
  const draft = { ...h.onboarding.emptySetup(), step: 3, hostId: host.id, directory: '~/projects/my-app/', prompt: '检查登录入口' };
  state.setupDraft = draft;
  const first = h.onboarding.finishSetup(state, draft);
  assert.equal(first.projects.length, state.projects.length + 1);
  assert.equal(first.projects.at(-1).name, 'my-app');
  assert.equal(first.tasks[0].directory, '~/projects/my-app');
  assert.equal(first.tasks[0].draft, draft.prompt);
  assert.equal(first.tasks[0].agent, 'pi');
  assert.equal(first.tasks[0].status, 'idle');
  assert.equal(first.tasks[0].messages.length, 0);
  assert.equal(first.setupDraft, undefined);
  assert.equal(state.tasks.length, 2, 'No mutation of original records');
  const second = h.onboarding.finishSetup(first, { ...draft, prompt: '第二个任务' });
  assert.equal(second.projects.length, first.projects.length);
  assert.equal(second.workspaces.length, first.workspaces.length);
  assert.equal(second.tasks[0].projectId, first.tasks[0].projectId);
  assert.equal(second.tasks[0].locationId, first.tasks[0].locationId);
  await h.store.save(first);
  assert.deepEqual(normalize(await h.restart().load()), normalize(first));
});

test('setup rejects missing machines, invalid paths and invalid ports while allowing a plain SSH session', () => {
  const h = harness();
  const draft = { ...h.onboarding.emptySetup(), hostId: 'missing-host', directory: '~/app', prompt: 'task' };
  assert.throws(() => h.onboarding.finishSetup(h.model.currentWorkbench(), draft));
  for (const directory of ['', 'relative/app', '/app\nother', '/app\0other']) {
    assert.ok(h.onboarding.setupDirectoryError(directory));
  }
  assert.equal(h.onboarding.setupDirectoryError('~/my project'), '');
  const state = h.model.emptyWorkbench();
  state.hosts.push({ id: 'real', name: 'Dev', hostname: 'dev.local', username: 'dev', port: 22, authentication: 'privateKey' });
  const plainSsh = h.onboarding.finishSetup(state, { ...draft, hostId: 'real', prompt: '   ' });
  assert.equal(plainSsh.tasks[0].title, zh('workspace_ssh_terminal'));
  assert.equal(plainSsh.tasks[0].draft, '');
  assert.throws(() => h.onboarding.finishSetup(state, { ...draft, hostId: 'real', directory: 'relative' }));
  for (const port of ['0', '65536', '22.5', 'abc']) {
    assert.ok(h.onboarding.setupHostError({ ...draft, hostname: 'dev.local', username: 'dev', port }));
  }
  assert.equal(h.onboarding.setupHostError({ ...draft, hostname: 'dev.local', username: 'dev', port: '22' }), '');
});


function removalFixture(model) {
  const a = { id: 'host-a', name: 'A', hostname: 'a.local', username: 'dev', port: 22, authentication: 'privateKey', credentialId: 'shared-key' };
  const b = { ...a, id: 'host-b', name: 'B', hostname: 'b.local' };
  let shared = model.bindProjectLocation(model.newProject('Shared'), a, '~/one');
  const other = model.bindProjectLocation(model.newProject('Other'), b, '~/two');
  const onlyA = model.bindProjectLocation(model.newProject('Only A'), a, '~/three');
  const taskA = model.newProjectTask(shared, shared.locations[0], a, 'A task');
  taskA.messages.push({ id: 'a-message', role: 'user', text: 'A history', time: 'now' });
  const taskB = model.newProjectTask(other, other.locations[0], b, 'B task');
  taskB.messages.push({ id: 'b-message', role: 'user', text: 'B history', time: 'now' });
  const wsA = model.addTool(model.newWorkspace(a.id, '~/one'), 'terminal');
  return { version: model.CURRENT_WORKBENCH_VERSION, hosts: [a, b], projects: [shared, onlyA, other], tasks: [taskA, taskB],
    workspaces: [wsA, model.newWorkspace(b.id, '~/two')], selectedTaskId: taskA.id,
    setupDraft: { step: 2, hostId: a.id, hostname: a.hostname, username: 'dev', port: '22', directory: '~/one', prompt: 'draft' } };
}

function retainedRemovedState(state, hostId = 'host-a') {
  return { ...state, hosts: state.hosts.map(host => host.id === hostId ? { ...host, credentialId: undefined, removed: true } : host),
    projects: state.projects.map(project => !project.locations.some(location => location.hostId === hostId) ? project :
      { ...project, defaultLocationId: '', locations: project.locations.map(location => location.hostId === hostId ? { ...location, retired: true } : location) }) };
}

test('host deletion reports exactly the affected locations, local sessions and terminal IDs', () => {
  const { model } = harness(); const state = removalFixture(model);
  const impact = hostRemoval.hostRemovalImpact(state, 'host-a');
  assert.deepEqual(normalize(impact.projectNames), ['Shared', 'Only A']);
  assert.equal(impact.locationCount, 2); assert.equal(impact.taskCount, 1);
  assert.deepEqual(normalize(impact.terminalIds), normalize(state.workspaces[0].tabs.filter(tab => tab.kind === 'terminal').map(tab => tab.id)));
});

test('confirmed host deletion clears only that connection and its phone history across restart', async () => {
  const h = harness(); const state = removalFixture(h.model); const before = normalize(state);
  await h.store.save(state);
  const next = hostRemoval.removeSavedHost(state, 'host-a');
  assert.deepEqual(normalize(state), before, 'the proposal does not mutate the current state');
  assert.deepEqual(normalize(next.hosts), [before.hosts[1]]);
  assert.deepEqual(normalize(next.projects), [before.projects[2]]);
  assert.deepEqual(normalize(next.tasks), [before.tasks[1]]);
  assert.deepEqual(normalize(next.workspaces), [before.workspaces[1]]);
  assert.equal(next.selectedTaskId, state.tasks[1].id);
  assert.equal(next.setupDraft, undefined);
  await h.store.save(next);
  assert.deepEqual(normalize(await h.restart().load()), normalize(next));
});

test('deleting the last connection clears its records and preserves global sessions and unbound projects', async () => {
  const h = harness(); const state = removalFixture(h.model);
  const global = h.model.newGlobalTask(); global.draft = 'keep this phone draft';
  state.tasks.push(global); const unbound = h.model.newProject('Unbound'); state.projects.push(unbound);
  const next = hostRemoval.removeSavedHost(hostRemoval.removeSavedHost(state, 'host-a'), 'host-b');
  assert.equal(next.hosts.length, 0);
  assert.deepEqual(normalize(next.tasks), normalize([global]));
  assert.deepEqual(normalize(next.workspaces), []);
  assert.deepEqual(normalize(next.projects), normalize([unbound])); assert.equal(next.selectedTaskId, global.id);
  await h.store.save(next); assert.deepEqual(normalize(await h.restart().load()), normalize(next));
  assert.equal(hostRemoval.removeSavedHost(next, 'not-found'), next);
  assert.equal(hostRemoval.removeSavedHost(next, 'host-a'), next);
});

test('a failed deletion snapshot retains the previous saved connections and history', async () => {
  const h = harness(); const state = removalFixture(h.model);
  state.selectedTaskId = state.tasks[1].id;
  state.setupDraft.hostId = 'host-b';
  await h.store.save(state);
  const next = hostRemoval.removeSavedHost(state, 'host-a');
  assert.equal(next.selectedTaskId, state.tasks[1].id); assert.equal(next.setupDraft, state.setupDraft);
  h.failFlush(1);
  await assert.rejects(h.store.save(next), /Simulated disk write failure/);
  assert.deepEqual(normalize(await h.restart().load()), normalize(state));
});

test('removed, retired, archived and workspace visibility flags persist with complete history', async () => {
  const h = harness(); const state = removalFixture(h.model);
  state.tasks[0].archived = true; state.selectedTaskId = state.tasks[1].id;
  state.workspaces[0].toolsVisible = false; state.workspaces[1].toolsVisible = true;
  state.workspaces[0].tabs[0].label = 'Preserved terminal';
  const next = retainedRemovedState(state);
  await h.store.save(next);
  assert.deepEqual(normalize(await h.restart().load()), normalize(next));
  assert.equal(next.projects[0].archived, undefined);
  assert.equal(next.tasks[0].archived, true);
  assert.equal(next.workspaces[0].toolsVisible, false);
});

test('invalid lifecycle flags, active deleted-host locations and retired defaults cannot be persisted', async () => {
  const h = harness(); const state = removalFixture(h.model);
  const removed = retainedRemovedState(state);
  const mutations = [
    value => { value.hosts[0].removed = 'true'; },
    value => { value.hosts[0].removed = true; },
    value => { value.projects[0].archived = 1; },
    value => { value.tasks[0].archived = 'false'; },
    value => { value.projects[0].locations[0].retired = 'yes'; },
    value => { value.projects[0].locations[0].retired = true; },
    value => { value.workspaces[0].toolsVisible = 0; }
  ];
  for (const mutate of mutations) {
    const bad = normalize(state); mutate(bad);
    await assert.rejects(h.store.save(bad), /不完整/);
  }
  const activeDeleted = normalize(removed); activeDeleted.projects[0].locations[0].retired = false;
  await assert.rejects(h.store.save(activeDeleted), /不完整/);
  const credentialOnDeleted = normalize(removed); credentialOnDeleted.hosts[0].credentialId = 'key';
  await assert.rejects(h.store.save(credentialOnDeleted), /不完整/);
});

test('address replacement is rejected while archival cleanup retains valid project bindings', async () => {
  const h = harness(); const state = removalFixture(h.model);
  const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': h.model });
  const oldTask = normalize(state.tasks[0]);
  assert.throws(() => h.model.bindProjectLocation(state.projects[0],
    state.hosts[1], '~/replacement', 'Replacement'), /新建项目/);
  const renamed = management.renameProject(state, state.projects[0].id, 'Renamed');
  const archived = management.setTaskArchived(renamed, oldTask.id, true);
  await h.store.save(archived);
  const restored = await h.restart().load();
  assert.equal(restored.tasks[0].locationId, oldTask.locationId);
  assert.equal(restored.tasks[0].hostId, oldTask.hostId);
  assert.equal(restored.tasks[0].directory, oldTask.directory);
  const purged = management.deleteArchivedTask(restored, oldTask.id);
  await h.store.save(purged);
  assert.deepEqual(normalize(await h.restart().load()), normalize(purged));
});

test('connection-first preparation saves only a host and resumable step without creating project or session data', async () => {
  const h = harness(); const state = h.model.emptyWorkbench(); state.version = 2;
  const before = normalize(state);
  const draft = { ...h.onboarding.emptySetup(), hostname: ' dev.local ', username: ' dev ',
    port: '2222', directory: '~/app', prompt: '', password: 'must-not-save', privateKey: 'must-not-save-key' };
  const next = h.onboarding.prepareSetupHost(state, draft, 'password-id', 'password');
  assert.equal(next.version, h.model.CURRENT_WORKBENCH_VERSION);
  assert.equal(next.hosts.length, 1); assert.equal(next.hosts[0].hostname, 'dev.local');
  assert.equal(next.hosts[0].username, 'dev'); assert.equal(next.hosts[0].port, 2222);
  assert.equal(next.hosts[0].authentication, 'password'); assert.equal(next.hosts[0].credentialId, 'password-id');
  assert.equal(next.setupDraft.step, 2); assert.equal(next.setupDraft.hostId, next.hosts[0].id);
  assert.equal(next.projects.length, 0); assert.equal(next.tasks.length, 0); assert.equal(next.workspaces.length, 0);
  assert.equal(next.selectedTaskId, '');
  assert.deepEqual(normalize(state), before);
  await h.store.save(next);
  assert.deepEqual(normalize(await h.restart().load()), normalize(next));
  assert.ok(!JSON.stringify(h.savedValues()).includes('must-not-save'));
});

test('host preparation reuses active identity and leaves existing tasks, workspaces and selection unchanged', async () => {
  const h = harness(); const state = removalFixture(h.model);
  const before = normalize(state);
  const draft = { ...h.onboarding.emptySetup(), hostname: ' A.LOCAL ', username: 'dev', port: '22' };
  const reused = h.onboarding.prepareSetupHost(state, draft);
  assert.equal(reused.hosts.length, 2); assert.equal(reused.setupDraft.hostId, 'host-a');
  assert.equal(reused.hosts[0].credentialId, 'shared-key');
  assert.deepEqual(normalize(reused.tasks), before.tasks);
  assert.deepEqual(normalize(reused.projects), before.projects);
  assert.deepEqual(normalize(reused.workspaces), before.workspaces);
  assert.equal(reused.selectedTaskId, before.selectedTaskId);
  const changedMode = h.onboarding.prepareSetupHost(reused, reused.setupDraft, undefined, 'password');
  assert.equal(changedMode.hosts[0].credentialId, undefined, 'changing auth kind cannot retain a binding of the previous kind');
  const cleared = h.onboarding.prepareSetupHost(reused, reused.setupDraft, '');
  assert.equal(cleared.hosts[0].credentialId, undefined);
  const rebound = h.onboarding.prepareSetupHost(cleared, cleared.setupDraft, 'password', 'password');
  assert.equal(rebound.hosts[0].authentication, 'password');
  assert.equal(rebound.hosts[0].credentialId, 'password');
  assert.deepEqual(normalize(state), before);
  await h.store.save(rebound);
  assert.deepEqual(normalize(await h.restart().load()), normalize(rebound));
});

test('host preparation never revives removed host identities and validates before changing state', async () => {
  const h = harness(); const state = retainedRemovedState(removalFixture(h.model));
  const before = normalize(state);
  const draft = { ...h.onboarding.emptySetup(), hostname: 'a.local', username: 'dev', port: '22' };
  assert.throws(() => h.onboarding.prepareSetupHost(state, { ...draft, hostId: 'host-a' }), /不可用/);
  const prepared = h.onboarding.prepareSetupHost(state, draft);
  assert.equal(prepared.hosts.length, 3);
  assert.notEqual(prepared.setupDraft.hostId, 'host-a');
  assert.equal(prepared.hosts[0].removed, true);
  assert.deepEqual(normalize(prepared.projects), before.projects);
  assert.deepEqual(normalize(prepared.tasks), before.tasks);
  for (const patch of [{ hostname: '' }, { hostname: 'bad\0host' }, { username: 'bad\0user' }, { port: '0' }]) {
    assert.throws(() => h.onboarding.prepareSetupHost(state, { ...draft, ...patch }));
  }
  assert.throws(() => h.onboarding.prepareSetupHost(state, draft, 'bad key'));
  assert.throws(() => h.onboarding.prepareSetupHost(state, draft, 'key', 'other'));
  assert.deepEqual(normalize(state), before);
  await h.store.save(prepared);
  assert.deepEqual(normalize(await h.restart().load()), normalize(prepared));
});

test('setup completion reuses projects containing only archived sessions without changing their histories', async () => {
  {
    const h = harness(); const state = removalFixture(h.model);
    const projectId = state.projects[0].id, locationId = state.projects[0].locations[0].id;
    state.tasks[0].archived = true; state.selectedTaskId = state.tasks[1].id;
    const before = normalize(state);
    const draft = { ...h.onboarding.emptySetup(), step: 2, hostId: 'host-a', directory: '~/one', prompt: '' };
    const next = h.onboarding.finishSetup(state, draft);
    assert.equal(next.version, h.model.CURRENT_WORKBENCH_VERSION);
    assert.equal(next.projects.length, before.projects.length);
    assert.equal(next.tasks[0].projectId, projectId);
    assert.equal(next.tasks[0].locationId, locationId);
    assert.equal(next.tasks[0].title, zh('workspace_ssh_terminal'));
    assert.deepEqual(normalize(next.projects[0]), before.projects[0]);
    assert.deepEqual(normalize(next.tasks.slice(1)), before.tasks);
    assert.deepEqual(normalize(next.workspaces), before.workspaces);
    assert.deepEqual(normalize(state), before);
    await h.store.save(next);
    assert.deepEqual(normalize(await h.restart().load()), normalize(next));
  }
});

test('setup completion refuses a removed host instead of attaching a new session to its history', () => {
  const h = harness(); const state = retainedRemovedState(removalFixture(h.model));
  const before = normalize(state);
  assert.throws(() => h.onboarding.finishSetup(state, { ...h.onboarding.emptySetup(),
    hostId: 'host-a', directory: '~/one', prompt: '' }), /已保存的机器/);
  assert.deepEqual(normalize(state), before);
});

test('v5 rejects a second execution address', async () => {
  const h = harness(); const state = removalFixture(h.model); state.projects[0].locations.push(state.projects[2].locations[0]);
  await assert.rejects(h.store.save(state), /数据不完整/);
  h.seed(JSON.stringify(state)); await assert.rejects(h.store.load(), /原有记录已保留/);
});

test('navigation expansion round-trips with history and survives project management and connection removal', async () => {
  const h = harness(); const state = removalFixture(h.model);
  state.projectNavigation = { collapsedHostIds: [state.hosts[1].id], collapsedProjectIds: [state.projects[1].id], pinnedCollapsed: true };
  const before = normalize(state.projectNavigation);
  const saving = h.store.save(state); state.projectNavigation.collapsedHostIds.push('later-mutation'); await saving;
  const restored = await h.restart().load(); assert.deepEqual(normalize(restored.projectNavigation), before);
  const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': h.model });
  const renamed = management.renameProject(restored, restored.projects[0].id, 'Renamed');
  const archived = management.setTasksArchived(renamed, management.projectArchiveTargets(renamed, renamed.projects[0].id, true).map(task => task.id), true);
  const removed = hostRemoval.removeSavedHost(archived, restored.hosts[0].id);
  await h.store.save(removed); assert.deepEqual(normalize((await h.restart().load()).projectNavigation), { ...before, collapsedProjectIds: [] });
});

test('cleanup of a removed or absent connection drops archived references and prunes only its navigation shortcuts', () => {
  const h = harness(); const state = removalFixture(h.model);
  state.tasks[0].archived = true; state.projects[0].archived = true;
  state.projectNavigation = { collapsedHostIds: ['host-a','host-b'], collapsedProjectIds: state.projects.map(project => project.id),
    recentTaskIds: state.tasks.map(task => task.id), pinnedCollapsed: true, globalCollapsed: false };
  for (const missing of [false,true]) {
    const old = retainedRemovedState(state); if(missing) old.hosts = old.hosts.filter(host => host.id !== 'host-a');
    const next = hostRemoval.removeSavedHost(old, 'host-a');
    assert.deepEqual(normalize(next.tasks), normalize([state.tasks[1]]));
    assert.deepEqual(normalize(next.projects), normalize([state.projects[2]]));
    assert.deepEqual(normalize(next.projectNavigation), { collapsedHostIds: ['host-b'], collapsedProjectIds: [state.projects[2].id],
      recentTaskIds: [state.tasks[1].id], pinnedCollapsed: true, globalCollapsed: false });
    assert.equal(hostRemoval.removeSavedHost(next, 'host-a'), next);
  }
});

test('invalid navigation preferences cannot overwrite history and additional fields are not persisted', async () => {
  const h = harness(); const valid = h.model.currentWorkbench();
  for (const projectNavigation of [null, {}, { collapsedHostIds: 'host', collapsedProjectIds: [] },
    { collapsedHostIds: [1], collapsedProjectIds: [] }, { collapsedHostIds: ['a', 'a'], collapsedProjectIds: [] },
    { collapsedHostIds: [], collapsedProjectIds: [], pinnedCollapsed: 'true' }]) {
    await assert.rejects(h.store.save({ ...valid, projectNavigation }), /不完整/);
  }
  valid.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], secret: 'do-not-persist-extra-fields' };
  await h.store.save(valid);
  const restored = await h.restart().load();
  assert.deepEqual(normalize(restored.projectNavigation), { collapsedHostIds: [], collapsedProjectIds: [] });
  assert.ok(!JSON.stringify(h.savedValues()).includes('do-not-persist-extra-fields'));
});


test('loading and saving retain current empty project drafts without deleting user state', async () => {
  const h = harness(); const state = removalFixture(h.model);
  const draft = h.model.newProject('Unconfigured project');
  const archivedDraft = h.model.newProject('Another unconfigured project');
  state.projects.push(draft, archivedDraft); const original = normalize(state);
  h.seed(JSON.stringify(state)); const restored = await h.store.load();
  assert.deepEqual(normalize(restored), original);
  assert.deepEqual(normalize(state), original, 'Loading must not mutate the caller snapshot');
  await h.store.save(state); assert.deepEqual(normalize(await h.restart().load()), original);
  const entries = h.savedEntries(); const manifest = JSON.parse(entries.get('workbench_v1'));
  const raw = Array.from({ length: manifest.count }, (_, i) => entries.get('workbench_v1_' + manifest.generation + '_' + i)).join('');
  assert.ok(JSON.parse(raw).projects.some(project => project.id === draft.id));
  assert.ok(JSON.parse(raw).projects.some(project => project.id === archivedDraft.id));
});


test('schema versions 1 through 4 and unknown versions are rejected without migrations or writes', async () => {
  for(const version of [1,2,3,4,0,6,999]){
    const h=harness();const state=h.model.currentWorkbench();state.version=version;
    h.seed(JSON.stringify(state));const before=h.savedEntries();
    await assert.rejects(h.store.load(), { workbenchFailure: 'version', message: /版本已不再支持.*原有记录已保留/ });
    await assert.rejects(h.store.save(h.model.emptyWorkbench()),/阻止覆盖/);
    assert.deepEqual(h.savedEntries(),before);
  }
});
test('only the current chunk manifest is readable and discarded raw snapshots cannot be overwritten', async () => {
  const h=harness();const raw=JSON.stringify(h.model.currentWorkbench());
  h.seedEntries([['workbench_v1',raw]]);const before=h.savedEntries();
  await assert.rejects(h.store.load(),/版本已不再支持/);
  await assert.rejects(h.store.save(h.model.emptyWorkbench()),/阻止覆盖/);
  assert.deepEqual(h.savedEntries(),before);
});
test('current v5 serialization preserves optional fields without inventing terminal state', async () => {
  const h=harness();const state=h.model.currentWorkbench();
  delete state.hosts[0].credentialId;delete state.workspaces[0].activeTerminalId;
  delete state.workspaces[0].toolsVisible;delete state.projects[0].archived;
  delete state.tasks[0].archived;delete state.projectNavigation;delete state.setupDraft;
  await h.store.save(state);const restored=await h.restart().load();
  assert.deepEqual(normalize(restored),normalize(state));
  assert.equal(restored.workspaces[0].activeTerminalId,undefined);
  assert.equal(restored.projectNavigation,undefined);assert.equal(restored.setupDraft,undefined);
});
test('missing, oversized and malformed chunk manifests block overwrite of the durable snapshot', async () => {
  const validManifest={format:'chunks-v1',generation:'100-1',count:2};
  for(const entries of [
    [['workbench_v1',JSON.stringify(validManifest)],['workbench_v1_100-1_0','partial']],
    [['workbench_v1',JSON.stringify({...validManifest,count:1})],['workbench_v1_100-1_0','x'.repeat(2001)]],
    [['workbench_v1',JSON.stringify({...validManifest,count:0})]],
    [['workbench_v1',JSON.stringify({...validManifest,generation:'../bad'})]],
    [['workbench_v1',17]]
  ]){
    const h=harness();h.seedEntries(entries);const before=h.savedEntries();
    await assert.rejects(h.store.load(),/原有记录已保留/);
    await assert.rejects(h.store.save(h.model.emptyWorkbench()),/阻止覆盖/);
    assert.deepEqual(h.savedEntries(),before);
  }
});

test('attachment metadata survives restart and interrupted uploads become retryable without persisting extra fields', async () => {
  const h = harness(); const state = h.model.currentWorkbench();
  const file = { id: '11111111-1111-4111-a111-111111111111', name: '报告.txt', size: 3, transferred: 1,
    status: 'uploading', remotePath: '', target: 'machine-one', error: '', privateExtra: 'must-not-persist' };
  state.tasks[0].attachments = [file];
  await h.store.save(state); const restored = await h.restart().load();
  assert.equal(restored.tasks[0].attachments[0].status, 'error'); assert.equal(restored.tasks[0].attachments[0].target, 'machine-one');
  assert.equal(restored.tasks[0].attachments[0].privateExtra, undefined);
  restored.tasks[0].attachments[0].status = 'ready'; restored.tasks[0].attachments[0].remotePath = '/home/test/files/report.txt';
  await h.store.save(restored); assert.equal((await h.restart().load()).tasks[0].attachments[0].status, 'ready');
});


test('structured conversation blocks round-trip with execution status and whitelist fields without aliasing live events', async () => {
  const h = harness(); const state = h.model.currentWorkbench();
  state.tasks[0].messages.push({ id: 'agent-structured', role: 'assistant', text: 'Partial answer', time: '12:30',
    runId: 'run-structured', status: 'interrupted', error: 'Execution interrupted', content: [
      { type: 'thinking', text: 'Inspecting configuration', untrustedField: 'discard' },
      { type: 'text', text: 'Partial answer' },
      { type: 'toolCall', toolCallId: 'read-1', toolName: 'read', input: '{"path":"settings.json"}', output: 'read failed', status: 'failed' },
      { type: 'image', mimeType: 'image/png', data: 'cG5n' }
    ] });
  const saved = h.store.save(state);
  state.tasks[0].messages.at(-1).content[0].text = 'Changed after save';
  await saved;
  const restored = await h.restart().load(); const message = restored.tasks[0].messages.at(-1);
  assert.equal(message.runId, 'run-structured'); assert.equal(message.status, 'interrupted');
  assert.equal(message.error, 'Execution interrupted'); assert.equal(message.content[0].text, 'Inspecting configuration');
  assert.equal('untrustedField' in message.content[0], false);
  assert.equal(message.content[2].output, 'read failed'); assert.equal(message.content[2].status, 'failed');
  assert.deepEqual(normalize(message.content[3]), { type: 'image', mimeType: 'image/png', data: 'cG5n' });
  await h.store.save(restored);
  assert.deepEqual(normalize((await h.restart().load()).tasks[0].messages), normalize(restored.tasks[0].messages));
});

test('malformed structured history cannot overwrite the last valid saved conversation', async () => {
  const h = harness(); const original = h.model.currentWorkbench(); await h.store.save(original);
  for (const patch of [
    { content: [{ type: 'thinking', text: 3 }] }, { content: [{ type: 'toolCall', toolCallId: '', toolName: 'bash' }] },
    { content: [{ type: 'text', text: 'ok', output: {} }] }, { status: 'unknown' }, { runId: {} }, { error: [] }
  ]) {
    const state = normalize(original);
    state.tasks[0].messages.push({ id: 'invalid-content', role: 'assistant', text: '', time: '12:30', ...patch });
    await assert.rejects(h.store.save(state));
    assert.deepEqual(normalize(await h.restart().load()), normalize(original));
  }
});


test('fork preview and original draft attachments survive restart with only known fields', async () => {
  const h = harness(); const state = h.model.currentWorkbench(); const task = state.tasks[0];
  const attachment = { id: 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', name: 'notes.txt', size: 1, transferred: 1,
    status: 'ready', remotePath: '/tmp/notes.txt', target: 'host', error: '', privateExtra: 'not-persisted-sentinel' };
  task.draft = 'Edited branch'; task.attachments = [];
  task.forkDraft = { messageId: task.messages[0].id, sourceLabel: task.title, originalDraft: 'Original input',
    originalAttachments: [attachment], privateExtra: 'not-persisted-sentinel' };
  task.messages[0].piEntryId = 'pi-user-entry';
  await h.store.save(state); task.forkDraft.originalDraft = 'Later mutation';
  const loaded = await h.restart().load(); const restored = loaded.tasks[0];
  assert.equal(restored.draft, 'Edited branch'); assert.equal(restored.forkDraft.originalDraft, 'Original input');
  assert.equal(restored.forkDraft.originalAttachments[0].id, attachment.id);
  assert.equal(restored.forkDraft.originalAttachments[0].privateExtra, undefined);
  assert.equal(restored.messages[0].piEntryId, 'pi-user-entry');
  assert.equal(restored.forkDraft.privateExtra, undefined);
  for (const value of h.savedValues()) assert.ok(!value.includes('not-persisted-sentinel'));
});

test('pending fork identity survives restart before RPC routing and cannot point at its own session', async () => {
  const h = harness(); const state = h.model.currentWorkbench(); const source = state.tasks[0]; const target = state.tasks[1];
  source.forkDraft = { messageId: source.messages[0].id, sourceLabel: source.title, originalDraft: 'Original', targetTaskId: target.id };
  target.forkOrigin = { sourceTaskId: source.id, messageId: source.messages[0].id, contextReady: false };
  await h.store.save(state); const restored = await h.restart().load();
  assert.deepEqual(normalize(restored.tasks[1].forkOrigin), normalize(target.forkOrigin));
  assert.equal(restored.tasks[0].forkDraft.targetTaskId, target.id);
  target.forkOrigin.sourceTaskId = target.id; await assert.rejects(h.store.save(state));
  assert.equal((await h.restart().load()).tasks[1].forkOrigin.sourceTaskId, source.id);
});


test('global conversations persist without any host, project or workspace and retain their scope after rename/archive',async()=>{
  const h=harness();const state=h.model.emptyWorkbench();const task=h.model.newGlobalTask();task.draft='未发送草稿';
  state.tasks=[task];state.selectedTaskId=task.id;await h.store.save(state);
  const restored=await h.store.load();assert.equal(restored.tasks[0].scope,'global');assert.equal(restored.tasks[0].draft,'未发送草稿');assert.equal(restored.hosts.length,0);assert.equal(restored.projects.length,0);
  const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':h.model});
  let next=management.renameTask(restored,task.id,'我的全局会话');next=management.setTaskArchived(next,task.id,true);await h.store.save(next);
  next=management.setTaskArchived(await h.store.load(),task.id,false);assert.equal(next.tasks[0].scope,'global');assert.equal(next.selectedTaskId,'');
  await h.store.save(next);assert.equal((await h.store.load()).tasks[0].title,'我的全局会话');
});
test('global scope cannot smuggle an SSH address or project binding into persistence',async()=>{
  const h=harness();const state=h.model.emptyWorkbench();const task=h.model.newGlobalTask();state.tasks=[task];
  for(const key of ['hostId','projectId','locationId','directory','project']) { const invalid=normalize(state);invalid.tasks[0][key]='unexpected';await assert.rejects(h.store.save(invalid),/不完整/); }
  const valid=normalize(state);await h.store.save(valid);assert.equal((await h.store.load()).tasks.length,1);
});

test('project and global pins survive restart and invalid pin data never overwrites history', async () => {
  const h = harness(); const state = h.model.currentWorkbench();
  const global = h.model.newGlobalTask(); global.pinned = true;
  state.tasks[0].pinned = true; state.tasks.push(global);
  await h.store.save(state); const restored = await h.restart().load();
  assert.equal(restored.tasks[0].pinned, true); assert.equal(restored.tasks.find(t => t.id === global.id).pinned, true);
  assert.equal(restored.tasks[1].pinned, undefined);
  const invalid = normalize(restored); invalid.tasks[0].pinned = 'yes';
  await assert.rejects(h.store.save(invalid), /不完整/);
  assert.equal((await h.restart().load()).tasks[0].pinned, true);
  restored.tasks[0].pinned = false; await h.store.save(restored);
  assert.equal((await h.restart().load()).tasks[0].pinned, false);
});

test('pinned disclosure preference round-trips for collapsed, expanded and unconfigured navigation', async () => {
  for (const pinnedCollapsed of [undefined, false, true]) {
    const h = harness(); const state = h.model.currentWorkbench();
    state.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], pinnedCollapsed };
    const before = normalize(state.projectNavigation);
    const saving = h.store.save(state); state.projectNavigation.pinnedCollapsed = !pinnedCollapsed; await saving;
    const restored = await h.restart().load(); assert.deepEqual(normalize(restored.projectNavigation), before);
  }
});

test('remote and global sidebar disclosure preferences survive restart and reject invalid values', async () => {
  for (const value of [undefined, false, true]) {
    const h=harness(); const state=h.model.currentWorkbench();
    state.projectNavigation={collapsedHostIds:[],collapsedProjectIds:[],remoteCollapsed:value,globalCollapsed:value};
    await h.store.save(state);
    assert.deepEqual(normalize((await h.restart().load()).projectNavigation),normalize(state.projectNavigation));
    for (const key of ['remoteCollapsed','globalCollapsed']) {
      await assert.rejects(h.store.save({...state,projectNavigation:{...state.projectNavigation,[key]:'true'}}),/不完整/);
    }
  }
});


test('saving after deletion removes orphan generations without removing the current snapshot or unrelated preferences', async () => {
  const h=harness();const state=h.model.currentWorkbench();await h.store.save(state);
  const entries=h.savedEntries();entries.set('workbench_v1_20-1_0','old deleted conversation');entries.set('unrelated-setting','keep');h.seedEntries(entries);
  state.tasks=state.tasks.slice(1);state.selectedTaskId=state.tasks[0]?.id??'';await h.store.save(state);
  assert.equal(h.savedValues().includes('old deleted conversation'),false);assert.equal(h.savedEntries().get('unrelated-setting'),'keep');
  const manifest=JSON.parse(h.savedEntries().get('workbench_v1'));
  for(const key of h.savedEntries().keys())if(key.startsWith('workbench_v1_'))assert.ok(key.startsWith('workbench_v1_'+manifest.generation+'_'));
  assert.equal((await h.restart().load()).tasks.length,1);
});

test('recent session references and disclosure round-trip without aliasing arrays or changing original history', async () => {
  for (const recentCollapsed of [undefined, false, true]) {
    const h = harness(), state = h.model.currentWorkbench();
    state.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], recentCollapsed,
      recentTaskIds: [state.tasks[1].id, state.tasks[0].id] };
    const before = normalize(state); const saving = h.store.save(state);
    state.projectNavigation.recentTaskIds.reverse(); await saving;
    const restored = await h.restart().load(); assert.deepEqual(normalize(restored), before);
    const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': h.model });
    const renamed = management.renameTask(restored, restored.tasks[0].id, 'Renamed'); await h.store.save(renamed);
    assert.deepEqual(normalize((await h.restart().load()).projectNavigation), before.projectNavigation);
  }
});

test('invalid recent preferences cannot overwrite history and unvisited sessions need no MRU entries', async () => {
  const h = harness(), state = h.model.currentWorkbench(); await h.store.save(state);
  const before = normalize(await h.restart().load());
  for (const recentTaskIds of [null, 'task', [''], [1], ['duplicate', 'duplicate'], new Array(1),
    Array.from({ length: h.model.MAX_RECENT_SESSIONS + 1 }, (_, i) => 'task-' + i)]) {
    await assert.rejects(h.store.save({ ...state, projectNavigation: { collapsedHostIds: [], collapsedProjectIds: [], recentTaskIds } }), /不完整/);
  }
  await assert.rejects(h.store.save({ ...state, projectNavigation: { collapsedHostIds: [], collapsedProjectIds: [], recentCollapsed: 'yes' } }), /不完整/);
  assert.deepEqual(normalize(await h.restart().load()), before);
  assert.equal(before.projectNavigation?.recentTaskIds, undefined);
});

test('deleting session history also drops its stored recent reference without affecting surviving shortcuts', async () => {
  const h = harness(), state = h.model.currentWorkbench(); const deleted = state.tasks[0].id;
  state.projectNavigation = { collapsedHostIds: [], collapsedProjectIds: [], recentTaskIds: state.tasks.map(task => task.id) };
  await h.store.save(state); state.tasks = state.tasks.slice(1); state.selectedTaskId = state.tasks[0].id;
  await h.store.save(state); const restored = await h.restart().load();
  assert.deepEqual(normalize(restored.projectNavigation.recentTaskIds), [state.tasks[0].id]);
  assert.ok(!restored.projectNavigation.recentTaskIds.includes(deleted));
});


test('existing project archive groups consolidate into individual sessions without losing histories or pruning empty bindings', async () => {
  const h = harness(), state = removalFixture(h.model), project = state.projects[0];
  project.archived = true; state.tasks[0].archived = false; state.tasks[0].pinned = true;
  const empty = { ...h.model.newProject('Empty saved group'), archived: true }; state.projects.push(empty);
  const before = normalize(state); h.seed(JSON.stringify(state)); const restored = await h.store.load();
  assert.equal(restored.projects.find(item => item.id === project.id).archived, undefined);
  assert.equal(restored.projects.some(item => item.id === empty.id), true);
  assert.equal(restored.tasks[0].archived, true); assert.equal(restored.tasks[0].pinned, false);
  assert.deepEqual(normalize(restored.tasks[0].messages), before.tasks[0].messages);
  assert.equal(restored.tasks[0].draft, before.tasks[0].draft);
  assert.deepEqual(normalize(state), before);
  await h.store.save(restored); const again = await h.restart().load();
  assert.deepEqual(normalize(again), normalize(restored));
});

test('deletion stages and original SSH identity survive saves/restart and cannot be mutated through an earlier snapshot', async () => {
  for (const stage of ['remote_pending', 'local_pending']) {
    const h = harness(), state = h.model.currentWorkbench(), task = state.tasks[0];
    task.archived = true; state.selectedTaskId = state.tasks[1].id;
    task.deletion = { stage, hostname: 'original.local', port: 2222, username: 'original' };
    const progress = normalize(task.deletion); const saving = h.store.save(state); task.deletion.hostname = 'mutated.local'; await saving;
    const restored = await h.restart().load(); assert.deepEqual(normalize(restored.tasks[0].deletion), progress);
    const management = loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', {'./WorkbenchModels': h.model});
    assert.throws(() => management.setTaskArchived(restored, task.id, false), /继续清理/);
    const copy = management.copyTaskSession(restored.tasks[0]); copy.deletion.stage = 'local_pending';
    assert.equal(restored.tasks[0].deletion.stage, stage);
  }
});
test('malformed or nonarchived deletion progress cannot overwrite the saved workbench', async () => {
  const h = harness(), original = h.model.currentWorkbench(); await h.store.save(original);
  for (const deletion of [{ stage: 'unknown' }, { stage: 'remote_pending' }, { stage: 'local_pending', port: 22 },
    { stage: 'local_pending', hostname: 'host', port: 70000, username: 'me' }]) {
    const invalid = normalize(original); invalid.tasks[0].archived = true; invalid.tasks[0].deletion = deletion;
    await assert.rejects(h.store.save(invalid)); assert.deepEqual(normalize(await h.restart().load()), normalize(original));
  }
  const invalid = normalize(original); invalid.tasks[0].deletion = { stage: 'local_pending' }; await assert.rejects(h.store.save(invalid));
});

test('archiving and deleting the final phone conversation retains the shared workspace and terminal tabs',async()=>{
  const h=harness(),state=h.model.emptyWorkbench(),task=h.model.newGlobalTask();
  const management=loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets',{'./WorkbenchModels':h.model});
  state.tasks=[task];state.selectedTaskId=task.id;state.workspaces=[h.model.addTool(h.model.newWorkspace('','/workspace'),'terminal')];
  state.workspaces[0].toolsVisible=true;const expected=normalize(state.workspaces);
  const archived=management.setTaskArchived(state,task.id,true);assert.deepEqual(normalize(archived.workspaces),expected);
  const deleted=management.deleteArchivedTask(archived,task.id);assert.equal(deleted.tasks.length,0);assert.deepEqual(normalize(deleted.workspaces),expected);
  await h.store.save(deleted);assert.deepEqual(normalize((await h.restart().load()).workspaces),expected);
});

test('worktree task survives restart with its logical project and independent tools directory', async()=>{
  const h=harness(),state=h.model.currentWorkbench(),task=state.tasks[0];
  task.projectDirectory=task.directory;task.directory='/agentgo/worktrees/task';
  task.workspace={mode:'worktree',sourceCwd:'/source/project',sourceRoot:'/source/project',root:task.directory,branch:'agentgo/task',targetBranch:'main',baseCommit:'a'.repeat(40),autoMerge:true,state:'attention',message:'Need a decision',receipt:{private:true}};
  await h.store.save(state);
  const saved=await h.restart().load(),restored=saved.tasks.find(item=>item.id===task.id);
  assert.equal(restored.directory,task.directory);assert.equal(restored.projectDirectory,task.projectDirectory);
  assert.equal(restored.projectId,task.projectId);assert.equal(restored.workspace.state,'attention');
  assert.equal(restored.workspace.receipt,undefined);
  restored.projectDirectory='/wrong/project';await assert.rejects(h.store.save(saved));
});
