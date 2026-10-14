import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { mcpServiceHarness } from '../helpers/mcp-service-harness.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/McpPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'McpPage');
function fixture() {
  const drafts = memorySettingsDrafts();
  const h = mcpServiceHarness(), result = { exports: {} };
  const { ApplicationIntegrations } = loadEts('entry/src/main/ets/core/application/ApplicationIntegrations.ets', {
    '../mcp/DeviceMcpRuntime': { DeviceMcpRuntime: h.device }, './PluginService': { PluginService: {} }
  });
  runEts(compiled, { exports: result.exports, Scroller: class { scrollTo() {} }, require(name) {
    if (name === '../../../core/storage/SettingsDrafts') return { SettingsDrafts: drafts };
    if (name === '../../../core/application/ApplicationIntegrations') return { ApplicationIntegrations };
    assert.equal(name, '../../../core/mcp/DeviceMcpRuntime'); return { DeviceMcpRuntime: h.device };
  } });
  return { ...h, drafts, app: ApplicationIntegrations, page: new result.exports.McpPage() };
}

test('saved MCP token preview does not change the form, stored revision, clearing choice or drafts', async () => {
  const h=fixture();const server=await h.device.save('local',{transport:'http',name:'Saved',url:'https://saved.test/mcp',enabled:false,token:'saved-private-token'});
  h.page.servers=[server];h.page.open(server);const before=h.page.saved;
  assert.equal(await h.page.readSavedSecret(),'saved-private-token');assert.equal(h.page.token,'');assert.equal(h.page.dirty(),false);assert.equal(h.page.saved,before);
  h.page.report();assert.equal(JSON.stringify(h.drafts.snapshot()).includes('saved-private-token'),false);
  assert.equal((await h.service.list())[0].revision,server.revision);
});

test('MCP form and Agent share saved configuration, address binding, explicit token clearing and stale-delete protection', async () => {
  const h = fixture(); h.page.open(); h.page.name = 'Private docs'; h.page.url = 'https://docs.test/mcp'; h.page.token = 'private-token';
  await h.page.save(); assert.equal(h.page.editing, false); assert.equal(h.page.token, '');
  const first = h.page.servers[0]; h.page.open(first); assert.equal(h.page.token, ''); h.page.url = 'https://other.test/mcp';
  await h.page.save(); assert.equal(h.page.editing, true); assert.match(h.page.error, /重新填写或清除/);
  assert.equal((await h.service.list())[0].url, first.url);
  h.page.clearToken = true; await h.page.save(); assert.equal(h.page.editing, false); assert.equal(h.page.servers[0].hasToken, false);
  const second = h.page.servers[0]; h.page.open(second);
  const renamed = JSON.parse(await h.app.execute('configure_mcp_server', { targetId: 'local', transport: 'http', serverId: second.id, name: 'Updated by agent', url: second.url, enabled: true, expectedRevision: second.revision }));
  await h.page.remove(); assert.match(h.page.error, /已变更/); assert.equal((await h.service.list()).length, 1);
  h.page.open(renamed.server); await h.page.remove(); assert.equal((await h.service.list()).length, 0); assert.equal(h.page.editing, false);
  h.page.aboutToDisappear();
});

test('device switching retains separate drafts and secrets, late remote reads cannot replace the local list', async () => {
  const h = fixture(); h.page.hosts = h.hosts;
  await h.device.save('local', { transport: 'http', name: 'Phone', url: 'https://phone.test/mcp', enabled: true });
  await h.page.reload(); h.page.open(); h.page.name = 'Phone draft'; h.page.token = 'phone-secret';
  let release, entered;
  const started = new Promise(resolve => { entered = resolve; });
  h.setRemoteRequest(async () => { entered(); return new Promise(resolve => { release = resolve; }); });
  const pending = h.page.selectTarget(1); await started; await h.page.selectTarget(0);
  release({ mcpServers: [{ id: 'remote-only', name: 'Remote' }] }); await pending;
  assert.equal(h.page.targetId, 'local'); assert.equal(h.page.name, 'Phone draft'); assert.equal(h.page.token, 'phone-secret');
  assert.equal(h.page.servers[0].name, 'Phone');
  h.setRemoteRequest(async () => ({ mcpServers: [] })); await h.page.selectTarget(1); h.page.open();
  h.page.name = 'remote_draft'; h.page.transport = 'stdio'; h.page.command = 'node'; h.page.environmentJson = '{"TOKEN":"remote-secret"}';
  await h.page.selectTarget(0); assert.equal(h.page.token, 'phone-secret'); assert.equal(h.drafts.keys('mcp/draft/').length, 2);
  await h.page.selectTarget(1); assert.equal(h.page.token, ''); assert.equal(h.page.environmentJson, '{"TOKEN":"remote-secret"}');
  for (const width of [390, 1000, 390]) { h.page.viewportWidth = width; h.page.hostsChanged(); assert.equal(h.page.name, 'remote_draft'); }
  let allowed = false; h.page.onLeaveAllowed = () => { allowed = true; }; h.page.leave(true); assert.equal(allowed, true);
  h.page.aboutToDisappear(); assert.equal(h.drafts.keys('mcp/draft/').length, 2); assert.equal(h.page.environmentJson, '');
});

test('removed or retargeted devices keep the draft but cannot receive a save or a late list', async () => {
  const h = fixture(); h.page.hosts = h.hosts; h.setRemoteRequest(async () => ({ mcpServers: [] }));
  await h.page.selectTarget(1); h.page.open(); h.page.name = 'unsaved'; h.page.url = 'https://remote.test/mcp';
  h.device.setHosts([]); h.page.hosts = []; h.page.hostsChanged();
  const count = h.requests.length; await h.page.save();
  assert.equal(h.requests.length, count); assert.equal(h.page.name, 'unsaved'); assert.equal(h.page.editing, true);
  assert.equal(h.page.targetValid, false); assert.match(h.page.error, /草稿已保留/);
  h.page.aboutToDisappear();
});

test('leaving and remounting MCP restores an unfinished secret draft without configuring a service', async () => {
  const h = fixture(); h.page.open(); h.page.name = 'resume later'; h.page.url = 'https://draft.test/mcp'; h.page.token = 'draft-private-token';
  h.page.report(); let allowed = 0; h.page.onLeaveAllowed = () => allowed++; h.page.leave(true);
  assert.equal(allowed, 1); assert.equal((await h.service.list()).length, 0);
  h.page.aboutToDisappear(); assert.equal(h.page.token, '');
  const resumed = new h.page.constructor(); resumed.aboutToAppear(); await resumed.reload();
  assert.equal(resumed.editing, true); assert.equal(resumed.name, 'resume later'); assert.equal(resumed.token, 'draft-private-token');
  resumed.leave(); assert.equal(resumed.editing, false); resumed.open(); assert.equal(resumed.token, 'draft-private-token');
  await resumed.save(); assert.equal((await h.service.list()).length, 1); assert.equal(h.drafts.keys('mcp/draft/').length, 0);
  resumed.aboutToDisappear();
  const afterSave = new h.page.constructor(); afterSave.aboutToAppear(); await afterSave.reload();
  assert.equal(afterSave.editing, false); assert.equal(afterSave.token, ''); afterSave.aboutToDisappear();
});

test('different services on one device retain independent revisions and only explicit Save changes one service', async () => {
  const h = fixture();
  for (const name of ['first', 'second']) await h.device.save('local', { transport: 'http', name, url: `https://${name}.test/mcp`, enabled: true });
  await h.page.reload(); const [first, second] = h.page.servers;
  h.page.open(first); h.page.name = 'first draft'; h.page.report(); h.page.leave();
  h.page.open(second); h.page.name = 'second draft'; h.page.report(); h.page.leave();
  assert.deepEqual(Array.from(await h.service.list(), item => item.name).sort(), ['first', 'second']);
  h.page.open(first); assert.equal(h.page.name, 'first draft'); assert.equal(h.page.revision, first.revision);
  await h.page.save(); assert.equal(h.drafts.keys('mcp/draft/').length, 1);
  h.page.open(second); assert.equal(h.page.name, 'second draft');
  h.page.discardDraft(); assert.equal(h.page.name, 'second'); assert.equal(h.drafts.keys('mcp/draft/').length, 0);
  assert.deepEqual(Array.from(await h.service.list(), item => item.name).sort(), ['first draft', 'second']);
  h.page.aboutToDisappear();
});
