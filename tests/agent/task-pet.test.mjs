import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const plain = value => JSON.parse(JSON.stringify(value));

function runtime(api = 26, capability = true, granted = false, configured = true) {
  let permissions = 0; const storage = new Map(), visibility = [];
  const { TaskPetRuntime, supportsTaskPet } = loadEts('entry/src/main/ets/app/TaskPetRuntime.ets', {
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: api } },
    '@kit.AbilityKit': { abilityAccessCtrl: { GrantStatus: { PERMISSION_GRANTED: 0 }, createAtManager: () => ({
      requestPermissionsFromUser: async () => { permissions++; return { authResults: [granted ? 0 : -1] }; }
    }) } }, './TaskSurfaceRuntime': { TaskSurfaceRuntime: { petVisibility: value => visibility.push(value) } }
  }, { canIUse: () => capability, AppStorage: { setOrCreate: (key, value) => storage.set(key, value) } });
  TaskPetRuntime.configure({ currentHapModuleInfo: { metadata: [{ name: 'agentgo.taskPet.enabled', value: configured ? 'true' : 'false' }] } });
  return { TaskPetRuntime, supportsTaskPet, storage, visibility, permissions: () => permissions };
}

test('API 12 through 25 and missing capabilities cannot request permission or evaluate the API 26 module', async () => {
  for (const [api, capability] of [[12, true], [23, true], [25, true], [26, false]]) {
    const h = runtime(api, capability); await h.TaskPetRuntime.show();
    assert.equal(h.permissions(), 0); assert.equal(h.TaskPetRuntime.snapshot().supported, false);
    assert.equal(h.TaskPetRuntime.snapshot().active, false); assert.match(h.TaskPetRuntime.snapshot().error, /桌面卡片/);
  }
});

test('an ordinary installation without the restricted permission keeps cards available and never requests pet authorization', async () => {
  const h = runtime(26, true, true, false); await h.TaskPetRuntime.show();
  assert.equal(h.permissions(), 0); assert.equal(h.TaskPetRuntime.snapshot().configured, false);
  assert.match(h.TaskPetRuntime.snapshot().error, /当前版本暂未开放/); assert.equal(h.TaskPetRuntime.snapshot().active, false);
});

test('pet permission is requested only on explicit opening and denial remains retryable without evaluating the native adapter', async () => {
  const h = runtime(); assert.equal(h.permissions(), 0);
  h.TaskPetRuntime.foreground(false); await h.TaskPetRuntime.show(); assert.equal(h.permissions(), 0);
  h.TaskPetRuntime.foreground(true); await h.TaskPetRuntime.show();
  assert.equal(h.permissions(), 1); assert.equal(h.TaskPetRuntime.snapshot().busy, false);
  assert.match(h.TaskPetRuntime.snapshot().error, /未获.*授权/); assert.equal(h.TaskPetRuntime.snapshot().active, false);
  await h.TaskPetRuntime.show(); assert.equal(h.permissions(), 2); h.TaskPetRuntime.dispose();
});

function adapter() {
  let state, limitsCallback, rectCallback, creates = 0, id = 0, startRequests = 0, stopRequests = 0;
  const timers = new Map(), sizes = [], states = [], storage = new Map();
  const limits = { minSize: { width: 180, height: 150 }, maxSize: { width: 500, height: 400 }, ratioLimits: [] };
  const controller = { onStateChange: fn => { state = fn; }, onLimitsChange: fn => { limitsCallback = fn; }, onRectChange: fn => { rectCallback = fn; },
    offStateChange() {}, offLimitsChange() {}, offRectChange() {}, getWindowProperties: () => ({ avoidArea: { topRect: { height: 30 } } }),
    setUIContext: async path => assert.equal(path, 'pages/TaskPet'), setWindowSize: async size => sizes.push(plain(size)),
    start: async () => { startRequests++; }, stop: async () => { stopRequests++; }, restoreMainWindow: async value => { controller.restored = value; } };
  const statesEnum = { STARTED: 1, STOPPED: 2, ERROR: 3, HIDDEN: 4 };
  const { TaskPetWindow26 } = loadEts('entry/src/main/ets/features/task-status/service/TaskPetWindow26.ets', {
    '@ohos.window.floatView': { default: { isFloatViewEnabled: () => true, create: async () => { creates++; return controller; },
      FloatViewTemplateType: { ROUNDED_RECTANGLE: 1 }, FloatViewState: statesEnum, getFloatViewLimits: () => limits } }
  }, { AppStorage: { setOrCreate: (key, value) => storage.set(key, value) }, vp2px: value => value, px2vp: value => value,
    setTimeout: (fn, delay) => { timers.set(++id, { fn, delay }); return id; }, clearTimeout: key => timers.delete(key) });
  return { window: new TaskPetWindow26(), controller, timers, sizes, states, storage,
    callback: (active, visible) => states.push([active, visible]), state: name => state({ state: statesEnum[name] }),
    limits: value => limitsCallback(value), rect: () => rectCallback(), creates: () => creates, startRequests: () => startRequests, stopRequests: () => stopRequests };
}
const settle = async () => { for (let index = 0; index < 8; index++) await Promise.resolve(); };

test('opening and closing are confirmed by native events rather than resolved request promises', async () => {
  const h = adapter(); let started = false, stopped = false;
  const opening = h.window.start({}, h.callback).then(() => { started = true; }); await settle();
  assert.equal(h.startRequests(), 1); assert.equal(started, false); assert.deepEqual(h.states, []);
  h.state('STARTED'); await opening; assert.equal(started, true); assert.deepEqual(h.states.at(-1), [true, true]);
  h.state('HIDDEN'); assert.deepEqual(h.states.at(-1), [true, false]);
  await h.window.restore('task-a'); assert.deepEqual(plain(h.controller.restored), { taskSurfaceTaskId: 'task-a' });
  const closing = h.window.stop().then(() => { stopped = true; }); await settle();
  assert.equal(h.stopRequests(), 1); assert.equal(stopped, false);
  h.state('STOPPED'); await closing; assert.deepEqual(h.states.at(-1), [false, false]); assert.equal(h.timers.size, 0);
  h.window.dispose(); await assert.rejects(h.window.restore('task-a'), /已关闭/);
});

test('folding resizes the existing window within native limits and preserves the active pet', async () => {
  const h = adapter(), opening = h.window.start({}, h.callback); await settle(); h.state('STARTED'); await opening;
  h.limits({ minSize: { width: 160, height: 140 }, maxSize: { width: 220, height: 200 }, ratioLimits: [{ minRatio: 1.1, maxRatio: 1.2 }] }); await settle();
  assert.deepEqual(h.sizes.at(-1), { width: 220, height: 200 }); assert.equal(h.creates(), 1); assert.equal(h.startRequests(), 1);
  assert.deepEqual(h.states.at(-1), [true, true]); h.rect(); assert.equal(h.storage.get('taskPetTopInset'), 30); h.window.dispose();
});

test('native startup failure and missing STARTED events reject safely without claiming an active window', async () => {
  for (const failure of ['request', 'timeout', 'event']) {
    const h = adapter(); if (failure === 'request') h.controller.start = async () => { throw Error('native denied'); };
    const opening = h.window.start({}, h.callback), rejected = assert.rejects(opening, failure === 'request' ? /native denied/ : failure === 'timeout' ? /超时/ : /未能启动/);
    await settle(); if (failure === 'timeout') { const [id, timer] = [...h.timers][0]; h.timers.delete(id); timer.fn(); } if (failure === 'event') h.state('ERROR');
    await rejected; assert.equal(h.states.some(([active]) => active), false); assert.equal(h.timers.size, 0); h.window.dispose();
  }
});
