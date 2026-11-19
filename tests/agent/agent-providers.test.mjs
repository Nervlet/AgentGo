import { loadEts } from '../helpers/ets-loader.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import manifest from '../../packages/application/capabilities.json' with { type: 'json' };
import { AGENT_PROVIDERS, piProviderModels, piModelThinkingLevels } from '../../packages/remote/src/provider-catalog.mjs';
import { normalizeModel } from '../../packages/remote/src/model.mjs';
import { syncAgentProviders } from '../../scripts/sync-agent-providers.mjs';
import { agentProviderCatalog, agentAccountModel } from '../helpers/agent-account-model.mjs';

function providerFixture(provider) {
  return Object.fromEntries(provider.configFields.map(field => [field.key, field.defaultValue ||
    (field.key === 'cloudflareAccountId' ? '0123456789abcdef0123456789abcdef' : field.required ? 'fixture-gateway' : '')]));
}

test('41 API Key providers and OAuth Codex expose matching native and remote capabilities from pinned Pi', async () => {
  await syncAgentProviders(true);
  assert.equal(AGENT_PROVIDERS.length, 42);
  assert.equal(new Set(AGENT_PROVIDERS.map(provider => provider.id)).size, 42);
  for (const capability of manifest.capabilities) {
    const supported = capability.inputSchema.properties?.provider?.enum;
    if (!supported?.includes('deepseek')) continue;
    const expected = AGENT_PROVIDERS.filter(provider => supported.includes('openai-codex') || provider.authType !== 'oauth');
    assert.deepEqual([...supported].sort(), expected.map(provider => provider.id).sort(), capability.name);
  }
  for (const provider of AGENT_PROVIDERS) {
    const native = agentProviderCatalog.agentProviderProfiles().find(item => item.id === provider.id);
    const models = await piProviderModels(provider.id);
    assert.equal(native.baseUrl, provider.baseUrl);
    assert.equal(native.authType, provider.authType ?? 'apiKey');
    assert.equal(native.defaultModel, provider.defaultModel);
    if (provider.id === 'radius') {
      assert.equal(provider.defaultModel, 'auto');
      assert.deepEqual(Array.from(native.models, model => model.id), ['auto']);
      assert.deepEqual(Array.from(native.models[0].thinkingLevels), ['off']);
    } else {
      assert.ok(models.some(model => model.id === provider.defaultModel), provider.id);
      assert.deepEqual(Array.from(native.models, model => model.id), models.map(model => model.id));
      for (const model of models) assert.equal(native.models.find(item => item.id === model.id).supportsImages, model.input.includes('image'), provider.id + '/' + model.id);
    }
    assert.deepEqual(JSON.parse(JSON.stringify(native.configFields)), provider.configFields);
    assert.equal(native.baseUrlRequired, provider.baseUrlRequired);
    assert.equal(agentAccountModel.validAgentProvider(provider.id), true);
    const config = providerFixture(provider);
    const baseUrl = provider.baseUrlRequired ? 'https://fixture.openai.azure.com' : provider.baseUrl;
    const normalized = normalizeModel({ provider: provider.id, modelId: provider.defaultModel, baseUrl, config });
    assert.equal(normalized.baseUrl, baseUrl);
    assert.deepEqual(JSON.parse(JSON.stringify(agentAccountModel.normalizeAgentProviderConfig(provider.id, config) ?? {})), normalized.config ?? {});
  }
});

test('fabricated and unknown provider aliases are not offered as model services', () => {
  for (const provider of ['openai-compatible', 'legacy-provider', 'unknown']) {
    assert.equal(agentAccountModel.validAgentProvider(provider), false);
    assert.equal(agentProviderCatalog.agentProviderProfiles().some(item => item.id === provider), false);
    assert.throws(() => normalizeModel({ provider, modelId: 'fixture' }), { code: 'INVALID_MODEL' });
  }
});

test('only documented model-list endpoints offer no-generation validation', () => {
  const supported = ['deepseek', 'moonshotai-cn', 'kimi-coding', 'minimax-cn', 'xiaomi', 'anthropic', 'google', 'groq', 'mistral', 'openai'];
  for (const provider of AGENT_PROVIDERS) {
    assert.equal(agentAccountModel.agentSupportsValidation(provider.id), supported.includes(provider.id));
  }
});

test('every native reasoning option and fallback exactly matches the pinned Pi model capabilities',async()=>{
 const {clampThinkingLevel}=await import('../../packages/remote/node_modules/@earendil-works/pi-ai/dist/models.js');
 for(const provider of AGENT_PROVIDERS.filter(item=>item.id!=='radius')){
  for(const model of await piProviderModels(provider.id)){
   const expected=await piModelThinkingLevels(model);
   assert.deepEqual(Array.from(agentAccountModel.agentThinkingLevels(provider.id,model.id)),expected,provider.id+'/'+model.id);
   for(const requested of ['off','minimal','low','medium','high','xhigh','max']){
    assert.equal(agentAccountModel.agentModelThinkingLevel(provider.id,model.id,requested),clampThinkingLevel(model,requested),provider.id+'/'+model.id+'/'+requested);
   }
  }
 }
});

test('provider catalogs are reused within a locale and refresh labels without changing provider/model IDs', () => {
  const state = { language: 'zh-CN' };
  const catalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets', {}, { __testLocaleState: state });
  const chinese = catalog.agentProviderProfiles();
  assert.equal(catalog.agentProviderProfiles(), chinese);
  const identities = profiles => profiles.map(profile => [profile.id, profile.models.map(model => model.id)]);
  state.language = 'en';
  const english = catalog.agentProviderProfiles();
  assert.notEqual(english, chinese);
  assert.equal(catalog.agentProviderProfiles(), english);
  assert.equal(JSON.stringify(identities(english)), JSON.stringify(identities(chinese)));
  assert.notEqual(english.find(profile => profile.id === 'meta').keyHint, chinese.find(profile => profile.id === 'meta').keyHint);
});
