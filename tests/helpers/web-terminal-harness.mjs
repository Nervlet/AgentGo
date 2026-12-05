import { readFileSync } from 'node:fs';
import { runEts } from './ets-loader.mjs';
import * as terminalFonts from '../../packages/web-terminal/src/terminal-fonts.js';
import * as terminalKeys from '../../packages/web-terminal/src/terminal-keys.js';
import { bindTerminalClipboard } from '../../packages/web-terminal/src/terminal-clipboard.js';

const source = readFileSync(new URL('../../packages/web-terminal/src/main.js', import.meta.url), 'utf8').replace(/^import .*;$/gm, '');

export function controlledFonts() {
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

/** Run the real terminal entrypoint. Font completion, parsing and animation frames remain separately controllable. */
export function createWebTerminal({ systemDark = false, appearance, font, deferredFrames = false,
  initiallyVisible = true, columns = 80, rows = 24 } = {}) {
  const frames = [], parsed = [], ready = [], rendered = [], resizes = [], nativeResizes = [], statuses = [], writes = [], reports = [], input = [], modifiers = [], altModifiers = [];
  let fitAction = () => {}, openCount = 0, resetCount = 0, nativeVisible = initiallyVisible, resolveReady;
  const whenReady = new Promise(resolve => { resolveReady = resolve; });
  const colorListeners = new Set();
  const colorScheme = { matches: systemDark, addEventListener: (_type, listener) => colorListeners.add(listener),
    removeEventListener: (_type, listener) => colorListeners.delete(listener) };
  class MockTerminal {
    constructor(options) {
      this.textarea = {}; this.options = options; this.cols = columns; this.rows = rows; this.unicode = {}; this.lines = new Map();
      this.modes = { applicationCursorKeysMode: false };
      this.buffer = { active: { baseY: 100, viewportY: 100,
        getLine: index => ({ translateToString: () => this.lines.get(index) ?? 'line-' + index }) } };
    }
    loadAddon(addon) { addon.activate?.(this); }
    open() { openCount++; }
    onData(callback) { this.input = callback; }
    onScroll(callback) { this.scrolled = callback; }
    onSelectionChange(callback) { this.selectionChanged = callback; }
    hasSelection() { return false; }
    attachCustomKeyEventHandler(handler) { this.keyHandler = handler; }
    scrollToLine(line) { this.buffer.active.viewportY = line; this.scrolled?.(); }
    scrollToBottom() { this.scrollToLine(this.buffer.active.baseY); }
    write(value, callback) { if (value) writes.push(value); if (callback) parsed.push(callback); }
    reset() { resetCount++; this.buffer.active.baseY = 0; this.buffer.active.viewportY = 0; this.scrolled?.(); }
    blur() { this.blurred = true; }
    focus() { this.focusCount = (this.focusCount ?? 0) + 1; context.document.activeElement = this.textarea; }
  }
  const doc = { fonts: font?.fonts, documentElement: { dataset: {} }, addEventListener() {},
    getElementById: () => ({ ownerDocument: doc, addEventListener() {} }) };
  const context = { ...terminalFonts, ...terminalKeys, bindTerminalClipboard, Terminal: MockTerminal,
    FitAddon: class { activate(terminal) { this.terminal = terminal; } fit() { fitAction(this.terminal); } },
    Unicode11Addon: class {}, WebLinksAddon: class {}, ResizeObserver: class { observe() {} }, Uint8Array, atob, JSON,
    requestAnimationFrame: callback => deferredFrames ? frames.push(callback) : callback(),
    document: doc,
    window: { FontFace: font?.FontFace, matchMedia: () => colorScheme, addEventListener() {},
      nativeBridge: {
        ...(appearance === undefined ? {} : { getTerminalAppearance: () => JSON.stringify(appearance) }),
        resize: (columns, rows) => { resizes.push([columns, rows]); if (nativeVisible) nativeResizes.push([columns, rows]); },
        terminalReady() { ready.push(true); if (!nativeVisible) context.window.terminalApi.setActive(false); resolveReady(); },
        terminalAppearanceChanged: state => statuses.push(JSON.parse(state)),
        terminalRendered: generation => rendered.push(generation), viewportChanged: value => reports.push(JSON.parse(value)),
        sendInput: value => input.push(value), controlModifierChanged: active => modifiers.push(active),
        altModifierChanged: active => altModifiers.push(active)
      } }
  };
  const runtime = runEts(source + '\n({ terminal, fit: fitAndNotify });', context);
  const flushParsed = () => { while (parsed.length) parsed.shift()(); };
  return { ...font, api: context.window.terminalApi, terminal: runtime.terminal, fit: runtime.fit,
    ready, whenReady, rendered, resizes, nativeResizes, statuses, writes, reports, input, modifiers, altModifiers,
    openCount: () => openCount, resetCount: () => resetCount, setFit: action => { fitAction = action; },
    setNativeVisible: value => { nativeVisible = value; },
    setSystemDark(value) { colorScheme.matches = value; for (const listener of colorListeners) listener(colorScheme); },
    flushParsed, flush: flushParsed,
    flushFrames() { while (frames.length) frames.shift()(); } };
}
