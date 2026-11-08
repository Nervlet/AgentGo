import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { loadEts } from '../helpers/ets-loader.mjs';

const locale = { language: 'en' };
const messages = loadEts('entry/src/main/ets/core/network/NativeProxyMessages.ets', {}, { __testLocaleState: locale });

test('every authored native network error code resolves in both languages while external messages are preserved', () => {
  const sources = ['entry/src/main/cpp/mihomo/bridge.cpp', 'entry/src/main/cpp/mihomo/go/main.go', 'plugins/packages/network-proxy/native/subscription.go']
    .map(path => readFileSync(new URL('../../' + path, import.meta.url), 'utf8')).join('\n');
  const codes = [...new Set(sources.match(/AGENTGO_PROXY_[A-Z_]+/g))];
  assert.ok(codes.length >= 24);
  for (const code of codes) {
    locale.language = 'en'; const english = messages.nativeProxyMessage(code);
    assert.notEqual(english, code); assert.doesNotMatch(english, /[\u3400-\u9fff]/);
    locale.language = 'zh-CN'; const chinese = messages.nativeProxyMessage(code);
    assert.notEqual(chinese, code); assert.match(chinese, /[\u3400-\u9fff]/);
  }
  assert.equal(messages.nativeProxyMessage('custom upstream message 自定义错误'), 'custom upstream message 自定义错误');
});

test('all native adapter operations translate owned rejections without changing node names or caller configuration', async () => {
  const state = { language: 'en' }, calls = [], input = { enabled: true, subscriptionContent: 'user configuration 中文', mode: 'rule', selectedNode: '用户线路' };
  const boundaryMessages = loadEts('entry/src/main/ets/core/network/NativeProxyMessages.ets', {}, { __testLocaleState: state });
  const proxy = Object.fromEntries(['normalize', 'start', 'stop', 'status', 'selectNode', 'testNode'].map(name => [name, async (...args) => {
    calls.push([name, ...args]); throw new Error('AGENTGO_PROXY_NODE_MISSING');
  }]));
  class NetworkProxyStatus {}
  const { NetworkProxyNative } = loadEts('entry/src/main/ets/core/network/NetworkProxyNative.ets', {
    './NativeProxyMessages': boundaryMessages,
    'libagentgo_proxy.so': { default: proxy },
    '@kit.NetworkKit': { connection: { getDefaultNet: async () => ({ netId: 1 }), getConnectionProperties: async () => ({ dnses: [{ address: '192.0.2.53' }] }) } },
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: 18 } },
    '@kit.DeviceCertificateKit': { certificateManager: { CertType: { CA_CERT_SYSTEM: 1 }, getCertificateStorePath: () => '/ca' } },
    './NetworkProxyModels': { NetworkProxyStatus }
  }, { __testLocaleState: state });
  const native = new NetworkProxyNative('/home');
  for (const operation of [() => native.normalize(input.subscriptionContent), () => native.apply(input), () => native.apply({ enabled: false }), () => native.status(),
    () => native.select('用户线路'), () => native.test('用户线路'), () => native.dispose()]) {
    await assert.rejects(operation(), /selected connection is not in the current subscription/);
  }
  const start = JSON.parse(calls.find(([name]) => name === 'start')[1]);
  assert.deepEqual(Array.from(start.dnsServers), ['192.0.2.53']);
  assert.equal(start.subscriptionContent, input.subscriptionContent); assert.equal(start.selectedNode, input.selectedNode);
  assert.equal(calls.find(([name]) => name === 'selectNode')[1], '用户线路');
  assert.equal(calls.find(([name]) => name === 'testNode')[1], '用户线路');
  state.language = 'zh-CN';
  await assert.rejects(native.status(), /所选线路不在当前订阅中/);
});
