import test from 'node:test';
import assert from 'node:assert/strict';
import { mcpServiceHarness } from '../helpers/mcp-service-harness.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
const draft = { transport: 'http', name: 'Remote', url: 'https://remote.test/mcp', enabled: true };

test('MCP management routes explicit device IDs without forwarding local configuration or falling back on failure', async () => {
  const h = mcpServiceHarness();
  await h.device.save('local', { ...draft, name: 'Phone', token: 'phone-only' });
  assert.equal(h.requests.length, 0);
  const remote = { ...draft, id: 'remote', revision: 'r1', hasToken: false, hasEnvironment: false, editable: true, command: '', argumentsJson: '[]' };
  h.setRemoteRequest(async (_host, method, params) => method === 'mcp.list' ? { mcpServers: [remote] } : method === 'mcp.save' ? { mcpServer: { ...remote, ...params.mcpDraft } } : { removed: true });
  assert.equal((await h.device.list('ssh-1'))[0].id, 'remote');
  await h.device.save('ssh-1', draft); await h.device.remove('ssh-1', 'remote', 'r1');
  assert.deepEqual(h.requests.map(r => r.method), ['mcp.list', 'mcp.save', 'mcp.remove']);
  assert.ok(!JSON.stringify(h.requests).includes('phone-only'));
  await assert.rejects(h.device.list('missing'), /SSH/); await assert.rejects(h.device.list(undefined), /SSH/);
  h.setRemoteRequest(async () => { throw Error('network unavailable'); });
  await assert.rejects(h.device.save('ssh-1', draft), /network unavailable/);
  assert.equal((await h.service.list())[0].name, 'Phone');
  await assert.rejects(h.device.save('local', { ...draft, transport: 'stdio' }), /HTTP/);
});

test('private MCP preview requires an unlock, captures device identity, and remains absent from public tools', async () => {
  const h=mcpServiceHarness();h.vault.unlocked=false;
  await assert.rejects(h.device.savedSecrets('ssh-1','server','r1'),/身份验证/);assert.equal(h.requests.length,0);
  h.vault.unlocked=true;h.setRemoteRequest(async()=>({mcpSecrets:{token:'remote-token',environmentJson:'{"KEY":"remote-env"}'}}));
  assert.equal((await h.device.savedSecrets('ssh-1','server','r1')).token,'remote-token');
  const reply={token:'old-token',environmentJson:'old-env'};
  h.setRemoteRequest(async()=>{h.device.setHosts([{...h.hosts[0],hostname:'changed.test'}]);return{mcpSecrets:reply};});
  await assert.rejects(h.device.savedSecrets('ssh-1','server','r1'),/连接已变更/);assert.deepEqual(reply,{token:'',environmentJson:''});
  const {ApplicationIntegrations:app}=loadEts('entry/src/main/ets/core/application/ApplicationIntegrations.ets',{'../mcp/DeviceMcpRuntime':{DeviceMcpRuntime:h.device},'./PluginService':{PluginService:{}}});
  assert.equal(await app.execute('read_mcp_secrets',{targetId:'ssh-1'}),undefined);
});

test('native remote forms receive public connection fields, while tool reads and commits omit arguments and credentials', async () => {
  const h = mcpServiceHarness();
  const remote = { ...draft, id: 'remote', transport: 'stdio', command: 'node', argumentsJson: '["private-argument"]', revision: 'r1', hasEnvironment: true, editable: true };
  h.setRemoteRequest(async (_host, method) => method === 'mcp.list' ? { mcpServers: [remote] } : { mcpServer: remote });
  const { ApplicationIntegrations: app } = loadEts('entry/src/main/ets/core/application/ApplicationIntegrations.ets', {
    '../mcp/DeviceMcpRuntime': { DeviceMcpRuntime: h.device }, './PluginService': { PluginService: {} }
  });
  assert.match((await h.device.list('ssh-1'))[0].argumentsJson, /private-argument/);
  for (const name of ['list_mcp_servers', 'configure_mcp_server']) {
    const result = await app.execute(name, { targetId: 'ssh-1', ...draft });
    assert.ok(!result.includes('private-argument')); assert.ok(!result.includes('argumentsJson'));
  }
});


test('environment configuration can be read without revealing the dedicated MCP token or stale device data', async () => {
  const h=mcpServiceHarness();h.vault.unlocked=false;
  const reply={token:'dedicated-secret-token',environmentJson:'{"LOG_LEVEL":"debug"}'};
  h.setRemoteRequest(async()=>({mcpSecrets:reply}));
  assert.equal(await h.device.savedEnvironment('ssh-1','server','r1'),'{"LOG_LEVEL":"debug"}');
  assert.deepEqual(reply,{token:'',environmentJson:''});
  await assert.rejects(h.device.savedSecrets('ssh-1','server','r1'),/身份验证/);
  assert.equal(await h.device.savedEnvironment('local','server','r1'),'');
  h.setRemoteRequest(async()=>{h.device.setHosts([{...h.hosts[0],hostname:'changed.test'}]);return{mcpSecrets:{token:'old-token',environmentJson:'old-env'}};});
  await assert.rejects(h.device.savedEnvironment('ssh-1','server','r1'),/连接已变更/);
});
