import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { model, source, plain, settleCommands, fixture, harness, agentViewFixture, uploadFixture, startedRecentFixture, sendSortFixture, orderedSidebarTasks } from '../helpers/workbench-harness.mjs';

test('session entry requests one resume opportunity but repeated Watch property-name calls do not', () => {
  const h = harness(); const state = h.open();
  h.index.onSelectedTaskChanged('selectedTaskId');
  assert.equal(h.calls.agentEnsures.length, 1);
  assert.equal(h.calls.agentEnsures[0][0].id, state.selectedTaskId);
  assert.equal(h.calls.agentEnsures[0][2], true, 'first entry may recover a previously detached connection');
  for (const value of [undefined, false, 'selectedTaskId', 'true']) h.index.onSelectedTaskChanged(value);
  assert.deepEqual(h.calls.agentEnsures.slice(1).map(args => args[2]), [false, false, false, false]);
  h.index.selectedTaskId = state.tasks[1].id; h.index.onSelectedTaskChanged('selectedTaskId');
  assert.equal(h.calls.agentEnsures.at(-1)[0].id, state.tasks[1].id); assert.equal(h.calls.agentEnsures.at(-1)[2], true);
  h.index.onSelectedTaskChanged(); assert.equal(h.calls.agentEnsures.at(-1)[2], false);
});

test('foreground explicitly resumes only a ready selected session and ordinary updates do not impersonate resume', () => {
  const h = harness(); h.open(); h.index.onSelectedTaskChanged(); h.calls.agentEnsures.length = 0;
  h.index.workbenchForeground = false; h.index.onForegroundChanged();
  assert.deepEqual(h.calls.agentEnsures, []);
  h.index.workbenchForeground = true; h.index.onForegroundChanged();
  assert.equal(h.calls.agentEnsures.length, 1); assert.equal(h.calls.agentEnsures[0][2], true);
  h.index.onSelectedTaskChanged('selectedTaskId'); assert.equal(h.calls.agentEnsures.at(-1)[2], false);
  h.index.ready = false; h.index.onForegroundChanged(); assert.equal(h.calls.agentEnsures.length, 2);
});

test('automatic entry skips empty, unavailable and removed host sessions', () => {
  for (const situation of ['not-ready', 'no-task', 'missing-host', 'removed-host']) {
    const h = harness(); h.open();
    if (situation === 'not-ready') h.index.ready = false;
    if (situation === 'no-task') h.index.selectedTaskId = '';
    if (situation === 'missing-host') h.index.hosts = [];
    if (situation === 'removed-host') h.index.hosts[0].removed = true;
    h.index.onSelectedTaskChanged(true);
    assert.deepEqual(h.calls.agentEnsures, [], situation);
  }
});

test('replayed Agent snapshots update transient connection UI without replacing tasks or saving workbench history', () => {
  const h = harness(); h.open(); const view = agentViewFixture(h.index.selectedTaskId);
  h.index.onAgentView(view); h.flushTimers(); h.calls.saves.length = 0;
  const tasks = h.index.tasks, task = h.index.task(), messages = task.messages;
  for (const phase of ['connecting', 'verify', 'auth', 'bootstrap', 'ready']) {
    const update = { ...plain(view), status: phase, busy: phase !== 'ready', connected: phase === 'ready',
      sshState: { phase, requiresInteraction: false } };
    h.index.onAgentView(update); h.flushTimers();
    assert.equal(h.index.agentView, update);
    assert.equal(h.index.tasks, tasks); assert.equal(h.index.task(), task); assert.equal(h.index.task().messages, messages);
    assert.deepEqual(h.calls.saves, []);
  }
  const transportOnly = { ...view, snapshot: undefined, status: '正在恢复连接' };
  h.index.onAgentView(transportOnly); h.flushTimers();
  assert.equal(h.index.agentView, transportOnly); assert.equal(h.index.tasks, tasks); assert.deepEqual(h.calls.saves, []);
});

test('a changed Agent snapshot persists once, whereas subsequent clones do not repeatedly write the same history', () => {
  const h = harness(); h.open(); const view = agentViewFixture(h.index.selectedTaskId);
  h.index.onAgentView(view); h.flushTimers(); h.calls.saves.length = 0;
  const original = h.index.task();
  view.snapshot.messages[0].text = 'Question revised';
  view.snapshot.messages[1].text = 'Answer B';
  h.index.onAgentView(view); h.flushTimers();
  assert.notEqual(h.index.task(), original); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.index.task().messages.at(-1).text, 'Answer B');
  const revised = h.index.task();
  for (let index = 0; index < 3; index++) { h.index.onAgentView(plain(view)); h.flushTimers(); }
  assert.equal(h.index.task(), revised); assert.equal(h.calls.saves.length, 1);
});

test('background-task snapshots preserve the selected connection view and unknown task snapshots do nothing', () => {
  const h = harness(); const state = h.open();
  const selected = agentViewFixture(state.selectedTaskId); h.index.onAgentView(selected); h.flushTimers();
  const background = agentViewFixture(state.tasks[1].id); h.index.onAgentView(background); h.flushTimers();
  assert.equal(h.index.agentView, selected); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.equal(h.index.tasks.find(task => task.id === state.tasks[1].id).messages.at(-1).text, 'Answer A');
  h.calls.saves.length = 0; const tasks = h.index.tasks;
  h.index.onAgentView(agentViewFixture('deleted-task')); h.flushTimers();
  assert.equal(h.index.tasks, tasks); assert.equal(h.index.agentView, selected); assert.deepEqual(h.calls.saves, []);
});

test('the opted-in workbench restores the same next prompt after clearing a draft without sending or generating again', async () => {
  const h = harness(); h.open();
  const id = h.index.selectedTaskId;
  h.index.setDraft('', id);
  h.index.promptSuggestionsEnabled = true;
  const settled = { ...agentViewFixture(id), capabilities: ['session.suggestion'], queue: [] };
  const running = { ...settled, snapshot: { ...settled.snapshot, status: 'running', activeRunId: 'run' } };
  let generated = 0;
  h.agentManager.generatePromptSuggestion = async (task, run, current) => {
    assert.equal(task.id, id);
    assert.equal(run, 'run');
    assert.equal(current(), true);
    generated++;
    return 'Run the tests';
  };
  h.index.onAgentView(settled);
  await settleCommands();
  assert.equal(generated, 0);
  h.index.onAgentView(running);
  h.index.onAgentView(settled);
  await settleCommands();
  assert.equal(generated, 1);
  assert.equal(h.index.visiblePromptSuggestion(id), 'Run the tests');
  h.index.acceptPromptSuggestion('another-chat', 'Run the tests');
  assert.equal(h.index.task().draft, '');
  h.index.acceptPromptSuggestion(id, 'Run the tests');
  assert.equal(h.index.task().draft, 'Run the tests');
  assert.equal(h.index.visiblePromptSuggestion(id), '');
  h.index.setDraft('Different text', id);
  assert.equal(h.index.visiblePromptSuggestion(id), '');
  h.index.setDraft('', id);
  assert.equal(h.index.visiblePromptSuggestion(id), 'Run the tests');
  await settleCommands();
  assert.equal(generated, 1);
  assert.equal(h.calls.agentSends.length, 0);
  h.index.onAgentView({ ...running, snapshot: { ...running.snapshot, activeRunId: 'next' } });
  assert.equal(h.index.promptSuggestion, '', 'a new run retires the old suggestion');
});

test('switching sessions restores a matching suggestion without another model request or a draft change', async () => {
  const h = harness(); const state = h.open();
  h.index.promptSuggestionsEnabled = true;
  const original = state.selectedTaskId, other = state.tasks.find(task => task.id !== original).id;
  const settled = { ...agentViewFixture(original), capabilities: ['session.suggestion'], queue: [] };
  const otherView = { ...agentViewFixture(other), capabilities: ['session.suggestion'], queue: [] };
  h.agentManager.view = id => id === original ? settled : otherView;
  let generated = 0;
  h.agentManager.generatePromptSuggestion = async () => { generated++; return 'Run the tests'; };
  h.index.setDraft('', original);
  h.index.setDraft('', other);
  h.index.onAgentView({ ...settled, snapshot: { ...settled.snapshot, status: 'running', activeRunId: 'run' } });
  h.index.onAgentView(settled);
  await settleCommands();
  assert.equal(generated, 1);
  const select = id => { h.index.selectedTaskId = id; h.index.onSelectedTaskChanged(); };
  select(other);
  assert.equal(h.index.visiblePromptSuggestion(other), '');
  select(original);
  assert.equal(h.index.visiblePromptSuggestion(original), 'Run the tests');
  assert.equal(h.index.task().draft, '');
  h.index.setDraft('unsent', original);
  select(other);
  select(original);
  assert.equal(h.index.visiblePromptSuggestion(original), '');
  assert.equal(h.index.task().draft, 'unsent');
  h.index.setDraft('', original);
  assert.equal(h.index.visiblePromptSuggestion(original), 'Run the tests');
  await settleCommands();
  assert.equal(generated, 1);
});

test('authentication visibility depends only on explicit interaction state', () => {
  const h = harness(); h.open();
  for (const phase of ['idle', 'connecting', 'verify', 'auth', 'ready', 'error']) {
    for (const credentialBusy of [false, true]) {
      for (const explicit of [false, true, undefined]) {
        h.index.agentView.sshState = { phase, credentialBusy, requiresInteraction: explicit };
        assert.equal(h.index.agentNeedsInteraction(), explicit === true,
          JSON.stringify({ phase, credentialBusy, explicit }));
      }
    }
  }
});

test('the chat component remains mounted when authentication visibility changes', () => {
  // ArkUI views are not executed by the controller harness. Assert the concrete parent-child topology
  // so restoring a phase-based conditional around ConversationPane cannot reset its scroller again.
  assert.match(source, /Column\(\)\s*\{\s*ConversationPane\(\{/);
  const start = source.indexOf('ConversationPane({');
  const end = source.indexOf("}.id('workbench-chat-pane')", start);
  assert.ok(start > 0 && end > start);
  const chat = source.slice(start, end);
  assert.match(chat, /\.visibility\(this\.agentNeedsInteraction\(\) \? Visibility\.None : Visibility\.Visible\)/);
  assert.match(chat, /if \(this\.agentNeedsInteraction\(\)\) this\.agentAuthentication\(\)/);
  assert.equal((chat.match(/ConversationPane\(/g) ?? []).length, 1);
});
