import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

test('failed OAuth storage initialization publishes no partial runtime and a later configure retries successfully', () => {
  let attempts = 0, configured = 0;
  class Store { configureOAuth() { configured++; } }
  class Storage { constructor() { attempts++; if (attempts === 1) throw Error('temporary mkdir failure'); } }
  const { AgentAccountRuntime: runtime } = loadEts('entry/src/main/ets/core/agent/AgentAccountRuntime.ets', {
    '@kit.ArkTS': { util: {} }, '../credentials/CredentialRuntime': { CredentialRuntime: { configure() {}, vault() { return {}; } } },
    './AgentAccountStore': { AgentAccountStore: Store }, './DeviceAgentAccountStorage': { DeviceAgentAccountStorage: class {} },
    './oauth/ChatGptOAuth':{ChatGptOAuth:class {}},
    './oauth/NativeChatGptPlatform':{NativeChatGptPlatform:class {}},
    './oauth/OAuthCredential': { clearOAuthCredential() {} },
    './oauth/CodexOAuth': { CodexOAuth: class {} }, './oauth/DeviceOAuthStorage': { DeviceOAuthStorage: Storage },
    './oauth/NativeOAuthTransport': { NativeOAuthTransport: class {} }, '../network/NetworkProxyRuntime': { NetworkProxyRuntime: { configure() {} } }
  });
  assert.doesNotThrow(() => runtime.cancelCodexLogin());
  assert.throws(() => runtime.configure({ filesDir: '/app' }), /mkdir/);
  assert.throws(() => runtime.store(), /未初始化/);
  runtime.configure({ filesDir: '/app' }); assert.equal(attempts, 2); assert.equal(configured, 1); assert.ok(runtime.store() instanceof Store);
  runtime.configure({ filesDir: '/app' }); assert.equal(attempts, 2); assert.equal(configured, 1);
});
