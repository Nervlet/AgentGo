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
  return setup.finishSetup(state, { ...setup.emptySetup(), hostId: 'host', directory: '~/work', prompt: '' });
}

test('setup attaches the live SSH terminal without replacing task identity or existing tools', () => {
  const state = prepared(), before = plain(state);
  const result = handoff.attachSetupTerminal(state, 'direct-live');
  assert.equal(result.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(plain(result.tasks), before.tasks);
  assert.deepEqual(plain(result.workspaces[0].tabs.slice(0, -1)), before.workspaces[0].tabs);
  assert.equal(result.workspaces[0].tabs.at(-1).id, 'direct-live');
  assert.equal(result.workspaces[0].tabs.at(-1).label, '终端 1');
  assert.equal(result.workspaces[0].activeTerminalId, 'direct-live');
  assert.equal(result.workspaces[0].activeTabId, 'direct-live');
  assert.equal(result.workspaces[0].toolsVisible, true);
  assert.deepEqual(plain(state), before);
});

test('existing idle and used terminals are never discarded by setup handoff', () => {
  for (const output of ['', 'history']) {
    const state = prepared();
    state.workspaces[0] = model.addTool(state.workspaces[0], 'terminal');
    state.workspaces[0].tabs.at(-1).output = output;
    const before = plain(state.workspaces[0].tabs);
    const result = handoff.attachSetupTerminal(state, 'direct-live');
    assert.deepEqual(plain(result.workspaces[0].tabs.slice(0, -1)), before);
    assert.equal(result.workspaces[0].tabs.at(-1).label, '终端 2');
  }
});

test('reattaching the same terminal is idempotent and conflicts do not mutate state', () => {
  const state = prepared();
  const attached = handoff.attachSetupTerminal(state, 'direct-live');
  const twice = handoff.attachSetupTerminal(attached, 'direct-live');
  assert.equal(twice.workspaces[0].tabs.filter(tab => tab.kind === 'terminal').length, 1);
  const other = model.addTool(model.newWorkspace('host', '~/other'), 'terminal');
  other.tabs.at(-1).id = 'foreign-live'; other.activeTabId = 'foreign-live'; other.activeTerminalId = 'foreign-live';
  attached.workspaces.push(other);
  const before = plain(attached);
  assert.throws(() => handoff.attachSetupTerminal(attached, 'foreign-live'), /其他工作区/);
  assert.deepEqual(plain(attached), before);
  assert.throws(() => handoff.attachSetupTerminal(model.emptyWorkbench(), 'live'), /选择/);
  assert.throws(() => handoff.attachSetupTerminal(state, ''), /标识/);
});
