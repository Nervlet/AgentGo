import assert from 'node:assert/strict';
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { dirname, join, resolve } from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { runInNewContext } from 'node:vm';
import { loadEts } from './helpers/ets-loader.mjs';

const hostRemoval = loadEts('entry/src/main/ets/model/HostRemoval.ets');

const root = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const require = createRequire(import.meta.url);
const candidates = [
  process.env.NERVLET_TYPESCRIPT,
  join(root, 'node_modules/typescript/lib/typescript.js'),
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js',
  '/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor-ohos-plugin/node_modules/typescript/lib/typescript.js'
].filter(Boolean);
const compilerPath = candidates.find(existsSync);
if (!compilerPath) {
  throw new Error('TypeScript 未找到。将 NERVLET_TYPESCRIPT 指向已有的 typescript/lib/typescript.js 后重新运行。');
}
const ts = require(compilerPath);

function compile(relativePath) {
  const result = ts.transpileModule(readFileSync(join(root, relativePath), 'utf8'), {
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 },
    reportDiagnostics: true,
    fileName: relativePath.replace(/\.ets$/, '.ts')
  });
  const errors = result.diagnostics.filter(diagnostic => diagnostic.category === ts.DiagnosticCategory.Error);
  assert.equal(errors.length, 0, `TypeScript syntax errors in ${relativePath}`);
  return result.outputText;
}

// Execute the actual model/store sources; only the native Preferences API is mocked.
const modelCode = compile('entry/src/main/ets/model/WorkbenchModels.ets');
const fixtureCode = compile('tests/fixtures/WorkbenchDemo.ts');
const storeCode = compile('entry/src/main/ets/service/WorkbenchStore.ets');
const onboardingCode = compile('entry/src/main/ets/model/Onboarding.ets');
const normalize = value => JSON.parse(JSON.stringify(value));

function harness() {
  let values = new Map();
  let durable = new Map();
  let failAfterFlushes = 0;
  const preferences = {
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
  runInNewContext(modelCode, { exports: modelModule.exports });
  const model = modelModule.exports;
  const fixtureModule = { exports: {} };
  runInNewContext(fixtureCode, { exports: fixtureModule.exports, require() { return model; } });
  Object.assign(model, fixtureModule.exports);
  const onboardingModule = { exports: {} };
  runInNewContext(onboardingCode, { exports: onboardingModule.exports,
    require(specifier) {
      if (specifier === './WorkbenchModels') return model;
      throw new Error(specifier);
    }
  });
  const onboarding = onboardingModule.exports;
  const storeModule = { exports: {} };
  runInNewContext(storeCode, {
    exports: storeModule.exports,
    require(specifier) {
      if (specifier === '@kit.ArkData') {
        return { preferences: { getPreferences: async () => preferences } };
      }
      if (specifier === '../model/WorkbenchModels') return model;
      if (specifier === '../model/Onboarding') return onboarding;
      throw new Error(`Unexpected runtime dependency: ${specifier}`);
    }
  });
  const makeStore = () => new storeModule.exports.WorkbenchStore({});
  return {
    model, onboarding,
    store: makeStore(),
    seed(raw) {
      values = new Map([['workbench_v1', raw]]);
      durable = new Map(values);
    },
    failFlush(number) { failAfterFlushes = number; },
    restart() {
      values = new Map(durable);
      return makeStore();
    },
    savedValues() { return Array.from(durable.values()); }
  };
}

function legacySnapshot(state) {
  const old = normalize(state);
  old.version = 1;
  delete old.projects;
  for (const task of old.tasks) { delete task.projectId; delete task.locationId; }
  return old;
}

test('first launch is empty; demo state is opt-in and round-trips', async () => {
  const { model, store } = harness();
  assert.deepEqual(normalize(await store.load()), normalize(model.emptyWorkbench()));
  const demo = model.demoWorkbench();
  assert.equal(demo.hosts[0].isDemo, true);
  assert.equal(demo.tasks.length, 2);
  assert.equal(demo.workspaces.length, 1);
  assert.deepEqual(normalize(demo.workspaces[0].tabs.map(tab => tab.kind)),
    ['diff', 'terminal', 'terminal', 'git', 'tree']);
  await store.save(demo);
  assert.deepEqual(normalize(await store.load()), normalize(demo));
});

test('leaving the demo keeps home selected after restart and preserves demo progress', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  state.tasks[0].draft = '退出后继续保留的草稿';
  state.tasks[0].approval = 'allowed';
  state.workspaces[0].tabs[1].output = 'saved terminal history';
  state.selectedTaskId = '';
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.selectedTaskId, '', 'Retained demo data must not reopen the demo on launch');
  assert.deepEqual(normalize(restored), normalize(state));
  restored.selectedTaskId = restored.tasks[0].id;
  await h.store.save(restored);
  const reopened = await h.restart().load();
  assert.equal(reopened.selectedTaskId, state.tasks[0].id);
  assert.equal(reopened.tasks[0].draft, state.tasks[0].draft);
  assert.equal(reopened.tasks[0].approval, 'allowed');
  assert.equal(reopened.workspaces[0].tabs[1].output, 'saved terminal history');
});

test('tasks keep independent drafts while the same project shares terminal state', async () => {
  const { model, store } = harness();
  const state = model.demoWorkbench();
  state.tasks[0].draft = '第一项任务的草稿';
  state.tasks[1].draft = '第二项任务的草稿';
  const firstKey = model.workspaceKey(state.tasks[0].hostId, state.tasks[0].directory);
  const secondKey = model.workspaceKey(state.tasks[1].hostId, state.tasks[1].directory);
  assert.equal(firstKey, secondKey);
  const terminal = state.workspaces[0].tabs.find(tab => tab.kind === 'terminal');
  terminal.input = 'git status';
  terminal.output = 'existing command history';
  state.selectedTaskId = state.tasks[1].id;
  await store.save(state);
  const restored = await store.load();
  assert.equal(restored.selectedTaskId, state.tasks[1].id);
  assert.equal(restored.tasks[0].draft, '第一项任务的草稿');
  assert.equal(restored.tasks[1].draft, '第二项任务的草稿');
  assert.equal(restored.workspaces[0].id, secondKey);
  assert.equal(restored.workspaces[0].tabs.find(tab => tab.id === terminal.id).input, 'git status');
  assert.equal(restored.workspaces[0].tabs.find(tab => tab.id === terminal.id).output, 'existing command history');
});

test('terminals can multiply; other tool kinds activate the existing tab without mutating the input', () => {
  const { model } = harness();
  const initial = model.newWorkspace('host-1', '~/project');
  let workspace = model.addTool(initial, 'terminal');
  workspace = model.addTool(workspace, 'terminal');
  assert.equal(initial.tabs.length, 1);
  assert.deepEqual(normalize(workspace.tabs.map(tab => tab.label)), ['终端 1', '终端 2', '终端 3']);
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

test('a long Unicode conversation and terminal history survive the SDK string limit', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  state.tasks[0].draft = '长文本🙂'.repeat(12000);
  state.tasks[0].messages[0].text = '用户要求🧑‍💻'.repeat(5000);
  state.workspaces[0].tabs[1].output = 'build output\n'.repeat(4000);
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
  const state = h.model.demoWorkbench();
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
  const state = model.demoWorkbench();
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

test('malformed, dangling, duplicate and incomplete snapshots return an empty workbench', async () => {
  const h = harness();
  const base = normalize(h.model.demoWorkbench());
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
    assert.deepEqual(normalize(await h.store.load()), normalize(h.model.emptyWorkbench()));
  }
});

test('legacy single-value JSON remains readable', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  h.seed(JSON.stringify(legacySnapshot(state)));
  assert.deepEqual(normalize(await h.store.load()), normalize(state));
});

test('valid tasks with missing workspaces recover one stable workspace per project', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  state.workspaces = [];
  h.seed(JSON.stringify(state));
  const restored = await h.store.load();
  assert.equal(restored.tasks.length, 2);
  assert.equal(restored.workspaces.length, 1, 'Tasks in the same project must share the recovered workspace');
  const workspace = restored.workspaces[0];
  assert.equal(workspace.id, h.model.workspaceKey(state.tasks[0].hostId, state.tasks[0].directory));
  assert.equal(workspace.tabs.length, 1);
  assert.equal(workspace.activeTabId, workspace.tabs[0].id);
  assert.equal(workspace.tabs[0].output, '', 'Recovery must not inject demo command output');
  await h.store.save(restored);
  assert.deepEqual(normalize(await h.restart().load()), normalize(restored));
});

test('workspace recovery preserves existing terminals and adds only missing projects', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  const previousWorkspace = normalize(state.workspaces[0]);
  state.tasks.push(h.model.newTask(state.hosts[0], 'Other project', 'other', '~/other'));
  h.seed(JSON.stringify(legacySnapshot(state)));
  const restored = await h.store.load();
  assert.equal(restored.workspaces.length, 2);
  assert.deepEqual(normalize(restored.workspaces[0]), previousWorkspace);
  assert.equal(restored.workspaces[1].id, h.model.workspaceKey(state.hosts[0].id, '~/other'));
});

for (const failingFlush of [1, 2]) {
  test(`interruption at snapshot flush ${failingFlush} preserves the previously durable workbench`, async () => {
    const h = harness();
    const state = h.model.demoWorkbench();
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
  const state = model.demoWorkbench();
  await assert.rejects(store.save({ ...normalize(state), selectedTaskId: 'missing' }));
  await store.save(state);
  assert.equal((await store.load()).selectedTaskId, state.selectedTaskId);
});

test('real-host models remain idle; demo commands are explicitly local output', () => {
  const { model } = harness();
  const host = {
    id: 'real-host', name: 'my-host', hostname: 'example.local', port: 22,
    username: 'dev', authentication: 'privateKey', isDemo: false
  };
  const task = model.newTask(host, 'My task', 'project', '~/project');
  assert.equal(task.status, 'idle');
  assert.equal(task.approval, 'none');
  assert.equal(task.messages.length, 0);
  assert.equal(model.newWorkspace(host.id, task.directory).tabs[0].output, '');
  assert.match(model.runDemoCommand('npm test', task.directory), /未在远程执行/);
  assert.match(model.runDemoCommand('unsupported command', task.directory), /命令未执行/);
});


test('one project binds several machines and directories with isolated terminal history', async () => {
  const h = harness();
  const host = { id: 'mac', name: 'Mac', hostname: 'mac.local', port: 22, username: 'dev', authentication: 'privateKey', isDemo: false };
  const linux = { ...host, id: 'linux', name: 'Linux', hostname: 'linux.local' };
  let project = h.model.newProject('Product', false);
  project = h.model.bindProjectLocation(project, host, '~/web/', 'Frontend');
  project = h.model.bindProjectLocation(project, host, '~/api', 'API');
  project = h.model.bindProjectLocation(project, linux, '~/web', 'Linux checkout');
  assert.equal(project.locations.length, 3);
  assert.equal(project.locations[0].directory, '~/web');
  assert.equal(project.defaultLocationId, project.locations[0].id);
  const state = h.model.emptyWorkbench();
  state.hosts = [host, linux]; state.projects = [project];
  state.tasks = project.locations.map((location, index) =>
    h.model.newProjectTask(project, location, state.hosts.find(item => item.id === location.hostId), 'Task ' + index));
  state.workspaces = state.tasks.map((task, index) => {
    const workspace = h.model.newWorkspace(task.hostId, task.directory);
    workspace.tabs[0].output = 'history ' + index;
    workspace.tabs[0].input = 'draft ' + index;
    return workspace;
  });
  state.selectedTaskId = state.tasks[2].id;
  assert.equal(new Set(state.workspaces.map(workspace => workspace.id)).size, 3);
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.deepEqual(normalize(restored), normalize(state));
  assert.deepEqual(normalize(restored.workspaces.map(workspace => workspace.tabs[0].output)), ['history 0', 'history 1', 'history 2']);
});

test('same path bindings deduplicate while different machines stay distinct', () => {
  const { model } = harness();
  const host = model.demoWorkbench().hosts[0];
  let project = model.newProject('demo', true);
  project = model.bindProjectLocation(project, host, ' ~/app/ ', 'App');
  const duplicate = model.bindProjectLocation(project, host, '~/app', 'Another label');
  assert.equal(duplicate.locations.length, 1);
  assert.equal(duplicate.defaultLocationId, project.defaultLocationId);
  assert.equal(project.locations[0].label, 'App');
  assert.equal(model.bindProjectLocation(project, { ...host, id: 'second' }, '~/app').locations.length, 2);
  for (const badPath of ['relative/path', '', '~/app\ncommand', '/app\0x']) {
    assert.throws(() => model.bindProjectLocation(project, host, badPath));
  }
  assert.equal(model.normalizeDirectory('/'), '/');
  assert.equal(model.normalizeDirectory('~/'), '~/');
});

test('project rename and new default preserve existing session execution locations', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  const taskBefore = normalize(state.tasks[0]);
  const tabsBefore = normalize(state.workspaces);
  let project = h.model.bindProjectLocation(state.projects[0], state.hosts[0], '~/another', 'Second');
  project.name = 'Renamed'; project.defaultLocationId = project.locations[1].id;
  state.projects = [project];
  state.tasks.forEach(task => { task.project = project.name; });
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.tasks[0].projectId, taskBefore.projectId);
  assert.equal(restored.tasks[0].locationId, taskBefore.locationId);
  assert.equal(restored.tasks[0].hostId, taskBefore.hostId);
  assert.equal(restored.tasks[0].directory, taskBefore.directory);
  assert.deepEqual(normalize(restored.workspaces), tabsBefore);
  const next = h.model.newProjectTask(project, project.locations[1], state.hosts[0], 'Next');
  assert.equal(next.directory, '~/another');
});

test('legacy projects group across machines while demo and real projects remain separated', async () => {
  const h = harness();
  const old = legacySnapshot(h.model.demoWorkbench());
  const realHost = { ...old.hosts[0], id: 'real-host', isDemo: false };
  const otherDemoHost = { ...old.hosts[0], id: 'demo-linux' };
  old.hosts.push(realHost, otherDemoHost);
  old.tasks.push(h.model.newTask(otherDemoHost, 'Linux task', 'Nervlet Web', '/srv/app'));
  old.tasks.push(h.model.newTask(realHost, 'Real task', 'Nervlet Web', '/srv/app'));
  old.tasks[0].draft = 'Keep my draft'; old.workspaces[0].tabs[1].output = 'Keep terminal history';
  h.seed(JSON.stringify(old));
  const migrated = await h.store.load();
  assert.equal(migrated.version, 2);
  assert.equal(migrated.projects.length, 2);
  assert.equal(migrated.projects.find(project => project.isDemo).locations.length, 2);
  assert.equal(migrated.tasks[0].projectId, migrated.tasks[2].projectId);
  assert.notEqual(migrated.tasks[0].projectId, migrated.tasks[3].projectId);
  assert.deepEqual(normalize(migrated.tasks.map(task => task.id)), old.tasks.map(task => task.id));
  assert.equal(migrated.tasks[0].draft, 'Keep my draft');
  assert.equal(migrated.workspaces[0].tabs[1].output, 'Keep terminal history');
  assert.equal(migrated.selectedTaskId, old.selectedTaskId);
  await h.store.save(migrated);
  assert.deepEqual(normalize(await h.restart().load()), normalize(migrated));
});

test('project validation rejects dangling, cross-project and cross-demo execution bindings', async () => {
  const h = harness();
  const valid = normalize(h.model.demoWorkbench());
  const changes = [
    state => { state.tasks[0].projectId = 'missing'; },
    state => { state.tasks[0].locationId = 'missing'; },
    state => { state.tasks[0].directory = '/different'; },
    state => { state.projects[0].defaultLocationId = 'missing'; },
    state => { state.projects[0].locations[0].hostId = 'missing'; },
    state => { state.projects[0].isDemo = false; },
    state => { state.projects.push(normalize(state.projects[0])); },
    state => { state.projects[0].locations.push(normalize(state.projects[0].locations[0])); }
  ];
  for (const mutate of changes) {
    const state = normalize(valid); mutate(state);
    await assert.rejects(h.store.save(state));
    h.seed(JSON.stringify(state));
    assert.deepEqual(normalize(await h.store.load()), normalize(h.model.emptyWorkbench()));
  }
  const project = valid.projects[0], host = valid.hosts[0];
  assert.throws(() => h.model.newProjectTask(project, { ...project.locations[0], directory: '/wrong' }, host, 'Bad'));
  assert.throws(() => h.model.bindProjectLocation(project, { ...host, isDemo: false }, '/real'));
});

test('a project without sessions and projects with equal names retain separate identities', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  let another = h.model.newProject(state.projects[0].name, true);
  another = h.model.bindProjectLocation(another, state.hosts[0], '~/another');
  state.projects.push(another);
  await h.store.save(state);
  const restored = await h.restart().load();
  assert.equal(restored.projects.length, 2);
  assert.notEqual(restored.projects[0].id, restored.projects[1].id);
  assert.equal(restored.tasks.filter(task => task.projectId === another.id).length, 0);
});


test('new sessions always use pi and historical agent records remain readable without changes', async () => {
  const h = harness();
  const sample = h.model.demoWorkbench();
  assert.ok(sample.tasks.every(task => task.agent === 'pi'));
  const project = sample.projects[0];
  const task = h.model.newProjectTask(project, project.locations[0], sample.hosts[0], 'Built-in pi task');
  assert.equal(task.agent, 'pi');
  for (const version of [1, 2]) {
    for (const agent of ['Codex', 'Claude Code', 'OpenCode']) {
      const history = version === 1 ? legacySnapshot(sample) : normalize(sample);
      history.tasks[0].agent = agent;
      history.tasks[0].title = 'Original ' + agent + ' conversation';
      history.tasks[0].draft = 'Keep this draft';
      history.tasks[0].messages[0].text = 'Original message mentioning ' + agent;
      const originalTask = normalize(history.tasks[0]);
      h.seed(JSON.stringify(history));
      const restored = await h.store.load();
      assert.equal(restored.tasks[0].agent, agent);
      assert.equal(restored.tasks[0].title, originalTask.title);
      assert.equal(restored.tasks[0].draft, originalTask.draft);
      assert.equal(restored.tasks[0].hostId, originalTask.hostId);
      assert.equal(restored.tasks[0].directory, originalTask.directory);
      assert.deepEqual(normalize(restored.tasks[0].messages), originalTask.messages);
      await h.store.save(restored);
      assert.deepEqual(normalize(await h.restart().load()), normalize(restored));
    }
  }
});


test('the rail keeps four permanent destinations while all terminal sessions retain their own data', () => {
  const { model } = harness();
  let workspace = model.demoWorkbench().workspaces[0];
  for (let i = 0; i < 4; i += 1) workspace = model.addTool(workspace, 'terminal');
  const original = normalize(workspace.tabs);
  const rail = model.toolRailEntries();
  assert.equal(rail.filter(entry => entry.kind === 'terminal').length, 1);
  assert.equal(rail[0].id, model.TERMINAL_GROUP_ID);
  assert.equal(rail[0].label, '终端');
  assert.equal(workspace.tabs.filter(tab => tab.kind === 'terminal').length, 6);
  assert.deepEqual(normalize(workspace.tabs), original);
  assert.deepEqual(normalize(rail.map(entry => entry.kind)), ['terminal', 'git', 'diff', 'tree']);
});

test('returning to the terminal group restores the last terminal after other tools and restart', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  const first = state.workspaces[0].tabs.find(tab => tab.kind === 'terminal');
  const second = state.workspaces[0].tabs.filter(tab => tab.kind === 'terminal')[1];
  first.input = 'pwd'; second.input = 'git status'; second.output = 'second terminal output';
  let workspace = h.model.activateTool(state.workspaces[0], second.id);
  workspace = h.model.activateTool(workspace, workspace.tabs.find(tab => tab.kind === 'tree').id);
  state.workspaces = [workspace];
  await h.store.save(state);
  const restored = await h.restart().load();
  const selected = h.model.activateTool(restored.workspaces[0], h.model.TERMINAL_GROUP_ID);
  assert.equal(selected.activeTabId, second.id);
  assert.equal(selected.activeTerminalId, second.id);
  assert.equal(selected.tabs.find(tab => tab.id === first.id).input, 'pwd');
  assert.equal(selected.tabs.find(tab => tab.id === second.id).input, 'git status');
  assert.equal(selected.tabs.find(tab => tab.id === second.id).output, 'second terminal output');
});

test('closing terminals stays inside their group; closing the last leaves a persistent empty group', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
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
  assert.equal(reopened.tabs.find(tab => tab.id === reopened.activeTabId).output, '');
});

test('closing an inactive terminal preserves the visible tool and other sessions', () => {
  const { model } = harness();
  let workspace = model.demoWorkbench().workspaces[0];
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

test('legacy flat terminal tabs load without lost IDs, drafts, output or selected terminal', async () => {
  const h = harness();
  for (const version of [1, 2]) {
    const state = version === 1 ? legacySnapshot(h.model.demoWorkbench()) : normalize(h.model.demoWorkbench());
    const terminals = state.workspaces[0].tabs.filter(tab => tab.kind === 'terminal');
    terminals[0].input = 'draft one'; terminals[1].output = 'history two';
    state.workspaces[0].activeTabId = terminals[1].id;
    delete state.workspaces[0].activeTerminalId;
    const before = normalize(state.workspaces[0]);
    h.seed(JSON.stringify(state));
    const restored = await h.store.load();
    assert.equal(restored.workspaces[0].activeTabId, terminals[1].id);
    assert.equal(restored.workspaces[0].activeTerminalId, terminals[1].id);
    assert.deepEqual(normalize(restored.workspaces[0].tabs), before.tabs);
    await h.store.save(restored);
    assert.deepEqual(normalize(await h.restart().load()), normalize(restored));
  }
});

test('terminal selection is scoped to its workspace and cannot point at a different tool kind', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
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
runInNewContext(compile('entry/src/main/ets/model/OverlayNavigation.ets'), { exports: overlayModule.exports });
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
runInNewContext(compile('entry/src/main/ets/model/SettingsNavigation.ets'), { exports: settingsPageModule.exports });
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
  const state = h.model.demoWorkbench();
  state.setupDraft = { step: 99, hostname: 'bad' };
  h.seed(JSON.stringify(state));
  const restored = await h.store.load();
  assert.equal(restored.tasks.length, state.tasks.length);
  assert.equal(restored.selectedTaskId, state.selectedTaskId);
  assert.equal(restored.setupDraft, undefined);
});

test('setup completion reuses project location and workspace, preserves tasks and creates an unsent pi draft', async () => {
  const h = harness();
  const state = h.model.demoWorkbench();
  const host = { id: 'real', name: 'Dev', hostname: 'dev.local', port: 22, username: 'dev', authentication: 'privateKey', isDemo: false };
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

test('setup rejects missing or demo machines, invalid paths, blank tasks and invalid ports', () => {
  const h = harness();
  const draft = { ...h.onboarding.emptySetup(), hostId: 'demo-mac-mini', directory: '~/app', prompt: 'task' };
  assert.throws(() => h.onboarding.finishSetup(h.model.demoWorkbench(), draft));
  for (const directory of ['', 'relative/app', '/app\nother', '/app\0other']) {
    assert.ok(h.onboarding.setupDirectoryError(directory));
  }
  assert.equal(h.onboarding.setupDirectoryError('~/my project'), '');
  const state = h.model.emptyWorkbench();
  state.hosts.push({ id: 'real', name: 'Dev', hostname: 'dev.local', username: 'dev', port: 22, authentication: 'privateKey', isDemo: false });
  assert.throws(() => h.onboarding.finishSetup(state, { ...draft, hostId: 'real', prompt: '   ' }));
  assert.throws(() => h.onboarding.finishSetup(state, { ...draft, hostId: 'real', directory: 'relative' }));
  for (const port of ['0', '65536', '22.5', 'abc']) {
    assert.ok(h.onboarding.setupHostError({ ...draft, hostname: 'dev.local', username: 'dev', port }));
  }
  assert.equal(h.onboarding.setupHostError({ ...draft, hostname: 'dev.local', username: 'dev', port: '22' }), '');
});


function removalFixture(model) {
  const a = { id: 'host-a', name: 'A', hostname: 'a.local', username: 'dev', port: 22, authentication: 'privateKey', credentialId: 'shared-key', isDemo: false };
  const b = { ...a, id: 'host-b', name: 'B', hostname: 'b.local' };
  let shared = model.bindProjectLocation(model.newProject('Shared', false), a, '~/one');
  shared = model.bindProjectLocation(shared, b, '~/two');
  const onlyA = model.bindProjectLocation(model.newProject('Only A', false), a, '~/three');
  const taskA = model.newProjectTask(shared, shared.locations[0], a, 'A task');
  taskA.messages.push({ id: 'a-message', role: 'user', text: 'A history', time: 'now' });
  const taskB = model.newProjectTask(shared, shared.locations[1], b, 'B task');
  taskB.messages.push({ id: 'b-message', role: 'user', text: 'B history', time: 'now' });
  const wsA = model.addTool(model.newWorkspace(a.id, '~/one'), 'terminal');
  return { version: 2, hosts: [a, b], projects: [shared, onlyA], tasks: [taskA, taskB],
    workspaces: [wsA, model.newWorkspace(b.id, '~/two')], selectedTaskId: taskA.id,
    setupDraft: { step: 2, hostId: a.id, hostname: a.hostname, username: 'dev', port: '22', directory: '~/one', prompt: 'draft' } };
}

test('host deletion reports exactly the affected locations, local sessions and terminal IDs', () => {
  const { model } = harness(); const state = removalFixture(model);
  const impact = hostRemoval.hostRemovalImpact(state, 'host-a');
  assert.deepEqual(normalize(impact.projectNames), ['Shared', 'Only A']);
  assert.equal(impact.locationCount, 2); assert.equal(impact.taskCount, 1);
  assert.deepEqual(normalize(impact.terminalIds), normalize(state.workspaces[0].tabs.map(tab => tab.id)));
});

test('confirmed host deletion keeps projects, unrelated histories and shared credential bindings across restart', async () => {
  const h = harness(); const state = removalFixture(h.model); const before = normalize(state);
  await h.store.save(state);
  const next = hostRemoval.removeSavedHost(state, 'host-a');
  assert.deepEqual(normalize(state), before, 'the proposal does not mutate the current state');
  assert.deepEqual(normalize(next.hosts), [before.hosts[1]]);
  assert.equal(next.hosts[0].credentialId, 'shared-key');
  assert.equal(next.projects.length, 2);
  assert.equal(next.projects[0].defaultLocationId, state.projects[0].locations[1].id);
  assert.deepEqual(normalize(next.projects[1].locations), []);
  assert.equal(next.projects[1].defaultLocationId, '');
  assert.deepEqual(normalize(next.tasks), [before.tasks[1]]);
  assert.deepEqual(normalize(next.workspaces), [before.workspaces[1]]);
  assert.equal(next.selectedTaskId, state.tasks[1].id);
  assert.equal(next.setupDraft, undefined);
  await h.store.save(next);
  assert.deepEqual(normalize(await h.restart().load()), normalize(next));
});

test('deleting the last connection preserves empty project shells and allows an empty home after restart', async () => {
  const h = harness(); const state = removalFixture(h.model);
  const next = hostRemoval.removeSavedHost(hostRemoval.removeSavedHost(state, 'host-a'), 'host-b');
  assert.equal(next.hosts.length, 0); assert.equal(next.tasks.length, 0); assert.equal(next.workspaces.length, 0);
  assert.equal(next.projects.length, 2); assert.equal(next.selectedTaskId, '');
  assert.ok(next.projects.every(project => project.locations.length === 0 && project.defaultLocationId === ''));
  await h.store.save(next); assert.deepEqual(normalize(await h.restart().load()), normalize(next));
  assert.equal(hostRemoval.removeSavedHost(next, 'not-found'), next);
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
