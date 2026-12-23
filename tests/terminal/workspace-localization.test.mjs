import { zh } from '../helpers/localization.mjs';
import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { loadEts } from '../helpers/ets-loader.mjs';

const modelPath = 'entry/src/main/ets/core/workspace/WorkbenchModels.ets';
const nativePath = 'entry/src/main/ets/core/ssh/NativeSshMessages.ets';
function inLocale(path, state, dependencies = {}) {
  return loadEts(path, dependencies, { __testLocaleState: state });
}

test('terminal labels switch language without changing identity, numbering or workspace state', () => {
  const locale = { language: 'zh-CN' }, model = inLocale(modelPath, locale);
  const workspace = { id: 'w', hostId: 'h', directory: '/project',
    tabs: [{ id: 'live', kind: 'terminal', label: '终端 3' }],
    activeTabId: 'live', activeTerminalId: 'live', toolsVisible: true };
  const original = JSON.stringify(workspace);
  assert.equal(model.toolSessionLabel(workspace.tabs[0]), '终端 3');
  locale.language = 'en';
  assert.equal(model.toolSessionLabel(workspace.tabs[0]), 'Terminal 3');
  assert.equal(JSON.stringify(workspace), original);
  const next = model.addTool(workspace, 'terminal');
  assert.equal(next.tabs[1].label, 'Terminal 4');
  locale.language = 'zh-CN';
  assert.equal(model.addTool(next, 'terminal').tabs[2].label, '终端 5');
  assert.equal(model.toolSessionLabel(next.tabs[1]), '终端 4');
});

test('only application placeholder task titles follow the language setting', () => {
  const locale = { language: 'en' }, model = inLocale(modelPath, locale);
  assert.equal(model.taskDisplayTitle({ title: '新会话', titleSource: 'placeholder' }), 'New session');
  assert.equal(model.taskDisplayTitle({ title: '新任务' }), 'New task');
  assert.equal(model.taskDisplayTitle({ title: 'SSH 终端', titleSource: 'placeholder' }), 'SSH terminal');
  for (const titleSource of ['manual', 'auto', 'fallback']) {
    assert.equal(model.taskDisplayTitle({ title: '新会话', titleSource }), zh('workspace_new_session'));
  }
  locale.language = 'zh-CN';
  assert.equal(model.taskDisplayTitle({ title: 'New chat', titleSource: 'placeholder' }), zh('workspace_new_session'));
  assert.equal(model.taskDisplayTitle({ title: 'New chat', titleSource: 'manual' }), 'New chat');
  assert.equal(model.taskDisplayTitle({ title: 'My project' }), 'My project');
});

test('native status codes resolve through real resources in either language while external text is preserved', () => {
  const locale = { language: 'en' }, native = inLocale(nativePath, locale);
  const resourcePath = new URL('../../entry/src/main/resources/', import.meta.url);
  const english = JSON.parse(readFileSync(new URL('en_US/element/workspace_strings.json', resourcePath))).string;
  const chinese = new Map(JSON.parse(readFileSync(new URL('zh_CN/element/workspace_strings.json', resourcePath))).string.map(row => [row.name, row.value]));
  const codes = english.filter(row => row.name.startsWith('workspace_native_'));
  assert.ok(codes.length > 100);
  for (const row of codes) {
    const token = `[AGENTGO_NATIVE:${row.name}]`;
    locale.language = 'en'; assert.equal(native.nativeSshMessage(token), row.value);
    locale.language = 'zh-CN'; assert.equal(native.nativeSshMessage(token), chinese.get(row.name));
  }
  for (const message of ['用户输出：已连接', 'remote host: permission denied', '[AGENTGO_NATIVE:unknown]']) {
    assert.equal(native.nativeSshMessage(message), message);
  }
  locale.language = 'en';
  const residue = '[AGENTGO_NATIVE:workspace_native_temporary_agentgo_edit_files_may_remain]';
  assert.equal(native.nativeSshMessage('server detail'+residue), 'server detail Temporary .agentgo-edit-* files may remain.');
});

test('native transport retains status tokens for cached presentation and leaves terminal/data output intact', () => {
  const locale = { language: 'en' }, messages = inLocale(nativePath, locale);
  const token = '[AGENTGO_NATIVE:workspace_native_connected]';
  const terminal = { phase: 'ready', message: token, fingerprint: 'SHA256:test', keyType: 'ed25519', output: '用户输出：已连接' };
  const data = { ...terminal, stdoutBase64: 'YWJj', stderrBase64: 'ZGVm', exitCode: -1, bytesTransferred: 3 };
  const transport = inLocale('entry/src/main/ets/core/ssh/SshCore.ets', locale, {
    'libssh_core.so': { default: { poll: () => ({ ...terminal }), pollData: () => ({ ...data }) } },
    './HiShellLink': { HiShellLink: { open() { assert.fail('Polling must not open a HiShell connection'); } } },
    './NativeSshMessages': messages
  });
  const cached = transport.nativeSshTransport().poll(1);
  assert.equal(cached.message, 'Connected'); assert.equal(cached.nativeMessage, token);
  assert.equal(cached.output, terminal.output);
  const snapshot = transport.nativeSshDataTransport().pollData(2);
  assert.equal(snapshot.stdoutBase64, data.stdoutBase64); assert.equal(snapshot.stderrBase64, data.stderrBase64);
  locale.language = 'zh-CN';
  assert.equal(messages.nativeSshMessage(cached.nativeMessage), '已连接');
});
