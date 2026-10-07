import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/CredentialsPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'CredentialsPage');
function harness(items = []) {
  const acknowledgements = [], vault = { isUnlocked: () => false };
  const dependencies = {
    '../../../core/application/ApplicationConfiguration': { ApplicationConfiguration: { manager: () => ({ listCredentials: async () => items }) } },
    '../../../core/credentials/CredentialRuntime': { CredentialRuntime: { vault: () => vault } },
    '../../../core/credentials/SshKeyService': { SshKeyService: {} },
    '../../../shared/model/EditorStatus': loadEts('entry/src/main/ets/shared/model/EditorStatus.ets'),
    '@kit.BasicServicesKit': { pasteboard: {} },
    '@kit.IMEKit': { inputMethod: { getController: () => ({ stopInputSession: async () => {} }) } }
  };
  const result = { exports: {} };
  runInNewContext(compiled, { exports: result.exports, require(name) {
    assert.ok(name in dependencies, 'Unexpected runtime dependency: ' + name); return dependencies[name];
  } });
  const page = new result.exports.CredentialsPage();
  page.getUIContext = () => ({ getFocusController: () => ({ clearFocus() {} }) });
  page.onConfigurationApplied = value => acknowledgements.push(value);
  return { page, acknowledgements };
}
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
  assert.equal(page.updating, false); assert.equal(page.name, info.name); assert.equal(page.unlocked, false);
});
