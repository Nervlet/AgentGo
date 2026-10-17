import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

const plain = value => JSON.parse(JSON.stringify(value));
const appearance = loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');
const feedback = loadEts('entry/src/main/ets/features/settings/model/FeedbackDraft.ets');
const contact = loadEts('entry/src/main/ets/features/settings/model/FeedbackContact.ets', { './FeedbackDraft': feedback });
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
  const settingsFile = loadEts('entry/src/main/ets/core/storage/SettingsFile.ets', {
    '@kit.CoreFileKit': { fileIo }, '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(text) { return new TextEncoder().encode(text); } } } }
  });
  const { AppAppearanceStore } = loadEts('entry/src/main/ets/core/settings/AppAppearanceStore.ets', {
    './AppAppearance': appearance, '../storage/SettingsFile': settingsFile
  });
  const { FeedbackDraftStore } = loadEts('entry/src/main/ets/features/settings/service/FeedbackDraftStore.ets', {
    '@kit.CoreFileKit': {}, '@kit.ArkTS': {}, '../model/FeedbackDraft': feedback, '../../../core/storage/SettingsFile': settingsFile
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

const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/FeedbackPage.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'FeedbackPage');

function feedbackHarness(initial = feedback.emptyFeedbackDraft()) {
  let saved = plain(initial), failure = false;
  const calls = { saves: [], removed: [], prepared: [], mail: [], clipboard: [], links: [], automatic: [], dialogs: [] }, timers = new Map(), storage = new Map(); let nextTimer = 0;
  const behavior = { select: async () => ['uri'], prepare: async () => screenshot(),
    attachments: async images => images.map(image => 'file://app/feedback-images/' + image.id + '.png'),
    mail: async () => {} };
  class Store {
    load() { return saved; }
    hasPending() { return false; }
    retain() {}
    save(value) { if (failure) throw Error('disk full'); saved = plain(value); calls.saves.push(saved); }
    async select(...args) { return behavior.select(...args); }
    async prepare(uri) { calls.prepared.push(uri); return behavior.prepare(uri); }
    async remove(image) { calls.removed.push(image.id); }
    async mailAttachments(images) { return behavior.attachments(images); }
  }
  const result = { exports: {} };
  runEts(compiled, { exports: result.exports, Date, AppStorage: { get: key => storage.get(key) }, setTimeout: callback => { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout: id => timers.delete(id), require(name) {
      if (name === '../model/FeedbackDraft') return feedback;
      if (name === '../model/FeedbackContact') return contact;
      if (name === '../model/BuildVersions') return { BuildVersions: { appVersion: '1.0.0' } };
      if (name === '@kit.AbilityKit') return { wantConstant: { Flags: { FLAG_AUTH_READ_URI_PERMISSION: 1 } } };
      if (name === '@kit.BasicServicesKit') return { pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain',
        createData: (_type, value) => value, getSystemPasteboard: () => ({ setData: async value => calls.clipboard.push(value) }) } };
      if (name === '../service/FeedbackRuntime') return { FeedbackRuntime: { editorActive() {}, diagnostics: () => 'diagnostic summary' } };
      if (name === '../service/AppDiagnosticsRuntime') return { AppDiagnosticsRuntime: { setEnabled(value) {
        calls.automatic.push(value); if (behavior.automaticFailure) throw Error('settings unavailable');
        storage.set('appDailyDiagnosticsEnabled', value);
      } } };
      if (name === '../service/FeedbackDraftStore') return { FeedbackDraftStore: Store };
      throw Error('Unexpected import ' + name);
    } });
  const page = new result.exports.FeedbackPage(); page.getUIContext = () => ({ showAlertDialog: dialog => calls.dialogs.push(dialog), getHostContext: () => ({ filesDir: '/app',
    startAbilityByType: async (...args) => { calls.mail.push(args); await behavior.mail(...args); },
    openLink: async url => calls.links.push(url) }) }); page.aboutToAppear();
  return { page, calls, timers, behavior, saved: () => saved, fail: value => { failure = value; } };
}

test('automatic diagnostic consent is separate from mail drafts and failed settings roll back the switch', () => {
  const h = feedbackHarness(); h.page.message = 'my draft'; h.page.changed();
  assert.equal(h.page.automaticDiagnostics, false);
  h.page.setAutomaticDiagnostics(true); assert.equal(h.page.automaticDiagnostics, true);
  assert.equal(h.page.message, 'my draft'); assert.equal(h.calls.mail.length, 0); assert.equal(h.calls.saves.length, 0);
  h.behavior.automaticFailure = true; h.page.setAutomaticDiagnostics(false);
  assert.equal(h.page.automaticDiagnostics, true); assert.equal(h.page.automaticError, 'settings unavailable');
  h.behavior.automaticFailure = false; h.page.setAutomaticDiagnostics(false); assert.equal(h.page.automaticDiagnostics, false);
  h.page.aboutToDisappear(); assert.equal(h.saved().message, 'my draft');
  assert.match(source, /feedback-automatic-diagnostics/);
  const privacyResource = 'settings_off_by_default_when_enabled_error_codes_stages_counts_versions_an_453';
  assert.ok(source.includes(privacyResource), 'the consent explanation must be shown with the toggle');
  for (const [locale, expected] of [['zh_CN', /PostHog 欧洲区/], ['en_US', /PostHog in Europe/]]) {
    const resources = JSON.parse(readFileSync(new URL(`../../entry/src/main/resources/${locale}/element/settings_strings.json`, import.meta.url), 'utf8'));
    assert.match(resources.string.find(item => item.name === privacyResource).value, expected);
  }
});

test('feedback edits debounce to one write, and leaving flushes the latest local draft', () => {
  const h = feedbackHarness(); h.page.message = 'first'; h.page.changed(); h.page.message = 'latest'; h.page.contact = 'hello'; h.page.changed();
  assert.equal(h.timers.size, 1); assert.equal(h.calls.saves.length, 0);
  h.page.aboutToDisappear(); assert.equal(h.timers.size, 0); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.saved().message, 'latest'); assert.equal(h.saved().contact, 'hello');
  const reopened = feedbackHarness(h.saved()); assert.equal(reopened.page.message, 'latest');
});

test('diagnostic collection and removal persist independently of the description and selected screenshots', () => {
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: 'my issue', images: [screenshot()] });
  h.page.collectDiagnostics(); h.page.flush();
  assert.equal(h.saved().diagnostics, 'diagnostic summary'); assert.equal(h.saved().message, 'my issue');
  assert.equal(h.saved().images.length, 1);
  const reopened = feedbackHarness(h.saved()); assert.equal(reopened.page.diagnostics, 'diagnostic summary');
  reopened.page.diagnostics = ''; reopened.page.changed(); reopened.page.flush();
  assert.equal(reopened.saved().diagnostics, undefined); assert.equal(reopened.saved().message, 'my issue');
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

test('complaint and privacy drafts are valid and mail contains only user-selected support material', () => {
  for (const kind of ['complaint', 'privacy', 'security']) {
    const draft = { ...plain(feedback.emptyFeedbackDraft()), kind, message: '核实删除请求 & 不要抄送\n下一行',
      contact: '', images: [screenshot()] };
    assert.equal(feedback.validFeedbackDraft(draft), true);
    const mail = contact.feedbackMail(draft, '1.0.0');
    assert.ok(mail.subject.includes(contact.feedbackKindLabel(kind)));
    assert.ok(mail.body.includes('请回复本邮件')); assert.ok(mail.body.includes('截图.png'));
    assert.equal(mail.body.includes('file://'), false);
  }
  assert.throws(() => contact.feedbackMail({ ...plain(feedback.emptyFeedbackDraft()), message: ' \n ' }, '1.0.0'));
});

test('mail attachment URIs are limited to intact screenshot copies in the app sandbox', async () => {
  const resolved = [];
  let size = screenshot().size;
  const { FeedbackDraftStore } = loadEts('entry/src/main/ets/features/settings/service/FeedbackDraftStore.ets', {
    '@kit.CoreFileKit': {
      fileIo: { stat: async () => ({ isFile: () => true, size }) },
      fileUri: { getUriFromPath: path => { resolved.push(path); return 'file://sandbox' + path; } }
    },
    '@kit.ArkTS': {}, '../model/FeedbackDraft': feedback, '../../../core/storage/SettingsFile': {}
  });
  const store = new FeedbackDraftStore({ filesDir: '/app' });
  assert.equal((await store.mailAttachments([screenshot()])).length, 1);
  assert.deepEqual(resolved, ['/app/feedback-images/' + screenshot().id + '.png']);
  await assert.rejects(store.mailAttachments([{ ...screenshot(), id: '../../credentials' }]));
  size++;
  await assert.rejects(store.mailAttachments([screenshot()]));
  assert.equal(resolved.length, 1, 'invalid or changed files never receive share URIs');
});

test('mail composition saves the draft, scopes attachment grants, and never claims delivery', async () => {
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), kind: 'complaint', message: '请核实这项问题', images: [screenshot()] });
  await h.page.composeMail();
  assert.equal(h.calls.saves.length, 1); assert.equal(h.calls.mail.length, 1);
  const [type, params, callback] = h.calls.mail[0];
  assert.equal(type, 'mail'); assert.deepEqual(Array.from(params.email), [encodeURI(contact.FEEDBACK_EMAIL)]);
  assert.equal(decodeURI(params.subject), 'AgentGo 投诉举报');
  assert.equal(params['ability.want.params.uriPermissionFlag'], 1);
  assert.equal(params['ability.params.stream'].length, 1);
  assert.ok(h.page.notice.includes('核对内容并发送'));
  callback.onResult({ resultCode: 0 });
  assert.equal(h.saved().message, '请核实这项问题'); assert.equal(h.saved().images.length, 1);
  assert.equal(/已发送|已提交|已送达/.test(h.page.notice), false);
  assert.equal(h.page.sending, false);
});

test('blank drafts, failed saves, missing screenshots and leaving before preparation do not launch mail', async () => {
  const empty = feedbackHarness(); await empty.page.composeMail(); assert.equal(empty.calls.mail.length, 0); assert.ok(empty.page.error);
  const disk = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: '不要丢失' });
  disk.fail(true); await disk.page.composeMail(); assert.equal(disk.calls.mail.length, 0); assert.equal(disk.page.message, '不要丢失'); assert.equal(disk.page.pending, true);
  const missing = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: '截图问题', images: [screenshot()] });
  missing.behavior.attachments = async () => { throw Error('missing image'); };
  await missing.page.composeMail(); assert.equal(missing.calls.mail.length, 0); assert.equal(missing.saved().images.length, 1);
  const closed = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: 'leave' });
  closed.behavior.attachments = async () => { closed.page.aboutToDisappear(); return []; };
  await closed.page.composeMail(); assert.equal(closed.calls.mail.length, 0);
});

test('mail launch failures keep the draft and delayed failure cannot appear successful', async () => {
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: '保留此投诉' });
  h.behavior.mail = async (_type, _params, callback) => callback.onError(1, 'unavailable', 'private provider detail');
  await h.page.composeMail(); assert.equal(h.page.notice, ''); assert.ok(h.page.error.includes('复制内容'));
  assert.equal(h.page.error.includes('private provider detail'), false); assert.equal(h.saved().message, '保留此投诉');
  const later = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: 'late failure' });
  await later.page.composeMail(); later.calls.mail[0][2].onError(1, '', '');
  assert.equal(later.page.notice, ''); assert.ok(later.page.error);
});

test('duplicate taps cannot open multiple composers and copying does not send a message', async () => {
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: '测试 & Unicode 👋' });
  let release; h.behavior.mail = () => new Promise(resolve => { release = resolve; });
  const pending = h.page.composeMail(); await new Promise(resolve => setImmediate(resolve));
  await h.page.composeMail(); assert.equal(h.calls.mail.length, 1); release(); await pending;
  assert.equal('ability.params.stream' in h.calls.mail[0][1], false);
  await h.page.copyFeedback(false); await h.page.copyFeedback(true);
  assert.ok(h.calls.clipboard[0].includes('测试 & Unicode 👋')); assert.equal(h.calls.clipboard[1], contact.FEEDBACK_EMAIL);
  assert.equal(h.calls.mail.length, 1);
});

test('reopening feedback allows a new mail attempt and ignores the old callback', async () => {
  const h = feedbackHarness({ ...plain(feedback.emptyFeedbackDraft()), message: '重新打开后保留' });
  let release;
  h.behavior.mail = () => new Promise(resolve => { release = resolve; });
  const oldAttempt = h.page.composeMail(); await new Promise(resolve => setImmediate(resolve));
  const oldCallback = h.calls.mail[0][2];
  h.page.aboutToDisappear(); h.page.aboutToAppear();
  assert.equal(h.page.sending, false);
  h.behavior.mail = async () => {};
  await h.page.composeMail(); assert.equal(h.calls.mail.length, 2);
  oldCallback.onError(1, '', ''); release(); await oldAttempt;
  assert.equal(h.page.error, ''); assert.ok(h.page.notice.includes('核对内容并发送'));
  assert.equal(h.page.message, '重新打开后保留');
});


test('daily diagnostics never enable before consent; dismissing and leaving the page preserve opt-out', () => {
  const h = feedbackHarness();
  h.page.requestAutomaticDiagnostics(true);
  assert.deepEqual(h.calls.automatic, []);
  h.calls.dialogs.at(-1).secondaryButton.action();
  assert.equal(h.page.automaticDiagnostics, false);
  h.page.requestAutomaticDiagnostics(true);
  h.calls.dialogs.at(-1).cancel();
  assert.deepEqual(h.calls.automatic, []);
  assert.equal(h.page.automaticDiagnostics, false);
  h.page.requestAutomaticDiagnostics(true);
  h.page.aboutToDisappear();
  h.calls.dialogs.at(-1).primaryButton.action();
  assert.deepEqual(h.calls.automatic, []);
});

test('daily consent enables once and withdrawal needs no second confirmation', () => {
  const h = feedbackHarness();
  h.page.requestAutomaticDiagnostics(true);
  h.calls.dialogs.at(-1).primaryButton.action();
  assert.deepEqual(h.calls.automatic, [true]);
  h.page.requestAutomaticDiagnostics(false);
  assert.deepEqual(h.calls.automatic, [true, false]);
  assert.equal(h.calls.dialogs.length, 1);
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
