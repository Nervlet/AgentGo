import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';

import { zoom, zoomHarness } from '../helpers/app-zoom-harness.mjs';
const TouchType = { Down: 'down', Move: 'move', Up: 'up', Cancel: 'cancel' };
const pinch = loadEts('entry/src/main/ets/shared/model/PinchTracker.ets', {}, { TouchType });
const frame = loadEts('entry/src/main/ets/shared/model/FrameUpdate.ets', { '@kit.ArkUI': { FrameCallback: class {} } });
const compiled = compileArkUIController(readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/AppZoomSurface.ets', import.meta.url), 'utf8'), 'AppZoomSurface');
const points = (radius = 50, first = 1) => [{ id: first, x: 100 - radius, y: 100 }, { id: first + 1, x: 100 + radius, y: 100 }];

function harness() {
  const frames = [], viewport = [], listeners = new Map();
  const rect = { width: 2584, height: 1640 };
  let page;
  const h = zoomHarness({ onStorage(key, value) {
    if (page && key === 'appZoomPercent') { page.zoomPercent = value; page.onZoomChanged(); }
  } });
  const runtime = h.runtime;
  const dependencies = {
    '../../../core/settings/AppZoom': zoom,
    '../../../app/AppZoomRuntime': { AppZoomRuntime: runtime },
    '../../../shared/model/PinchTracker': pinch, '../../../shared/model/FrameUpdate': frame
  };
  const module = { exports: {} };
  runEts(compiled, { exports: module.exports, TouchType, require(name) {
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
