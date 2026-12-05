import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const model = loadEts('entry/src/main/ets/features/settings/model/CodexAccountEditor.ets');
const catalog = loadEts('entry/src/main/ets/core/agent/AgentProviderCatalog.ets');
const { ApplicationConfiguration } = loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets', {
  '../agent/AgentAccount': loadEts('entry/src/main/ets/core/agent/AgentAccount.ets', { './AgentProviderCatalog': catalog }),
  '../settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
  '../settings/TerminalPreferences': loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets'),
  '../settings/AppZoom': loadEts('entry/src/main/ets/core/settings/AppZoom.ets')
});
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/CodexAccountPanel.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'CodexAccountPanel');
const plain = value => JSON.parse(JSON.stringify(value));
const host = id => ({ id, name: id, hostname: id + '.test', username: 'alice', port: 22, authentication: 'privateKey' });
const account = (ids = []) => ({ id: 'codex-account', provider: 'openai-codex', authType: 'oauth',
  oauth: { accountId: 'public-chatgpt-account-id', expiresAt: 90000, allowedHostIds: ids } });
const state = (status = 'idle') => ({ status, verificationUri: 'https://auth.openai.com/codex/device',
  userCode: 'ABCD-EFGH', expiresAt: Date.now() + 600000, message: '', accountId: '' });
function harness(accounts = []) {
  const calls = { starts: 0, cancels: 0, scopes: [], clipboard: [], browser: [], deletes: [], changes: 0, editor: [], unsubscribed: 0 };
  let login = state(), observer, failSave = false;
  const runtime = {
    codexLoginStatus: () => login,
    subscribeCodexLogin: listener => { observer = listener; return () => { calls.unsubscribed++; observer = undefined; }; },
    async beginCodexLogin() { calls.starts++; login = state('pending'); observer?.(login); return login; },
    cancelCodexLogin() { calls.cancels++; login = state('cancelled'); observer?.(login); },
    async setAllowedHosts(id, ids) { calls.scopes.push({ id, ids: Array.from(ids) }); if (failSave) throw Error('fixture'); return account(Array.from(ids)); },
    async logout(id) { calls.deletes.push(id); }
  };
  let panel;
  const configuration = new ApplicationConfiguration({ hosts: () => panel.hosts,
    accounts: { list: async () => panel.accounts, setAllowedHosts: (...args) => runtime.setAllowedHosts(...args) },
    logoutAccount: (...args) => runtime.logout(...args) });
  const drafts = memorySettingsDrafts();
  const dependencies = {
    '../../../core/storage/SettingsDrafts': { SettingsDrafts: drafts },
    '../../../core/application/ApplicationConfiguration': { ApplicationConfiguration: { manager: () => configuration } },
    '../../../core/agent/AgentAccountRuntime': { AgentAccountRuntime: runtime },
    '../model/CodexAccountEditor': model,
    '@kit.BasicServicesKit': { pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain', createData: (mime, text) => ({ mime, text }),
      getSystemPasteboard: () => ({ setData: async data => calls.clipboard.push(data) }) } }
  };
  const result = { exports: {} };
  runEts(compiled, { exports: result.exports, Scroller: class {}, setInterval: () => 1, clearInterval: () => {}, require(name) {
    assert.ok(name in dependencies, 'Unexpected runtime dependency: ' + name); return dependencies[name];
  } });
  panel = new result.exports.CodexAccountPanel(); panel.accounts = structuredClone(accounts);
  panel.hosts = [host('first'), host('second')];
  panel.getUIContext = () => ({ getHostContext: () => ({ openLink: async uri => calls.browser.push(uri) }) });
  panel.onEditorState = value => calls.editor.push(plain(value)); panel.onChanged = () => calls.changes++;
  panel.onDeleted = () => {}; panel.aboutToAppear();
  return { panel, calls, drafts, emit(value) { login = value; observer?.(login); }, failScopeSave() { failSave = true; } };
}

test('first login grants no remote machines, and a newly added machine never becomes selected', () => {
  const { panel } = harness([account()]); assert.deepEqual(plain(panel.selectedHosts), []);
  panel.hosts.push(host('third')); assert.deepEqual(plain(panel.selectedHosts), []); assert.equal(panel.dirty(), false);
  panel.toggleHost(panel.hosts[0]); assert.deepEqual(plain(panel.selectedHosts), ['first']); assert.equal(panel.dirty(), true);
});

test('each scope change saves at once, a failed save restores the saved scope, and missing devices are filtered', async () => {
  const { panel, calls, failScopeSave } = harness([account()]);
  panel.toggleHost(panel.hosts[0]); await new Promise(setImmediate);
  assert.deepEqual(calls.scopes, [{ id: 'codex-account', ids: ['first'] }]); assert.equal(panel.dirty(), false);
  failScopeSave(); panel.toggleHost(panel.hosts[1]); assert.deepEqual(plain(panel.selectedHosts), ['first', 'second']);
  await new Promise(setImmediate);
  assert.deepEqual(plain(panel.selectedHosts), ['first']); assert.equal(panel.dirty(), false); assert.match(panel.error, /原有授权保持不变/);
  assert.deepEqual(Array.from(model.availableCodexHostIds(['first', 'first', 'gone'], panel.hosts)), ['first']);
});

test('host checkmarks read the live scope on the mounted page, including revocation and rollback', async () => {
  const { panel, failScopeSave } = harness([account(['second'])]);
  const first = panel.hosts[0];
  const second = panel.hosts[1];
  assert.match(source, /@Builder private scopeCheck\(hostId: string\)[\s\S]*?if \(this\.scopeChecked\(hostId\)\)/);
  assert.match(source, /this\.scopeCheck\(host\.id\)/);
  assert.equal(panel.scopeChecked(''), true);
  assert.equal(panel.scopeChecked(first.id), false);
  panel.toggleHost(first);
  assert.equal(panel.scopeChecked(first.id), true);
  await new Promise(setImmediate);
  assert.equal(panel.scopeChecked(first.id), true);
  panel.toggleHost(second);
  await new Promise(setImmediate);
  assert.equal(panel.scopeChecked(second.id), false);
  failScopeSave();
  panel.toggleHost(first);
  assert.equal(panel.scopeChecked(first.id), false);
  await new Promise(setImmediate);
  assert.equal(panel.scopeChecked(first.id), true);
  assert.equal(panel.scopeChecked(second.id), false);
});

test('external scope updates block changes until an explicit reload', async () => {
  const { panel, calls } = harness([account()]);
  panel.accounts = [account(['second'])]; panel.accountsChanged(); panel.externalChanged = true;
  panel.toggleHost(panel.hosts[0]); await new Promise(setImmediate); assert.equal(calls.scopes.length, 0);
  panel.discardChanges(); assert.deepEqual(plain(panel.selectedHosts), ['second']); assert.equal(panel.dirty(), false);
});

test('login keeps running across page disposal; returning restores state and only explicit cancel stops it', async () => {
  const { panel, calls } = harness(); await panel.beginLogin(); assert.equal(panel.login.status, 'pending');
  await panel.beginLogin(); assert.equal(calls.starts, 1);
  panel.aboutToDisappear(); assert.equal(calls.cancels, 0); assert.equal(calls.unsubscribed, 1);
  panel.aboutToAppear(); assert.equal(panel.login.status, 'pending');
  panel.cancelLogin(); assert.equal(calls.cancels, 1); assert.equal(panel.login.status, 'cancelled');
  await panel.beginLogin(); assert.equal(calls.starts, 2);
});

test('only the public user code reaches clipboard, and browser opens only the official device page', async () => {
  const { panel, calls } = harness(); await panel.beginLogin(); await panel.copyCode(); await panel.openBrowser();
  assert.deepEqual(calls.clipboard, [{ mime: 'text/plain', text: 'ABCD-EFGH' }]);
  assert.deepEqual(calls.browser, ['https://auth.openai.com/codex/device']);
  for (const uri of ['http://auth.openai.com/codex/device', 'https://auth.openai.com.evil.test/codex/device',
    'https://auth.openai.com/codex/device?token=secret', 'https://evil.test/']) {
    panel.login = { ...state('pending'), verificationUri: uri }; await panel.openBrowser();
  }
  assert.equal(calls.browser.length, 1); assert.match(panel.error, /地址无效/);
});

test('expired and failed logins are retryable without exposing or reusing an old code', async () => {
  const { panel, calls, emit } = harness(); emit({ ...state('pending'), expiresAt: 1 });
  panel.now = 0; // A timer tick may lag the real deadline; the action guard must use the current clock.
  assert.equal(panel.codeAvailable(), false); await panel.copyCode(); await panel.openBrowser();
  assert.equal(calls.clipboard.length, 0); assert.equal(calls.browser.length, 0);
  for (const status of ['expired', 'error', 'cancelled']) {
    emit(state(status)); assert.equal(model.codexLoginPending(panel.login), false); await panel.beginLogin();
  }
  assert.equal(calls.starts, 3);
});

test('logout requires explicit confirmation and external account removal clears editable grants', async () => {
  const { panel, calls } = harness([account(['first'])]); await panel.logout(); assert.equal(calls.deletes.length, 0);
  panel.loggingOut = true; await panel.logout(); assert.deepEqual(calls.deletes, ['codex-account']);
  panel.accounts = []; panel.accountsChanged(); assert.deepEqual(plain(panel.selectedHosts), []); assert.equal(panel.dirty(), false);
});

test('server refreshes with identical scopes do not overwrite edits or imply a conflict', () => {
  const { panel } = harness([account(['first'])]); panel.toggleHost(panel.hosts[1]);
  panel.accounts = [account(['first'])]; panel.accountsChanged();
  assert.deepEqual(plain(panel.selectedHosts), ['first', 'second']); assert.equal(panel.externalChanged, false);
  assert.equal(model.sameCodexHosts(['a', 'b', 'a'], ['b', 'a']), true);
});

test('a saved scope change survives remount without leaving a draft behind', async () => {
  const h = harness([account()]); h.panel.toggleHost(h.panel.hosts[0]); await new Promise(setImmediate); h.panel.aboutToDisappear();
  assert.equal(h.calls.scopes.length, 1); assert.equal(h.drafts.keys('oauth-hosts/draft/').length, 0);
});

