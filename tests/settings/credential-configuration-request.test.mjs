import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/CredentialsPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'CredentialsPage');
function harness(items = []) {
  const acknowledgements = [], clipboard = [], vault = { isUnlocked: () => false, async read(id, kind, unlock) {
    assert.equal(unlock, false); return {kind,secret:'stored-private-key',passphrase:'stored-passphrase'};
  } };
  const configuration = { listCredentials: async () => items };
  const drafts = memorySettingsDrafts();
  const dependencies = {
    '../../../core/storage/SettingsDrafts': { SettingsDrafts: drafts },
    '../../../core/application/ApplicationConfiguration': { ApplicationConfiguration: { manager: () => configuration } },
    '../../../core/credentials/CredentialRuntime': { CredentialRuntime: { vault: () => vault } },
    '../../../core/credentials/SshKeyService': { SshKeyService: {} },
    '../../../shared/model/EditorStatus': loadEts('entry/src/main/ets/shared/model/EditorStatus.ets'),
    '../../../shared/components/LocalSelectionCopy': { writeLocalPlainText: text => clipboard.push(text) },
    '@kit.IMEKit': { inputMethod: { getController: () => ({ stopInputSession: async () => {} }) } }
  };
  const result = { exports: {} }, locale = { language: 'zh-CN' };
  runEts(compiled, { __testLocaleState: locale, exports: result.exports, require(name) {
    assert.ok(name in dependencies, 'Unexpected runtime dependency: ' + name); return dependencies[name];
  } });
  const page = new result.exports.CredentialsPage();
  page.getUIContext = () => ({ getFocusController: () => ({ clearFocus() {} }) });
  page.onConfigurationApplied = value => acknowledgements.push(value);
  return { page, acknowledgements, drafts, configuration, locale, clipboard };
}
test('the credential add menu opens each existing editor without changing the drafts of the others', async () => {
  const { page, locale } = harness();
  assert.deepEqual(Array.from(page.creationMenu(), item => item.value), ['生成密钥', '导入私钥', '添加密码']);
  locale.language = 'en-US';
  assert.deepEqual(Array.from(page.creationMenu(), item => item.value), ['Generate Key', 'Import Private Key', 'Add Password']);
  await page.refresh();
  page.open('import');
  page.name = 'Draft import';
  page.back();

  const expected = ['generate', 'import', 'password'];
  page.addFromEmpty();
  assert.equal(page.emptyAddMenuOpen, true);
  assert.equal(page.page, 'list');
  for (const [i, item] of page.creationMenu().entries()) {
    item.action();
    assert.equal(page.page, expected[i]);
    assert.equal(page.emptyAddMenuOpen, false);
    if (page.page === 'import') assert.equal(page.name, 'Draft import');
    page.back();
  }
  assert.equal(page.creationMenu().length, expected.length);
});

test('local SSH key creation is device-only and copies only the public key locally', async () => {
  const shared = { id: 'shared', name: 'Existing key', kind: 'privateKey' };
  const keys = [shared];
  const { page, configuration, clipboard } = harness(keys);
  page.selectionMode = true; page.selectionKind = 'privateKey'; page.deviceOnlySelection = true;
  configuration.saveCredential = async (mode, name, secret, _phrase, active, deviceOnly) => {
    assert.equal(mode, 'generate'); assert.equal(secret, ''); assert.equal(active(), true); assert.equal(deviceOnly, true);
    const info = { id: 'local', name, kind: 'privateKey', deviceOnly, publicKey: 'public-key-fixture' };
    keys.push(info); return info;
  };
  await page.refresh(); page.open('generate'); page.name = 'HiShell';
  await page.saveNew(); assert.equal(page.selectedId, 'local');
  page.copyPublic(); assert.deepEqual(clipboard, ['public-key-fixture']);
  assert.deepEqual(Array.from(page.visibleItems(), key => key.id), ['shared', 'local']);
  page.deviceOnlySelection = false;
  assert.deepEqual(Array.from(page.visibleItems(), key => key.id), ['shared']);
  assert.equal(shared.deviceOnly, undefined);
});

test('credential pickers limit add choices to the accepted kind and bypass the menu for passwords', () => {
  const { page } = harness();
  page.selectionKind = 'privateKey';
  const keyItems = page.creationMenu();
  assert.equal(keyItems.length, 2);
  keyItems[1].action();
  assert.equal(page.page, 'import');

  page.back();
  page.selectionKind = 'password';
  assert.equal(page.creationMenu().length, 0);
  keyItems[0].action();
  assert.equal(page.page, 'list');
  page.busy = true;
  page.addFromEmpty();
  assert.equal(page.page, 'list');
  page.busy = false;
  page.addFromEmpty();
  assert.equal(page.page, 'password');
  assert.equal(page.emptyAddMenuOpen, false);
});

test('saved credential preview never backfills the update password/passphrase or draft', async () => {
  const info={id:'key',name:'Key',kind:'privateKey',encryptedKey:true},h=harness([info]);await h.page.refresh();h.page.detail(info);
  assert.equal(await h.page.readSavedCredential(),'stored-private-key');assert.equal(await h.page.readSavedCredential(true),'stored-passphrase');
  assert.equal(h.page.secret,'');assert.equal(h.page.passphrase,'');assert.equal(h.page.editorStatus().dirty,false);
  h.page.keepDraft();assert.equal(JSON.stringify(h.drafts.snapshot()).includes('stored-private-key'),false);
});

test('credential import requests open the native secret form with only a public name', async () => {
  const { page, acknowledgements } = harness();
  page.configurationRequest = JSON.stringify({ kind: 'credentialImport', name: 'Mac mini key' });
  page.applyConfigurationRequest(); assert.equal(page.page, 'list');
  await page.refresh(); assert.equal(page.page, 'import'); assert.equal(page.name, 'Mac mini key');
  assert.equal(page.secret, ''); assert.equal(page.passphrase, ''); assert.equal(acknowledgements.length, 1);
  page.name = 'Edited native draft'; page.applyConfigurationRequest(); assert.equal(page.name, 'Edited native draft');
});
test('credential references select the existing item and preserve native unlock without reading its secret', async () => {
  const info = { id: 'saved-password', name: 'Machine', kind: 'password' }, { page } = harness([info]);
  page.configurationRequest = JSON.stringify({ kind: 'credentialPassword', credentialId: info.id, name: 'Renamed machine' });
  page.foreground = false; await page.refresh(); assert.equal(page.page, 'list');
  page.foreground = true; page.foregroundChanged();
  assert.equal(page.page, 'detail'); assert.equal(page.selectedId, info.id); assert.equal(page.updating, true);
  assert.equal(page.name, 'Renamed machine'); assert.equal(page.secret, '');
  page.configurationRequest = ''; page.applyConfigurationRequest();
  page.configurationRequest = JSON.stringify({ kind: 'credentialUnlock', credentialId: info.id }); page.applyConfigurationRequest();
  assert.equal(page.updating, true); assert.equal(page.name, 'Renamed machine'); assert.equal(page.unlocked, false);
});

test('credential drafts survive navigation, background redaction and remount without touching saved credentials', async () => {
  const h = harness(); await h.page.refresh(); h.page.open('import');
  h.page.name = 'Draft key'; h.page.secret = 'draft-private-key'; h.page.passphrase = 'draft-passphrase'; h.page.reportEditorState();
  h.page.foreground = false; h.page.foregroundChanged(); assert.equal(h.page.secret, '');
  h.page.foreground = true; h.page.foregroundChanged(); assert.equal(h.page.secret, 'draft-private-key');
  h.page.back(); assert.equal(h.page.page, 'list'); h.page.open('import'); assert.equal(h.page.passphrase, 'draft-passphrase');
  h.page.aboutToDisappear(); const resumed = new h.page.constructor(); await resumed.refresh();
  assert.equal(resumed.page, 'import'); assert.equal(resumed.name, 'Draft key'); assert.equal(resumed.secret, 'draft-private-key');
  assert.equal(resumed.items.length, 0); resumed.discardDraft(); assert.equal(resumed.secret, '');
  assert.equal(h.drafts.keys('credentials/draft/').length, 0);
});

test('a cancelled credential authentication retains encrypted drafts; successful retry removes only the committed draft', async () => {
  const saved = [], h = harness(saved); await h.page.refresh(); h.page.open('password');
  h.page.name = 'Unfinished'; h.page.secret = 'private-password'; let calls = 0;
  h.configuration.saveCredential = async () => {
    calls++; h.page.foreground = false; h.page.foregroundChanged();
    throw Error('Authentication cancelled');
  };
  await h.page.saveNew(); assert.equal(calls, 1); assert.equal(h.page.secret, '');
  assert.equal(h.drafts.read('credentials/draft/password').secret, 'private-password'); assert.equal(saved.length, 0);
  h.page.foreground = true; h.page.foregroundChanged(); assert.equal(h.page.secret, 'private-password');
  h.configuration.saveCredential = async (mode, name, secret) => {
    assert.equal(mode, 'password'); assert.equal(secret, 'private-password');
    const info = { id: 'saved', name, kind: 'password' }; saved.push(info); return info;
  };
  await h.page.saveNew(); assert.equal(h.page.page, 'detail'); assert.equal(h.page.secret, '');
  assert.equal(h.drafts.keys('credentials/draft/').length, 0); assert.equal(saved.length, 1);
});
