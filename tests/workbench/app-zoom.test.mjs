import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';

import { zoom, zoomHarness } from '../helpers/app-zoom-harness.mjs';
const KeyType = { Down: 0, Up: 1 };
const KeyCode = { KEYCODE_0: 2000, KEYCODE_MINUS: 2057, KEYCODE_EQUALS: 2058, KEYCODE_PLUS: 2066,
  KEYCODE_NUMPAD_0: 2103, KEYCODE_NUMPAD_SUBTRACT: 2115, KEYCODE_NUMPAD_ADD: 2116 };
const TouchType = { Down: 'down', Move: 'move', Up: 'up', Cancel: 'cancel' };
const pinch = loadEts('entry/src/main/ets/shared/model/PinchTracker.ets', {}, { TouchType });
const frame = loadEts('entry/src/main/ets/shared/model/FrameUpdate.ets', { '@kit.ArkUI': { FrameCallback: class {} } });
const compiled = compileArkUIController(readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/AppZoomSurface.ets', import.meta.url), 'utf8'), 'AppZoomSurface');
const points = (radius = 50, first = 1) => [{ id: first, x: 100 - radius, y: 100 }, { id: first + 1, x: 100 + radius, y: 100 }];

function harness(overrides = {}) {
  const frames = [], viewport = [], listeners = new Map();
  const rect = { width: 2584, height: 1640 };
  let page;
  const h = zoomHarness({ onStorage(key, value) {
    if (page && key === 'appZoomPercent') { page.zoomPercent = value; page.onZoomChanged(); }
  } });
  const runtime = h.runtime;
  const dependencies = {
    '@kit.InputKit': { KeyCode },
    '../../../core/settings/AppZoom': zoom,
    '../../../app/AppZoomRuntime': { AppZoomRuntime: runtime },
    '../../../shared/model/PinchTracker': pinch, '../../../shared/model/FrameUpdate': frame
  };
  const module = { exports: {} };
  runEts(compiled, { __nativeDependencies: overrides, exports: module.exports, TouchType, KeyType, require(name) {
    assert.ok(name in dependencies, name); return dependencies[name];
  } });
  page = new module.exports.AppZoomSurface();
  page.available = true;
  const flushFrames = () => { for (const callback of frames.splice(0)) { callback.onFrame(0); callback.onIdle(0); } };
  page.getUIContext = () => ({ postFrameCallback: callback => frames.push(callback), vp2px: value => value * h.density(),
    px2vp: value => value / h.density(),
    getUIObserver: () => ({ on: (event, fn) => listeners.set(event, fn), off: event => listeners.delete(event) }),
    getComponentUtils: () => ({ getRectangleById: id => { assert.equal(id, 'app-zoom-surface'); return { size: rect }; } })
  });
  page.onViewportChanged = (width, height) => viewport.push({ width, height });
  page.aboutToAppear(); flushFrames();
  return { ...h, page, runtime, frames, viewport, listeners, rect, saved: () => Number(h.saved() ?? 100),
    touch(type, touches, changedTouches = touches) {
      let consumed = false;
      const convert = p => ({ ...p, x: p.x * h.systemDensity() / h.density(), y: p.y * h.systemDensity() / h.density() });
      page.handleTouch({ type, touches: touches.map(convert), changedTouches: changedTouches.map(convert), stopPropagation() { consumed = true; } }); return consumed;
    },
    key(keyCode, modifiers = ['Ctrl'], type = KeyType.Down, metaKey = 0) {
      return page.handleKey({ keyCode, type, metaKey, getModifierKeyState: keys => keys.every(key => modifiers.includes(key)) });
    },
    down() { this.touch('down', points().slice(0, 1)); this.touch('down', points(), points().slice(1)); },
    flushFrames
  };
}

test('density-only changes fill the unchanged physical viewport at 80%, 100% and 140%', () => {
  const h = harness();
  const layout = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
  for (const percent of [80, 100, 140, 80]) {
    h.runtime.preview(percent);
    // Native root pixels do not change, so no onAreaChange is delivered.
    h.listeners.get('densityUpdate')(); h.flushFrames();
    const viewport = h.viewport.at(-1), density = h.density();
    assert.ok(Math.abs(viewport.width * density - 2584) < 1e-8);
    const docked = layout.canDockWorkbenchProjects(viewport.width);
    const content = layout.workbenchContentWidth(viewport.width, docked);
    const chat = layout.workbenchChatWidth(content, 0.52);
    const tool = content - chat - layout.WORKBENCH_DIVIDER_WIDTH;
    const rightEdge = (docked ? layout.WORKBENCH_PROJECT_WIDTH : 0) + chat + layout.WORKBENCH_DIVIDER_WIDTH + tool;
    assert.ok(Math.abs(rightEdge * density - 2584) < 1e-8);
    assert.ok(Math.abs(viewport.height * density - 1640) < 1e-8);
  }
});

test('viewport reads preserve native keyboard and fold bounds, coalesce events and detach cleanly', () => {
  const h = harness(); h.runtime.preview(80);
  h.rect.width = 1264; h.rect.height = 900;
  h.listeners.get('densityUpdate')(); h.page.scheduleViewportRead(); h.page.scheduleViewportRead();
  assert.equal(h.frames.length, 1); h.flushFrames();
  assert.equal(h.viewport.at(-1).width, 1264 / h.density());
  assert.equal(h.viewport.at(-1).height, 900 / h.density());
  const count = h.viewport.length;
  h.page.scheduleViewportRead(); h.page.aboutToDisappear(); h.flushFrames();
  assert.equal(h.listeners.size, 0); assert.equal(h.viewport.length, count);
});

test('an open image viewer blocks root pinch, keyboard zoom and direct shortcut callbacks until it closes', () => {
  const h = harness();
  h.page.imagePreviewActive = true; h.page.onEnabledChanged();
  h.down(); h.touch('move', points(90)); h.flushFrames();
  assert.equal(h.page.pinching, false); assert.equal(h.saved(), 100);
  assert.equal(h.key(KeyCode.KEYCODE_EQUALS), false);
  h.page.zoomFromKeyboard('in'); assert.equal(h.saved(), 100);
  assert.equal(h.writes.length, 0);
  h.touch('up', [], points(90)); h.page.imagePreviewActive = false;
  assert.equal(h.key(KeyCode.KEYCODE_EQUALS), true); assert.equal(h.saved(), 105);
});

test('App pinch coalesces previews per frame and persists only once on release', () => {
  const h = harness(); h.down();
  h.touch('move', points(60)); h.touch('move', points(70)); h.touch('move', points(75));
  assert.equal(h.frames.length, 1); assert.equal(h.writes.length, 0); assert.equal(h.page.pinching, true);
  h.flushFrames(); assert.equal(h.runtime.percent(), 140); assert.ok(Math.abs(h.density() - 2.75 * 1.4) < 1e-10);
  h.touch('move', points(25)); h.touch('up', [], points(25)); h.flushFrames();
  assert.equal(h.saved(), 80); assert.equal(h.writes.length, 1); assert.equal(h.page.pinching, false);
});

test('single touches and two-finger translations never resize the App', () => {
  const h = harness(); assert.equal(h.touch('down', points().slice(0, 1)), false);
  assert.equal(h.touch('move', points(100).slice(0, 1)), false); h.touch('up', [], points().slice(0, 1));
  h.down(); h.touch('move', points().map(p => ({ ...p, x: p.x + 200, y: p.y + 100 }))); h.touch('up', [], points());
  h.flushFrames(); assert.equal(h.writes.length, 0); assert.equal(h.densities.length, 1);
});

test('cancellation, modal opening, backgrounding and leaving retain the final App size', () => {
  for (const finish of [h => h.touch('cancel', points(75)),
    h => { h.page.scalingEnabled = false; h.page.onEnabledChanged(); },
    h => { h.page.foreground = false; h.page.onForegroundChanged(); }, h => h.page.aboutToDisappear()]) {
    const h = harness(); h.down(); h.touch('move', points(75)); finish(h); h.flushFrames();
    assert.equal(h.saved(), 140); assert.equal(h.writes.length, 1); assert.equal(h.page.pinching, false);
  }
});

test('a settings zoom change cancels stale gesture frames', () => {
  const h = harness(); h.down(); h.touch('move', points(75));
  h.runtime.save(110); h.flushFrames(); h.touch('move', points(100)); h.touch('up', [], points());
  assert.equal(h.saved(), 110); assert.equal(h.writes.length, 1);
});

test('window remeasurement never feeds back into the finger scale', () => {
  const h = harness(); h.down(); h.touch('move', points(60)); h.flushFrames();
  assert.equal(h.runtime.percent(), 120);
  for (let n = 0; n < 6; n++) { h.touch('move', points(60)); h.flushFrames(); }
  assert.equal(h.runtime.percent(), 120); assert.equal(h.densities.length, 2);
  h.touch('move', points(70)); h.flushFrames(); assert.equal(h.runtime.percent(), 140);
  h.touch('up', [], points(70)); assert.equal(h.saved(), 140);
});

test('failed App save retains the live preview and can retry without reverting the zoom', () => {
  const h = harness(); h.fail(true); h.down(); h.touch('move', points(75)); h.touch('up', [], points());
  assert.equal(h.runtime.percent(), 140); assert.equal(h.saved(), 100); assert.match(h.page.error, /保留/);
  h.fail(false); h.page.savePreview(); assert.equal(h.saved(), 140); assert.equal(h.page.error, '');
});

test('two terminal contacts cannot bubble into the App, and mixed App/terminal contacts resize neither', () => {
  const app = harness(), terminal = terminalPaneHarness();
  const routeTerminal = (type, p, changed = p) => { if (!terminal.touch(type, p, changed)) app.touch(type, p, changed); };
  routeTerminal('down', points().slice(0, 1)); routeTerminal('down', points(), points().slice(1));
  routeTerminal('move', points(75)); routeTerminal('up', [], points(75)); app.flushFrames();
  assert.equal(terminal.saved().fontSize, 21); assert.equal(app.saved(), 100); assert.equal(app.writes.length, 0);
  const mixed = points(); app.touch('down', mixed.slice(0, 1)); routeTerminal('down', mixed, mixed.slice(1));
  app.touch('move', points(75), points(75).slice(0, 1)); routeTerminal('move', points(75), points(75).slice(1));
  app.touch('up', [], mixed); routeTerminal('up', [], mixed);
  assert.equal(app.writes.length, 0); assert.equal(terminal.calls.saves.length, 1);
});

test('disabled or hidden App surfaces ignore touches, while ordinary workbench state is not replaced', () => {
  for (const disable of [h => { h.page.scalingEnabled = false; }, h => { h.page.foreground = false; }, h => { h.page.active = false; }]) {
    const h = harness(); disable(h); h.down(); h.touch('move', points(75)); h.touch('up', [], points()); h.flushFrames();
    assert.equal(h.writes.length, 0); assert.equal(h.densities.length, 1);
  }
  const index = readFileSync(new URL('../../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  assert.match(index, /AppZoomSurface\([\s\S]*?content: \(\) => \{ this\.mainSurface\(\); \}/, 'keep the live builder bound to Index rather than copying navigation state');
});


test('page zoom callbacks work without a text field or focus controller and respect surface lifecycle guards', () => {
  const h = harness();
  h.page.zoomFromKeyboard('in');
  assert.equal(h.saved(), 105);
  h.page.zoomFromKeyboard('out');
  assert.equal(h.saved(), 100);
  for (const field of ['active', 'scalingEnabled', 'foreground', 'available']) {
    h.page[field] = false;
    h.page.zoomFromKeyboard('in');
    assert.equal(h.saved(), 100);
    h.page[field] = true;
  }
  assert.equal(h.writes.length, 2);
});

test('keyboard zoom accepts unshifted equals, shifted plus and numpad keys, persists changes and ignores releases', () => {
  const h = harness();
  assert.equal(h.key(KeyCode.KEYCODE_EQUALS), true);
  assert.equal(h.saved(), 105);
  assert.equal(h.key(KeyCode.KEYCODE_EQUALS, ['Ctrl'], KeyType.Up), true);
  assert.equal(h.writes.length, 1);
  h.key(KeyCode.KEYCODE_EQUALS, ['Ctrl', 'Shift']);
  h.key(KeyCode.KEYCODE_PLUS, ['Ctrl', 'Shift']);
  h.key(KeyCode.KEYCODE_NUMPAD_ADD);
  assert.equal(h.saved(), 120);
  h.key(KeyCode.KEYCODE_MINUS);
  h.key(KeyCode.KEYCODE_NUMPAD_SUBTRACT);
  assert.equal(h.saved(), 110);
  h.key(KeyCode.KEYCODE_NUMPAD_0);
  assert.equal(h.saved(), 100);
  h.key(KeyCode.KEYCODE_MINUS);
  h.key(KeyCode.KEYCODE_0);
  assert.equal(h.saved(), 100);
});

test('keyboard zoom preserves typing, terminal control chords and unavailable surfaces, and stays within the supported scale', () => {
  const h = harness();
  for (const [code, modifiers, meta] of [
    [KeyCode.KEYCODE_EQUALS, [], 0], [KeyCode.KEYCODE_EQUALS, ['Shift'], 0],
    [KeyCode.KEYCODE_EQUALS, ['Ctrl', 'Alt'], 0], [KeyCode.KEYCODE_EQUALS, ['Ctrl'], 1],
    [KeyCode.KEYCODE_MINUS, ['Ctrl', 'Shift'], 0], [2019, ['Ctrl'], 0], [2028, ['Ctrl'], 0]
  ]) assert.equal(h.key(code, modifiers, KeyType.Down, meta), false);
  assert.equal(h.writes.length, 0);
  for (let i = 0; i < 20; i++) h.key(KeyCode.KEYCODE_EQUALS);
  assert.equal(h.saved(), 140); assert.equal(h.writes.length, 8);
  for (let i = 0; i < 20; i++) h.key(KeyCode.KEYCODE_MINUS);
  assert.equal(h.saved(), 80); assert.equal(h.writes.length, 20);
  for (const field of ['active', 'scalingEnabled', 'foreground', 'available']) {
    h.page[field] = false;
    assert.equal(h.key(KeyCode.KEYCODE_0), false);
    assert.equal(h.saved(), 80);
    h.page[field] = true;
  }
});

test('keyboard zoom completes an in-flight pinch without replaying it and retains retryable save errors', () => {
  const h = harness(); h.down(); h.touch('move', points(60));
  h.key(KeyCode.KEYCODE_EQUALS);
  assert.equal(h.saved(), 125); assert.equal(h.page.pinching, false);
  h.flushFrames(); assert.equal(h.runtime.percent(), 125);
  h.fail(true); h.key(KeyCode.KEYCODE_MINUS);
  assert.equal(h.runtime.percent(), 120); assert.equal(h.saved(), 125); assert.equal(h.page.pending, true);
  assert.match(h.page.error, /保留/);
  h.fail(false); h.page.savePreview(); assert.equal(h.saved(), 120);
  h.failNative(true); h.key(KeyCode.KEYCODE_EQUALS);
  assert.equal(h.runtime.percent(), 120); assert.equal(h.saved(), 120); assert.ok(h.page.error);
});

test('Ctrl zoom targets only the focused terminal, survives a stale blur and falls back to app zoom', () => {
  const keyboard = loadEts('entry/src/main/ets/shared/model/AppKeyboard.ets', { '@kit.InputKit': { KeyCode } });
  const views = loadEts('entry/src/main/ets/features/terminal/service/TerminalViewStateStore.ets');
  const native = { '../../../shared/model/AppKeyboard': keyboard, '../service/TerminalViewStateStore': views };
  const app = harness(native);
  const a = terminalPaneHarness('2in1', native);
  const b = terminalPaneHarness('2in1', native);
  a.pane.sessionId = 'a';
  b.pane.sessionId = 'b';
  a.pane.claimTerminalFocus();
  app.key(KeyCode.KEYCODE_EQUALS);
  app.key(KeyCode.KEYCODE_EQUALS, ['Ctrl'], KeyType.Up);
  assert.equal(a.previews().at(-1).fontSize, 15);
  assert.equal(b.previews().length, 0);
  b.pane.claimTerminalFocus();
  keyboard.AppKeyboardFocus.release(a.pane.keyboardOwner);
  app.page.zoomFromKeyboard('out');
  assert.equal(b.previews().at(-1).fontSize, 13);
  assert.equal(a.previews().at(-1).fontSize, 15);
  app.key(KeyCode.KEYCODE_NUMPAD_0);
  assert.equal(b.previews().at(-1).fontSize, 14);
  a.pane.syncAppearance();
  assert.equal(a.previews().at(-1).fontSize, 15);
  assert.equal(app.key(KeyCode.KEYCODE_MINUS, ['Ctrl', 'Shift']), false);
  assert.deepEqual([app.writes.length, a.calls.saves.length, b.calls.saves.length], [0, 0, 0]);
  keyboard.AppKeyboardFocus.release(b.pane.keyboardOwner);
  app.key(KeyCode.KEYCODE_NUMPAD_ADD);
  assert.equal(app.saved(), 105);
});
