import { Terminal } from '@xterm/xterm';
import { FitAddon } from '@xterm/addon-fit';
import { WebLinksAddon } from '@xterm/addon-web-links';
import { Unicode11Addon } from '@xterm/addon-unicode11';
import '@xterm/xterm/css/xterm.css';
import './terminal.css';
import { createTerminalFontLoader, createTerminalAppearanceController, readTerminalAppearance, SYSTEM_MONO_FAMILY } from './terminal-fonts.js';
import { altInput, controlInput, terminalKeySequence } from './terminal-keys.js';
import { bindTerminalClipboard } from './terminal-clipboard.js';

// Terminal colors are independent of the App/system theme. Native surfaces use
// the matching terminal_* resources, so padding and the Web grid share a base.
const terminalTheme = {
  background: '#101114',
  overviewRulerBorder: '#101114',
  foreground: '#ECEDEF',
  cursor: '#D7D9DF',
  cursorAccent: '#0B101B',
  selectionBackground: '#285B8F99',
  scrollbarSliderBackground: '#45495288',
  scrollbarSliderHoverBackground: '#676D7988',
  scrollbarSliderActiveBackground: '#858D9B99',
  black: '#1B2433',
  red: '#FF6B78',
  green: '#52E6C4',
  yellow: '#F5C26B',
  blue: '#66A3FF',
  magenta: '#C99AFF',
  cyan: '#6DD6E8',
  white: '#DCE5F2',
  brightBlack: '#617089',
  brightRed: '#FF8791',
  brightGreen: '#70F0D2',
  brightYellow: '#FFD58A',
  brightBlue: '#84B6FF',
  brightMagenta: '#DAB5FF',
  brightCyan: '#8BE5F2',
  brightWhite: '#FFFFFF'
};

const initialAppearance = readTerminalAppearance(window.nativeBridge);
const terminal = new Terminal({
  // Required by the Unicode width provider; the bridge only exposes our terminalApi below.
  allowProposedApi: true,
  allowTransparency: false,
  convertEol: false,
  cursorBlink: true,
  cursorStyle: 'bar',
  // xterm sizes every cell from the font metrics; proportional UI fonts stretch ASCII spacing.
  fontFamily: SYSTEM_MONO_FAMILY,
  fontSize: initialAppearance.fontSize,
  fontWeight: '400',
  fontWeightBold: '700',
  lineHeight: 1.18,
  scrollback: 10000,
  smoothScrollDuration: 80,
  // xterm 6 shares this width with its custom scrollbar and FitAddon.
  overviewRuler: { width: 4, showTopBorder: false, showBottomBorder: false },
  theme: terminalTheme
});

// Match modern shells: emoji such as the prompt's globe occupy two cells.
terminal.loadAddon(new Unicode11Addon());
terminal.unicode.activeVersion = '11';

let viewportGeneration = 0;
let restoringViewport = true;
let restoreEpoch = 0;
let fittingViewport = false;
let terminalActive = true;
let terminalOpened = false;
let pendingAppearanceViewport;
let controlModifier = false;
let altModifier = false;
const terminalRoot = document.getElementById('terminal');
const clipboard = bindTerminalClipboard(terminal, terminalRoot, {
  active: () => terminalOpened && terminalActive && !restoringViewport,
  generation: () => viewportGeneration,
  bridge: () => window.nativeBridge
});

function setControlModifier(value) {
  controlModifier = value === true && terminalActive && terminalOpened && !terminal.options.disableStdin;
  window.nativeBridge?.controlModifierChanged?.(controlModifier);
}

function setAltModifier(value) {
  altModifier = value === true && terminalActive && terminalOpened && !terminal.options.disableStdin;
  window.nativeBridge?.altModifierChanged?.(altModifier);
}

function clearModifiers() {
  setControlModifier(false);
  setAltModifier(false);
}

function sendTerminalInput(data) {
  if (!terminalActive || !terminalOpened || terminal.options.disableStdin || typeof data !== 'string' || !data) return false;
  let input = controlModifier ? controlInput(data) : data;
  if (altModifier) input = altInput(input);
  if (controlModifier || altModifier) clearModifiers();
  window.nativeBridge?.sendInput?.(input);
  return true;
}

function captureViewport() {
  const buffer = terminal.buffer.active;
  return {
    generation: viewportGeneration, columns: terminal.cols,
    viewportY: buffer.viewportY, baseY: buffer.baseY,
    followOutput: buffer.viewportY >= buffer.baseY,
    anchor: buffer.getLine(buffer.viewportY)?.translateToString(true).slice(0, 256) ?? ''
  };
}

function restoreViewport(saved) {
  if (!saved || saved.generation !== viewportGeneration || saved.followOutput) {
    terminal.scrollToBottom();
    return;
  }
  const buffer = terminal.buffer.active;
  let line = Math.max(0, Math.min(buffer.baseY, saved.viewportY));
  const anchor = saved.columns === terminal.cols ? saved.anchor : saved.anchor?.slice(0, 16);
  if (anchor) {
    let nearest = -1;
    for (let index = 0; index <= buffer.baseY; index += 1) {
      const text = buffer.getLine(index)?.translateToString(true) ?? '';
      if (saved.columns === terminal.cols ? text === anchor : text.includes(anchor)) {
        if (nearest < 0 || Math.abs(index - line) < Math.abs(nearest - line)) nearest = index;
      }
    }
    if (nearest >= 0) line = nearest;
  }
  terminal.scrollToLine(line);
}

function reportViewport() {
  if (!restoringViewport && !fittingViewport) {
    window.nativeBridge?.viewportChanged?.(JSON.stringify(captureViewport()));
  }
}

terminal.onScroll(reportViewport);
window.addEventListener('pagehide', reportViewport);

const fitAddon = new FitAddon();
terminal.loadAddon(fitAddon);
terminal.loadAddon(new WebLinksAddon((event, uri) => {
  event.preventDefault();
  window.nativeBridge?.openLink?.(uri);
}));

let lastColumns = 0;
let lastRows = 0;

function fitAndNotify(savedViewport) {
  if (!terminalActive || !terminalOpened) return;
  // requestAnimationFrame supplies a timestamp, so only accept an actual viewport object.
  const provided = savedViewport && typeof savedViewport === 'object' ? savedViewport : pendingAppearanceViewport;
  const saved = restoringViewport ? undefined : provided ?? captureViewport();
  pendingAppearanceViewport = undefined;
  fittingViewport = true;
  try {
    fitAddon.fit();
    if (saved) restoreViewport(saved);
  } finally { fittingViewport = false; }
  reportViewport();
  if (terminal.cols !== lastColumns || terminal.rows !== lastRows) {
    lastColumns = terminal.cols;
    lastRows = terminal.rows;
    window.nativeBridge?.resize?.(terminal.cols, terminal.rows);
  }
}

const appearanceController = createTerminalAppearanceController({
  initialAppearance,
  loadFont: createTerminalFontLoader({ FontFace: window.FontFace, fonts: document.fonts }),
  apply(options) {
    // Capture before changing cell metrics. Hidden terminals defer fit until they become active.
    const saved = restoringViewport ? undefined : captureViewport();
    fittingViewport = true;
    try {
      terminal.options.fontFamily = options.fontFamily;
      terminal.options.fontSize = options.fontSize;
      terminal.options.fontWeight = options.fontWeight;
      terminal.options.fontWeightBold = options.fontWeightBold;
      if (!terminalOpened) {
        terminal.open(terminalRoot);
        terminalOpened = true;
        requestAnimationFrame(() => {
          fitAndNotify();
          window.nativeBridge?.terminalReady?.();
        });
      }
    } finally { fittingViewport = false; }
    pendingAppearanceViewport = saved;
    fitAndNotify(saved);
  },
  onStatus(state) {
    window.nativeBridge?.terminalAppearanceChanged?.(JSON.stringify(state));
  }
});

window.terminalApi = {
  setAppearance(appearance) {
    return appearanceController.setAppearance(appearance);
  },
  setActive(value) {
    const wasActive = terminalActive;
    terminalActive = value === true;
    // Native ignores resize while its pane is hidden, including a pre-ready initial fit.
    // On reveal send the current geometry once even if the Web layout did not change.
    if (terminalActive && !wasActive) { lastColumns = 0; lastRows = 0; }
    if (terminalActive) requestAnimationFrame(fitAndNotify);
    else { clearModifiers(); reportViewport(); terminal.blur(); }
    clipboard.refresh();
  },
  setReadOnly(value) {
    terminal.options.disableStdin = value === true;
    terminal.options.cursorBlink = value !== true;
    if (value === true) clearModifiers();
  },
  copySelection: clipboard.copy,
  refreshSelection: clipboard.refresh,
  setControlModifier,
  setAltModifier,
  clearModifiers,
  pressKey(key) {
    if (!terminalActive || !terminalOpened || terminal.options.disableStdin) return false;
    if (key === 'Ctrl') { setControlModifier(!controlModifier); return true; }
    if (key === 'Alt') { setAltModifier(!altModifier); return true; }
    const data = terminalKeySequence(key, terminal.modes.applicationCursorKeysMode, controlModifier, altModifier);
    return data === undefined ? false : sendTerminalInput(data);
  },
  writeBase64(encoded) {
    const bytes = Uint8Array.from(atob(encoded), c => c.charCodeAt(0));
    terminal.write(bytes);
  },
  beginRestore(generation) {
    viewportGeneration = generation;
    restoreEpoch += 1;
    restoringViewport = true;
    clipboard.refresh();
  },
  endRestore(saved) {
    const epoch = restoreEpoch;
    // xterm parses output asynchronously. Restore only after all replayed writes are applied.
    terminal.write('', () => {
      if (epoch !== restoreEpoch) return;
      restoreViewport(saved);
      restoringViewport = false;
      reportViewport();
      // Reveal the native Web surface only after theme, replay and a render frame are ready.
      requestAnimationFrame(() => requestAnimationFrame(() => {
        if (epoch === restoreEpoch) {
          window.nativeBridge?.terminalRendered?.(viewportGeneration);
          clipboard.refresh();
        }
      }));
    });
  },
  reset(generation = viewportGeneration + 1) {
    clearModifiers();
    restoreEpoch += 1;
    viewportGeneration = generation;
    restoringViewport = true;
    terminal.reset();
    terminal.scrollToBottom();
    restoringViewport = false;
    clipboard.refresh();
    reportViewport();
  },
  write(data) {
    terminal.write(data);
  },
  writeln(data) {
    terminal.writeln(data);
  },
  clear() {
    terminal.clear();
  },
  focus() {
    if (!terminalActive || !terminalOpened || terminal.options.disableStdin) return false;
    terminal.focus();
    return document.activeElement === terminal.textarea;
  },
  fit() {
    fitAndNotify();
  }
};

terminal.onData(sendTerminalInput);

new ResizeObserver(() => fitAndNotify()).observe(document.body);

// Native readiness waits for the selected local regular and bold faces (or bounded fallback).
void appearanceController.setAppearance(initialAppearance);
