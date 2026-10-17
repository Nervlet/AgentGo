import test from 'node:test';
import { zstdDecompressSync } from 'node:zlib';
import assert from 'node:assert/strict';
import { fastModeOptions, supportsFastMode } from '../src/fast-mode.mjs';
import { normalizeModel } from '../src/model.mjs';
import { prepareProviderRuntime } from '../src/provider-runtime.mjs';
import { loadPi } from '../src/pi-adapter.mjs';
import { codexSse, codexCredential } from './helpers/codex.mjs';

test('fast mode composes payload hooks and excludes unsupported models and disabled requests', async () => {
  const model = { provider: 'openai', id: 'gpt-6-astra', api: 'openai-responses' };
  const options = { reasoning: 'high', onPayload: async payload => ({ ...payload, marker: true }) };
  assert.equal(fastModeOptions(model, false, options), options);
  assert.equal(fastModeOptions({ ...model, provider: 'openrouter' }, true, options), options);
  assert.equal(supportsFastMode({ ...model, api: 'openai-completions' }), false);
  assert.equal(supportsFastMode({ ...model, id: 'gpt-unknown' }), false);
  const payload = { reasoning: { effort: 'high' }, input: [{ role: 'user', content: 'hello' }] };
  assert.deepEqual(await fastModeOptions(model, true, options).onPayload(payload, model), { ...payload, marker: true, service_tier: 'priority' });
  assert.equal(payload.service_tier, undefined);
  assert.throws(() => normalizeModel({ provider: 'deepseek', modelId: 'deepseek-flash', fastMode: true }), { code: 'INVALID_MODEL' });
  assert.throws(() => normalizeModel({ provider: 'openai', modelId: 'gpt-6-astra', fastMode: 'true' }), { code: 'INVALID_MODEL' });
});

for (const route of ['apiKey', 'chatgpt', 'codex']) {
  test('real Pi 1.3 transport serializes fast mode and preserves reasoning: ' + route, async () => {
    const { sdk, ai } = await loadPi();
    for (const enabled of [false, true, false]) {
      const selection = normalizeModel({ provider: route === 'codex' ? 'openai-codex' : 'openai', modelId: 'gpt-6-astra', thinkingLevel: 'high', fastMode: enabled });
      const credential = route === 'codex' ? codexCredential() : route === 'chatgpt' ?
        { apiKey: 'synthetic-chatgpt', authType: 'oauth', accountId: 'siwc-' + 'a'.repeat(43), expiresAt: Date.now() + 3600000 } : { apiKey: 'synthetic-api-key' };
      const { modelRuntime, model } = await prepareProviderRuntime(selection, credential.apiKey, sdk, ai, credential);
      let body;
      const result = await modelRuntime.streamSimple(model, { messages: [{ role: 'user', content: 'hello', timestamp: 1 }] }, {
        transport: 'sse', reasoning: 'high', maxRetries: 0,
        fetch: async (_input, init) => { body = JSON.parse(new Headers(init.headers).get('content-encoding') === 'zstd' ? zstdDecompressSync(init.body).toString() : init.body); return codexSse('done'); }
      }).result();
      assert.equal(result.stopReason, 'stop', result.errorMessage);
      assert.equal(body.service_tier, enabled ? 'priority' : undefined);
      assert.equal(body.reasoning.effort, 'high');
    }
  });
}
