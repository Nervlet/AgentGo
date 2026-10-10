import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { McpConfiguration } from '../src/mcp-configuration.mjs';
function fixture(t) {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-mcp-config-'));
  t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  return { root, manager: new McpConfiguration(root) };
}
const httpDraft = (name = 'docs') => ({ name, transport: 'http', url: 'https://docs.test/mcp', enabled: true });

test('MCP config belongs to its device and standard Pi file, keeps unrelated fields and never returns secrets', t => {
  const { manager: a } = fixture(t), { manager: b } = fixture(t);
  fs.mkdirSync(a.directory, { recursive: true });
  fs.writeFileSync(a.file, JSON.stringify({ autoEnableCodemode: false, mcpServers: { other: { command: 'node', args: ['server.js'], env: { SECRET: 'keep-me' }, timeout: 45 } } }));
  const first = a.save({ ...httpDraft(), token: 'private-token' }).mcpServer;
  assert.equal(first.hasToken, true); assert.equal(b.list().mcpServers.length, 0);
  assert.ok(!JSON.stringify(a.list()).includes('private-token')); assert.ok(!JSON.stringify(a.list()).includes('keep-me'));
  const raw = JSON.parse(fs.readFileSync(a.file));
  assert.equal(raw.mcpServers.docs.headers.Authorization, 'Bearer private-token'); assert.equal(raw.mcpServers.other.env.SECRET, 'keep-me');
  assert.equal(raw.mcpServers.other.timeout, 45); assert.equal(raw.autoEnableCodemode, false);
  assert.equal(fs.statSync(a.file).mode & 0o777, 0o600);
  a.save({ ...first, enabled: false }); assert.equal(a.list().mcpServers.find(s => s.id === first.id).enabled, false);
  assert.throws(() => a.remove(first.id, first.revision), /已变更/);
});

test('private management reads stored literals for one server without changing files or exposing other credentials or OAuth', t => {
  const {manager}=fixture(t);manager.save({...httpDraft('other'),token:'unrelated-secret'});
  const saved=manager.save({...httpDraft('selected'),enabled:false,token:'selected-secret'}).mcpServer;
  const before=fs.readFileSync(manager.file,'utf8');assert.equal(manager.readSecrets(saved.id,saved.revision).mcpSecrets.token,'selected-secret');
  assert.equal(fs.readFileSync(manager.file,'utf8'),before);assert.ok(!JSON.stringify(manager.list()).includes('selected-secret'));
  assert.throws(()=>manager.readSecrets(saved.id,'stale'),/已变更/);assert.throws(()=>manager.readSecrets('missing',saved.revision),/已变更/);
  const raw=JSON.parse(before);raw.mcpServers.selected.oauth={refreshToken:'never-expose'};raw.mcpServers.selected.env={KEY:'${ENV_REFERENCE}'};
  fs.writeFileSync(manager.file,JSON.stringify(raw));const current=manager.list().mcpServers.find(s=>s.id===saved.id);
  const result=manager.readSecrets(current.id,current.revision);assert.ok(result.mcpSecrets.environmentJson.includes('${ENV_REFERENCE}'));
  assert.ok(!JSON.stringify(result).includes('unrelated-secret'));assert.ok(!JSON.stringify(result).includes('never-expose'));
});

test('stale writes, names and authorization retargets are rejected without replacing the file', t => {
  const { manager } = fixture(t), first = manager.save({ ...httpDraft(), token: 'private-token' }).mcpServer;
  const before = fs.readFileSync(manager.file, 'utf8');
  assert.throws(() => manager.save({ ...first, url: 'https://other.test/mcp' }), /重新填写或清除/);
  assert.throws(() => manager.save(httpDraft()), /同名/);
  for (const name of ['bad name', '__proto__', 'constructor']) assert.throws(() => manager.save(httpDraft(name)), /名称/);
  assert.equal(fs.readFileSync(manager.file, 'utf8'), before);
  const second = manager.save({ ...first, url: 'https://other.test/mcp', clearToken: true }).mcpServer;
  assert.equal(second.hasToken, false); assert.throws(() => manager.save(first), /已变更/);
  manager.remove(second.id, second.revision); assert.equal(manager.list().mcpServers.length, 0);
});

test('stdio saves preserve private env on normal edits and require explicit clearing on command changes', t => {
  const { manager } = fixture(t);
  const first = manager.save({ name: 'local_tools', transport: 'stdio', command: 'node', argumentsJson: '["server.js"]', enabled: true, environmentJson: '{"API_KEY":"secret-value"}' }).mcpServer;
  assert.equal(first.hasEnvironment, true); assert.ok(!JSON.stringify(first).includes('secret-value'));
  const second = manager.save({ ...first, enabled: false }).mcpServer;
  assert.equal(JSON.parse(fs.readFileSync(manager.file)).mcpServers.local_tools.env.API_KEY, 'secret-value');
  assert.throws(() => manager.save({ ...second, argumentsJson: '["other.js"]' }), /重新填写或清除/);
  const third = manager.save({ ...second, argumentsJson: '["other.js"]', clearEnvironment: true }).mcpServer;
  assert.equal(third.hasEnvironment, false);
  assert.throws(() => manager.save({ ...third, argumentsJson: '{}'}), /JSON/);
  assert.throws(() => manager.save({ ...third, environmentJson: '{"TOKEN":17}'}), /JSON/);
});

test('external file edits, symlinks and malformed files fail safely and custom authentication never changes destination', t => {
  const { manager, root } = fixture(t), first = manager.save(httpDraft()).mcpServer;
  const raw = JSON.parse(fs.readFileSync(manager.file)); raw.mcpServers.docs.headers = { 'X-Secret': 'private' };
  fs.writeFileSync(manager.file, JSON.stringify(raw)); assert.throws(() => manager.save(first), /已变更/);
  const current = manager.list().mcpServers[0]; assert.throws(() => manager.save({ ...current, url: 'https://other.test/mcp', clearToken: true }), /自定义认证/);
  fs.writeFileSync(manager.file, '{bad'); assert.throws(() => manager.list(), /格式有误/);
  fs.unlinkSync(manager.file); const other = path.join(root, 'other.json'); fs.writeFileSync(other, '{}'); fs.symlinkSync(other, manager.file);
  assert.throws(() => manager.save(httpDraft()), /符号链接/); assert.equal(fs.readFileSync(other, 'utf8'), '{}');
});
