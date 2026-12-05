import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
const source = readFileSync(new URL('../../entry/src/main/ets/features/settings/components/SavedSecretView.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'SavedSecretView');
const deferred = () => { let resolve, reject; const promise = new Promise((yes, no) => { resolve = yes; reject = no; }); return { promise, resolve, reject }; };
function fixture(secret = true) {
  const timers = new Map(), result = { exports: {} }, calls = { auth: 0, reads: 0, copies: [], toasts: [] }; let timerId = 0;
  const vault = { unlocked: false, isUnlocked() { return this.unlocked; }, async unlock() { calls.auth++; await behavior.auth(); this.unlocked = true; } };
  const behavior = { auth: async () => {}, read: async () => 'saved-private-secret', write: data => calls.copies.push(data) };
  const pasteboard = {
    MIMETYPE_TEXT_PLAIN: 'text/plain', ShareOption: { LOCALDEVICE: 'local' },
    createData(mime, text) {
      return { mime, text, property: {}, getProperty() { return this.property; }, setProperty(value) { this.property = value; } };
    },
    getSystemPasteboard: () => ({ setDataSync: data => behavior.write(data) })
  };
  const clipboard = loadEts('entry/src/main/ets/shared/components/LocalSelectionCopy.ets', { '@kit.BasicServicesKit': { pasteboard } });
  runEts(compiled, { exports: result.exports,
    setInterval: callback => { const id = ++timerId; timers.set(id, callback); return id; }, clearInterval: id => timers.delete(id),
    require(name) {
      if (name === '../../../shared/components/LocalSelectionCopy') return clipboard;
      assert.equal(name, '../../../core/credentials/CredentialRuntime'); return { CredentialRuntime: { vault: () => vault } };
    } });
  const view = new result.exports.SavedSecretView(); view.secret = secret; view.identity = 'account|revision'; view.load = async () => { calls.reads++; return behavior.read(); };
  view.getUIContext = () => ({ getPromptAction: () => ({ showToast: value => calls.toasts.push(value.message) }) });
  view.aboutToAppear();
  return { view, vault, calls, behavior, timers };
}

test('saved plaintext is fetched only after an explicit tap and successful system authentication', async () => {
  const h = fixture(); assert.equal(h.calls.reads, 0); assert.equal(h.view.content, '');
  const auth = deferred(); h.behavior.auth = () => auth.promise;
  const pending = h.view.toggle(); await h.view.toggle(); assert.equal(h.calls.auth, 1); assert.equal(h.calls.reads, 0);
  auth.resolve(); await pending; assert.equal(h.view.content, 'saved-private-secret'); assert.equal(h.calls.reads, 1);
  await h.view.toggle(); assert.equal(h.view.content, ''); assert.equal(h.calls.reads, 1);
});

test('failed authentication never reads stored values and private exception messages never reach the UI', async () => {
  const h = fixture(); h.behavior.auth = async () => { throw Error('secret token /private/path'); };
  await h.view.toggle(); assert.equal(h.calls.reads, 0); assert.equal(h.view.content, ''); assert.match(h.view.error, /身份验证/);
  assert.equal(h.view.error.includes('private'), false); assert.equal(h.view.reading, false);
});

test('backgrounding, leaving, disabling and locking clear plaintext and invalidate late decryption', async () => {
  for (const mode of ['background', 'leave', 'disable', 'identity', 'lock']) {
    const h = fixture(), reading = deferred(); h.behavior.read = () => reading.promise;
    const pending = h.view.toggle(); await new Promise(setImmediate); assert.equal(h.calls.reads, 1);
    if (mode === 'background') { h.view.foreground = false; h.view.foregroundChanged(); h.view.foreground = true; }
    if (mode === 'leave') h.view.aboutToDisappear();
    if (mode === 'disable') { h.view.available = false; h.view.availabilityChanged(); }
    if (mode === 'identity') { h.view.identity = 'other-device|revision'; h.view.hide(); }
    if (mode === 'lock') h.vault.unlocked = false;
    reading.resolve('old secret'); await pending; assert.equal(h.view.content, '', mode);
  }
  const h = fixture(); await h.view.toggle(); h.vault.unlocked = false;
  for (const callback of h.timers.values()) callback(); assert.equal(h.view.content, '');
  h.view.aboutToDisappear(); assert.equal(h.timers.size, 0);
});

test('the authentication sheet can temporarily background the app but cannot expose secrets while it remains backgrounded', async () => {
  for (const returnToForeground of [true, false]) {
    const h = fixture(), auth = deferred(); h.behavior.auth = () => auth.promise; const pending = h.view.toggle();
    h.view.foreground = false; h.view.foregroundChanged(); assert.equal(h.view.content, '');
    h.view.foreground = returnToForeground; auth.resolve(); await pending;
    assert.equal(h.calls.reads, returnToForeground ? 1 : 0); assert.equal(h.view.content, returnToForeground ? 'saved-private-secret' : '');
  }
});

test('resizing does not hide an authorized preview; long values are bounded without editing, copying or persistence', async () => {
  const h = fixture(); h.behavior.read = async () => 'x'.repeat(70000); await h.view.toggle();
  assert.equal(h.view.content.length, 65536); assert.equal(h.view.truncated, true);
  // Saved secrets never reach drafts, logs or unrestricted text-selection copy.
  assert.doesNotMatch(source, /SettingsDrafts|pasteboard|console\.|hilog\./);
  assert.match(source, /\.copyOption\(this\.secret \? CopyOptions\.None : CopyOptions\.LocalDevice\)/);
});

test('only an explicitly opted-in, revealed full URL can be copied to the local plaintext clipboard', async () => {
  const h = fixture();
  const url = 'https://subscription.example/saved?token=test%2Bvalue';
  h.behavior.read = async () => url;
  await h.view.toggle();
  h.view.copyLink();
  assert.equal(h.calls.copies.length, 0, 'other saved secret views have no clipboard action');
  h.view.allowLinkCopy = true;
  h.view.copyLink();
  const [copy] = h.calls.copies;
  assert.equal(copy.mime, 'text/plain');
  assert.equal(copy.property.shareOption, 'local');
  assert.equal(copy.text, url);
  assert.equal(h.calls.reads, 1);
  assert.equal(h.calls.toasts.length, 1);
  for (const field of ['truncated', 'foreground', 'available', 'active']) {
    const before = h.view[field]; h.view[field] = !before;
    h.view.copyLink(); h.view[field] = before;
  }
  h.vault.unlocked = false; h.view.copyLink();
  assert.equal(h.calls.copies.length, 1);
  h.vault.unlocked = true; h.view.hide(); h.view.copyLink();
  assert.equal(h.calls.copies.length, 1);
});

test('copy errors remain inline and do not expose the clipboard exception', async () => {
  const h = fixture();
  h.view.allowLinkCopy = true; await h.view.toggle();
  h.behavior.write = () => { throw Error('secret URI'); };
  h.view.copyLink();
  assert.ok(h.view.error);
  assert.doesNotMatch(h.view.error, /secret URI/);
  assert.equal(h.calls.toasts.length, 0);
  assert.ok(h.view.content, 'retry can copy the already-revealed value');
});

test('empty saved values and read failures keep the reveal action retryable without leaking failure contents', async () => {
  const h = fixture(); h.behavior.read = async () => ''; await h.view.toggle(); assert.match(h.view.error, /没有可查看/);
  h.behavior.read = async () => { throw Error('plaintext private token'); }; await h.view.toggle(); assert.equal(h.view.error.includes('plaintext'), false);
  h.behavior.read = async () => 'ready'; await h.view.toggle(); assert.equal(h.view.content, 'ready'); assert.equal(h.view.error, '');
});


test('ordinary saved configuration loads on entry without reveal or authentication and survives vault locking', async () => {
  const h = fixture(false); await new Promise(setImmediate);
  assert.equal(h.calls.auth, 0); assert.equal(h.calls.reads, 1);
  assert.equal(h.view.content, 'saved-private-secret'); assert.equal(h.timers.size, 0);
  h.view.foreground = false; h.view.foregroundChanged();
  assert.equal(h.view.content, 'saved-private-secret');
  h.view.aboutToDisappear(); assert.equal(h.view.content, '');
});

test('plain configuration drops late reads on device changes and retries failures without authentication', async () => {
  const h = fixture(false); await new Promise(setImmediate);
  const old = deferred(); h.behavior.read = () => old.promise;
  h.view.identity = 'old'; h.view.identityChanged(); await new Promise(setImmediate);
  h.behavior.read = async () => { throw Error('private config'); };
  h.view.identity = 'new'; h.view.identityChanged(); await new Promise(setImmediate);
  old.resolve('old device configuration'); await new Promise(setImmediate);
  assert.equal(h.view.content, ''); assert.match(h.view.error, /配置读取失败/);
  assert.equal(h.view.error.includes('private'), false);
  h.behavior.read = async () => 'new device configuration'; await h.view.readValue();
  assert.equal(h.view.content, 'new device configuration'); assert.equal(h.calls.auth, 0);
});
