// System permission and recognizer APIs are mocked; no microphone is accessed.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import vm from 'node:vm';
import test from 'node:test';
import { localizationHarness } from '../helpers/localization.mjs';
import { compileEts } from '../helpers/ets-loader.mjs';
const source = fs.readFileSync(new URL('../../entry/src/main/ets/features/chat/service/VoiceInputService.ets', import.meta.url), 'utf8').replace(/^import .*;\n/gm, '');
const compiled = compileEts(source, 'VoiceInputService.ts');

function deferred() {
  let resolve;
  const promise = new Promise((done) => { resolve = done; });
  return { promise, resolve };
}

function harness(options = {}) {
  let requests = 0;
  let settingsRequests = 0;
  let creations = 0;
  let nextTimer = 1;
  const timers = new Map();
  const texts = [];
  const previews = [];
  const statuses = [];
  const levels = [];
  const meter = { starts: 0, stops: 0, callback: undefined };
  const engine = {
    listener: undefined,
    params: undefined,
    started: 0,
    finished: 0,
    cancelled: 0,
    shutdowns: 0,
    setListener(listener) { this.listener = listener; },
    startListening(params) { this.params = params; this.started += 1; },
    finish() { this.finished += 1; },
    cancel() { this.cancelled += 1; },
    shutdown() { this.shutdowns += 1; }
  };
  const native = localizationHarness();
  const sandbox = {
    localized: native.localization.localized, $r: native.resource,
    exports: {},
    VoiceInputLevelMonitor: class {
      start(callback) { meter.starts++; meter.callback = callback; }
      stop() { meter.stops++; }
    },
    canIUse: () => options.supported !== false,
    abilityAccessCtrl: {
      GrantStatus: { PERMISSION_GRANTED: 0 },
      createAtManager: () => ({
        requestPermissionsFromUser: async (_context, permissions) => {
          requests += 1;
          assert.equal(permissions.join(','), 'ohos.permission.MICROPHONE');
          return options.permissionPromise ? await options.permissionPromise :
            { authResults: [options.denied ? -1 : 0] };
        },
        requestPermissionOnSetting: async (_context, permissions) => {
          settingsRequests += 1;
          assert.equal(permissions.join(','), 'ohos.permission.MICROPHONE');
          if (options.settingsError) throw options.settingsError;
          return options.settingsPromise ? await options.settingsPromise : [options.settingsDenied ? -1 : 0];
        }
      })
    },
    speechRecognizer: {
      createEngine: async (params) => {
        creations += 1;
        // SDK CreateEngineParams: online=1 selects the offline model.
        assert.equal(params.online, 1);
        return options.enginePromise ? await options.enginePromise : engine;
      }
    },
    setTimeout(callback, duration) {
      const id = nextTimer++;
      timers.set(id, { callback, duration });
      return id;
    },
    clearTimeout(id) { timers.delete(id); }
  };
  vm.runInNewContext(compiled, sandbox, { filename: 'VoiceInputService.ets' });
  const service = new sandbox.exports.VoiceInputService({});
  return {
    service, engine, texts, previews, statuses, timers, levels, meter,
    start: (requestSettings = false) => service.start((text) => texts.push(text), (status) => statuses.push(status), requestSettings,
      (text) => previews.push(text), (level) => levels.push(level)),
    requests: () => requests,
    settingsRequests: () => settingsRequests,
    creations: () => creations
  };
}

test('construction does not request microphone access; unsupported devices do not prompt', async () => {
  const h = harness({ supported: false });
  assert.equal(h.requests(), 0);
  await assert.rejects(h.start(), /不支持/);
  assert.equal(h.requests(), 0);
  assert.equal(h.creations(), 0);
});

test('denied microphone permission rejects before creating the recognizer', async () => {
  const h = harness({ denied: true });
  await assert.rejects(h.start(), /未获得麦克风权限/);
  assert.equal(h.creations(), 0);
  assert.match(h.statuses.at(-1), /^error:/);
  assert.equal(h.settingsRequests(), 0, 'A denial must not immediately open another permission prompt.');
  assert.equal(h.service.requiresPermissionSettings(), true);
});

test('an explicit permission action opens settings after denial and starts capture after granting', async () => {
  const h = harness({ denied: true });
  await assert.rejects(h.start(), /未获得麦克风权限/);
  await h.start(true);
  assert.equal(h.requests(), 2);
  assert.equal(h.settingsRequests(), 1);
  assert.equal(h.creations(), 1);
  assert.equal(h.engine.started, 1);
  assert.equal(h.service.requiresPermissionSettings(), false);
});

test('denying settings keeps the permission action available without starting capture', async () => {
  const h = harness({ denied: true, settingsDenied: true });
  await assert.rejects(h.start(true), /未获得麦克风权限/);
  assert.equal(h.settingsRequests(), 1);
  assert.equal(h.creations(), 0);
  assert.equal(h.service.requiresPermissionSettings(), true);
  await assert.rejects(h.start(true), /未获得麦克风权限/);
  assert.equal(h.settingsRequests(), 2);
});

test('granting permission outside the dialog skips the settings prompt on the next action', async () => {
  const options = { denied: true };
  const h = harness(options);
  await assert.rejects(h.start(), /未获得麦克风权限/);
  options.denied = false;
  await h.start(true);
  assert.equal(h.settingsRequests(), 0);
  assert.equal(h.engine.started, 1);
  assert.equal(h.service.requiresPermissionSettings(), false);
});

test('closing during settings authorization suppresses capture even if permission is then granted', async () => {
  const settings = deferred();
  const h = harness({ denied: true, settingsPromise: settings.promise });
  const pending = h.start(true);
  await new Promise(setImmediate);
  assert.equal(h.settingsRequests(), 1);
  await h.service.cancel();
  settings.resolve([0]);
  await pending;
  assert.equal(h.creations(), 0);
  assert.deepEqual(h.texts, []);
  assert.equal(h.statuses.at(-1), 'cancelled');
});

test('settings window failures keep a useful permission action and release the pending request', async () => {
  const options = { denied: true, settingsError: { code: 12100009 } };
  const h = harness(options);
  await assert.rejects(h.start(true), /授权窗口暂时无法打开/);
  assert.equal(h.service.requiresPermissionSettings(), true);
  assert.equal(h.creations(), 0);
  options.settingsError = undefined;
  await h.start(true);
  assert.equal(h.engine.started, 1);
});

test('permission revoked at recognizer startup exposes the permission recovery action', async () => {
  const h = harness();
  await h.start();
  h.engine.listener.onError(h.engine.params.sessionId, 201, 'permission denied');
  assert.equal(h.service.requiresPermissionSettings(), true);
  assert.match(h.statuses.at(-1), /去授权/);
  assert.equal(h.engine.shutdowns, 1);
});

test('finish awaits final text, delivers it once, and releases the engine', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onStart(id, '');
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '临时结果' });
  assert.equal(h.texts.length, 0);
  const done = h.service.finish();
  assert.equal(h.engine.finished, 1);
  assert.equal(h.engine.shutdowns, 0);
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '请检查登录问题' });
  await done;
  h.engine.listener.onComplete(id, '');
  assert.deepEqual(h.texts, ['请检查登录问题']);
  assert.equal(h.statuses.at(-1), 'finished');
  assert.equal(h.engine.shutdowns, 1);
  assert.equal(h.timers.size, 0);
});

test('streaming replaces interim words and retains completed sentences without duplicating them', async () => {
  const h = harness(); await h.start(); const id = h.engine.params.sessionId;
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '第一' });
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '第一句' });
  h.engine.listener.onResult(id, { isFinal: true, isLast: false, result: '第一句。' });
  h.engine.listener.onResult(id, { isFinal: false, isLast: true, result: '第' });
  h.engine.listener.onResult(id, { isFinal: false, isLast: true, result: '第二句' });
  assert.deepEqual(h.previews, ['第一', '第一句', '第一句。', '第一句。第', '第一句。第二句']);
  assert.deepEqual(h.texts, []); assert.equal(h.engine.shutdowns, 0);
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '第二句。' });
  assert.equal(h.previews.at(-1), '第一句。第二句。');
  assert.deepEqual(h.texts, ['第一句。第二句。']); assert.equal(h.engine.shutdowns, 1);
});

test('audio-end event 3 only enters recognition; it neither completes nor discards final results', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onStart(id, '');
  h.engine.listener.onEvent(id, 3, 'audio ended');
  assert.equal(h.statuses.at(-1), 'recognizing');
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.shutdowns, 0);
  const done = h.service.finish();
  h.engine.listener.onResult(id, { isFinal: true, isLast: false, result: '第一句。' });
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.shutdowns, 0);
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '第二句。' });
  await done;
  assert.deepEqual(h.texts, ['第一句。第二句。']);
  assert.equal(h.engine.shutdowns, 1);
});

test('meter starts after recognition capture and cannot publish after finish, interruption, or cancellation', async () => {
  for (const ending of ['finish', 'audio-end', 'cancel', 'error', 'complete']) {
    const h = harness(); await h.start(); assert.equal(h.meter.starts, 0);
    const id = h.engine.params.sessionId;
    h.engine.listener.onStart(id, ''); assert.equal(h.meter.starts, 1);
    const callback = h.meter.callback; callback(0.2); assert.deepEqual(h.levels, [0.2]);
    if (ending === 'finish') {
      const done = h.service.finish(); h.engine.listener.onComplete(id, ''); await done;
    } else if (ending === 'audio-end') h.engine.listener.onEvent(id, 3, '');
    else if (ending === 'cancel') await h.service.cancel();
    else if (ending === 'error') h.engine.listener.onError(id, 1002200006, '');
    else h.engine.listener.onComplete(id, '');
    assert.ok(h.meter.stops > 0); callback(0.9); assert.deepEqual(h.levels, [0.2]);
    await h.service.cancel();
  }
});

test('cancel stops capture and suppresses all subsequent result callbacks', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  await h.service.cancel();
  h.engine.listener.onResult(id, { isFinal: true, isLast: true, result: '不应回填' });
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '不应预览' });
  h.engine.listener.onComplete(id, '');
  assert.equal(h.texts.length, 0);
  assert.equal(h.previews.length, 0);
  assert.equal(h.engine.cancelled, 1);
  assert.equal(h.engine.shutdowns, 1);
  assert.equal(h.statuses.at(-1), 'cancelled');
});

test('cancelling during the permission prompt never starts recognition after permission resolves', async () => {
  const permission = deferred();
  const h = harness({ permissionPromise: permission.promise });
  const pending = h.start();
  await h.service.cancel();
  permission.resolve({ authResults: [0] });
  await pending;
  assert.equal(h.creations(), 0);
});

test('cancelling during engine creation releases a late engine without starting capture', async () => {
  const creation = deferred();
  const h = harness({ enginePromise: creation.promise });
  const pending = h.start();
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(h.creations(), 1);
  await h.service.cancel();
  creation.resolve(h.engine);
  await pending;
  assert.equal(h.engine.started, 0);
  assert.equal(h.engine.shutdowns, 1);
});

test('a final-result timeout rejects finish and releases the recognizer', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onStart(id, '');
  const failed = assert.rejects(h.service.finish(), /等待超时/);
  const timer = [...h.timers.values()][0];
  assert.ok(timer.duration <= 10000, 'Finishing must have a bounded wait.');
  timer.callback();
  await failed;
  assert.equal(h.engine.cancelled, 1);
  assert.equal(h.engine.shutdowns, 1);
});

test('completion without any final text never inserts a placeholder or sample transcript', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onResult(id, { isFinal: false, isLast: false, result: '尚未确认的识别结果' });
  h.engine.listener.onComplete(id, '');
  assert.equal(h.texts.length, 0);
  assert.equal(h.statuses.at(-1), 'finished');
  assert.equal(h.engine.shutdowns, 1);
});

test('recognizer errors release resources and do not commit buffered sentence fragments', async () => {
  const h = harness();
  await h.start();
  const id = h.engine.params.sessionId;
  h.engine.listener.onResult(id, { isFinal: true, isLast: false, result: '未完成的输入' });
  h.engine.listener.onError(id, 1002200006, 'engine busy');
  assert.match(h.statuses.at(-1), /^error:/);
  assert.equal(h.texts.length, 0);
  assert.equal(h.engine.cancelled, 1);
  assert.equal(h.engine.shutdowns, 1);
});
