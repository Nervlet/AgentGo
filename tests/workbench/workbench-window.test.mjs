import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

const flush = async () => { for (let i = 0; i < 12; i++) await Promise.resolve(); };
const deferred = () => { let resolve; const promise = new Promise(r => { resolve = r; }); return { promise, resolve }; };
function fixture(options = {}) {
  const storage = new Map();
  const calls = [];
  const warnings = [];
  let avoidListener;
  let density = 2;
  const area = { topRect: { top: 0, height: 0 }, rightRect: { width: 0 }, bottomRect: { height: 0 }, leftRect: { width: 0 } };
  const navigationArea = { bottomRect: { height: 0 } };
  const keyboardArea = { bottomRect: { height: 0 } };
  const fakeWindow = {
    layout: options.initialLayout ?? false,
    bars: ['status', 'navigation'],
    getWindowProperties() { return { isLayoutFullScreen: this.layout }; },
    getWindowAvoidArea(type) { return type === 4 ? navigationArea : type === 3 ? keyboardArea : area; },
    getUIContext() { return { px2vp: value => value / density }; },
    on(name, callback) { assert.equal(name, 'avoidAreaChange'); avoidListener = callback; },
    off(name, callback) { assert.equal(name, 'avoidAreaChange'); assert.equal(callback, avoidListener); avoidListener = undefined; },
    async setWindowLayoutFullScreen(value) {
      calls.push(['layout', value]);
      await options.layout?.(value);
      this.layout = value;
    },
    async setWindowSystemBarEnable(value) {
      calls.push(['bars', [...value]]);
      await options.bars?.(value);
      this.bars = [...value];
    }
  };
  const { WorkbenchWindowController: controller } = loadEts('entry/src/main/ets/app/WorkbenchWindowController.ets', {
    '@kit.ArkUI': { window: { AvoidAreaType: { TYPE_CUTOUT: 1, TYPE_KEYBOARD: 3, TYPE_NAVIGATION_INDICATOR: 4 } } },
    '@kit.PerformanceAnalysisKit': { hilog: { warn: (...args) => warnings.push(args) } }
  }, { AppStorage: { setOrCreate: (key, value) => storage.set(key, value) } });
  return { controller, fakeWindow, calls, storage, warnings,
    density: value => { density = value; },
    navigation: height => { navigationArea.bottomRect.height = height; avoidListener?.({ type: 4, area: navigationArea }); },
    keyboard: height => { keyboardArea.bottomRect.height = height; avoidListener?.({ type: 3, area: keyboardArea }); },
    cutout: value => { Object.assign(area, value); avoidListener?.({ type: 1, area }); },
    get subscribed() { return Boolean(avoidListener); } };
}

test('zoom remeasurement keeps physical safe areas without changing fullscreen or system bars', async () => {
  const f = fixture(); f.controller.attach(f.fakeWindow); await flush();
  f.navigation(40); f.cutout({ topRect: { top: 0, height: 60 } });
  assert.equal(f.storage.get('workbenchNavigationBottom'), 20);
  const count = f.calls.length;
  f.density(2.5); f.controller.refreshSafeAreas();
  assert.equal(f.storage.get('workbenchNavigationBottom'), 16);
  assert.equal(f.storage.get('workbenchCutoutTop'), 24);
  assert.equal(f.calls.length, count);
});

test('explicit focus fills the window and hides both system bars; exit restores the normal layout', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  await flush();
  f.calls.length = 0;
  f.controller.setFullscreen(true);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, []);
  f.controller.setFullscreen(false);
  await flush();
  assert.deepEqual(f.calls, [['layout', true], ['bars', []], ['layout', false], ['bars', ['status', 'navigation']]]);
  assert.equal(f.fakeWindow.layout, false);
});

test('exiting while the OS is resizing cancels the obsolete hide-bars operation', async () => {
  const gate = deferred();
  const f = fixture({ layout: value => value ? gate.promise : undefined });
  f.controller.attach(f.fakeWindow);
  await flush();
  f.calls.length = 0;
  f.controller.setFullscreen(true);
  f.controller.setFullscreen(false);
  gate.resolve();
  await flush();
  assert.deepEqual(f.calls, [['layout', true], ['layout', false], ['bars', ['status', 'navigation']]]);
  assert.equal(f.fakeWindow.layout, false);
});

test('rapid repeated toggles serialize native calls and finish at the latest choice', async () => {
  const gate = deferred();
  let block = false;
  const f = fixture({ bars: value => block && value.length === 0 ? gate.promise : undefined });
  f.controller.attach(f.fakeWindow);
  await flush();
  block = true;
  f.controller.setFullscreen(true);
  await flush();
  f.controller.setFullscreen(false);
  f.controller.setFullscreen(true);
  f.controller.setFullscreen(false);
  gate.resolve();
  await flush();
  assert.equal(f.fakeWindow.layout, false);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  assert.deepEqual(f.calls.at(-1), ['bars', ['status', 'navigation']]);
});

test('backgrounding restores system chrome and foregrounding reapplies the explicit focus choice', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  f.controller.setFullscreen(true);
  await flush();
  f.controller.foreground(false);
  await flush();
  assert.equal(f.fakeWindow.layout, false);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  f.controller.foreground(true);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, []);
});

test('destroying a window during a pending hide restores chrome and detaches its safe-area listener', async () => {
  const gate = deferred();
  const f = fixture({ bars: value => value.length === 0 ? gate.promise : undefined });
  f.controller.attach(f.fakeWindow);
  await flush();
  f.controller.setFullscreen(true);
  await flush();
  f.controller.detach();
  assert.equal(f.subscribed, false);
  gate.resolve();
  await flush();
  assert.equal(f.fakeWindow.layout, false);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  assert.equal(f.storage.get('workbenchCutoutTop'), 0);
  assert.equal(f.storage.get('workbenchCutoutRight'), 0);
  assert.equal(f.storage.get('workbenchCutoutBottom'), 0); assert.equal(f.storage.get('workbenchCutoutLeft'), 0);
});

test('a failed layout request still restores bars and does not start an automatic retry loop', async () => {
  let fail = false;
  const f = fixture({ layout: () => { if (fail) throw new Error('window temporarily unavailable'); } });
  f.controller.attach(f.fakeWindow);
  f.controller.setFullscreen(true);
  await flush();
  fail = true;
  f.controller.setFullscreen(false);
  await flush();
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
  assert.equal(f.warnings.length, 1);
  const count = f.calls.length;
  await flush();
  assert.equal(f.calls.length, count);
  fail = false;
  f.controller.foreground(true);
  await flush();
  assert.equal(f.fakeWindow.layout, false);
});

test('a pre-existing immersive layout is retained when leaving focus mode', async () => {
  const f = fixture({ initialLayout: true });
  f.controller.attach(f.fakeWindow);
  f.controller.setFullscreen(true);
  await flush();
  f.controller.setFullscreen(false);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, ['status', 'navigation']);
});

test('cutout changes update content and control insets in vp and reset after detaching', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  await flush();
  f.cutout({ topRect: { top: 4, height: 48 }, rightRect: { width: 16 }, bottomRect: { height: 20 }, leftRect: { width: 24 } });
  assert.equal(f.storage.get('workbenchCutoutBottom'), 10); assert.equal(f.storage.get('workbenchCutoutLeft'), 12);
  assert.equal(f.storage.get('workbenchCutoutTop'), 26);
  assert.equal(f.storage.get('workbenchCutoutRight'), 8);
  f.cutout({ topRect: { top: 0, height: 0 }, rightRect: { width: 0 } });
  assert.equal(f.storage.get('workbenchCutoutTop'), 0);
  f.controller.detach();
  f.cutout({ topRect: { top: 0, height: 90 } });
  assert.equal(f.storage.get('workbenchCutoutTop'), 0);
});

test('a focus request made before the native window exists is applied after attachment', async () => {
  const f = fixture();
  f.controller.setFullscreen(true);
  f.controller.attach(f.fakeWindow);
  await flush();
  assert.equal(f.fakeWindow.layout, true);
  assert.deepEqual(f.fakeWindow.bars, []);
});


test('gesture and keyboard insets follow window changes without toggling chrome, and reset on detach', async () => {
  const f = fixture();
  f.controller.attach(f.fakeWindow);
  await flush();
  const callsBefore = f.calls.length;
  f.navigation(56);
  assert.equal(f.storage.get('workbenchNavigationBottom'), 28);
  f.keyboard(700);
  assert.equal(f.storage.get('workbenchKeyboardVisible'), true);
  f.keyboard(0);
  assert.equal(f.storage.get('workbenchKeyboardVisible'), false);
  f.navigation(32);
  assert.equal(f.storage.get('workbenchNavigationBottom'), 16);
  assert.equal(f.calls.length, callsBefore);
  f.controller.detach();
  f.navigation(56);
  f.keyboard(700);
  assert.equal(f.storage.get('workbenchNavigationBottom'), 0);
  assert.equal(f.storage.get('workbenchKeyboardVisible'), false);
});
