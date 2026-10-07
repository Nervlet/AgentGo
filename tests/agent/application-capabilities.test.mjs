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
test('one capability manifest generates identical Pi and native definitions', async () => {
  await syncApplicationCapabilities({ check: true });
  const tools = JSON.parse(await fs.readFile(path.join(root, 'packages/mobile-agent/src/tools.json'), 'utf8'));
  assert.deepEqual(tools, toPiToolDefinitions(manifest));
  const native = loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets');
  assert.deepEqual(copy(native.CAPABILITY_DEFINITIONS), manifest.capabilities);
  assert.deepEqual(copy(native.APPLICATION_UI_ACTIONS), manifest.uiActions);
  assert.equal(native.findCapabilityDefinition('save_host').handler, 'hosts');
  assert.equal(native.findCapabilityDefinition('write_machine_instructions').scope, 'target');
  assert.equal(native.findCapabilityDefinition('missing'), undefined);
});

test('capability contracts are flat and use opaque string revisions', () => {
  for (const capability of manifest.capabilities) {
    assert.equal(capability.inputSchema.additionalProperties, false);
    assert.ok(['app','target','project','session'].includes(capability.scope));
    assert.equal(typeof capability.readOnly, 'boolean');
    for (const property of Object.values(capability.inputSchema.properties)) assert.ok(['string','integer','boolean','array'].includes(property.type));
  }
  for (const capability of manifest.capabilities.filter(item => item.handler === 'integrations' && item.name.includes('plugin'))) {
    const properties = capability.inputSchema.properties;
    if (properties.expectedRevision) assert.equal(properties.expectedRevision.type, 'string');
  }
  const configure = manifest.capabilities.find(item => item.name === 'configure_plugin');
  assert.deepEqual(configure.inputSchema.required, ['targetId','pluginId']);
  assert.deepEqual(configure.inputSchema.properties.mode.enum, ['rule','global']);
  const write = manifest.capabilities.find(item => item.name === 'write_machine_instructions');
  assert.deepEqual(write.inputSchema.required, ['targetId','content','expectedRevision']);
  assert.equal(write.inputSchema.properties.expectedRevision.type, 'string');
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


test('UI business action registry has declared matching tools and reviewable native interaction boundaries', () => {
  for (const action of manifest.uiActions) {
    for (const name of action.tools) assert.equal(manifest.capabilities.find(tool => tool.name === name).handler, action.handler, action.id);
    if (action.exposure !== 'tool') assert.ok(action.reason?.trim().length > 10, action.id);
  }
  assert.equal(manifest.uiActions.find(action => action.id === 'credentials.import').exposure, 'interaction');
  assert.equal(manifest.uiActions.find(action => action.id === 'layout.fold').exposure, 'presentation');
  assert.deepEqual(manifest.uiActions.find(action => action.id === 'remoteFiles.standardSaveAcceptance').tools, ['write_workspace_file']);
  assert.equal(manifest.uiActions.find(action => action.id === 'workspace.fileTransfer').exposure, 'interaction');
  assert.match(manifest.uiActions.find(action => action.id === 'workspace.fileTransfer').reason, /system pickers/i);
});

test('remote file and Git contracts validate real service boundaries without weakening native save acceptance', () => {
  const native = loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets');
  const { validateCapabilityArgs } = loadEts('entry/src/main/ets/core/application/CapabilityValidation.ets', { './CapabilityDefinitions': native });
  const write = manifest.capabilities.find(tool => tool.name === 'write_workspace_file');
  assert.deepEqual(write.inputSchema.required, ['sessionId','path','revision','text']);
  assert.equal(write.inputSchema.properties.standardSaveAccepted.type, 'boolean');
  validateCapabilityArgs('write_workspace_file', {sessionId:'remote-session',path:'src/code.ts',revision:'a'.repeat(64),text:''});
  validateCapabilityArgs('write_workspace_file', {sessionId:'remote-session',path:'src/code.ts',revision:'a'.repeat(64),text:'valid',standardSaveAccepted:false});
  for (const path of ['/etc/passwd','../secret','a/../secret','a\0b'])
    assert.throws(() => validateCapabilityArgs('read_workspace_file', {sessionId:'remote-session',path}));
  for (const revision of ['missing','A'.repeat(64),'a'.repeat(63)])
    assert.throws(() => validateCapabilityArgs('write_workspace_file', {sessionId:'remote-session',path:'code.ts',revision,text:'next'}));
  validateCapabilityArgs('list_workspace_files', {sessionId:'remote-session',path:'',limit:10000});
  assert.throws(() => validateCapabilityArgs('list_workspace_files', {sessionId:'remote-session',limit:10001}));
  validateCapabilityArgs('read_workspace_git_history', {sessionId:'remote-session',ref:'refs/remotes/origin/main',offset:20,expectedRevision:'snapshot'});
  assert.throws(() => validateCapabilityArgs('read_workspace_git_history', {sessionId:'remote-session',ref:'--all'}));
  validateCapabilityArgs('read_workspace_git_diff', {sessionId:'remote-session',path:'code.ts',scope:'commit',commitHash:'a'.repeat(40),parentHash:''});
  assert.throws(() => validateCapabilityArgs('read_workspace_git_diff', {sessionId:'remote-session',path:'code.ts',scope:'unstaged'}));
  validateCapabilityArgs('read_workspace_commit_files', {sessionId:'remote-session',commitHash:'b'.repeat(64)});
  assert.throws(() => validateCapabilityArgs('read_workspace_commit_files', {sessionId:'remote-session',commitHash:'HEAD'}));
});

test('manifest rejects undocumented UI exceptions, undeclared tools, inconsistent handlers and secret input fields', () => {
  const missing = copy(manifest); delete missing.uiActions.find(action => action.exposure === 'interaction').reason;
  assert.throws(() => validateCapabilityManifest(missing), /UI action/);
  const unknown = copy(manifest); unknown.uiActions[0].tools = ['undeclared'];
  assert.throws(() => validateCapabilityManifest(unknown), /undeclared tool/);
  const mismatch = copy(manifest); mismatch.uiActions[0].handler = 'workspace';
  assert.throws(() => validateCapabilityManifest(mismatch), /handlers disagree/);
  const handler = copy(manifest); handler.capabilities[0].handler = 'unimplemented';
  assert.throws(() => validateCapabilityManifest(handler), /capability/);
  const duplicate = copy(manifest); duplicate.uiActions.push(copy(duplicate.uiActions[0]));
  assert.throws(() => validateCapabilityManifest(duplicate), /duplicate UI action/);
  for (const property of ['password','privateKey','apiKey','token','clientSecret']) {
    const unsafe = copy(manifest); unsafe.capabilities[0].inputSchema.properties[property] = {type:'string'};
    assert.throws(() => validateCapabilityManifest(unsafe), /Secret values are forbidden/);
  }
});

test('authorization arrays allow explicit revoke-all while existing bounded wait arrays remain nonempty', () => {
  const native = loadEts('entry/src/main/ets/core/application/CapabilityDefinitions.ets');
  const { validateCapabilityArgs } = loadEts('entry/src/main/ets/core/application/CapabilityValidation.ets', { './CapabilityDefinitions': native });
  const authorization = manifest.capabilities.find(capability => capability.name === 'set_model_account_hosts').inputSchema.properties.hostIds;
  assert.equal(authorization.minItems, 0); assert.equal(authorization.maxItems, 100);
  validateCapabilityArgs('set_model_account_hosts', { accountId: 'provider-one', hostIds: [] });
  validateCapabilityArgs('set_model_account_hosts', { accountId: 'provider-one', hostIds: Array.from({length:100}, (_,i) => 'host-' + i) });
  assert.throws(() => validateCapabilityArgs('set_model_account_hosts', { accountId: 'provider-one', hostIds: Array.from({length:101}, (_,i) => 'host-' + i) }));
  assert.throws(() => validateCapabilityArgs('set_model_account_hosts', { accountId: 'provider-one', hostIds: ['duplicate','duplicate'] }));
  assert.throws(() => validateCapabilityArgs('wait_jobs', { jobIds: [] }));
  const invalid = copy(manifest); invalid.capabilities.find(capability => capability.name === 'set_model_account_hosts').inputSchema.properties.hostIds.minItems = 101;
  assert.throws(() => validateCapabilityManifest(invalid), /Invalid string array/);
});
