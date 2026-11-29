import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const policy = (product, buildMode) => loadEts('entry/src/main/ets/core/agent/AgentProviderPolicy.ets',
  { BuildProfile: { PRODUCT_NAME: product, BUILD_MODE_NAME: buildMode } });
const accounts = () => [
  { id: 'codex', provider: 'openai-codex' },
  { id: 'deepseek', provider: 'deepseek' }
];

test('only the reviewed release package omits the Codex model service', () => {
  assert.equal(policy('default', 'release').CODEX_SERVICE_AVAILABLE, false);
  assert.equal(policy('dev', 'debug').CODEX_SERVICE_AVAILABLE, true);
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
