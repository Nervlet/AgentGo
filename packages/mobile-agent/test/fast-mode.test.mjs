import test from 'node:test';
import assert from 'node:assert/strict';
import { createPhoneRuntime } from './phone-harness.mjs';

for (const provider of ['openai', 'openai-codex']) {
  test('phone Pi serializes fast mode without changing reasoning: ' + provider, { timeout: 15000 }, async t => {
    // Match the production browser: it has no Node zstd request compressor.
    const builtin = process.getBuiltinModule;
    t.mock.method(process, 'getBuiltinModule', name => name === 'node:zlib' ? undefined : builtin(name));
    const requests = [];
    let finish;
    const runtime = createPhoneRuntime(packet => {
      if (packet.kind === 'http') {
        requests.push(JSON.parse(packet.body));
        queueMicrotask(() => {
          runtime.receive({ ...packet, kind: 'http.headers', status: 401, headers: { 'content-type': 'application/json' } });
          runtime.receive({ ...packet, kind: 'http.chunk', data: Buffer.from('{"error":{"message":"synthetic response"}}').toString('base64') });
          runtime.receive({ ...packet, kind: 'http.end' });
        });
      }
      if (packet.type === 'run.failed' || packet.type === 'run.completed') finish(packet);
    });
    for (const [index, fastMode] of [false, true, false].entries()) {
      const done = new Promise(resolve => finish = resolve);
      runtime.receive({ kind: 'start', taskId: provider + '-fast-test', runId: 'fast-' + index, prompt: 'hello',
        credentialReference: 'eyJhbGciOiJub25lIn0.' + Buffer.from(JSON.stringify({'https://api.openai.com/auth': {chatgpt_account_id: 'test-account'}})).toString('base64') + '.agentgo-reference', selection: { provider, modelId: 'gpt-6-astra', thinkingLevel: 'high', fastMode } });
      const result = await done; await new Promise(resolve => setImmediate(resolve));
      assert.equal(requests.length, index + 1, JSON.stringify(result));
      assert.equal(requests[index].service_tier, fastMode ? 'priority' : undefined);
      assert.equal(requests[index].reasoning.effort, 'high');
    }
  });
}
