import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { cloudflareHarness } from '../helpers/cloudflare-harness.mjs';
import { mcpServiceHarness } from '../helpers/mcp-service-harness.mjs';
import { models, harness as networkHarness } from '../helpers/network-proxy-harness.mjs';

function fixture() {
  const cloudflare = cloudflareHarness(), network = networkHarness(), mcp = mcpServiceHarness(), calls = [];
  let state = { id: 'browser-use', revision: '3', enabled: false, installed: false, noSandbox: false, rootUser: true, state: 'not-installed', message: '', blockingSessions: [] };
  const curated = { configure() {}, setHosts() {}, subscribe: () => () => {},
    status: async id => ({ ...state, id }),
    async save(id, target, patch, revision) {
      calls.push(['configure', id, target, patch, revision]);
      if (revision !== state.revision) throw Error('配置已变更');
      state = { ...state, ...patch, revision: String(Number(revision) + 1) }; return { ...state, id };
    },
    async install(id, target, revision, operationId) {
      calls.push(['install', id, target, revision, operationId]);
      return { ...state, id, state: 'downloading', message: '正在安装' };
    }
  };
  const { PluginService } = loadEts('entry/src/main/ets/core/application/PluginService.ets', {
    '../plugins/CuratedPluginRuntime': { CuratedPluginRuntime: curated },
    '../plugins/CuratedPluginModels': { isCuratedPlugin: id => ['web-access', 'browser-use'].includes(id) },
    '../cloudflare/CloudflareRuntime': { CloudflareRuntime: cloudflare.runtime },
    './SessionNamingPreferences': { SessionNamingPreferences: { initialize() {}, subscribe: () => () => {}, view: () => ({ enabled: true, revision: 0 }) } },
    '../network/NetworkProxyRuntime': { NetworkProxyRuntime: network.runtime }, '../network/NetworkProxyModels': models
  });
  PluginService.initialize({ filesDir: '/app' }); PluginService.setHosts([{ id: 'ssh-1', name: 'Server' }]);
  const { ApplicationIntegrations: app } = loadEts('entry/src/main/ets/core/application/ApplicationIntegrations.ets', {
    '../mcp/McpService': { McpService: { manager: () => mcp.service } }, './PluginService': { PluginService }
  });
  return { app, PluginService, cloudflare, mcp, calls };
}

test('MCP UI and tool writes return their committed public revision and share credential-origin and removal guards', async () => {
  const h = fixture();
  const first = await h.app.saveMcp({ name: 'Docs', url: 'https://docs.test/mcp', enabled: true, token: 'private-token' });
  assert.equal(first.hasToken, true); assert.ok(!JSON.stringify(first).includes('private-token'));
  const tool = { serverId: first.id, name: 'Renamed', url: first.url, enabled: true, expectedRevision: first.revision };
  const saved = JSON.parse(await h.app.execute('configure_mcp_server', tool));
  assert.equal(saved.server.name, 'Renamed'); assert.notEqual(saved.server.revision, first.revision);
  assert.equal((await h.mcp.service.connection(first.id)).token, 'private-token');
  await assert.rejects(h.app.execute('remove_mcp_server', { serverId: first.id, expectedRevision: first.revision }), /已变更/);
  await assert.rejects(h.app.execute('configure_mcp_server', { ...tool, expectedRevision: saved.server.revision, url: 'https://other.test/mcp' }), /重新填写或清除/);
  const changed = JSON.parse(await h.app.execute('configure_mcp_server', { ...tool, expectedRevision: saved.server.revision, url: 'https://other.test/mcp', clearToken: true }));
  assert.equal(changed.server.hasToken, false); assert.ok(!JSON.stringify(saved).includes('private-token'));
  await h.app.removeMcp(first.id, changed.server.revision); assert.equal((await h.mcp.service.list()).length, 0);
  const created = JSON.parse(await h.app.execute('configure_mcp_server', { name: 'Public', url: 'https://public.test/mcp', enabled: true }));
  const removed = JSON.parse(await h.app.execute('remove_mcp_server', { serverId: created.server.id, expectedRevision: created.server.revision }));
  assert.equal(removed.removed, true); assert.equal((await h.mcp.service.list()).length, 0);
});

test('concurrent MCP form and tool edits cannot overwrite the same revision or return another command revision', async () => {
  const h = fixture(), first = await h.app.saveMcp({ name: 'Original', url: 'https://docs.test/mcp', enabled: true });
  const attempts = await Promise.allSettled([
    h.app.saveMcp({ ...first, name: 'Native winner' }),
    h.app.execute('configure_mcp_server', { serverId: first.id, name: 'Agent contender', url: first.url, enabled: false, expectedRevision: first.revision })
  ]);
  assert.equal(attempts[0].status, 'fulfilled'); assert.equal(attempts[1].status, 'rejected');
  assert.match(attempts[1].reason.message, /已变更/);
  const committed = (await h.mcp.service.list())[0]; assert.equal(committed.name, 'Native winner');
  assert.equal(committed.revision, attempts[0].value.revision); assert.equal(committed.enabled, true);
});

test('Cloudflare public tools and native token form share validation, revision conflicts, and credential binding', async () => {
  const h = fixture(), targetId = 'ssh-1', pluginId = 'cloudflare-tunnel';
  const first = JSON.parse(await h.app.execute('configure_plugin', { pluginId, targetId, hostname: 'SSH.EXAMPLE.COM', enabled: false, expectedRevision: '0' }));
  assert.equal(first.snapshot.cloudflare.hostname, 'ssh.example.com');
  await assert.rejects(h.app.execute('configure_plugin', { pluginId, targetId, enabled: true, expectedRevision: '1' }), /启用前/);
  const native = await h.app.saveCloudflare(targetId, { enabled: true, clientId: 'private-id', clientSecret: 'private-secret' }, '1');
  assert.equal(native.hasServiceToken, true);
  await assert.rejects(h.app.execute('configure_plugin', { pluginId, targetId, enabled: false, expectedRevision: '1' }), /其他操作修改/);
  await assert.rejects(h.app.execute('configure_plugin', { pluginId, targetId, hostname: 'new.example.com', expectedRevision: '2' }), /重新填写/);
  const cleared = JSON.parse(await h.app.execute('configure_plugin', { pluginId, targetId, enabled: false, hostname: 'new.example.com', clearToken: true, expectedRevision: '2' }));
  assert.equal(cleared.snapshot.cloudflare.hasServiceToken, false); assert.equal(cleared.snapshot.revision, '3');
  assert.ok(!JSON.stringify([native, first, cleared]).includes('private-')); assert.equal(h.cloudflare.disk.get(targetId).clientSecret, '');
});

test('curated install preserves task identity and sandbox-only edits preserve enablement with revision guards', async () => {
  const h = fixture();
  const configured = JSON.parse(await h.app.execute('configure_plugin', { pluginId: 'browser-use', targetId: 'ssh-1', noSandbox: true, expectedRevision: '3' }));
  assert.equal(configured.snapshot.curated.noSandbox, true); assert.equal(configured.snapshot.curated.enabled, false);
  assert.equal(h.calls[0][3].enabled, false); assert.equal(h.calls[0][3].noSandbox, true);
  await assert.rejects(h.app.configurePlugin('browser-use', 'ssh-1', { enabled: true }, '3'), /已变更/);
  const installing = JSON.parse(await h.app.execute('install_plugin', { pluginId: 'browser-use', targetId: 'ssh-1', expectedRevision: '4' }, 'native-operation-7'));
  assert.equal(installing.snapshot.curated.state, 'downloading'); assert.equal(h.calls.at(-1)[4], 'native-operation-7');
  await assert.rejects(h.app.configurePlugin('web-access', 'ssh-1', { noSandbox: true }, '4'), /沙箱设置/);
  await assert.rejects(h.app.configurePlugin('browser-use', 'ssh-1', { enabled: true, hostname: 'ssh.example.com' }, '4'), /精选插件/);
  await assert.rejects(h.app.configurePlugin('network-proxy', 'local', { enabled: true, noSandbox: true }, '0'), /其他插件/);
  assert.equal(await h.app.execute('unrelated_operation', {}), undefined);
});

test('native curated installation passes stable operation IDs to the existing remote durable installer', async () => {
  const requests = [];
  const { CuratedPluginRuntime } = loadEts('entry/src/main/ets/core/plugins/CuratedPluginRuntime.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: () => 'ui-operation' } },
    '../network/NetworkProxyRemote': { NetworkProxyRemote: class { async request(host, method, params) { requests.push({ host, method, params }); return { curatedPlugin: { id: params.pluginId, state: 'downloading' } }; } } },
    './CuratedPluginModels': { isCuratedPlugin: id => ['web-access', 'browser-use'].includes(id) }
  });
  CuratedPluginRuntime.configure({}); CuratedPluginRuntime.setHosts([{ id: 'ssh-1', name: 'Server' }]);
  await CuratedPluginRuntime.install('browser-use', 'ssh-1', '4', 'agent-operation');
  await CuratedPluginRuntime.install('browser-use', 'ssh-1', '4', 'agent-operation');
  await CuratedPluginRuntime.install('web-access', 'ssh-1', '4');
  assert.deepEqual(requests.map(request => request.params.requestId), ['agent-operation', 'agent-operation', 'ui-operation']);
  assert.ok(requests.every(request => request.method === 'plugins.curated.install' && request.params.revision === '4'));
});
