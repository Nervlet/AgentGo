import test from 'node:test';
import assert from 'node:assert/strict';
import { AGENT_PROVIDERS, piProviderModels, piModelThinkingLevels } from '../../remote/src/provider-catalog.mjs';
import { normalizeModel } from '../../remote/src/model.mjs';
import { syncAgentProviders } from '../../scripts/sync-agent-providers.mjs';
import { agentProviderCatalog, agentAccountModel } from '../helpers/agent-account-model.mjs';

test('all supported domestic providers resolve to the same real Pi models and endpoints in native and remote catalogs', async () => {
  await syncAgentProviders(true);
  assert.equal(AGENT_PROVIDERS.length, 9);
  for (const provider of AGENT_PROVIDERS) {
    const native = agentProviderCatalog.AGENT_PROVIDER_PROFILES.find(item => item.id === provider.id);
    const models = await piProviderModels(provider.id);
    assert.equal(native.baseUrl, provider.baseUrl);
    assert.equal(native.defaultModel, provider.defaultModel);
    assert.ok(models.some(model => model.id === provider.defaultModel));
    assert.deepEqual(Array.from(native.models, model => model.id), models.map(model => model.id));
    assert.equal(agentAccountModel.validAgentProvider(provider.id), true);
    assert.equal(normalizeModel({ provider: provider.id, modelId: provider.defaultModel }).baseUrl, provider.baseUrl);
  }
});

test('legacy and international providers are never offered or accepted for new execution', () => {
  for (const provider of ['anthropic', 'openai', 'openai-compatible', 'moonshotai', 'minimax', 'zai', 'qwen-token-plan', 'unknown']) {
    assert.equal(agentAccountModel.validAgentProvider(provider), false);
    assert.equal(agentProviderCatalog.AGENT_PROVIDER_PROFILES.some(item => item.id === provider), false);
    assert.throws(() => normalizeModel({ provider, modelId: 'fixture' }), { code: 'INVALID_MODEL' });
  }
});

test('only documented model-list endpoints offer no-generation validation', () => {
  const supported = ['deepseek', 'moonshotai-cn', 'kimi-coding', 'minimax-cn', 'xiaomi'];
  for (const provider of AGENT_PROVIDERS) {
    assert.equal(agentAccountModel.agentSupportsValidation(provider.id), supported.includes(provider.id));
  }
});

test('every native reasoning option and fallback exactly matches the pinned Pi model capabilities',async()=>{
 const {clampThinkingLevel}=await import('../../remote/node_modules/@earendil-works/pi-ai/dist/models.js');
 for(const provider of AGENT_PROVIDERS){
  for(const model of await piProviderModels(provider.id)){
   const expected=await piModelThinkingLevels(model);
   assert.deepEqual(Array.from(agentAccountModel.agentThinkingLevels(provider.id,model.id)),expected,provider.id+'/'+model.id);
   for(const requested of ['off','minimal','low','medium','high','xhigh','max']){
    assert.equal(agentAccountModel.agentModelThinkingLevel(provider.id,model.id,requested),clampThinkingLevel(model,requested),provider.id+'/'+model.id+'/'+requested);
   }
  }
 }
});
