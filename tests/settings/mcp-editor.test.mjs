import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { mcpServiceHarness } from '../helpers/mcp-service-harness.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/McpPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'McpPage');
function fixture() {
  const h = mcpServiceHarness(), result = { exports: {} };
  const { ApplicationIntegrations } = loadEts('entry/src/main/ets/core/application/ApplicationIntegrations.ets', {
    '../mcp/McpService': { McpService: { manager: () => h.service } }, './PluginService': { PluginService: {} }
  });
  runInNewContext(compiled, { exports: result.exports, require(name) {
    if (name === '../../../core/application/ApplicationIntegrations') return { ApplicationIntegrations };
    assert.equal(name, '../../../core/mcp/McpService'); return { McpService: { manager: () => h.service } };
  } });
  return { ...h, app: ApplicationIntegrations, page: new result.exports.McpPage() };
}

test('MCP form and Agent share saved configuration, address binding, explicit token clearing and stale-delete protection', async () => {
  const h = fixture(); h.page.open(); h.page.name = 'Private docs'; h.page.url = 'https://docs.test/mcp'; h.page.token = 'private-token';
  await h.page.save(); assert.equal(h.page.editing, false); assert.equal(h.page.token, '');
  const first = h.page.servers[0]; h.page.open(first); assert.equal(h.page.token, ''); h.page.url = 'https://other.test/mcp';
  await h.page.save(); assert.equal(h.page.editing, true); assert.match(h.page.error, /重新填写或清除/);
  assert.equal((await h.service.list())[0].url, first.url);
  h.page.clearToken = true; await h.page.save(); assert.equal(h.page.editing, false); assert.equal(h.page.servers[0].hasToken, false);
  const second = h.page.servers[0]; h.page.open(second);
  const renamed = JSON.parse(await h.app.execute('configure_mcp_server', { serverId: second.id, name: 'Updated by agent', url: second.url, enabled: true, expectedRevision: second.revision }));
  await h.page.remove(); assert.match(h.page.error, /已变更/); assert.equal((await h.service.list()).length, 1);
  h.page.open(renamed.server); await h.page.remove(); assert.equal((await h.service.list()).length, 0); assert.equal(h.page.editing, false);
  h.page.aboutToDisappear();
});
