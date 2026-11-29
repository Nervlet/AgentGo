import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { cleanPromptSuggestion, generatePromptSuggestion } from '../../plugins/packages/session-naming/src/prompt-suggestion.mjs';

const tick = () => new Promise(resolve => setImmediate(resolve));
const answer = { role: 'assistant', text: 'Ready to verify.', status: 'completed', runId: 'run' };
const completed = (runId = 'run') => ({ status: 'idle', activeRunId: null, messages: [{ ...answer, runId }] });
const running = (runId = 'run') => ({ status: 'running', activeRunId: runId, messages: [] });

function fixture() {
  let enabled = true, changed = 0, nextTimer = 0;
  const calls = [], cancellations = [], listeners = new Set(), timers = new Map();
  let workbench = { selectedTaskId: 'chat', tasks: [{ id: 'chat', draft: '' }, { id: 'other', draft: '' }] };
  let publishState, publishPreference;
  const state = { isReady: () => true, snapshot: () => workbench, subscribe(fn) { publishState = fn; return () => {}; } };
  const runtime = { subscribe: fn => listeners.add(fn), unsubscribe: fn => listeners.delete(fn), cancelPromptSuggestion: id => cancellations.push(id),
    generatePromptSuggestion: (task, runId, current) => new Promise(resolve => calls.push({ task, runId, current, resolve })) };
  const exports = loadEts('entry/src/main/ets/core/application/PromptSuggestionFlow.ets', {
    '../agent/AgentRuntime': { AgentRuntime: { manager: () => runtime } },
    '../agent/local/LocalAgentRuntime': { LocalAgentRuntime: { manager: () => runtime } },
    '../workspace/WorkbenchModels': { isGlobalTask: task => task.scope === 'global' },
    '../workspace/SessionDeletion': { sessionDeletionPending: () => false },
    './PromptSuggestionPreferences': { PromptSuggestionPreferences: { enabled: () => enabled, subscribe(fn) { publishPreference = fn; return () => {}; } } }
  }, { setTimeout(fn) { timers.set(++nextTimer, fn); return nextTimer; }, clearTimeout(id) { timers.delete(id); } });
  const flow = new exports.PromptSuggestionFlow(state, () => changed++);
  const update = patch => { workbench = { ...workbench, ...patch }; publishState(workbench); };
  const emit = (snapshot, id = 'chat', patch = {}) => {
    const view = { taskId: id, connected: true, busy: false, capabilities: ['session.suggestion'], queue: [], snapshot, ...patch };
    for (const fn of listeners) fn(view);
  };
  return { flow, calls, cancellations, timers, emit, update, completedRun: exports.promptSuggestionCompletedRun,
    get changed() { return changed; }, disable() { enabled = false; publishPreference(); } };
}

test('a live turn starts one attempt; replayed history, background turns and duplicate views do not', async () => {
  const f = fixture();
  f.emit(completed()); await tick(); assert.equal(f.calls.length, 0);
  f.emit(running(), 'other'); f.emit(completed(), 'other');
  f.emit(running()); f.emit(completed()); f.emit(completed());
  await tick(); assert.equal(f.calls.length, 1);
  f.calls[0].resolve(null); await tick();
  f.emit(completed()); await tick(); assert.equal(f.calls.length, 1, 'SKIP is also final');
  f.flow.dispose();
});

test('switching chats and typing do not cancel an admitted offer; it can expire without regenerating', async () => {
  const f = fixture();
  f.emit(running()); f.emit(completed()); await tick();
  f.update({ selectedTaskId: 'other', tasks: [{ id: 'chat', draft: 'A new draft' }, { id: 'other', draft: '' }] });
  assert.equal(f.calls[0].current(), true);
  f.calls[0].resolve('Run the tests'); await tick();
  assert.deepEqual(f.cancellations, []);
  assert.equal(f.flow.offer('other', completed()), '');
  assert.equal(f.flow.offer('chat', completed()), 'Run the tests');
  assert.equal(f.flow.offer('chat', completed('another')), '');
  assert.equal(f.changed, 1);
  const expire = [...f.timers.values()][0]; expire();
  assert.equal(f.flow.offer('chat', completed()), '');
  f.emit(completed()); await tick(); assert.equal(f.calls.length, 1);
  f.flow.dispose();
});

test('a new run, deletion, or turning off suggestions invalidates pending work', async () => {
  for (const invalidate of [f => f.emit(running('next')), f => f.update({ tasks: [] }), f => f.disable()]) {
    const f = fixture();
    f.emit(running()); f.emit(completed()); await tick();
    invalidate(f);
    assert.equal(f.calls[0].current(), false);
    assert.deepEqual(f.cancellations, ['chat']);
    f.calls[0].resolve('A stale offer'); await tick();
    assert.equal(f.flow.offer('chat', completed()), '');
    f.flow.dispose();
  }
});

test('drafts or attachments present at admission and app background do not trigger new requests', async () => {
  for (const [changes, background] of [[{ draft: 'draft' }, false], [{ attachments: [{}] }, false], [{}, true]]) {
    const f = fixture();
    f.update({ tasks: [{ id: 'chat', draft: '', ...changes }] });
    f.emit(running()); f.flow.setForeground(!background); f.emit(completed()); await tick();
    f.update({ tasks: [{ id: 'chat', draft: '' }] });
    f.flow.setForeground(true); f.emit(completed()); await tick();
    assert.equal(f.calls.length, 0);
    f.flow.dispose();
  }
});

test('failed, stopped and older history snapshots cannot look like a completed reply', () => {
  const f = fixture();
  const { completedRun: promptSuggestionCompletedRun } = f;
  const snapshot = completed();
  assert.equal(promptSuggestionCompletedRun(snapshot), 'run');
  for (const patch of [{ status: 'interrupted' }, { lastError: { code: 'error' } }, { history: { after: 'older' } },
    { messages: [answer, { role: 'user', text: 'A new request' }] }, { messages: [{ ...answer, status: 'failed' }] }]) {
    assert.equal(promptSuggestionCompletedRun({ ...snapshot, ...patch }), '');
  }
  f.flow.dispose();
});

test('generator uses bounded recent visible text, skips unhelpful replies and times out', async () => {
  const messages = [ { role: 'user', text: 'Fix the editor.' }, { role: 'tool', text: 'PRIVATE_TOOL' }, answer ];
  assert.equal(await generatePromptSuggestion(messages, { complete: async prompt => {
    assert.match(prompt, /Fix the editor\./);
    assert.doesNotMatch(prompt, /PRIVATE_TOOL/);
    return 'Run the tests';
  } }), 'Run the tests');
  assert.equal(await generatePromptSuggestion(messages, { complete: async () => 'SKIP' }), null);
  assert.equal(await generatePromptSuggestion(messages, { complete: () => new Promise(() => {}), timeoutMs: 5 }), null);
  for (const sample of ['one\ntwo', 'Suggestion: test', '\u2028\n\u2028', 'x'.repeat(161)]) assert.equal(cleanPromptSuggestion(sample), null);
});

test('suggestion preference is off by default, persisted only when changed by the user and fails closed on corrupt data', () => {
  let stored;
  const values = new Map();
  const { PromptSuggestionPreferences } = loadEts('entry/src/main/ets/core/application/PromptSuggestionPreferences.ets', {
    '../storage/SettingsFile': { readSettingsFile: () => stored, writeSettingsFile: (_, text) => { stored = text; } }
  }, { AppStorage: { setOrCreate: (key, value) => values.set(key, value) } });
  const context = { filesDir: '/fixture' };
  PromptSuggestionPreferences.initialize(context);
  assert.equal(values.get('promptSuggestionsEnabled'), false);
  PromptSuggestionPreferences.setEnabled(true);
  assert.equal(stored, 'true');
  PromptSuggestionPreferences.initialize(context);
  assert.equal(values.get('promptSuggestionsEnabled'), true);
  stored = '{';
  PromptSuggestionPreferences.initialize(context);
  assert.equal(values.get('promptSuggestionsEnabled'), false);
});
