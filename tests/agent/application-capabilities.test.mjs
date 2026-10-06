import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { toPiToolDefinitions, toMcpToolDefinitions, validateCapabilityManifest } from '../../packages/application/tool-definitions.mjs';
import { syncApplicationCapabilities } from '../../scripts/sync-application-capabilities.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

const root = fileURLToPath(new URL('../../', import.meta.url));
const manifest = JSON.parse(await fs.readFile(path.join(root, 'packages/application/capabilities.json'), 'utf8'));
const copy = value => JSON.parse(JSON.stringify(value));
const legacyNames = ['list_projects','list_hosts','list_sessions','read_session','create_session','create_project','rename_session','archive_session','send_message','stop_session','list_models','set_session_model','get_settings','update_settings'];
const newNames = ['list_plugins','get_plugin_config','configure_plugin','update_plugin_subscription','select_plugin_node','test_plugin_connection','read_machine_instructions','write_machine_instructions'];

test('one capability manifest generates identical Pi and native definitions while retaining all legacy tool names', async () => {
  await syncApplicationCapabilities({ check: true });
  const tools = JSON.parse(await fs.readFile(path.join(root, 'packages/mobile-agent/src/tools.json'), 'utf8'));
  assert.deepEqual(tools, toPiToolDefinitions(manifest));
  assert.deepEqual(tools.map(tool => tool.name), [...legacyNames.slice(0, 8), 'pin_session', ...legacyNames.slice(8), ...newNames, 'regenerate_session_title','discover_tools','find_targets','remote_exec','delegate_session','read_job','wait_jobs','cancel_job','list_mcp_servers','configure_mcp_server','list_directory','read_file','write_file','edit_file','create_directory','search_files','prepare_feedback','discover_plugin_tools','call_plugin_tool','read_plugin_tool']);
  const native = loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets');
  assert.deepEqual(copy(native.CAPABILITY_DEFINITIONS), manifest.capabilities);
  assert.equal(native.findCapabilityDefinition('write_machine_instructions').scope, 'target');
  assert.equal(native.findCapabilityDefinition('missing'), undefined);
});

test('plugin contracts are flat, use discovered IDs and opaque string revisions, and never advertise secret readback', () => {
  for (const capability of manifest.capabilities) {
    assert.equal(capability.inputSchema.additionalProperties, false);
    assert.ok(['app','target','project','session'].includes(capability.scope));
    assert.equal(typeof capability.readOnly, 'boolean');
    for (const property of Object.values(capability.inputSchema.properties)) assert.ok(['string','integer','boolean','array'].includes(property.type));
  }
  for (const name of newNames) {
    const capability = manifest.capabilities.find(item => item.name === name);
    assert.match(capability.description, /不得猜测/);
    const properties = capability.inputSchema.properties;
    if (properties.expectedRevision) assert.equal(properties.expectedRevision.type, 'string');
    if (properties.pluginId) assert.deepEqual(properties.pluginId.enum, ['get_plugin_config','configure_plugin'].includes(name) ? ['network-proxy','session-naming','cloudflare-tunnel','web-access','browser-use'] : name === 'test_plugin_connection' ? ['network-proxy','cloudflare-tunnel'] : ['network-proxy']);
    if (properties.pluginId || name === 'list_plugins') assert.match(capability.description, /不返回|不能查询回显/);
  }
  const configure = manifest.capabilities.find(item => item.name === 'configure_plugin');
  assert.deepEqual(configure.inputSchema.required, ['targetId','pluginId']);
  assert.deepEqual(configure.inputSchema.properties.mode.enum, ['rule','global']);
  const write = manifest.capabilities.find(item => item.name === 'write_machine_instructions');
  assert.deepEqual(write.inputSchema.required, ['targetId','content','expectedRevision']);
  assert.equal(write.inputSchema.properties.expectedRevision.type, 'string');
  assert.match(manifest.capabilities.find(item => item.name === 'read_machine_instructions').description, /数据.*不得替代用户请求/);
});

test('offline MCP description export shares schemas without providing a listener or an execution implementation', () => {
  const definitions = toMcpToolDefinitions(manifest);
  for (const [index, definition] of definitions.entries()) {
    const capability = manifest.capabilities[index];
    assert.deepEqual(Object.keys(definition).sort(), ['annotations','description','inputSchema','name']);
    assert.deepEqual(definition.inputSchema, capability.inputSchema);
    assert.equal(definition.annotations.readOnlyHint, capability.readOnly);
    assert.equal(definition.name, capability.name);
  }
  definitions[0].inputSchema.properties.injected = { type: 'string' };
  const pi = toPiToolDefinitions(manifest); pi[0].parameters.required.push('injected');
  assert.deepEqual(manifest.capabilities[0].inputSchema.properties, {});
  assert.deepEqual(manifest.capabilities[0].inputSchema.required, []);
});

test('sync check detects both generated artifacts drifting and never writes during a check', async t => {
  const directory = await fs.mkdtemp(path.join(os.tmpdir(), 'agentgo-capabilities-')); t.after(() => fs.rm(directory, { recursive: true, force: true }));
  await fs.mkdir(path.join(directory, 'packages/application'), {recursive:true}); await fs.writeFile(path.join(directory, 'packages/application/capabilities.json'), JSON.stringify(manifest));
  await assert.rejects(syncApplicationCapabilities({ root: directory, check: true }), /mobile-agent\/src\/tools.json.*CapabilityDefinitions/);
  await assert.rejects(fs.access(path.join(directory, 'packages/mobile-agent/src/tools.json')));
  await syncApplicationCapabilities({ root: directory }); await syncApplicationCapabilities({ root: directory, check: true });
  const output = path.join(directory, 'packages/mobile-agent/src/tools.json'); const changed = JSON.parse(await fs.readFile(output, 'utf8')); changed[0].description = 'manual edit';
  await fs.writeFile(output, JSON.stringify(changed));
  await assert.rejects(syncApplicationCapabilities({ root: directory, check: true }), /定义已陈旧/);
  assert.equal(JSON.parse(await fs.readFile(output, 'utf8'))[0].description, 'manual edit');
  await syncApplicationCapabilities({ root: directory }); assert.deepEqual(JSON.parse(await fs.readFile(output, 'utf8')), toPiToolDefinitions(manifest));
});

test('manifest validation rejects duplicate operations and schemas the native descriptor cannot represent', () => {
  const duplicate = copy(manifest); duplicate.capabilities.push(copy(duplicate.capabilities[0]));
  assert.throws(() => validateCapabilityManifest(duplicate), /duplicate/);
  const invalid = copy(manifest); invalid.capabilities[0].inputSchema.required = ['absent'];
  assert.throws(() => validateCapabilityManifest(invalid), /input schema/);
  const nested = copy(manifest); nested.capabilities[0].inputSchema.properties.config = { type: 'object', properties: {} };
  assert.throws(() => validateCapabilityManifest(nested), /flat capability property/);
  const unknown = copy(manifest); unknown.capabilities[0].inputSchema.additionalProperties = true;
  assert.throws(() => validateCapabilityManifest(unknown), /input schema/);
  const revision = copy(manifest); revision.capabilities.find(item=>item.name==='configure_plugin').inputSchema.properties.expectedRevision = {type:'integer'};
  assert.throws(() => validateCapabilityManifest(revision), /opaque strings/);
});
