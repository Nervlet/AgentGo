import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { EventStore } from '../src/event-store.mjs';
import { nativeHistory } from './native-history-fixture.mjs';

const model = { provider: 'deepseek', modelId: 'deepseek-flash' };
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-history-reconcile-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  const store = new EventStore(root); store.ensure({ sessionId: 's', cwd: root });
  const run = store.begin('s', 'first', 'First question', model);
  const native = nativeHistory(store.directory('s'), root, run);
  const user = native.user('First question');
  store.append('s', run, 'message.context', { messageId: 'user-' + run, piEntryId: user });
  const committed = native.assistant([{ type: 'thinking', thinking: 'Earlier process' }, { type: 'text', text: 'First answer' }]);
  // A transport-only fragment with no durable anchor must not be treated as a new answer.
  store.append('s', run, 'message.delta', { messageId: 'orphan', contentIndex: 0, contentType: 'thinking', delta: 'Earlier process' });
  return { store, run, native, user, committed };
}

test('a completed native run supersedes orphan transport previews before checkpoints or later resume pages', t => {
  const { store, run, native, user, committed } = fixture(t);
  assert.ok(store.snapshot('s').messages.some(m => m.id === 'orphan'), 'retain until the run really settles');
  const bytes = fs.readFileSync(native.file);
  store.append('s', run, 'run.completed', {});
  assert.deepEqual(store.snapshot('s').messages.map(m => m.id), ['pi-' + user, 'pi-' + committed]);
  assert.deepEqual(fs.readFileSync(native.file), bytes, 'display reconciliation never rewrites native history');
  const next = store.begin('s', 'second', 'Second question', model);
  native.append('custom', { customType: 'agentgo.run', data: { runId: next } });
  const question = native.user('Second question');
  store.append('s', next, 'message.context', { messageId: 'user-' + next, piEntryId: question });
  const answer = native.assistant([{ type: 'text', text: 'Final answer' }]);
  store.append('s', next, 'run.completed', {});
  for (const params of [{}, { around: answer }, { after: committed }, { limit: 1 }]) {
    const page = store.snapshot('s', params);
    assert.equal(page.messages.at(-1).id, 'pi-' + answer);
    assert.equal(page.messages.some(m => m.id === 'orphan'), false);
  }
});

test('active unanchored text keeps its streamed prefix until the late native context arrives', t => {
  const { store, run, native } = fixture(t);
  store.append('s', run, 'message.delta', { messageId: 'live', contentIndex: 0, contentType: 'text', delta: 'Partial answer' });
  assert.equal(store.snapshot('s').messages.at(-1).text, 'Partial answer');
  const entry = native.assistant([{ type: 'text', text: 'Partial answer' }]);
  store.append('s', run, 'message.context', { messageId: 'live', piEntryId: entry });
  const messages = store.snapshot('s').messages;
  assert.equal(messages.filter(m => m.text === 'Partial answer').length, 1);
  assert.equal(messages.find(m => m.text === 'Partial answer').piEntryId, entry);
});

test('interrupted and failed uncommitted output is not erased by a native page', t => {
  for (const type of ['run.failed', 'run.stopped']) {
    const { store, run } = fixture(t);
    store.append('s', run, type, type === 'run.failed' ? { code: 'IO_ERROR', message: 'Persistence failed' } : {});
    const retained = store.snapshot('s').messages.find(m => m.id === 'orphan');
    assert.ok(retained); assert.equal(retained.status, type === 'run.failed' ? 'failed' : 'interrupted');
    if (type === 'run.failed') assert.equal(retained.error, 'Persistence failed');
  }
});
