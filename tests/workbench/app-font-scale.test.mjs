import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
import { terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';

const appearance = loadEts('entry/src/main/ets/core/settings/AppAppearance.ets');
const TouchType = { Down: 'down', Move: 'move', Up: 'up', Cancel: 'cancel' };
const pinch = loadEts('entry/src/main/ets/shared/model/PinchTracker.ets', {}, { TouchType });
const frame = loadEts('entry/src/main/ets/shared/model/FrameUpdate.ets', { '@kit.ArkUI': { FrameCallback: class {} } });
const compiled = compileArkUIController(readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/AppFontScaleSurface.ets', import.meta.url), 'utf8'), 'AppFontScaleSurface');
const plain = value => JSON.parse(JSON.stringify(value));
const points = (radius = 50, first = 1) => [{ id: first, x: 100 - radius, y: 100 }, { id: first + 1, x: 100 + radius, y: 100 }];

function harness() {
  const frames = [], writes = [], fontScales = [], storage = new Map();
  let page, saved = appearance.defaultAppAppearance(), fail = false;
  const { AppAppearanceRuntime: runtime } = loadEts('entry/src/main/ets/app/AppAppearanceRuntime.ets', {
    '@kit.AbilityKit': { ConfigurationConstant: { ColorMode: { COLOR_MODE_NOT_SET: -1, COLOR_MODE_LIGHT: 1, COLOR_MODE_DARK: 0 } } },
    '../core/settings/AppAppearance': appearance,
    '../core/settings/AppAppearanceStore': { AppAppearanceStore: class {
      load() { return saved; }
      save(value) { if (fail) throw Error('disk full'); saved = plain(value); writes.push(saved); }
    } }
  }, { AppStorage: {
    get: key => storage.get(key), setOrCreate(key, value) {
      storage.set(key, value);
      if (page && key === 'appAppearance') { page.appearance = plain(value); page.onAppearanceChanged(); }
    }
  } });
  runtime.configure({ getApplicationContext: () => ({ setColorMode() {}, setFontSizeScale: value => fontScales.push(value) }) });
  const dependencies = {
    '../../../core/settings/AppAppearance': appearance,
    '../../../app/AppAppearanceRuntime': { AppAppearanceRuntime: runtime },
    '../../../shared/model/PinchTracker': pinch, '../../../shared/model/FrameUpdate': frame
  };
  const module = { exports: {} };
  runInNewContext(compiled, { exports: module.exports, TouchType, require(name) {
    assert.ok(name in dependencies, name); return dependencies[name];
  } });
  page = new module.exports.AppFontScaleSurface();
  page.getUIContext = () => ({ postFrameCallback: callback => frames.push(callback) }); page.aboutToAppear();
  return { page, runtime, writes, fontScales, frames, fail: value => { fail = value; }, saved: () => plain(saved),
    touch(type, touches, changedTouches = touches) {
      let consumed = false;
      page.handleTouch({ type, touches, changedTouches, stopPropagation() { consumed = true; } }); return consumed;
    },
    down() { this.touch('down', points().slice(0, 1)); this.touch('down', points(), points().slice(1)); },
    flushFrames() { for (const callback of frames.splice(0)) callback.onFrame(0); }
  };
}

test('App size scales use the existing 12–20 range independently of terminal size', () => {
  assert.deepEqual([0.1, 0.75, 1, 1.2, 1.5, 100].map(scale => appearance.scaledAppFontSize(14, scale)), [12, 12, 14, 17, 20, 20]);
  for (const scale of [0, -1, NaN, Infinity]) assert.equal(appearance.scaledAppFontSize(14, scale), 14);
});

test('App pinch coalesces previews per frame and persists only once on release', () => {
  const h = harness(); h.down();
  h.touch('move', points(60)); h.touch('move', points(70)); h.touch('move', points(75));
  assert.equal(h.frames.length, 1); assert.equal(h.writes.length, 0); assert.equal(h.page.pinching, true);
  h.flushFrames(); assert.equal(h.runtime.preferences().fontSize, 20); assert.equal(h.fontScales.at(-1), 20 / 14);
  h.touch('move', points(25)); h.touch('up', [], points(25)); h.flushFrames();
  assert.equal(h.saved().fontSize, 12); assert.equal(h.writes.length, 1); assert.equal(h.page.pinching, false);
});

test('single touches and two-finger translations never resize the App', () => {
  const h = harness(); assert.equal(h.touch('down', points().slice(0, 1)), false);
  assert.equal(h.touch('move', points(100).slice(0, 1)), false); h.touch('up', [], points().slice(0, 1));
  h.down(); h.touch('move', points().map(p => ({ ...p, x: p.x + 200, y: p.y + 100 }))); h.touch('up', [], points());
  h.flushFrames(); assert.equal(h.writes.length, 0); assert.equal(h.fontScales.length, 1);
});

test('cancellation, modal opening, backgrounding and leaving retain the final App size', () => {
  for (const finish of [h => h.touch('cancel', points(75)),
    h => { h.page.scalingEnabled = false; h.page.onEnabledChanged(); },
    h => { h.page.foreground = false; h.page.onForegroundChanged(); }, h => h.page.aboutToDisappear()]) {
    const h = harness(); h.down(); h.touch('move', points(75)); finish(h); h.flushFrames();
    assert.equal(h.saved().fontSize, 20); assert.equal(h.writes.length, 1); assert.equal(h.page.pinching, false);
  }
});

test('saved theme/accent survive font pinch, and a settings font change wins over stale frames', () => {
  const h = harness(); h.runtime.save({ theme: 'dark', accent: 'green', fontSize: 14 }); h.down(); h.touch('move', points(75));
  h.touch('up', [], points()); assert.deepEqual(h.saved(), { theme: 'dark', accent: 'green', fontSize: 20 });
  h.down(); h.touch('move', points(25)); h.runtime.save({ theme: 'light', accent: 'violet', fontSize: 16 });
  h.flushFrames(); h.touch('move', points(100)); h.touch('up', [], points());
  assert.deepEqual(h.saved(), { theme: 'light', accent: 'violet', fontSize: 16 }); assert.equal(h.writes.length, 3);
});

test('failed App save retains the live preview and can retry without reverting the font', () => {
  const h = harness(); h.fail(true); h.down(); h.touch('move', points(75)); h.touch('up', [], points());
  assert.equal(h.runtime.preferences().fontSize, 20); assert.equal(h.saved().fontSize, 14); assert.match(h.page.error, /保留/);
  h.fail(false); h.page.savePreview(); assert.equal(h.saved().fontSize, 20); assert.equal(h.page.error, '');
});

test('two terminal contacts cannot bubble into the App, and mixed App/terminal contacts resize neither', () => {
  const app = harness(), terminal = terminalPaneHarness();
  const routeTerminal = (type, p, changed = p) => { if (!terminal.touch(type, p, changed)) app.touch(type, p, changed); };
  routeTerminal('down', points().slice(0, 1)); routeTerminal('down', points(), points().slice(1));
  routeTerminal('move', points(75)); routeTerminal('up', [], points(75)); app.flushFrames();
  assert.equal(terminal.saved().fontSize, 21); assert.equal(app.saved().fontSize, 14); assert.equal(app.writes.length, 0);
  const mixed = points(); app.touch('down', mixed.slice(0, 1)); routeTerminal('down', mixed, mixed.slice(1));
  app.touch('move', points(75), points(75).slice(0, 1)); routeTerminal('move', points(75), points(75).slice(1));
  app.touch('up', [], mixed); routeTerminal('up', [], mixed);
  assert.equal(app.writes.length, 0); assert.equal(terminal.calls.saves.length, 1);
});

test('disabled or hidden App surfaces ignore touches, while ordinary workbench state is not replaced', () => {
  for (const disable of [h => { h.page.scalingEnabled = false; }, h => { h.page.foreground = false; }, h => { h.page.active = false; }]) {
    const h = harness(); disable(h); h.down(); h.touch('move', points(75)); h.touch('up', [], points()); h.flushFrames();
    assert.equal(h.writes.length, 0); assert.equal(h.fontScales.length, 1);
  }
  const index = readFileSync(new URL('../../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
  assert.match(index, /AppFontScaleSurface\([\s\S]*?content: \(\) => \{ this\.mainSurface\(\); \}/, 'keep the live builder bound to Index rather than copying navigation state');
});
