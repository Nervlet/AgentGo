import { test } from 'node:test';
import assert from 'node:assert/strict';
import { projectEntries } from '../src/durable-projection.mjs';

test('full transcript projection retains earlier messages across compaction and reconciles tool results', () => {
  const entries = [
    { id: 2, kind: 'pi.user', model: [{ role: 'user', content: '较早的问题', timestamp: 1000 }] },
    { id: 3, kind: 'pi.assistant', model: [{ role: 'assistant', content: [{ type: 'toolCall', id: 'call', name: 'find_targets', arguments: {} }], timestamp: 2000 }] },
    { id: 4, kind: 'pi.tool-result', model: [{ role: 'toolResult', toolCallId: 'call', content: [{ type: 'text', text: '查询结果' }], isError: false }] },
    { id: 5, kind: 'pi.compaction', model: [{ role: 'user', content: '模型内部摘要' }] },
    { id: 6, kind: 'pi.user', model: [{ role: 'user', content: '新的问题', timestamp: 3000 }] }
  ];
  const messages = projectEntries(entries);
  assert.equal(messages.length, 3); assert.equal(messages[0].text, '较早的问题');
  assert.equal(messages[1].content[0].output, '查询结果'); assert.equal(messages[1].content[0].status, 'completed');
  assert.notEqual(messages[0].runId, messages[2].runId);
  assert.deepEqual(projectEntries(JSON.parse(JSON.stringify(entries))), messages);
});

test('calls without a durable result stay visibly interrupted rather than spinning forever', () => {
  const messages = projectEntries([{ id: 8, kind: 'pi.assistant', model: [{ role: 'assistant', content: [
    { type: 'toolCall', id: 'unknown', name: 'cancel_job', arguments: { jobId: 'original' } }
  ] }] }]);
  assert.equal(messages[0].content[0].status, 'interrupted'); assert.equal(messages[0].content[0].output, undefined);
});
