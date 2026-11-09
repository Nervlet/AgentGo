import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

const plain = value => JSON.parse(JSON.stringify(value));
const appearance = loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');

function filesHarness() {
  const files = new Map(), handles = new Map(); let failure = '', next = 0;
  const fileIo = {
    OpenMode: { CREATE: 1, READ_WRITE: 2, TRUNC: 4 },
    accessSync: path => files.has(path),
    statSync: path => ({ size: files.get(path).length }),
    readTextSync: path => files.get(path).toString(),
    openSync(path) { if (failure === 'open') throw Error('disk'); const fd = ++next; files.set(path, Buffer.alloc(0)); handles.set(fd, path); return { fd }; },
    writeSync(fd, value) {
      if (failure === 'write') return 0;
      const path = handles.get(fd), part = Buffer.from(value).subarray(0, 11);
      files.set(path, Buffer.concat([files.get(path), part])); return part.length;
    },
    fsyncSync() { if (failure === 'fsync') throw Error('disk'); },
    closeSync(file) { handles.delete(file.fd); },
    renameSync(from, to) { if (failure === 'rename') throw Error('disk'); files.set(to, files.get(from)); files.delete(from); }
  };
  const settingsFile = loadEts('entry/src/main/ets/core/storage/SettingsFile.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } } } }
  });
  const { AppAppearanceStore } = loadEts('entry/src/main/ets/core/settings/AppAppearanceStore.ets', {
    './AppAppearance': appearance, '../storage/SettingsFile': settingsFile
  });
  return { files, handles, fail: value => { failure = value; }, appearance: () => new AppAppearanceStore({ filesDir: '/app' }) };
}

test('appearance accepts only supported themes, accents, and integer interface sizes', () => {
  for (const theme of ['system', 'light', 'dark']) for (const accent of ['blue', 'green', 'violet']) {
    for (let fontSize = 12; fontSize <= 20; fontSize++) assert.equal(appearance.validAppAppearance({ theme, accent, fontSize }), true);
  }
  for (const value of [null, {}, { theme: 'other', accent: 'blue', fontSize: 14 }, { theme: 'dark', accent: 'red', fontSize: 14 },
    ...[11, 21, 14.5, NaN, Infinity, '14'].map(fontSize => ({ theme: 'dark', accent: 'green', fontSize }))]) {
    assert.equal(appearance.validAppAppearance(value), false);
  }
});

test('the appearance store does not write defaults and persists only known fields', () => {
  const h = filesHarness();
  assert.deepEqual(plain(h.appearance().load()), { theme: 'system', accent: 'blue', fontSize: 14 }); assert.equal(h.files.size, 0);
  h.appearance().save({ theme: 'dark', accent: 'green', fontSize: 18, secret: 'must-not-persist' });
  assert.deepEqual(plain(h.appearance().load()), { theme: 'dark', accent: 'green', fontSize: 18 });
  assert.equal(h.files.get('/app/app-appearance-v1.json').toString().includes('secret'), false);
  assert.equal(h.handles.size, 0);
});

test('partial or failed metadata writes preserve previously saved appearance', () => {
  for (const stage of ['open', 'write', 'fsync', 'rename']) {
    const h = filesHarness(), a = h.appearance();
    a.save(appearance.defaultAppAppearance()); h.fail(stage);
    assert.throws(() => a.save({ theme: 'dark', accent: 'green', fontSize: 20 }));
    assert.deepEqual(plain(h.appearance().load()), plain(appearance.defaultAppAppearance())); assert.equal(h.handles.size, 0);
    h.fail(''); a.save({ theme: 'dark', accent: 'green', fontSize: 20 }); assert.equal(h.appearance().load().fontSize, 20);
  }
});

test('corrupt or oversized metadata is reported without overwriting the source', () => {
  for (const [file, make] of [['app-appearance-v1.json', 'appearance']]) {
    for (const text of ['{', 'null', '[]', '{}', ' '.repeat(32769)]) {
      const h = filesHarness(); h.files.set('/app/' + file, Buffer.from(text));
      assert.throws(() => h[make]().load()); assert.equal(h.files.get('/app/' + file).toString(), text);
    }
  }
});

function runtimeHarness() {
  let saved = appearance.defaultAppAppearance(), fail = false;
  const storage = new Map(), writes = [], calls = { theme: [], scale: [] };
  const { AppAppearanceRuntime: runtime } = loadEts('entry/src/main/ets/app/AppAppearanceRuntime.ets', {
    '@kit.AbilityKit': { ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_LIGHT: 1, COLOR_MODE_DARK: 0 } } },
    '../core/settings/AppAppearance': appearance,
    '../core/settings/AppAppearanceStore': { AppAppearanceStore: class { load() { return saved; } save(value) { if (fail) throw Error('disk full'); saved = plain(value); writes.push(saved); } } }
  }, { AppStorage: { get: key => storage.get(key), setOrCreate: (key, value) => storage.set(key, plain(value)) } });
  runtime.configure({ getApplicationContext: () => ({ setColorMode: value => calls.theme.push(value), setFontSizeScale: value => calls.scale.push(value) }) });
  return { runtime, storage, writes, calls, fail: value => { fail = value; } };
}

test('interface slider previews without disk writes, commits once, and restores saved value on failure', () => {
  const h = runtimeHarness(); assert.equal(h.writes.length, 0);
  for (let fontSize = 12; fontSize <= 20; fontSize++) h.runtime.preview({ theme: 'system', accent: 'blue', fontSize });
  assert.equal(h.writes.length, 0); assert.equal(h.storage.get('appAppearance').fontSize, 20);
  h.runtime.commitPreview(); h.runtime.commitPreview(); assert.equal(h.writes.length, 1);
  h.fail(true); h.runtime.preview({ theme: 'system', accent: 'blue', fontSize: 12 });
  assert.throws(() => h.runtime.commitPreview(), /disk full/);
  assert.equal(h.runtime.preferences().fontSize, 20); assert.equal(h.calls.scale.at(-1), 20 / 14);
  assert.equal(h.calls.theme.length, 1, 'font resizing never resets the theme');
});

test('theme and accent changes propagate to native controls and system-following mode can be restored', () => {
  const h = runtimeHarness();
  h.runtime.save({ theme: 'dark', accent: 'green', fontSize: 14 });
  assert.equal(h.calls.theme.at(-1), 0); assert.equal(h.storage.get('appAccentColor'), appearance.appAccentColor('green', true));
  h.runtime.save({ theme: 'system', accent: 'violet', fontSize: 14 });
  assert.equal(h.calls.theme.at(-1), -1);
  h.runtime.refreshColors(true); assert.equal(h.storage.get('appAccentColor'), appearance.appAccentColor('violet', true));
});

test('manual diagnostics require consent and do not submit an error that changed behind the dialog', () => {
  const code = compileArkUIController(readFileSync(new URL('../../entry/src/main/ets/features/settings/components/FeedbackAction.ets', import.meta.url), 'utf8'), 'FeedbackAction');
  const result = { exports: {} };
  runEts(code, { exports: result.exports, require(name) { throw Error('Unexpected import ' + name); } });
  const action = new result.exports.FeedbackAction();
  let dialog, sent = 0;
  action.getUIContext = () => ({ showAlertDialog: value => { dialog = value; } });
  action.onSubmit = () => sent++;
  action.reportId = 'first';
  action.requestSubmit();
  assert.equal(sent, 0);
  dialog.secondaryButton.action();
  assert.equal(sent, 0);
  action.requestSubmit(); action.reportId = 'second'; dialog.primaryButton.action();
  assert.equal(sent, 0);
  action.requestSubmit(); dialog.primaryButton.action();
  assert.equal(sent, 1);
});
