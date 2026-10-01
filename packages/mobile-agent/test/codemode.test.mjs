import test from 'node:test';
import assert from 'node:assert/strict';
import { createCodemode } from '../src/codemode.mjs';
const schema = { type: 'object', properties: { id: { type: 'string' } }, required: ['id'], additionalProperties: false };
const catalog = () => [{ name: 'read_item', description: 'Read an item', parameters: schema }];
function harness(invoke = async (_id, _tool, args) => JSON.stringify(args)) {
  const receipts = [], events = [];
  return { receipts, events, tool: createCodemode({ catalog, invoke, checkpoint: async () => {}, receipt: async (...args) => receipts.push(args), event: (...args) => events.push(args) }) };
}
test('QuickJS discovers schemas, awaits independent calls in parallel, and journals the parent result', async () => {
  let active = 0, max = 0;
  const h = harness(async (_id, _tool, args) => { max = Math.max(max, ++active); await new Promise(r => setTimeout(r, 20)); active--; return JSON.stringify(args); });
  const result = await h.tool.execute('script', { code: 'text(await tool_search({query:"read_item"})); text(await Promise.all([tools.read_item({id:"a"}),tools.read_item({id:"b"})]));' });
  assert.equal(result.isError, false, JSON.stringify(result)); assert.equal(max, 2);
  assert.match(result.content[0].text, /a/); assert.equal(h.receipts[0][0], 'tool.begin'); assert.equal(h.receipts[1][0], 'tool.end');
  assert.equal(h.events.filter(e => e[0] === 'tool.completed').length, 2);
});
test('QuickJS cannot access the host and rejects undiscovered or invalid arguments before invocation', async () => {
  let calls = 0; const h = harness(async () => { calls++; return '{}'; });
  const a = await h.tool.execute('a', { code: 'text([typeof process, typeof fetch, typeof require]);' });
  assert.match(a.content[0].text, /undefined/);
  assert.equal((await h.tool.execute('b', { code: 'await tools.read_item({id:"a"})' })).isError, true);
  assert.equal((await h.tool.execute('c', { code: 'await tool_search({query:"read_item"}); await tools.read_item({id:{bad:true}})' })).isError, true);
  assert.equal(calls, 0);
});
test('stopping a CPU loop terminates its worker and a subsequent script still works', async () => {
  const h = harness(), controller = new AbortController();
  const result = h.tool.execute('loop', { code: 'while(true) {}' }, controller.signal);
  setTimeout(() => controller.abort(), 50);
  assert.equal((await result).isError, true);
  assert.equal((await h.tool.execute('next', { code: 'text(42)' })).isError, false);
});
