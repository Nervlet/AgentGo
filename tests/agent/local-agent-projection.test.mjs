import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const { applyLocalHistoryPatch } = loadEts('entry/src/main/ets/core/agent/local/LocalAgentProjection.ets');
const message = (id, extra = {}) => ({ id: 'durable-entry-' + id + '-0', piEntryId: String(id), runId: 'request', role: 'assistant', text: String(id), ...extra });

test('committed deltas preserve loaded older pages, replace temporary rows and update stable entries', () => {
  const snapshot = { activeRunId: 'request', history: { revision: '41' }, messages: [message(1), message(40), { id: 'preview', runId: 'request' }] };
  applyLocalHistoryPatch(snapshot, { messages: [message(40, { text: 'completed tool' }), message(42)], history: { before: '40', revision: '42' } });
  assert.deepEqual(Array.from(snapshot.messages, item => item.piEntryId), ['1', '40', '42']);
  assert.equal(snapshot.messages[1].text, 'completed tool'); assert.equal(snapshot.history.total, 3); assert.equal(snapshot.history.before, undefined);
  applyLocalHistoryPatch(snapshot, { messages: [], history: { before: '40', revision: '42' } });
  assert.equal(snapshot.messages.length, 3);
});

test('live updates retain an older reading window and mark the new revision without inserting distant messages', () => {
  const snapshot = { activeRunId: 'request', history: { before: '10', after: '30', revision: '100' }, messages: [message(10), message(30)] };
  applyLocalHistoryPatch(snapshot, { messages: [message(101)], history: { before: '80', revision: '101' } });
  assert.deepEqual(Array.from(snapshot.messages, item => item.piEntryId), ['10', '30']);
  assert.equal(snapshot.history.before, '10'); assert.equal(snapshot.history.after, '30'); assert.equal(snapshot.history.revision, '101'); assert.equal(snapshot.history.total, undefined);
});
