import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
import * as fontsModule from '../../packages/web-terminal/src/terminal-fonts.js';
const { createTerminalFontLoader, createTerminalAppearanceController, normalizeTerminalAppearance, readTerminalAppearance } = fontsModule;
const tick = () => new Promise(resolve => setImmediate(resolve));
function controlledFonts() {
  const faces = [], registered = [];
  class Face {
    constructor(family, source, descriptors) {
      Object.assign(this, { family, source, ...descriptors });
      this.promise = new Promise((resolve, reject) => { this.resolve = () => resolve(this); this.reject = reject; });
      faces.push(this);
    }
    load() { return this.promise; }
  }
  return { faces, registered, FontFace: Face, fonts: { add: face => registered.push(face) } };
}

test('native appearance is bounded, defaults safely, and partial updates retain the chosen family', () => {
  assert.deepEqual(readTerminalAppearance({ getTerminalAppearance: () => '{"fontId":"hack","fontSize":18}' }), { fontId: 'hack', fontSize: 18 });
  for (const value of ['not-json', 'null', '[]', '{"fontId":"https://external.test/font.ttf","fontSize":"18"}']) {
    assert.deepEqual(readTerminalAppearance({ getTerminalAppearance: () => value }), { fontId: 'jetbrains-mono', fontSize: 14 });
  }
  assert.deepEqual(readTerminalAppearance({ getTerminalAppearance() { throw Error('bridge unavailable'); } }), { fontId: 'jetbrains-mono', fontSize: 14 });
  assert.deepEqual(normalizeTerminalAppearance({ fontSize: 100 }, { fontId: 'fira-code', fontSize: 16 }), { fontId: 'fira-code', fontSize: 22 });
  assert.equal(normalizeTerminalAppearance({ fontSize: 1 }).fontSize, 12);
});

test('selected font waits for both actual weights, uses local paths, and caches completed loads', async () => {
  const font = controlledFonts(), load = createTerminalFontLoader(font);
  let resolved = false;
  const loaded = load('fira-code').then(state => { resolved = true; return state; });
  await tick();
  assert.deepEqual(font.faces.map(face => [face.weight, face.source]), [
    ['400', 'url("./fonts/FiraCodeNerdFontMono-Regular.ttf")'],
    ['700', 'url("./fonts/FiraCodeNerdFontMono-Bold.ttf")']
  ]);
  font.faces[0].resolve(); await tick();
  assert.equal(resolved, false); assert.equal(font.registered.length, 0);
  font.faces[1].resolve();
  assert.equal((await loaded).effectiveFontId, 'fira-code');
  assert.equal(font.registered.length, 2);
  await load('fira-code'); assert.equal(font.faces.length, 2);
  assert.equal((await load('system-mono')).status, 'ready'); assert.equal(font.faces.length, 2);
});

test('failed or stalled font loading has a bounded usable fallback and can retry', async () => {
  const font = controlledFonts(), load = createTerminalFontLoader({ ...font, timeoutMs: 20 });
  const failed = load('hack'); await tick(); font.faces[0].resolve(); font.faces[1].reject(Error('font missing'));
  assert.equal((await failed).reason, 'load-failed'); assert.equal(font.registered.length, 0);
  const timed = await load('hack');
  assert.equal(timed.status, 'fallback'); assert.equal(timed.effectiveFontId, 'system-mono'); assert.equal(timed.reason, 'timeout');
  assert.equal(font.faces.length, 4);
  font.faces[2].resolve(); font.faces[3].resolve(); await tick();
  assert.equal(font.registered.length, 0, 'a timed-out face must not silently change metrics later');
  assert.equal((await createTerminalFontLoader()('jetbrains-mono')).reason, 'unsupported');
});

test('rapid appearance changes apply only the latest request and retain size across font selection', async () => {
  const pending = new Map(), applied = [], reports = [];
  const controller = createTerminalAppearanceController({ initialAppearance: { fontId: 'hack', fontSize: 16 },
    loadFont: id => new Promise(resolve => pending.set(id, resolve)), apply: value => applied.push(value), onStatus: state => reports.push(state) });
  const older = controller.setAppearance({ fontId: 'fira-code' });
  const latest = controller.setAppearance({ fontId: 'jetbrains-mono', fontSize: 18 });
  pending.get('jetbrains-mono')({ effectiveFontId: 'jetbrains-mono', fontFamily: 'loaded latest', status: 'ready' });
  assert.equal((await latest).applied, true);
  pending.get('fira-code')({ effectiveFontId: 'fira-code', fontFamily: 'loaded old', status: 'ready' });
  assert.equal((await older).applied, false);
  assert.deepEqual(applied, [{ fontFamily: 'loaded latest', fontSize: 18, fontWeight: '400', fontWeightBold: '700' }]);
  assert.equal(reports.length, 1);
});

function webTerminal(initialAppearance = { fontId: 'fira-code', fontSize: 16 }, supportFonts = true) {
  const font = controlledFonts(), frames = [], parsed = [], ready = [], rendered = [], resizes = [], statuses = [], writes = [];
  let fitAction = () => {}, openCount = 0, resetCount = 0;
  class MockTerminal {
    constructor(options) { this.options = options; this.cols = 80; this.rows = 24; this.unicode = {}; this.lines = new Map();
      this.buffer = { active: { baseY: 100, viewportY: 100, getLine: index => ({ translateToString: () => this.lines.get(index) ?? 'line-' + index }) } }; }
    loadAddon(addon) { addon.activate?.(this); } open() { openCount++; }
    onData(callback) { this.input = callback; } onScroll(callback) { this.scrolled = callback; }
    scrollToLine(line) { this.buffer.active.viewportY = line; this.scrolled?.(); } scrollToBottom() { this.scrollToLine(this.buffer.active.baseY); }
    write(value, callback) { if (value) writes.push(value); if (callback) parsed.push(callback); }
    reset() { resetCount++; } blur() {} focus() {}
  }
  const context = { ...fontsModule, Terminal: MockTerminal,
    FitAddon: class { activate(terminal) { this.terminal = terminal; } fit() { fitAction(this.terminal); } },
    Unicode11Addon: class {}, WebLinksAddon: class {}, ResizeObserver: class { observe() {} }, Uint8Array, atob, JSON,
    requestAnimationFrame: callback => frames.push(callback),
    document: { fonts: supportFonts ? font.fonts : undefined, documentElement: { dataset: {} }, getElementById: () => ({}) },
    window: { FontFace: supportFonts ? font.FontFace : undefined, matchMedia: () => ({ matches: false }), addEventListener() {},
      nativeBridge: { getTerminalAppearance: () => JSON.stringify(initialAppearance), getColorMode: () => 'dark',
        resize: (columns, rows) => resizes.push([columns, rows]), terminalReady: () => ready.push(true),
        terminalAppearanceChanged: state => statuses.push(JSON.parse(state)), terminalRendered: generation => rendered.push(generation) } } };
  const source = readFileSync(new URL('../../packages/web-terminal/src/main.js', import.meta.url), 'utf8').replace(/^import .*;$/gm, '');
  runInNewContext(source + '\nglobalThis.testTerminal = terminal;', context);
  return { ...font, api: context.window.terminalApi, terminal: context.testTerminal, ready, rendered, resizes, statuses, writes,
    openCount: () => openCount, resetCount: () => resetCount, setFit: action => { fitAction = action; },
    flushFrames() { while (frames.length) frames.shift()(); }, flushParsed() { while (parsed.length) parsed.shift()(); } };
}

test('native startup opens only after regular and bold load, and reveal still waits for parsed replay', async () => {
  const web = webTerminal(); await tick();
  assert.equal(web.openCount(), 0); assert.equal(web.resizes.length, 0); assert.equal(web.ready.length, 0);
  web.faces[0].resolve(); await tick(); assert.equal(web.openCount(), 0);
  web.faces[1].resolve(); await tick();
  assert.equal(web.openCount(), 1); assert.equal(web.terminal.options.fontSize, 16); assert.equal(web.terminal.options.fontWeightBold, '700');
  assert.equal(web.terminal.unicode.activeVersion, '11'); assert.equal(web.terminal.options.overviewRuler.width, 4);
  assert.equal(web.ready.length, 0); web.flushFrames(); assert.equal(web.ready.length, 1); assert.equal(web.rendered.length, 0);
  web.api.beginRestore(4); web.api.write('history'); web.api.endRestore({ generation: 4, viewportY: 20, baseY: 100, columns: 80, followOutput: false, anchor: 'line-20' });
  web.flushFrames(); assert.equal(web.rendered.length, 0);
  web.flushParsed(); assert.equal(web.terminal.buffer.active.viewportY, 20); web.flushFrames(); assert.deepEqual(web.rendered, [4]);
});

test('changing loaded metrics preserves the current reading anchor without resetting or replaying output', async () => {
  const web = webTerminal({ fontId: 'system-mono', fontSize: 14 }); await tick(); web.flushFrames();
  web.api.beginRestore(3); web.api.endRestore({ generation: 3, viewportY: 20, baseY: 100, columns: 80, followOutput: false, anchor: 'line-20' }); web.flushParsed(); web.flushFrames();
  web.api.write('existing output');
  const changed = web.api.setAppearance({ fontId: 'hack', fontSize: 20 }); await tick();
  // Keep user scroll activity while the font is loading, not the position when the request began.
  web.terminal.lines.set(55, 'reading this output'); web.terminal.scrollToLine(55);
  web.setFit(terminal => { terminal.cols = 60; terminal.buffer.active.baseY = 140; terminal.buffer.active.viewportY = 140;
    terminal.lines.delete(55); terminal.lines.set(70, 'reading this output'); });
  web.faces.forEach(face => face.resolve()); assert.equal((await changed).applied, true);
  assert.equal(web.terminal.buffer.active.viewportY, 70); assert.equal(web.openCount(), 1); assert.equal(web.resetCount(), 0);
  assert.deepEqual(web.writes, ['existing output']); assert.equal(web.terminal.options.fontSize, 20);
  assert.equal(web.statuses.at(-1).effectiveFontId, 'hack');
});

test('hidden terminal applies font choices without resizing the SSH PTY until shown', async () => {
  const web = webTerminal({ fontId: 'system-mono', fontSize: 14 }); await tick(); web.flushFrames();
  web.api.beginRestore(3); web.api.endRestore({ generation: 3, viewportY: 20, baseY: 100, columns: 80, followOutput: false, anchor: 'line-20' }); web.flushParsed(); web.flushFrames();
  web.api.setActive(false); const before = web.resizes.length;
  web.setFit(terminal => { terminal.cols = 60; terminal.buffer.active.viewportY = 100; });
  await web.api.setAppearance({ fontSize: 18 }); assert.equal(web.resizes.length, before);
  web.api.setActive(true); web.flushFrames();
  assert.equal(web.resizes.length, before + 1); assert.equal(web.terminal.buffer.active.viewportY, 20);
});

test('unavailable font APIs still open a usable terminal and report the requested font fallback', async () => {
  const web = webTerminal({ fontId: 'jetbrains-mono', fontSize: 14 }, false); await tick(); web.flushFrames();
  assert.equal(web.openCount(), 1); assert.equal(web.ready.length, 1);
  assert.equal(web.statuses.at(-1).fontId, 'jetbrains-mono'); assert.equal(web.statuses.at(-1).effectiveFontId, 'system-mono');
  assert.equal(web.statuses.at(-1).status, 'fallback'); assert.equal(web.statuses.at(-1).reason, 'unsupported');
});
