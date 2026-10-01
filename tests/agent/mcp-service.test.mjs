import test from 'node:test';
import assert from 'node:assert/strict';
import { randomUUID } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
function serviceHarness() {
  let disk = ''; const events = [];
  const { McpService, validateMcpUrl } = loadEts('entry/src/main/ets/core/mcp/McpService.ets', {
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID }, url: { URL } },
    '../credentials/HuksCredentialCipher': { HuksCredentialCipher: class { async open(record) { return Buffer.from(record.ciphertext, 'base64').toString(); } async seal(_id, text) { return { ciphertext: Buffer.from(text).toString('base64'), nonce: 'fixture' }; } } },
    '../credentials/DeviceCredentialStorage': { DeviceCredentialStorage: class {} },
    '../storage/SettingsFile': { readSettingsFile: (_path, max) => { assert.ok(disk.length <= max); return disk; }, writeSettingsFile: (_path, value) => { disk = value; } }
  });
  McpService.configure({ filesDir: '/app' }); const service = McpService.manager(); service.subscribe(() => events.push('changed'));
  return { service, validateMcpUrl, events };
}
test('MCP configuration shares revision-safe writes, redacted reads and fixed-address token binding', async () => {
  const { service, events, validateMcpUrl } = serviceHarness();
  await service.save({ name: 'Docs', url: 'https://docs.test/mcp', enabled: true, token: 'fixture-secret' });
  const first = (await service.list())[0]; assert.equal(first.hasToken, true); assert.ok(!JSON.stringify(first).includes('fixture-secret'));
  await assert.rejects(service.save({ ...first, url: 'https://other.test/mcp' }), /重新填写或清除/);
  await service.save({ ...first, name: 'Changed' }); await assert.rejects(service.remove(first.id, first.revision), /已变更/);
  let current = (await service.list())[0]; assert.equal((await service.connection(current.id)).token, 'fixture-secret');
  await service.save({ ...current, enabled: false }); await assert.rejects(service.connection(current.id), /关闭/);
  current = (await service.list())[0]; await service.remove(current.id, current.revision); assert.equal((await service.list()).length, 0); assert.equal(events.length, 4);
  for (const url of ['file:///secret', 'https://user:token@host/mcp', 'https://host/mcp?token=secret', 'https://host/mcp#secret', 'https://host\\evil/mcp']) assert.throws(() => validateMcpUrl(url));
  assert.equal(validateMcpUrl('http://127.0.0.1:3000/mcp'), 'http://127.0.0.1:3000/mcp');
});
test('the maximum supported MCP configuration remains readable after encrypted serialization', async () => {
  const { service } = serviceHarness();
  for (let i = 0; i < 16; i++) await service.save({ name: 'Server ' + i, url: 'https://host.test/' + i, enabled: true, token: 'x'.repeat(16000) });
  assert.equal((await service.list()).length, 16); await assert.rejects(service.save({ name: 'overflow', url: 'https://host.test/mcp', enabled: true }), /最多/);
});
test('native App tool scheduler overlaps reads but gives writes an exclusive FIFO barrier', async () => {
  const { LocalToolScheduler } = loadEts('entry/src/main/ets/core/agent/local/LocalToolScheduler.ets');
  const scheduler = new LocalToolScheduler(), started = [], finish = [];
  const submit = (id, read) => scheduler.submit(read, () => new Promise(resolve => { started.push(id); finish[id] = resolve; }));
  const promises = [submit(0, true), submit(1, true), submit(2, true), submit(3, false), submit(4, true)];
  await new Promise(r => setImmediate(r)); assert.deepEqual(started, [0, 1, 2]);
  finish[0](); finish[1](); await new Promise(r => setImmediate(r)); assert.deepEqual(started, [0, 1, 2]);
  finish[2](); await new Promise(r => setImmediate(r)); assert.deepEqual(started, [0, 1, 2, 3]);
  finish[3](); await new Promise(r => setImmediate(r)); assert.deepEqual(started, [0, 1, 2, 3, 4]); finish[4](); await Promise.all(promises);
});
