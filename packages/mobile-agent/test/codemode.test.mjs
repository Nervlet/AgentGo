import test from 'node:test';
import assert from 'node:assert/strict';
import { createCodemode } from '../src/codemode.mjs';
const schema = { type: 'object', properties: { id: { type: 'string' } }, required: ['id'], additionalProperties: false };
const catalog = () => [{ name: 'read_item', description: 'Read an item', parameters: schema }];
function harness(invoke = async (_tool, args) => JSON.stringify(args)) {
  let values = {};
  return { tool: createCodemode({ catalog, invoke, loadStore: async () => values, saveStore: async next => { values = next; } }) };
}
test('QuickJS discovers schemas, awaits independent calls in parallel, and returns the combined result', async () => {
  let active = 0, max = 0;
  const h = harness(async (_tool, args) => { max = Math.max(max, ++active); await new Promise(r => setTimeout(r, 20)); active--; return JSON.stringify(args); });
  const result = await h.tool.execute('script', { code: 'text(await tool_search({query:"read_item"})); text(await Promise.all([tools.read_item({id:"a"}),tools.read_item({id:"b"})]));' });
  assert.equal(result.isError, false, JSON.stringify(result)); assert.equal(max, 2);
  const declaration = JSON.stringify(JSON.parse(result.content[0].text).output[0]);
  assert.match(declaration, /declare const tools/);
  assert.match(declaration, /read_item\(args: \{ id: string; \}\)/);
  assert.match(declaration, /Read an item/);
  assert.match(result.content[0].text, /a/);
  assert.match(result.content[0].text, /b/);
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
test('MCP and durable plugin screenshots reach the model as image blocks without copying base64 into the sandbox output', async () => {
  const data = 'iVBORw0KGgo=';
  for (const result of [{ content: [{ type: 'image', mimeType: 'image/png', data }] },
    { jobId: 'fixture', state: 'completed', resultJson: JSON.stringify({ content: [{ type: 'image', mimeType: 'image/png', data }] }) }]) {
    const h = harness(async () => JSON.stringify(result));
    const output = await h.tool.execute('image', { code: 'await tool_search({query:"read_item"}); text(await tools.read_item({id:"screenshot"}));' });
    assert.equal(output.isError, false); assert.equal(output.content[1].type, 'image'); assert.equal(output.content[1].data, data);
    assert.ok(!output.content[0].text.includes(data)); assert.match(output.content[0].text, /imageIndex/);
  }
  for (const result of [{ content: [null] }, { resultJson: '{invalid' }]) {
    const output = await harness(async () => JSON.stringify(result)).tool.execute('image', {
      code: 'await tool_search({query:"read_item"}); text(await tools.read_item({id:"screenshot"}));'
    });
    assert.equal(output.isError, true, 'malformed MCP results must not become successful raw text');
  }
});
