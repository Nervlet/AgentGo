import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { McpClient, StreamableHttpTransport } from '@earendil-works/pi-mcp';
import { CuratedPluginService } from '../src/curated-plugins.mjs';
import { BuiltinPluginService } from '../src/plugins.mjs';
import { embeddedCatalog, validateCatalog, releaseDigest } from '../src/curated-catalog.mjs';

async function fixture(t, options = {}) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-curated-'));
  const calls = [], closes = [], clients = new Map();
  const service = new CuratedPluginService(directory, { installer: async entry => path.join(directory, entry.id + '-release'),
    backendFactory: async (id, session) => {
      const key = id + ':' + session; clients.set(key, (clients.get(key) ?? 0) + 1);
      return { listTools: async () => [{ name: 'echo', description: 'fixture', inputSchema: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] } }],
        callTool: async (name, args) => { calls.push({ id, session, name, args }); return { content: [{ type: 'text', text: args.text }] }; }, close: async () => closes.push(key) };
    }, ...options });
  await service.start(); t.after(async () => { await service.close(); await fs.rm(directory, { recursive: true, force: true }); });
  async function install(id = 'web-access', request = 'install-1') {
    await service.install(id, request, String(service.state(id).revision));
    await service.installations.get(id); await service.tick();
  }
  return { service, directory, calls, closes, clients, install };
}
test('installation waits for an idle host and preserves settings, profile and the old installation on failure', async t => {
  let busy = true, reject = false;
  const h = await fixture(t, { isBusy: () => busy, installer: async () => { if (reject) throw Error('PLUGIN_INTEGRITY_FAILED'); return '/versions/new-release'; } });
  await h.install(); assert.equal((await h.service.status('web-access')).state, 'waiting');
  assert.equal((await h.service.status('web-access')).version, '');
  busy = false; await h.service.tick(); const before = await h.service.status('web-access'); assert.equal(before.enabled, true);
  const profile = path.join(h.directory, 'web-access/sessions/fixture/profile'); await fs.mkdir(profile, { recursive: true }); await fs.writeFile(path.join(profile, 'cookie'), 'saved-login');
  reject = true; await h.install('web-access', 'install-repair'); const after = await h.service.status('web-access');
  assert.equal(after.version, before.version); assert.equal(after.enabled, true); assert.match(after.message, /校验失败/);
  assert.equal(await fs.readFile(path.join(profile, 'cookie'), 'utf8'), 'saved-login');
});
test('managed HTTP MCP uses standard discovery and calls; clients reconnect to the same conversation backend', async t => {
  const h = await fixture(t); await h.install();
  const connect = async session => { const client = new McpClient({ name: 'fixture', version: '1' });
    await client.connect(new StreamableHttpTransport({ url: h.service.baseUrl + '/web-access/' + session,
      headers: { Authorization: 'Bearer ' + h.service.token }, openGetStream: false })); return client; };
  for (let turn = 0; turn < 2; turn++) {
    const client = await connect('conversation-a'); const tools = await client.listTools(); assert.equal(tools[0].name, 'echo');
    const result = await client.callTool('echo', { text: 'turn-' + turn }); assert.equal(result.content[0].text, 'turn-' + turn); await client.close();
  }
  const other = await connect('conversation-b'); await other.listTools(); await other.close();
  assert.equal(h.clients.get('web-access:conversation-a'), 1); assert.equal(h.clients.get('web-access:conversation-b'), 1);
  assert.equal(h.closes.length, 0);
  const unauthorized = await fetch(h.service.baseUrl + '/web-access/conversation-a', { method: 'POST', body: '{}' }); assert.equal(unauthorized.status, 401);
  await assert.rejects(h.service.tools('web-access', '..'), /会话标识/);
});
test('phone agent leases prevent activation between browser calls and expire after a disconnected phone', async t => {
  const h = await fixture(t); await h.install();
  const before = h.service.state('web-access').installedKey;
  h.service.lease('phone-conversation', true);
  await h.install('web-access', 'repair');
  assert.equal((await h.service.status('web-access')).state, 'waiting');
  assert.equal(h.service.state('web-access').installedKey, before);
  await assert.rejects(h.service.configure('web-access', { enabled: false }), /任务结束|安装完成/);
  h.service.leases.set('phone-conversation', Date.now() - 1); await h.service.tick();
  assert.equal((await h.service.status('web-access')).state, 'ready');
  assert.equal(h.service.busy(), false);
  h.service.lease('phone-conversation', true); h.service.lease('phone-conversation', false); assert.equal(h.service.busy(), false);
});
test('daemon shutdown cancels dependency work and marks installation interrupted without enabling it', async t => {
  let cancelled = false;
  const h = await fixture(t, { installer: async (_entry, _directory, { signal }) => new Promise((_resolve, reject) => {
    signal.addEventListener('abort', () => { cancelled = true; reject(Error('PLUGIN_INSTALL_INTERRUPTED')); }, { once: true });
  }) });
  await h.service.install('web-access', 'cancel-install'); await h.service.close();
  assert.equal(cancelled, true); assert.equal((await h.service.status('web-access')).state, 'interrupted');
  assert.equal((await h.service.status('web-access')).enabled, false);
});
test('global curated calls prepare the selected proxy and hold its settings while a phone lease is active', async t => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-curated-route-'));
  const service = new BuiltinPluginService(directory, { curated: { installer: async () => '/fixture/release',
    backendFactory: async () => ({ listTools: async () => [{ name: 'echo', inputSchema: { type: 'object' } }], callTool: async () => ({ content: [] }), close: async () => {} }) } });
  await service.start(); t.after(async () => { await service.close(); await fs.rm(directory, { recursive: true, force: true }); });
  await service.curated.install('web-access', 'prepare'); await service.curated.installations.get('web-access'); await service.curated.tick();
  let prepared = 0; service.network.prepare = async () => prepared++;
  await service.handle('plugins.curated.lease', { sessionId: 'phone', leaseActive: true }); assert.equal(service.network.isBusy(), true);
  const tools = await service.handle('plugins.curated.tools', { pluginId: 'web-access', sessionId: 'phone' });
  assert.equal(JSON.parse(tools.pluginTools[0].parameters).type, 'object');
  await service.handle('plugins.curated.call', { pluginId: 'web-access', sessionId: 'phone', toolName: 'echo', argumentsJson: '{}', requestId: 'call' });
  assert.equal(prepared, 2);
});
test('concurrent duplicate tool submissions have one durable receipt and cannot expose another session result', async t => {
  const h = await fixture(t); await h.install();
  const [a, b] = await Promise.all([h.service.startTool('web-access', 'conversation', 'echo', { text: 'once' }, 'operation-1'), h.service.startTool('web-access', 'conversation', 'echo', { text: 'once' }, 'operation-1')]);
  assert.equal(a.jobId, b.jobId);
  for (let count = 0; count < 20 && (await h.service.readTool(a.jobId, 'conversation')).state === 'running'; count++) await new Promise(resolve => setTimeout(resolve, 10));
  const result = await h.service.readTool(a.jobId, 'conversation'); assert.equal(result.state, 'completed'); assert.match(result.resultJson, /once/); assert.equal(h.calls.length, 1);
  await assert.rejects(h.service.readTool(a.jobId, 'another'), /其他会话/);
  await assert.rejects(h.service.startTool('web-access', 'conversation', 'echo', { text: 'changed' }, 'operation-1'), /其他请求/);
});
test('curated updates reject changed releases and unsupported adapters, accept compatible releases and preserve installed version', async t => {
  const catalog = await embeddedCatalog(); let candidate = structuredClone(catalog);
  const h = await fixture(t, { fetchImpl: async () => new Response(JSON.stringify(candidate)) }); await h.install();
  candidate.plugins[0].version = '0.2.0'; await h.service.checkUpdates();
  const available = await h.service.status('web-access'); assert.equal(available.updateAvailable, true); assert.equal(available.version, '0.1.0');
  candidate.plugins[0].files['package.json'].sha256 = 'f'.repeat(64);
  await assert.rejects(h.service.checkUpdates(), /同版本/);
  assert.throws(() => validateCatalog({ ...catalog, adapter: 2 }), /不兼容/);
  const mirrored = structuredClone(catalog); mirrored.plugins[0].files['package.json'].url = 'https://github.com/Nervlet/AgentGo-runtime/releases/download/plugins-0.1.0/package.json';
  assert.equal(releaseDigest(mirrored.plugins[0]), releaseDigest(catalog.plugins[0]));
  mirrored.plugins[0].files['package.json'].url = 'http://127.0.0.1/evil'; assert.throws(() => validateCatalog(mirrored), /地址无效/);
});
test('an older cached online catalog cannot hide the newer bundled approved version', async t => {
  const h = await fixture(t), bundled = h.service.catalog.plugins.find(entry => entry.id === 'web-access');
  h.service.state('web-access').latest = { ...bundled, version: '0.0.9' };
  assert.equal((await h.service.status('web-access')).availableVersion, bundled.version);
  await h.install(); assert.equal((await h.service.status('web-access')).version, bundled.version);
});
