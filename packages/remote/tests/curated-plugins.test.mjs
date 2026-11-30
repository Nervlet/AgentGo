import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { McpClient, StreamableHttpTransport } from '@earendil-works/pi-mcp';
import { CuratedPluginService } from '../src/curated-plugins.mjs';
import { BuiltinPluginService } from '../src/plugins.mjs';
import { embeddedCatalog, validateCatalog, releaseDigest, releaseKey, digest } from '../src/curated-catalog.mjs';

test('browser catalog requires verified Linux ARM64 dependencies', async () => {
  const catalog = await embeddedCatalog();
  const browser = catalog.plugins.find(entry => entry.id === 'agent-browser');
  const target = browser.platforms['linux-arm64'];
  assert.deepEqual(Object.keys(target),['chrome']);
  assert.equal(target.chrome.executable, 'chrome-linux-arm64/chrome');
  delete browser.platforms['linux-arm64'];
  assert.throws(() => validateCatalog(catalog), /缺少目标平台/);
});

async function fixture(t, options = {}) {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-curated-'));
  const calls = [], closes = [], clients = new Map(); let installations = 0;
  const service = new CuratedPluginService(directory, { installer: async entry => {
      const release = path.join(directory, entry.id, 'versions', releaseKey(entry) + '-' + ++installations);
      await fs.mkdir(release, { recursive: true }); await fs.writeFile(path.join(release, '.ready'), releaseDigest(entry)); return release;
    }, backendFactory: async (id, session, versionDirectory) => {
      const key = id + ':' + session; clients.set(key, (clients.get(key) ?? 0) + 1);
      return { listTools: async () => [{ name: 'echo', description: 'fixture', inputSchema: { type: 'object', properties: { text: { type: 'string' } }, required: ['text'] } }],
        callTool: async (name, args) => { calls.push({ id, session, name, args, versionDirectory }); return { content: [{ type: 'text', text: args.text }] }; }, close: async () => closes.push(key) };
    }, ...options });
  await service.start(); t.after(async () => { await service.close(); await fs.rm(directory, { recursive: true, force: true }); });
  async function install(id = 'web-access', request = 'install-1') {
    if (id === 'agent-browser' && process.getuid?.() === 0 && !service.state(id).noSandbox) await service.configure(id, { enabled: false, noSandbox: true });
    await service.install(id, request, String(service.state(id).revision));
    await service.installations.get(id); await service.tick();
  }
  async function upgrade(id, change, chrome) {
    const entry = structuredClone(service.approved(id));
    Object.values(entry.files)[0].sha256 = digest(change);
    if (chrome) for (const platform of Object.values(entry.platforms)) platform.chrome.version = chrome;
    service.catalog.plugins = service.catalog.plugins.map(value => value.id === id ? entry : value);
    await service.tick(); await service.installations.get(id); await service.tick();
  }
  return { service, directory, calls, closes, clients, install, upgrade };
}
test('first installations enable despite unrelated Agent jobs and phone leases; failed updates preserve the old version and profile', async t => {
  let reject = false;
  const h = await fixture(t, { isBusy: () => true, installer: async entry => { if (reject) throw Error('PLUGIN_INTEGRITY_FAILED'); return '/versions/' + entry.id; } });
  h.service.lease('unrelated-phone', true);
  for (const id of ['web-access', 'agent-browser']) {
    await h.install(id); const status = await h.service.status(id);
    assert.equal(status.state, 'ready'); assert.equal(status.enabled, true); assert.deepEqual(status.blockingSessions, []);
  }
  const before = await h.service.status('web-access'); assert.equal(h.service.busy(), true);
  const profile = path.join(h.directory, 'web-access/sessions/fixture/profile'); await fs.mkdir(profile, { recursive: true }); await fs.writeFile(path.join(profile, 'cookie'), 'saved-login');
  reject = true; await h.install('web-access', 'install-repair'); const after = await h.service.status('web-access');
  assert.equal(after.installed, before.installed); assert.equal(h.service.state('web-access').installedKey, 'web-access'); assert.equal(after.enabled, true); assert.match(after.message, /校验失败/);
  assert.equal(await fs.readFile(path.join(profile, 'cookie'), 'utf8'), 'saved-login');
});
test('structured installation failures preserve stage and UUID across polling/restart and clear after a successful retry', async t => {
  let fail = true;
  const h = await fixture(t, { installer: async (_entry, _directory, { diagnosticStage }) => {
    diagnosticStage('extract-browser');
    if (fail) throw Object.assign(Error('private command path /home/user/secret'), { code: 'ENOENT', diagnostic: 'API key secret' });
    return '/versions/web-access';
  } });
  await h.install(); const first = await h.service.status('web-access');
  assert.equal(first.failure.stage, 'extract-browser'); assert.equal(first.failure.code, 'PLUGIN_COMMAND_MISSING');
  assert.match(first.message, /解压浏览器/); assert.equal(JSON.stringify(first.failure).includes('secret'), false);
  assert.equal((await h.service.status('web-access')).failure.id, first.failure.id);
  const saved = JSON.parse(await fs.readFile(h.service.file('web-access'), 'utf8'));
  assert.deepEqual(saved.failure, first.failure); assert.equal(JSON.stringify(saved).includes('/home/user'), false);
  await h.service.close();
  const reopened = new CuratedPluginService(h.directory, { installer: h.service.installer });
  await reopened.start(); t.after(() => reopened.close());
  assert.equal((await reopened.status('web-access')).failure.id, first.failure.id);
  fail = false; await reopened.install('web-access', 'retry'); await reopened.installations.get('web-access'); await reopened.tick();
  assert.equal((await reopened.status('web-access')).failure, undefined);
  assert.equal((await reopened.status('web-access')).state, 'ready');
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
test('phone runs retain their discovered Web Access version while new runs get the update; leases expire without blocking activation', async t => {
  const h = await fixture(t); await h.install();
  const before = h.service.state('web-access').installedKey;
  h.service.lease('phone-conversation', true);
  await h.service.tools('web-access', 'phone-conversation');
  await h.upgrade('web-access', 'update-2');
  assert.equal((await h.service.status('web-access')).state, 'ready');
  assert.notEqual(h.service.state('web-access').installedKey, before);
  await h.service.call('web-access', 'phone-conversation', 'echo', { text: 'old' });
  assert.equal(path.basename(h.calls.at(-1).versionDirectory), before); assert.deepEqual(h.closes, []);
  await h.service.call('web-access', 'new-conversation', 'echo', { text: 'new' });
  assert.equal(path.basename(h.calls.at(-1).versionDirectory), h.service.state('web-access').installedKey);
  await assert.rejects(h.service.configure('web-access', { enabled: false }), /此插件的任务结束/);
  h.service.leases.set('phone-conversation', Date.now() - 1); await h.service.tick();
  assert.equal((await h.service.status('web-access')).state, 'ready');
  assert.equal(h.service.busy(), false);
  h.service.lease('phone-conversation', true); h.service.lease('phone-conversation', false); assert.equal(h.service.busy(), false);
});
test('remote runs pin versions before MCP discovery; HTTP tools and calls keep the same schema through multiple updates', async t => {
  const active = new Set(['remote-task']);
  const h = await fixture(t, { sessionInfo: id => ({ active: active.has(id), title: 'remote task' }) }); await h.install();
  const old = h.service.state('web-access').installedKey;
  const managed = JSON.parse(h.service.environment('remote-task').AGENTGO_CURATED_MCP);
  assert.equal(managed.plugins[0].directoryKey, old);
  await h.upgrade('web-access', 'update-2'); await h.upgrade('web-access', 'update-3');
  const client = new McpClient({ name: 'pinned task', version: '1' }); t.after(() => client.close());
  await client.connect(new StreamableHttpTransport({ url: h.service.baseUrl + '/web-access/remote-task?version=' + old,
    headers: { Authorization: 'Bearer ' + h.service.token }, openGetStream: false }));
  await client.listTools(); await client.callTool('echo', { text: 'old-run' });
  assert.equal(path.basename(h.calls.at(-1).versionDirectory), old);
  const oldDirectory = path.join(h.directory, 'web-access/versions', old);
  assert.equal((await fs.stat(oldDirectory)).isDirectory(), true);
  active.delete('remote-task'); await client.close();
  h.service.backends.get('web-access:remote-task').usedAt = 0; await h.service.tick();
  await assert.rejects(fs.stat(oldDirectory), { code: 'ENOENT' });
  assert.equal((await fs.stat(path.join(h.directory, 'web-access/versions', h.service.state('web-access').previousKey))).isDirectory(), true);
  h.service.environment('remote-task'); active.add('remote-task');
  await h.service.call('web-access', 'remote-task', 'echo', { text: 'next-run' });
  assert.equal(path.basename(h.calls.at(-1).versionDirectory), h.service.state('web-access').installedKey);
});
test('ordinary Browser updates retain a running backend and close it before the next run opens its profile', async t => {
  const events = [];
  const h = await fixture(t, { backendFactory: async (_id, session, directory) => {
    events.push('open:' + path.basename(directory));
    return { listTools: async () => [{ name: 'echo', inputSchema: { type: 'object' } }], callTool: async () => ({ content: [] }),
      close: async () => { await new Promise(setImmediate); events.push('close:' + path.basename(directory)); } };
  } });
  await h.install('agent-browser'); const old = h.service.state('agent-browser').installedKey;
  h.service.lease('browser-task', true); await h.service.tools('agent-browser', 'browser-task');
  await h.service.call('agent-browser', 'browser-task', 'echo', {});
  await h.upgrade('agent-browser', 'update-2'); const next = h.service.state('agent-browser').installedKey;
  await h.service.call('agent-browser', 'browser-task', 'echo', {}); assert.deepEqual(events, ['open:' + old]);
  h.service.lease('browser-task', false); h.service.lease('browser-task', true);
  await h.service.tools('agent-browser', 'browser-task');
  assert.deepEqual(events, ['open:' + old, 'close:' + old, 'open:' + next]);
});
test('engine upgrades wait only for Browser users, list those tasks, and preserve login data; Web Access remains independent', async t => {
  const h = await fixture(t, { isBusy: () => true, sessionInfo: id => ({ title: id === 'browser-task' ? '登录中的浏览器任务' : '无关任务' }) });
  await h.install(); await h.install('agent-browser');
  h.service.lease('web-task', true); await h.service.tools('web-access', 'web-task');
  h.service.lease('browser-task', true); await h.service.tools('agent-browser', 'browser-task');
  await h.service.call('agent-browser', 'browser-task', 'echo', {});
  const profile = path.join(h.directory, 'agent-browser/sessions/browser-task/profile');
  await fs.mkdir(profile, { recursive: true }); await fs.writeFile(path.join(profile, 'cookie'), 'saved-login');
  await h.upgrade('agent-browser', 'update-2', '999.0.0.1');
  const waiting = await h.service.status('agent-browser'); assert.equal(waiting.state, 'waiting');
  assert.deepEqual(waiting.blockingSessions, [{ sessionId: 'browser-task', title: '登录中的浏览器任务' }]);
  assert.match(waiting.message, /浏览器任务/); assert.deepEqual(h.closes, []);
  await h.upgrade('web-access', 'update-2'); assert.equal((await h.service.status('web-access')).installed, true);
  h.service.leases.set('browser-task', Date.now() - 1); await h.service.tick();
  assert.equal((await h.service.status('agent-browser')).state, 'ready'); assert.equal(h.service.busy(), true);
  assert.deepEqual(h.closes, ['agent-browser:browser-task']);
  assert.equal(await fs.readFile(path.join(profile, 'cookie'), 'utf8'), 'saved-login');
  const backup = (await fs.readdir(path.join(h.directory, 'agent-browser'))).find(name => name.startsWith('profile-backup-'));
  assert.equal(await fs.readFile(path.join(h.directory, 'agent-browser', backup, 'browser-task/profile/cookie'), 'utf8'), 'saved-login');
});
test('discovering Browser tools alone does not delay an engine upgrade; that run can still call its pinned version', async t => {
  const h = await fixture(t, { isBusy: () => true, sessionInfo: () => ({ active: true }) });
  await h.install(); await h.install('agent-browser');
  h.service.environment('ordinary-agent'); await h.service.tools('web-access', 'ordinary-agent');
  const old = h.service.state('agent-browser').installedKey; await h.service.tools('agent-browser', 'ordinary-agent');
  await h.upgrade('agent-browser', 'update-2', '999.0.0.1');
  assert.equal((await h.service.status('agent-browser')).installed, true);
  await h.service.call('agent-browser', 'ordinary-agent', 'echo', { text: 'pinned after discovery' });
  assert.equal(path.basename(h.calls.at(-1).versionDirectory), old);
});
test('updates never close an in-flight tool call or change its schema; changing that plugin remains blocked until it completes', async t => {
  let unblock, entered; const started = new Promise(resolve => entered = resolve); const events = [];
  const h = await fixture(t, { backendFactory: async (_id, _session, directory) => ({
    listTools: async () => [{ name: path.basename(directory), inputSchema: { type: 'object' } }],
    callTool: async name => { entered(); await new Promise(resolve => unblock = resolve); return { content: [{ type: 'text', text: name }] }; },
    close: async () => events.push('closed')
  }) });
  await h.install(); const old = h.service.state('web-access').installedKey;
  const operation = h.service.call('web-access', 'calling-task', old, {}); await started;
  await h.upgrade('web-access', 'update-2');
  assert.equal((await h.service.status('web-access')).state, 'ready'); assert.deepEqual(events, []);
  await assert.rejects(h.service.configure('web-access', { enabled: false }), /此插件的任务结束/);
  unblock(); assert.equal((await operation).content[0].text, old);
  assert.deepEqual(events, []); assert.equal(h.service.activeCalls, 0);
});
test('startup resumes a validated waiting installation while other jobs run, but incomplete downloads require retry', async t => {
  const h = await fixture(t, { isBusy: () => true }); await h.install();
  const state = h.service.state('web-access');
  state.installed = null; state.installedKey = null; state.enabled = false;
  const entry = h.service.approved('web-access'), directoryKey = 'validated-release';
  const release = path.join(h.directory, 'web-access/versions', directoryKey);
  await fs.mkdir(release, { recursive: true }); await fs.writeFile(path.join(release, '.ready'), releaseDigest(entry));
  state.pending = { requestId: 'resume-install', entry, directoryKey, state: 'waiting' }; await h.service.save('web-access');
  const browser = h.service.state('agent-browser'); browser.pending = { requestId: 'incomplete', entry: h.service.approved('agent-browser'), state: 'installing' }; await h.service.save('agent-browser');
  await h.service.close();
  const resumed = new CuratedPluginService(h.directory, { isBusy: () => true }); await resumed.start(); t.after(() => resumed.close());
  assert.equal((await resumed.status('web-access')).state, 'ready'); assert.equal((await resumed.status('web-access')).enabled, true);
  assert.equal((await resumed.status('agent-browser')).state, 'interrupted'); assert.equal((await resumed.status('agent-browser')).enabled, false);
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
  const { pluginJob } = await service.handle('plugins.curated.call', { pluginId: 'web-access', sessionId: 'phone', toolName: 'echo', argumentsJson: '{}', requestId: 'call' });
  for (let count = 0; count < 100 && service.curated.jobs.has(pluginJob.jobId); count++) await new Promise(resolve => setTimeout(resolve, 10));
  assert.equal(service.curated.jobs.has(pluginJob.jobId), false);
  assert.equal((await service.curated.readTool(pluginJob.jobId, 'phone')).state, 'completed');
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

test('App runtime replacement updates changed adapter content in the background, preserving disabled state and profile', async t => {
  const h = await fixture(t); await h.install(); await h.service.configure('web-access', { enabled: false });
  const old = h.service.state('web-access').installedKey, catalog = structuredClone(h.service.catalog);
  const profile = path.join(h.directory, 'web-access/sessions/phone/profile/cookie');
  await fs.mkdir(path.dirname(profile), { recursive: true }); await fs.writeFile(profile, 'saved-login');
  catalog.plugins[0].files['package.json'].sha256 = digest('new adapter, same upstream');
  await h.service.close();
  let finish, enter, prepared = false, fetched = 0;
  const started = new Promise(resolve => enter = resolve);
  const resumed = new CuratedPluginService(h.directory, { catalogLoader: async () => catalog, prepare: async () => { prepared = true; },
    fetchImpl: async () => { fetched++; throw Error('No catalog download expected'); }, installer: async entry => {
      assert.equal(prepared, true); enter(); await new Promise(resolve => finish = resolve); return h.service.installer(entry);
    } });
  t.after(() => resumed.close()); await resumed.start(); await started;
  assert.equal((await resumed.status('web-access')).installed, true);
  assert.equal((await resumed.status('web-access')).enabled, false);
  assert.equal((await resumed.status('agent-browser')).state, 'not-installed');
  const updating = resumed.installations.get('web-access'); finish(); await updating; await resumed.tick();
  assert.notEqual(resumed.state('web-access').installedKey, old);
  assert.equal(resumed.state('web-access').installed.upstreamVersion, h.service.state('web-access').installed.upstreamVersion);
  assert.equal((await resumed.status('web-access')).state, 'disabled'); assert.equal(fetched, 0);
  assert.equal(await fs.readFile(profile, 'utf8'), 'saved-login'); await resumed.close();
});

test('failed automatic alignment preserves the installed plugin and does not loop or retry after restart; explicit retry succeeds', async t => {
  const h = await fixture(t); await h.install();
  const old = h.service.state('web-access').installedKey, catalog = structuredClone(h.service.catalog);
  catalog.plugins[0].files['package.json'].sha256 = digest('new bundled content'); await h.service.close();
  let attempts = 0;
  const failed = new CuratedPluginService(h.directory, { catalogLoader: async () => catalog, installer: async () => { attempts++; throw Error('PLUGIN_INTEGRITY_FAILED'); } });
  t.after(() => failed.close()); await failed.start(); await failed.installations.get('web-access');
  for (let i = 0; i < 3; i++) await failed.tick();
  assert.equal(attempts, 1); assert.equal(failed.state('web-access').installedKey, old);
  assert.equal((await failed.status('web-access')).enabled, true); assert.match((await failed.status('web-access')).message, /校验失败/);
  await failed.close();
  const retry = new CuratedPluginService(h.directory, { catalogLoader: async () => catalog, installer: async entry => { attempts++; return h.service.installer(entry); } });
  t.after(() => retry.close()); await retry.start(); await retry.tick(); assert.equal(attempts, 1);
  await retry.install('web-access', 'explicit-retry'); await retry.installations.get('web-access'); await retry.tick();
  assert.equal(attempts, 2); assert.notEqual(retry.state('web-access').installedKey, old);
  assert.equal((await retry.status('web-access')).message, ''); await retry.close();
});

test('the bundled manifest can pin an older upstream and remains the only update authority', async t => {
  const h = await fixture(t); await h.install();
  const old = h.service.state('web-access').installedKey;
  h.service.catalog = structuredClone(h.service.catalog); h.service.catalog.plugins[0].upstreamVersion = '0.1.0';
  h.service.state('web-access').latest = { ...h.service.approved('web-access'), upstreamVersion: '999.0.0' };
  await h.service.tick(); await h.service.installations.get('web-access'); await h.service.tick();
  assert.equal(h.service.state('web-access').installed.upstreamVersion, '0.1.0');
  assert.notEqual(h.service.state('web-access').installedKey, old);
  const status = await h.service.status('web-access');
  for (const field of ['version', 'upstreamVersion', 'availableVersion', 'updateAvailable', 'compatible', 'checkedAt', 'releaseNotes']) assert.ok(!Object.hasOwn(status, field));
});

test('a waiting installation from different App content is not activated on restart', async t => {
  const h = await fixture(t); await h.install(); const catalog = structuredClone(h.service.catalog), state = h.service.state('web-access');
  const old = state.installedKey, entry = structuredClone(state.installed), directoryKey = 'staged-other-app';
  entry.files['package.json'].sha256 = digest('other app');
  const release = path.join(h.directory, 'web-access/versions', directoryKey);
  await fs.mkdir(release, { recursive: true }); await fs.writeFile(path.join(release, '.ready'), releaseDigest(entry));
  state.pending = { requestId: 'other-app', entry, directoryKey, state: 'waiting' }; await h.service.save('web-access'); await h.service.close();
  const resumed = new CuratedPluginService(h.directory, { catalogLoader: async () => catalog });
  t.after(() => resumed.close()); await resumed.start();
  assert.equal(resumed.state('web-access').installedKey, old); assert.equal((await resumed.status('web-access')).state, 'interrupted');
  await resumed.close();
});

test('the independent plugin check RPC is removed without preparing a network route', async t => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-curated-method-'));
  const service = new BuiltinPluginService(directory); t.after(async () => { await service.close(); await fs.rm(directory, { recursive: true, force: true }); });
  await service.start(); service.network.prepare = async () => assert.fail('removed RPC must not access the network');
  await assert.rejects(service.handle('plugins.curated.check', {}), { code: 'METHOD_NOT_FOUND' });
});
