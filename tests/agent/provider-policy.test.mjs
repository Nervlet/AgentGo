import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { modelPolicyTools } from '../../packages/mobile-agent/src/builtin-mcp.mjs';

const policy = (product, buildMode) => loadEts('entry/src/main/ets/core/agent/AgentProviderPolicy.ets',
  { BuildProfile: { PRODUCT_NAME: product, BUILD_MODE_NAME: buildMode } });
const accounts = () => [
  { id: 'codex', provider: 'openai-codex' },
  { id: 'deepseek', provider: 'deepseek' }
];

test('only the reviewed release package omits the Codex model service', () => {
  assert.equal(policy('default', 'release').CODEX_SERVICE_AVAILABLE, false);
  assert.equal(policy('dev', 'debug').CODEX_SERVICE_AVAILABLE, true);
  assert.equal(policy('dev', 'release').CODEX_SERVICE_AVAILABLE, true);
  assert.equal(policy('default', 'debug').CODEX_SERVICE_AVAILABLE, true, 'local debug builds may still use Codex');
});

test('selectable accounts drop Codex without mutating or reordering the others', () => {
  const release = policy('default', 'release'), dev = policy('dev', 'debug'), saved = accounts();
  assert.deepEqual(release.selectableAccounts(saved).map(item => item.id), ['deepseek']);
  assert.deepEqual(dev.selectableAccounts(saved).map(item => item.id), ['codex', 'deepseek']);
  assert.deepEqual(saved.map(item => item.id), ['codex', 'deepseek']);
});

test('release builds refuse to start Codex sign-in', async () => {
  const runtime = loadEts('entry/src/main/ets/core/agent/AgentAccountRuntime.ets', {
    '@kit.ArkTS': { util: {} }, '../credentials/CredentialRuntime': { CredentialRuntime: { configure() {}, vault() { return {}; } } },
    './AgentAccountStore': { AgentAccountStore: class { configureOAuth() {} } }, './DeviceAgentAccountStorage': { DeviceAgentAccountStorage: class {} },
    './oauth/OAuthCredential': { clearOAuthCredential() {} },
    './oauth/CodexOAuth': { CodexOAuth: class { begin() { return 'started'; } } },
    './oauth/DeviceOAuthStorage': { DeviceOAuthStorage: class {} },
    './oauth/NativeOAuthTransport': { NativeOAuthTransport: class {} }, '../network/NetworkProxyRuntime': { NetworkProxyRuntime: { configure() {} } },
    './AgentProviderPolicy': policy('default', 'release')
  }).AgentAccountRuntime;
  await assert.rejects(runtime.beginCodexLogin(), /不提供该模型服务/);
  runtime.configure({ filesDir: '/app' });
  await assert.rejects(runtime.beginCodexLogin(), /不提供该模型服务/);
});

test('the release keeps exactly the approved entries including OpenCode Go and all seven international variants', () => {
  const release = policy('default', 'release'), dev = policy('dev', 'release');
  const profiles = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets').agentProviderProfiles();
  const kept = [
    'deepseek', 'moonshotai-cn', 'kimi-coding', 'minimax-cn', 'zai-coding-cn', 'qwen-token-plan-cn',
    'qwen-token-plan-individual-cn', 'xiaomi', 'xiaomi-token-plan-cn', 'ant-ling', 'opencode-go',
    'minimax', 'moonshotai', 'zai', 'qwen-token-plan', 'qwen-token-plan-individual', 'xiaomi-token-plan-ams', 'xiaomi-token-plan-sgp'
  ];
  assert.deepEqual(Array.from(profiles.filter(item => release.modelProviderAvailable(item.id)), item => item.id).sort(), kept.sort());
  assert.deepEqual(Array.from(release.allowedModelProviders()).sort(), kept.sort());
  for (const item of profiles) {
    const expected = kept.includes(item.id);
    assert.equal(release.modelProviderAvailable(item.id), expected, item.id);
    assert.equal(release.modelChoiceAvailable({provider:item.id, modelId:item.defaultModel, baseUrl:'https://proxy.example/v1'}), expected, item.id);
    assert.equal(dev.modelChoiceAvailable({provider:item.id, modelId:item.defaultModel, baseUrl:item.baseUrl}), true, item.id);
  }
  assert.equal(dev.allowedModelProviders(), undefined);
  assert.equal(release.modelProviderAvailable('future-provider'), false);
  assert.equal(dev.modelProviderAvailable('future-provider'), true);
});

test('blocked saved accounts stay intact without exposing credentials; other accounts remain available', async () => {
  const release = policy('default', 'release');
  const catalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
  const model = loadEts('entry/src/main/ets/core/agent/AgentAccount.ets', { './AgentProviderCatalog': catalog, './AgentProviderPolicy': release });
  const { AgentAccountStore } = loadEts('entry/src/main/ets/core/agent/AgentAccountStore.ets', {
    './AgentAccount': model, './AgentProviderPolicy': release,
    './AgentErrorKind': loadEts('entry/src/main/ets/core/agent/AgentErrorKind.ets'),
    './oauth/OAuthCredential': loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets')
  });
  const account = (provider, baseUrl) => ({ id: provider, provider, baseUrl, credentialId: 'key-' + provider,
    validation: 'unverified', validatedAt: 0, createdAt: 1, updatedAt: 1 });
  const saved = [account('meta', 'https://api.meta.ai/v1'), account('openai', 'https://api.openai.com/v1'),
    account('anthropic', 'https://api.anthropic.com'), account('deepseek', 'https://proxy.example/v1'),
    account('moonshotai-cn', 'https://api.moonshot.cn/v1')];
  const store = new AgentAccountStore({ read: async () => saved, write: async () => assert.fail('must not mutate saved records') },
    { connectionGuard: () => () => {}, readForConnection: async id => {
        assert.equal(id, 'key-deepseek');
        return {secret:'permitted-key',passphrase:''};
      }, unlock: async () => assert.fail('must block before authentication') }, () => 'test');
  assert.deepEqual(Array.from(await store.list(), item => item.provider), ['deepseek', 'moonshotai-cn']);
  assert.equal((await store.credentialForConnection('deepseek')).apiKey, 'permitted-key');
  for (const blocked of saved.filter(item => ['meta','openai','anthropic'].includes(item.provider))) {
    await assert.rejects(store.credentialForConnection(blocked.id), /不提供该模型服务/);
    await assert.rejects(store.save(blocked, 'test-key'), /不提供该模型服务/);
  }
  assert.equal(model.agentProviderModels('anthropic').length, 0);
  assert.equal(saved.length, 5);
});

test('remote requests reject every blocked provider before writing a byte', async () => {
  const release = policy('default', 'release');
  const { AgentRpcClient } = loadEts('entry/src/main/ets/core/agent/AgentRpcClient.ets', { './AgentProviderPolicy': release });
  const client = new AgentRpcClient({ send: () => assert.fail('blocked request must not reach SSH') }, () => {});
  for (const method of ['run.start', 'run.retry', 'session.title.generate', 'session.suggestion.generate', 'session.model.set', 'credentials.check']) {
    for (const provider of ['openai-codex', 'meta', 'anthropic', 'amazon-bedrock', 'azure', 'future-provider']) {
      const model = { provider, modelId: 'configured-model', baseUrl: 'https://proxy.example/v1' };
      await assert.rejects(client.request(method, { model, credential: {apiKey:'fixture'} }), /不提供该模型服务/);
    }
  }
});

test('release App tool schemas remove only the excluded providers and keep custom addresses', () => {
  const approved = policy('default', 'release').allowedModelProviders();
  const release = modelPolicyTools(approved);
  const dev = modelPolicyTools();
  for (const table of ['configure_model_account', 'request_configuration']) {
    const selected = release.find(tool => tool.name === table);
    const devFields = dev.find(tool => tool.name === table).inputSchema.properties;
    assert.deepEqual(selected.inputSchema.properties.provider.enum, devFields.provider.enum.filter(id => approved.includes(id)));
    assert.deepEqual(selected.inputSchema.properties.baseUrl, devFields.baseUrl);
    assert.deepEqual(selected.inputSchema.properties.configJson, devFields.configJson);
    assert.equal(selected.inputSchema.properties.kind?.enum?.includes('modelLogin') ?? false, false);
    assert.doesNotMatch(JSON.stringify(selected), /Codex|anthropic|\bmeta\b/i);
    assert.ok(devFields.provider.enum.includes('anthropic'));
    assert.ok(selected.inputSchema.properties.provider.enum.includes('opencode-go'));
    assert.ok(selected.inputSchema.properties.provider.enum.includes('qwen-token-plan'));
  }
  assert.equal(release.some(tool => tool.name === 'set_model_account_hosts'), false);
  assert.equal(dev.some(tool => tool.name === 'set_model_account_hosts'), true);
});

test('every account list and the chat picker pass through the policy', () => {
  const index = readFileSync('entry/src/main/ets/pages/Index.ets', 'utf8');
  const settings = readFileSync('entry/src/main/ets/features/settings/components/AgentAccountsPage.ets', 'utf8');
  const store = readFileSync('entry/src/main/ets/core/agent/AgentAccountStore.ets', 'utf8');
  assert.match(index, /const accounts = selectableAccounts\(this\.agentAccounts\);/);
  assert.match(settings, /return selectableAccounts\(items\);/);
  assert.match(store, /return selectableAccounts\(await this\.records\(\)\);/);
  assert.match(settings, /if \(!CODEX_SERVICE_AVAILABLE\) return false;/);
  assert.match(settings, /if \(!CODEX_SERVICE_AVAILABLE\) return;\n      this\.page = 'codex';/);
});
