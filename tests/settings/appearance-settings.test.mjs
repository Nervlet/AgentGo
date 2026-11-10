import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';

const terminal = loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets');
const appearance = loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');
const zoom = loadEts('entry/src/main/ets/core/settings/AppZoom.ets');
const { ApplicationConfiguration } = loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets', {
  '../agent/AgentAccount': agentAccountModel, '../settings/TerminalPreferences': terminal,
  '../settings/AppAppearance': appearance, '../settings/AppZoom': zoom
});
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/AppearanceSettingsPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'AppearanceSettingsPage');
const plain = value => JSON.parse(JSON.stringify(value));
const SliderChangeMode = { Moving: 'moving', End: 'end', Click: 'click' };
function harness() {
  let saved = plain(terminal.defaultTerminalPreferences()), failed = false;
  const storage = new Map([['terminalPreferences', plain(saved)]]), writes = [], calls = { preview: 0, save: 0 };
  const appStorage = { setOrCreate(key, value) { storage.set(key, plain(value)); } };
  const { ApplicationSettings } = loadEts('entry/src/main/ets/core/application/ApplicationSettings.ets', {
    '../settings/TerminalPreferences': terminal,
    '../settings/TerminalPreferencesStore': { TerminalPreferencesStore: class {
      load() { return plain(saved); }
      save(value) { if (failed) throw Error('disk full'); saved = plain(value); writes.push(plain(value)); }
    } }
  }, { AppStorage: appStorage });
  const settings = new ApplicationSettings({});
  const configuration = new ApplicationConfiguration({
    appearance: () => appearance.defaultAppAppearance(), commitAppearancePreview() {},
    terminal: () => settings.terminal(),
    previewTerminal(value) { calls.preview++; settings.previewTerminal(value); },
    saveTerminal(value) { calls.save++; settings.saveTerminal(value); }, zoom: () => 100
  });
  const dependencies = {
    '../../../core/application/ApplicationConfiguration': { ApplicationConfiguration: { manager: () => configuration } },
    '../../../core/settings/TerminalPreferences': terminal,
    '../../../core/settings/AppAppearance': appearance,
    '../../../core/settings/AppZoom': zoom
  };
  const result = { exports: {} };
  runEts(compiled, { exports: result.exports, SliderChangeMode, require(name) {
    assert.ok(name in dependencies, 'Unexpected runtime dependency: ' + name); return dependencies[name];
  } });
  const page = new result.exports.AppearanceSettingsPage();
  // ArkUI propagates Index's StorageProp through SettingsPage's preferences prop. Use that actual
  // published value here so the test needs no callback to push a second save or preview.
  Object.defineProperty(page, 'preferences', { get: () => plain(storage.get('terminalPreferences')) });
  return { page, configuration, storage, writes, calls, fail: value => { failed = value; } };
}

test('terminal slider previews once per event and commits once without the former root callback', () => {
  const h = harness();
  // A remaining legacy callback invocation would duplicate these real storage effects.
  h.page.onPreview = value => { h.calls.preview++; h.storage.set('terminalPreferences', plain(value)); };
  h.page.onChange = value => { h.calls.save++; h.writes.push(plain(value)); };
  h.page.resizeTerminal(17, SliderChangeMode.Moving);
  assert.equal(h.calls.preview, 1); assert.equal(h.writes.length, 0); assert.equal(h.page.preferences.fontSize, 17);
  h.page.resizeTerminal(18, SliderChangeMode.End);
  assert.equal(h.calls.preview, 2); assert.equal(h.calls.save, 1); assert.equal(h.writes.length, 1);
  assert.equal(h.page.preferences.fontSize, 18); assert.equal(h.page.error, '');
  h.page.flush(); assert.equal(h.calls.save, 1); assert.equal(h.writes.length, 1);
});

test('native font selection and CodeMode settings share the published storage value without a second write', async () => {
  const h = harness(); h.page.selectFont('hack');
  assert.equal(h.calls.save, 1); assert.equal(h.writes.length, 1); assert.equal(h.page.preferences.fontId, 'hack');
  await h.configuration.execute('update_settings', { terminalFontId: 'system-mono', terminalFontSize: 20 });
  assert.equal(h.calls.save, 2); assert.equal(h.writes.length, 2);
  assert.equal(h.page.preferences.fontId, 'system-mono'); assert.equal(h.page.preferences.fontSize, 20);
});

test('a failed terminal slider commit restores the saved StorageProp value and keeps the inline error', () => {
  const h = harness(), before = h.page.preferences;
  h.page.resizeTerminal(before.fontSize + 2, SliderChangeMode.Moving);
  assert.equal(h.page.preferences.fontSize, before.fontSize + 2);
  h.fail(true); h.page.flush();
  assert.deepEqual(h.page.preferences, before); assert.equal(h.writes.length, 0); assert.equal(h.calls.save, 1);
  assert.match(h.page.error, /未能保存/);
});
