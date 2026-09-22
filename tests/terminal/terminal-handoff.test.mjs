import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const setup = loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model });
const handoff = loadEts('entry/src/main/ets/features/terminal/model/TerminalHandoff.ets', { '../../../core/workspace/WorkbenchModels': model });
const plain = value => JSON.parse(JSON.stringify(value));
function prepared() {
  const state = model.emptyWorkbench();
  state.hosts.push({ id: 'host', name: 'Mac mini', hostname: 'example.test', username: 'dev', port: 22, authentication: 'privateKey' });
  const result = setup.finishSetup(state, { ...setup.emptySetup(), hostId: 'host', directory: '~/work', prompt: '' });
  // Exercise compatibility with older workspaces containing an unused terminal placeholder.
  const workspace = result.workspaces[0];
  result.workspaces[0] = model.addTool({ ...workspace, tabs: [], activeTabId: '' }, 'terminal');
  return result;
}

test('a proven fresh placeholder is replaced by the live SSH terminal without changing task identity', () => {
  const state = prepared(), before = plain(state), oldId = state.workspaces[0].tabs[0].id;
  const result = handoff.attachSetupTerminal(state, 'direct-live', []);
  assert.equal(result.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(plain(result.tasks), before.tasks);
  assert.equal(result.workspaces[0].tabs.length, 1);
  assert.equal(result.workspaces[0].tabs[0].id, 'direct-live');
  assert.equal(result.workspaces[0].tabs[0].label, '终端 1');
  assert.equal(result.workspaces[0].activeTerminalId, 'direct-live');
  assert.equal(result.workspaces[0].activeTabId, 'direct-live');
  assert.equal(result.workspaces[0].toolsVisible, true);
  assert.equal(state.workspaces[0].tabs[0].id, oldId);
  assert.deepEqual(plain(state), before);
});

test('existing idle terminals survive unless the caller explicitly proves the workspace was just created', () => {
  for (const usePriorIds of [false, true]) {
    const state = prepared(), workspace = state.workspaces[0], original = plain(workspace.tabs[0]);
    const result = usePriorIds ? handoff.attachSetupTerminal(state, 'direct-live', [workspace.id]) : handoff.attachSetupTerminal(state, 'direct-live');
    assert.equal(result.workspaces[0].tabs.length, 2);
    assert.deepEqual(plain(result.workspaces[0].tabs[0]), original);
    assert.equal(result.workspaces[0].tabs[1].label, '终端 2');
  }
});

test('a newly created workspace that has already been used also retains its terminal', () => {
  for (const change of [workspace => { workspace.tabs[0].input = 'pwd'; }, workspace => { workspace.tabs[0].output = 'history'; },
    workspace => { workspace.toolsVisible = true; }, workspace => { workspace.tabs[0].label = 'Build server'; }]) {
    const state = prepared(); change(state.workspaces[0]);
    assert.equal(handoff.attachSetupTerminal(state, 'direct-live', []).workspaces[0].tabs.length, 2);
  }
});

test('reattaching the same terminal is idempotent and conflicts do not mutate state', () => {
  const state = prepared();
  const attached = handoff.attachSetupTerminal(state, 'direct-live', []);
  const twice = handoff.attachSetupTerminal(attached, 'direct-live', []);
  assert.equal(twice.workspaces[0].tabs.length, 1);
  const other = model.newWorkspace('host', '~/other');
  other.tabs[0].id = 'foreign-live'; other.activeTabId = 'foreign-live'; other.activeTerminalId = 'foreign-live';
  attached.workspaces.push(other);
  const before = plain(attached);
  assert.throws(() => handoff.attachSetupTerminal(attached, 'foreign-live'), /其他工作区/);
  assert.deepEqual(plain(attached), before);
  assert.throws(() => handoff.attachSetupTerminal(model.emptyWorkbench(), 'live'), /选择/);
  assert.throws(() => handoff.attachSetupTerminal(state, ''), /标识/);
});
