import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { loadEts } from '../helpers/ets-loader.mjs';

const plain = value => JSON.parse(JSON.stringify(value));
const appearance = loadEts('entry/src/main/ets/features/settings/model/AppAppearance.ets');
const feedback = loadEts('entry/src/main/ets/features/settings/model/FeedbackDraft.ets');
const nav = loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets');
const screenshot = (n = 1) => ({ id: `12345678-1234-1234-1234-${String(n).padStart(12, '0')}`, name: '截图.png', size: 128, extension: 'png' });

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
  const settingsFile = loadEts('entry/src/main/ets/features/settings/service/SettingsFile.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } } } }
  });
  const { AppAppearanceStore } = loadEts('entry/src/main/ets/features/settings/service/AppAppearanceStore.ets', {
    '../model/AppAppearance': appearance, './SettingsFile': settingsFile
  });
  const { FeedbackDraftStore } = loadEts('entry/src/main/ets/features/settings/service/FeedbackDraftStore.ets', {
    '@kit.CoreFileKit': {}, '@kit.ArkTS': {}, '../model/FeedbackDraft': feedback, './SettingsFile': settingsFile
  });
  return { files, handles, fail: value => { failure = value; },
    appearance: () => new AppAppearanceStore({ filesDir: '/app' }), feedback: () => new FeedbackDraftStore({ filesDir: '/app' }) };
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

test('new settings stores do not write defaults and round-trip Unicode drafts independently', () => {
  const h = filesHarness();
  assert.deepEqual(plain(h.appearance().load()), { theme: 'system', accent: 'blue', fontSize: 14 });
  assert.deepEqual(plain(h.feedback().load()), plain(feedback.emptyFeedbackDraft())); assert.equal(h.files.size, 0);
  const draft = { kind: 'experience', message: '展开屏幕后\n这里需要优化 👋', contact: '联系我', images: [screenshot()], updatedAt: 100 };
  h.feedback().save(draft); h.appearance().save({ theme: 'dark', accent: 'green', fontSize: 18, secret: 'must-not-persist' });
  assert.deepEqual(plain(h.feedback().load()), draft);
  assert.deepEqual(plain(h.appearance().load()), { theme: 'dark', accent: 'green', fontSize: 18 });
  assert.equal(h.files.get('/app/app-appearance-v1.json').toString().includes('secret'), false);
  assert.equal(h.handles.size, 0);
});

test('partial or failed metadata writes preserve previously saved appearance and feedback', () => {
  for (const stage of ['open', 'write', 'fsync', 'rename']) {
    const h = filesHarness(), a = h.appearance(), f = h.feedback();
    const old = { ...plain(feedback.emptyFeedbackDraft()), message: '原草稿', images: [screenshot()], updatedAt: 12 };
    a.save(appearance.defaultAppAppearance()); f.save(old); h.fail(stage);
    assert.throws(() => a.save({ theme: 'dark', accent: 'green', fontSize: 20 }));
    assert.throws(() => f.save({ ...old, message: '新草稿' }));
    assert.deepEqual(plain(h.appearance().load()), plain(appearance.defaultAppAppearance()));
    assert.deepEqual(plain(h.feedback().load()), old); assert.equal(h.handles.size, 0);
    h.fail(''); f.save({ ...old, message: '重试成功' }); assert.equal(h.feedback().load().message, '重试成功');
  }
});

test('corrupt or oversized metadata is reported without overwriting the source', () => {
  for (const [file, make] of [['app-appearance-v1.json', 'appearance'], ['feedback-draft-v1.json', 'feedback']]) {
    for (const text of ['{', 'null', '[]', '{}', ' '.repeat(32769)]) {
      const h = filesHarness(); h.files.set('/app/' + file, Buffer.from(text));
      assert.throws(() => h[make]().load()); assert.equal(h.files.get('/app/' + file).toString(), text);
    }
  }
});

test('feedback validates image count, real format signatures, size, identifiers and text limits', () => {
  const valid = { ...plain(feedback.emptyFeedbackDraft()), images: [screenshot(1), screenshot(2), screenshot(3)], message: 'a'.repeat(2000), contact: 'b'.repeat(120) };
  assert.equal(feedback.validFeedbackDraft(valid), true);
  for (const invalid of [{ ...valid, images: [...valid.images, screenshot(4)] }, { ...valid, images: [screenshot(), screenshot()] },
    { ...valid, images: [{ ...screenshot(), id: '../../private' }] }, { ...valid, images: [{ ...screenshot(), size: 5 * 1024 * 1024 + 1 }] },
    { ...valid, images: [{ ...screenshot(), extension: '../../json' }] }, { ...valid, message: 'a'.repeat(2001) }, { ...valid, contact: 'b'.repeat(121) }]) {
    assert.equal(feedback.validFeedbackDraft(invalid), false);
  }
  assert.equal(feedback.feedbackImageExtension(Uint8Array.from([137, 80, 78, 71, 13, 10, 26, 10])), 'png');
  assert.equal(feedback.feedbackImageExtension(Uint8Array.from([255, 216, 255])), 'jpg');
  assert.equal(feedback.feedbackImageExtension(Buffer.from('RIFFxxxxWEBP')), 'webp');
  for (const invalid of [Buffer.from('not-an-image.png'), Uint8Array.from([137, 80, 78]), new Uint8Array()]) assert.equal(feedback.feedbackImageExtension(invalid), '');
});

function runtimeHarness() {
  let saved = appearance.defaultAppAppearance(), fail = false;
  const storage = new Map(), writes = [], calls = { theme: [], scale: [] };
  const { AppAppearanceRuntime: runtime } = loadEts('entry/src/main/ets/features/settings/service/AppAppearanceRuntime.ets', {
    '@kit.AbilityKit': { ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_LIGHT: 1, COLOR_MODE_DARK: 0 } } },
    '../model/AppAppearance': appearance,
    './AppAppearanceStore': { AppAppearanceStore: class { load() { return saved; } save(value) { if (fail) throw Error('disk full'); saved = plain(value); writes.push(saved); } } }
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

test('feedback category and form route survive repeated folding and preserve the correct back path', () => {
  const route = nav.selectSettingsCategory(['overview', 'terminal'], 'feedback');
  for (const width of [390, 940, 600, 390, 1200]) assert.equal(nav.adaptSettingsPages(route, width), route);
  assert.equal(nav.settingsCategory(route), 'feedback'); assert.equal(nav.selectSettingsCategory(route, 'feedback'), route);
  assert.deepEqual(plain(nav.backSettingsPage(route, 390)), ['overview']); assert.deepEqual(plain(nav.backSettingsPage(route, 940)), []);
});

const ts = createRequire(import.meta.url)('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/FeedbackPage.ets', import.meta.url), 'utf8');
const logic = source.replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm, '').replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm, '')
  .replace(/@(StorageProp|Watch)\([^\r\n)]*\)[ \t]*/g, '').replace(/@(Component|State|Prop)\b[ \t]*/g, '')
  .replace('export struct FeedbackPage', 'export class FeedbackPage');
const compiled = ts.transpileModule(logic, { compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 } }).outputText;

function feedbackHarness(initial = feedback.emptyFeedbackDraft()) {
  let saved = plain(initial), failure = false;
  const calls = { saves: [], removed: [], prepared: [] }, timers = new Map(); let nextTimer = 0;
  const behavior = { select: async () => ['uri'], prepare: async () => screenshot() };
  class Store {
    load() { return saved; }
    hasPending() { return false; }
    retain() {}
    save(value) { if (failure) throw Error('disk full'); saved = plain(value); calls.saves.push(saved); }
    async select(...args) { return behavior.select(...args); }
    async prepare(uri) { calls.prepared.push(uri); return behavior.prepare(uri); }
    async remove(image) { calls.removed.push(image.id); }
  }
  const result = { exports: {} };
  runInNewContext(compiled, { exports: result.exports, Date, setTimeout: callback => { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout: id => timers.delete(id), require(name) {
      if (name === '../model/FeedbackDraft') return feedback;
      if (name === '../service/FeedbackDraftStore') return { FeedbackDraftStore: Store };
      throw Error('Unexpected import ' + name);
    } });
  const page = new result.exports.FeedbackPage(); page.getUIContext = () => ({ getHostContext: () => ({ filesDir: '/app' }) }); page.aboutToAppear();
  return { page, calls, timers, behavior, saved: () => saved, fail: value => { failure = value; } };
}

test('feedback edits debounce to one write, and leaving flushes the latest local draft', () => {
  const h = feedbackHarness(); h.page.message = 'first'; h.page.changed(); h.page.message = 'latest'; h.page.contact = 'hello'; h.page.changed();
  assert.equal(h.timers.size, 1); assert.equal(h.calls.saves.length, 0);
  h.page.aboutToDisappear(); assert.equal(h.timers.size, 0); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.saved().message, 'latest'); assert.equal(h.saved().contact, 'hello');
  const reopened = feedbackHarness(h.saved()); assert.equal(reopened.page.message, 'latest');
});

test('feedback failed save keeps the edit pending and succeeds on retry', () => {
  const h = feedbackHarness(); h.fail(true); h.page.message = 'keep me'; h.page.changed(); h.page.flush();
  assert.equal(h.page.pending, true); assert.ok(h.page.error); assert.equal(h.saved().message, '');
  h.fail(false); h.page.flush(); assert.equal(h.saved().message, 'keep me'); assert.equal(h.page.pending, false);
});

test('attachment deletion cannot break a persisted draft when metadata save fails', async () => {
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), images: [screenshot()] }); h.fail(true);
  await h.page.removeImage(screenshot()); assert.equal(h.page.images.length, 1); assert.equal(h.calls.removed.length, 0);
  h.fail(false); await h.page.removeImage(screenshot()); assert.equal(h.saved().images.length, 0); assert.equal(h.calls.removed.length, 1);
});

test('new screenshot copies are removed when draft save fails or the form closes during copying', async () => {
  const h = feedbackHarness(); h.fail(true); await h.page.addImages();
  assert.equal(h.page.images.length, 0); assert.deepEqual(h.calls.removed, [screenshot().id]);
  const closed = feedbackHarness(); closed.behavior.prepare = async () => { closed.page.aboutToDisappear(); return screenshot(2); };
  await closed.page.addImages(); assert.equal(closed.calls.saves.length, 0); assert.deepEqual(closed.calls.removed, [screenshot(2).id]);
});

test('cancelled file picker and quota limits do not write empty feedback or exceed three screenshots', async () => {
  const cancelled = feedbackHarness(); cancelled.behavior.select = async () => []; await cancelled.page.addImages(); assert.equal(cancelled.calls.saves.length, 0);
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), images: [screenshot(1), screenshot(2)] });
  h.behavior.select = async remaining => { assert.equal(remaining, 1); return ['one', 'two']; }; h.behavior.prepare = async () => screenshot(3);
  await h.page.addImages(); assert.equal(h.saved().images.length, 3); assert.deepEqual(h.calls.prepared, ['one']);
});


test('failed feedback text saves remain available after leaving and reopening the form', () => {
  const h = filesHarness(); const store = h.feedback();
  store.save({ ...plain(feedback.emptyFeedbackDraft()), message: 'saved' });
  const latest = { ...plain(feedback.emptyFeedbackDraft()), message: 'latest draft' };
  h.fail('rename'); assert.throws(() => store.save(latest)); store.retain(latest);
  const reopened = h.feedback(); assert.equal(reopened.hasPending(), true); assert.equal(reopened.load().message, 'latest draft');
  assert.equal(JSON.parse(h.files.get('/app/feedback-draft-v1.json')).message, 'saved');
  h.fail(''); reopened.save(latest); assert.equal(reopened.hasPending(), false); assert.equal(h.feedback().load().message, 'latest draft');
});
