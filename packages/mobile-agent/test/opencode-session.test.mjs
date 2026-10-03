import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createPhoneRuntime } from './phone-harness.mjs';

function captureRequests() {
  const requests = [];
  const pending = new Map();
  const runtime = createPhoneRuntime(packet => {
    if (packet.kind === 'http') {
      requests.push(packet);
      // Exercise the real Pi adapters without sending credentials or network traffic.
      queueMicrotask(() => {
        runtime.receive({ ...packet, kind: 'http.headers', status: 401, headers: { 'content-type': 'application/json' } });
        runtime.receive({ ...packet, kind: 'http.chunk', data: Buffer.from('{"error":{"message":"test response"}}').toString('base64') });
        runtime.receive({ ...packet, kind: 'http.end' });
      });
    }
    if (packet.kind === 'checkpoint') queueMicrotask(() => runtime.receive({ ...packet, kind: 'reply' }));
    if (packet.type?.startsWith('run.') || packet.kind === 'name.result') pending.get(packet.runId)?.(packet);
  });
  return {
    requests,
    async run(command) {
      const done = new Promise(resolve => pending.set(command.runId, resolve));
      runtime.receive({ prompt: 'Explain a coding error', context: JSON.stringify([{ role: 'user', content: 'Fix login timeout' }]), ...command });
      const result = await done;
      await new Promise(resolve => setImmediate(resolve));
      pending.delete(command.runId);
      return result;
    }
  };
}

for (const provider of ['opencode-go', 'opencode']) {
  for (const [modelId, endpoint] of [['deepseek-v4.1-flash', 'chat/completions'], ['qwen3.8-flash', 'messages'], ['gpt-5.6-luna', 'responses']]) {
    test(provider + '/' + modelId + ' sends a conversation header for chat and naming', { timeout: 10000 }, async () => {
      const h = captureRequests();
      const taskId = 'global-stable-session';
      for (const [index, kind] of ['start', 'start', 'name'].entries()) {
        await h.run({ taskId, runId: 'run-' + index, kind, selection: { provider, modelId, thinkingLevel: 'off' } });
      }
      assert.equal(h.requests.length, 3);
      for (const request of h.requests) {
        assert.equal(new URL(request.url).origin + new URL(request.url).pathname, 'https://opencode.ai/zen/' + (provider === 'opencode-go' ? 'go/' : '') + 'v1/' + endpoint);
        assert.equal(request.headers['x-opencode-session'], taskId);
        assert.match(request.headers['user-agent'], /pi/);
        assert.notEqual(request.headers['x-opencode-session'], request.runId);
      }
    });
  }
}

test('OpenCode session headers isolate concurrent conversations and survive runtime recreation', { timeout: 10000 }, async () => {
  const h = captureRequests();
  const selection = { provider: 'opencode-go', modelId: 'deepseek-v4.1-flash' };
  await Promise.all(['global-one', 'global-two'].map(taskId => h.run({ taskId, runId: taskId + '-run', kind: 'start', selection })));
  assert.equal(h.requests.length, 2);
  for (const request of h.requests) assert.equal(request.headers['x-opencode-session'], request.taskId);
  const restored = captureRequests();
  await restored.run({ taskId: 'global-one', runId: 'after-restart', kind: 'start', selection });
  assert.equal(restored.requests[0].headers['x-opencode-session'], 'global-one');
});
