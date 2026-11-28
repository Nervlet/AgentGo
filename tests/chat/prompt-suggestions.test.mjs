import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { cleanPromptSuggestion, generatePromptSuggestion } from '../../plugins/packages/session-naming/src/prompt-suggestion.mjs';

const { PromptSuggestionFlow, promptSuggestionCompletedRun } = loadEts('entry/src/main/ets/core/application/PromptSuggestionFlow.ets');
const tick = () => new Promise(resolve => setImmediate(resolve));
const answer = { role: 'assistant', text: 'Ready to verify.', status: 'completed', runId: 'run' };

test('only a fresh successful observed run can request one ephemeral suggestion', async () => {
  const updates = [];
  const flow = new PromptSuggestionFlow(text => updates.push(text));
  let generated = 0;
  const generate = async current => { assert.equal(current(), true); generated++; return 'Run the tests'; };
  const stop = () => assert.fail('successful generation was not cancelled');
  flow.select('chat');
  flow.track('chat', '');
  flow.finish('chat', 'run', () => true, generate, stop);
  flow.track('chat', 'run');
  flow.finish('chat', 'run', () => true, generate, stop);
  flow.finish('chat', 'run', () => true, generate, stop);
  await tick();
  assert.equal(generated, 1);
  assert.deepEqual(updates.filter(Boolean), ['Run the tests']);
  flow.track('chat', 'run');
  flow.finish('chat', 'run', () => true, generate, stop);
  await tick();
  assert.equal(generated, 1, 'do not replay suggestions on a duplicate run event');
});

test('starting a draft, disabling the switch or switching chats invalidates pending suggestions', async () => {
  for (const clear of [flow => flow.cancelPending(), flow => flow.reset(), flow => flow.select('other')]) {
    const updates = [];
    const flow = new PromptSuggestionFlow(text => updates.push(text));
    let complete, valid, cancelled = 0;
    flow.select('chat');
    flow.track('chat', 'run');
    flow.finish('chat', 'run', () => true, current => { valid = current; return new Promise(resolve => { complete = resolve; }); }, () => cancelled++);
    await tick();
    assert.equal(valid(), true);
    clear(flow);
    assert.equal(valid(), false);
    complete('A stale suggestion');
    await tick();
    assert.equal(cancelled, 1);
    assert.deepEqual(updates.filter(Boolean), []);
  }
});

test('completed offers stay isolated by chat and a newer background run retires its old offer', async () => {
  let shown;
  const flow = new PromptSuggestionFlow(text => { shown = text; });
  for (const chat of ['first', 'second']) {
    flow.select(chat);
    assert.equal(shown, '');
    flow.track(chat, 'run');
    flow.finish(chat, 'run', () => true, async () => chat, () => {});
    await tick();
    assert.equal(shown, chat);
  }
  flow.track('first', 'new-run');
  assert.equal(shown, 'second', 'background updates leave the selected offer alone');
  flow.select('first');
  assert.equal(shown, '');
  assert.equal(flow.isOfferedFor('first', 'run'), false);
  flow.select('second');
  assert.equal(shown, 'second');
  assert.equal(flow.isOfferedFor('second', 'other-run'), false);
  flow.track('second', 'run');
  flow.finish('second', 'run', () => true, async () => assert.fail('do not regenerate a cached offer'), () => {});
  await tick();
  assert.equal(shown, 'second');
  flow.reset();
  flow.select('first');
  flow.select('second');
  assert.equal(shown, '');
});

test('failed, stopped and older history snapshots cannot look like a completed reply', () => {
  const snapshot = { status: 'idle', activeRunId: null, messages: [answer] };
  assert.equal(promptSuggestionCompletedRun(snapshot), 'run');
  for (const patch of [{ status: 'interrupted' }, { lastError: { code: 'error' } }, { history: { after: 'older' } },
    { messages: [answer, { role: 'user', text: 'A new request' }] }, { messages: [{ ...answer, status: 'failed' }] }]) {
    assert.equal(promptSuggestionCompletedRun({ ...snapshot, ...patch }), '');
  }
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
