import assert from 'node:assert/strict';
import test from 'node:test';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { altInput, controlInput, terminalKeySequence } from '../../packages/web-terminal/src/terminal-keys.js';
import { createWebTerminal } from '../helpers/web-terminal-harness.mjs';
import { terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';

const barSource = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalKeyBar.ets', import.meta.url), 'utf8');
function keyBar(fontScale = 1) {
  const module = { exports: {} };
  runEts(compileArkUIController(barSource, 'TerminalKeyBar'), {
    exports: module.exports,
    require(name) {
      assert.equal(name, '../../../shared/model/ComponentMetrics');
      return loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets');
    }
  });
  const bar = new module.exports.TerminalKeyBar();
  bar.getUIContext = () => ({
    px2vp: value => value / 2,
    getMeasureUtils: () => ({ measureTextSize: options => {
      assert.equal(options.fontSize, '12fp');
      return { width: [...options.textContent].length * 12 * 0.6 * fontScale * 2 };
    } })
  });
  return bar;
}
const plain = value => JSON.parse(JSON.stringify(value));

test('auxiliary cursor keys honor normal and application cursor modes and Ctrl navigation', () => {
  for (const [key, suffix] of [['↑', 'A'], ['↓', 'B'], ['→', 'C'], ['←', 'D'], ['Home', 'H'], ['End', 'F']]) {
    assert.equal(terminalKeySequence(key), '\x1b[' + suffix);
    assert.equal(terminalKeySequence(key, true), '\x1bO' + suffix);
    assert.equal(terminalKeySequence(key, true, true), '\x1b[1;5' + suffix);
  }
  assert.equal(terminalKeySequence('Esc'), '\x1b');
  assert.equal(terminalKeySequence('Tab'), '\t');
  assert.equal(terminalKeySequence('PgUp'), '\x1b[5~');
  assert.equal(terminalKeySequence('PgDn', false, true), '\x1b[6;5~');
  for (const key of ['unknown', '__proto__', 'toString']) assert.equal(terminalKeySequence(key), undefined);
});

test('all twelve function keys use standard terminal sequences', () => {
  for (const [key, suffix] of [['F1', 'P'], ['F2', 'Q'], ['F3', 'R'], ['F4', 'S']]) {
    assert.equal(terminalKeySequence(key), '\x1bO' + suffix);
    assert.equal(terminalKeySequence(key, false, true), '\x1b[1;5' + suffix);
  }
  for (const [key, code] of [['F5', 15], ['F6', 17], ['F7', 18], ['F8', 19], ['F9', 20], ['F10', 21], ['F11', 23], ['F12', 24]]) {
    assert.equal(terminalKeySequence(key), '\x1b[' + code + '~');
    assert.equal(terminalKeySequence(key, false, true), '\x1b[' + code + ';5~');
  }
});

test('Ctrl transforms one ASCII chord without corrupting IME text or multi-character paste', () => {
  for (const [key, code] of [['c', 3], ['C', 3], ['d', 4], ['z', 26], ['r', 18], ['[', 27], ['\\', 28], [']', 29], ['^', 30], ['_', 31], ['/', 31], ['-', 31], [' ', 0], ['@', 0], ['?', 127]]) {
    assert.equal(controlInput(key), String.fromCharCode(code));
  }
  for (const text of ['中文', '中', 'ß', 'é', 'ı', 'ſ', '😀', 'cat README.md\r', '\x1b[A', '']) assert.equal(controlInput(text), text);
  for (const key of ['/', '-', '|', '~', '_', '\\', '[', ']']) assert.equal(terminalKeySequence(key), key);
});

test('Alt prefixes single ASCII inputs and combines with Ctrl without touching IME or paste', () => {
  for (const key of ['b', 'f', 'd', 'B', '/', '-', '|', '~', '_', '\\', '[', ']', ' ', '\t', '\r', '\x03']) {
    assert.equal(altInput(key), '\x1b' + key);
    assert.equal(terminalKeySequence(key, false, false, true), '\x1b' + key);
  }
  assert.equal(terminalKeySequence('c', false, true, true), '\x1b\x03');
  assert.equal(terminalKeySequence('Esc', false, false, true), '\x1b\x1b');
  assert.equal(terminalKeySequence('Tab', false, false, true), '\x1b\t');
  for (const value of ['中文', '中', 'é', 'ß', '😀', 'echo hello\r', '\x1b[A', '\x1bb', '\x1b[200~b\x1b[201~', '', undefined, null]) {
    assert.equal(altInput(value), value);
  }
});

test('Alt and Ctrl+Alt navigation use xterm modifiers in normal and application cursor modes', () => {
  for (const application of [false, true]) {
    for (const [control, modifier] of [[false, 3], [true, 7]]) {
      for (const [key, suffix] of [['↑', 'A'], ['↓', 'B'], ['→', 'C'], ['←', 'D'], ['Home', 'H'], ['End', 'F']]) {
        assert.equal(terminalKeySequence(key, application, control, true), '\x1b[1;' + modifier + suffix);
      }
      for (const [key, suffix] of [['F1', 'P'], ['F2', 'Q'], ['F3', 'R'], ['F4', 'S']]) {
        assert.equal(terminalKeySequence(key, application, control, true), '\x1b[1;' + modifier + suffix);
      }
      for (const [key, code] of [['PgUp', 5], ['PgDn', 6], ['F5', 15], ['F6', 17], ['F7', 18],
        ['F8', 19], ['F9', 20], ['F10', 21], ['F11', 23], ['F12', 24]]) {
        assert.equal(terminalKeySequence(key, application, control, true), '\x1b[' + code + ';' + modifier + '~');
      }
    }
  }
});

test('native Fn changes only its key layer and cancels the pending modifiers', () => {
  const bar = keyBar(), sent = []; let cleared = 0;
  bar.inputEnabled = true; bar.onKey = key => sent.push(key); bar.onClearModifiers = () => cleared++;
  assert.ok(bar.leftPairs().some(pair => pair.top === '/'));
  bar.press('Fn');
  assert.equal(cleared, 1); assert.equal(bar.functionKeys, true); assert.equal(sent.length, 0);
  const pairs = plain(bar.leftPairs());
  assert.deepEqual(pairs[3], { top: 'F1', bottom: 'F7' }, 'Fn keeps its function layer after the three modifier columns');
  assert.deepEqual(pairs[2], { top: 'Alt', bottom: '' });
  for (let i = 1; i <= 12; i++) assert.ok(pairs.some(pair => pair.top === 'F' + i || pair.bottom === 'F' + i));
  bar.press('F12'); assert.deepEqual(sent, ['F12']);
  bar.press('Fn'); assert.equal(bar.functionKeys, false); assert.equal(cleared, 2);
  bar.inputEnabled = false; bar.press('Fn'); bar.press('Esc');
  assert.equal(bar.functionKeys, false); assert.deepEqual(sent, ['F12']);
  bar.controlActive = true; assert.equal(bar.selected('Ctrl'), true); assert.match(bar.keyName('Ctrl'), /下一次输入/);
});

test('the only added key is Alt, with a non-interactive blank below and single-use accessible selection', () => {
  const bar = keyBar(), sent = [];
  assert.equal(bar.selected('Alt'), false); assert.match(bar.keyName('Alt'), /未开启/);
  bar.altActive = true; assert.equal(bar.selected('Alt'), true); assert.match(bar.keyName('Alt'), /已开启，作用于下一次输入/);
  bar.inputEnabled = true; bar.onKey = key => sent.push(key); bar.press('Alt');
  assert.deepEqual(sent, ['Alt']);
  bar.inputEnabled = false; bar.press('Alt'); assert.deepEqual(sent, ['Alt']);
  const before = ['Esc', 'Tab', 'Fn', 'Ctrl', '/', '-', '|', '~', '_', '\\', '[', ']'];
  const keys = plain(bar.leftPairs()).flatMap(pair => [pair.top, pair.bottom]).filter(Boolean);
  assert.deepEqual(keys.filter(key => !before.includes(key)), ['Alt']);
  assert.equal(new Set(plain(bar.leftPairs()).map(pair => pair.bottom || pair.top)).size, bar.leftPairs().length);
  assert.match(barSource, /if \(pair.bottom.length > 0\) this.keyButton\(pair.bottom\)/);
});

test('modifiers and symbols stay in the left group while all navigation keys stay on the right', () => {
  const bar = keyBar(), keys = pairs => pairs.flatMap(pair => [pair.top, pair.bottom]).filter(Boolean);
  const left = keys(plain(bar.leftPairs())), right = keys(plain(bar.rightPairs()));
  assert.deepEqual(plain(bar.leftPairs()).slice(0, 3), [
    { top: 'Esc', bottom: 'Tab' }, { top: 'Fn', bottom: 'Ctrl' }, { top: 'Alt', bottom: '' }
  ]);
  for (const key of ['Esc', 'Tab', 'Fn', 'Ctrl', 'Alt', '/', '-', '|', '~', '_', '\\', '[', ']']) assert.ok(left.includes(key), key);
  assert.deepEqual(right, ['←', '↑', '↓', '→', 'Home', 'End', 'PgUp', 'PgDn']);
  assert.ok(left.every(key => !right.includes(key)));
  bar.inputEnabled = true; bar.press('Fn');
  for (let i = 1; i <= 12; i++) assert.ok(keys(plain(bar.leftPairs())).includes('F' + i));
  assert.deepEqual(keys(plain(bar.rightPairs())), right, 'Fn never moves or changes the navigation group');
});

test('corner groups stay bounded with a clear center from narrow zoomed windows through wide layouts', () => {
  const bar = keyBar();
  for (const width of [172, 240, 249, 257, 264, 320, 352, 392, 472, 473, 600, 940, 1400, 2000]) {
    bar.updatePaneWidth(width);
    const { left, right } = bar.groupWidths(), regions = plain(bar.helperResponseRegions());
    assert.ok(left > 0 && right > 0);
    assert.ok(left + right + 16 <= width, 'leave padding and a center gap: ' + width);
    assert.ok(left <= bar.pairsWidth(bar.leftPairs().slice(0, 3)));
    assert.ok(right <= bar.pairsWidth(bar.rightPairs()) + 48);
    const leftEnd = regions[0].x + regions[0].width, rightStart = regions[1].x;
    assert.ok(rightStart - leftEnd >= 8);
    const middle = (leftEnd + rightStart) / 2;
    assert.ok(regions.every(region => middle < region.x || middle >= region.x + region.width),
      'the middle must not intercept Web terminal touch events');
    assert.ok(left >= Math.max(...bar.leftPairs().map(pair => bar.columnWidth(pair))));
    assert.ok(right - 48 >= Math.max(...bar.rightPairs().map(pair => bar.columnWidth(pair))),
      'each scroll viewport must fit an entire key, including its complete label');
    if (width >= 249) {
      assert.ok(right - 48 >= bar.pairsWidth(bar.rightPairs().slice(0, 3)), 'keep the complete inverted-T arrow cluster visible');
    }
    const wideMinimum = bar.pairsWidth(bar.leftPairs().slice(0, 3)) + bar.pairsWidth(bar.rightPairs()) + 48 + 16;
    if (width >= wideMinimum) {
      assert.equal(left, bar.pairsWidth(bar.leftPairs().slice(0, 3)));
      assert.equal(right, bar.pairsWidth(bar.rightPairs()) + 48);
    }
  }
});

test('folding and Fn switching keep group sizes, input state and the same scroll containers', () => {
  const bar = keyBar(); let cleared = 0;
  bar.inputEnabled = true; bar.controlActive = true; bar.altActive = true; bar.onClearModifiers = () => cleared++;
  for (const width of [392, 940, 249, 940]) {
    bar.updatePaneWidth(width);
    const before = plain(bar.groupWidths());
    assert.equal(bar.controlActive, true); assert.equal(bar.altActive, true);
    bar.press('Fn'); assert.deepEqual(plain(bar.groupWidths()), before);
    bar.press('Fn'); assert.deepEqual(plain(bar.groupWidths()), before);
  }
  assert.equal(cleared, 8); assert.equal(bar.functionKeys, false);
  const width = bar.paneWidth;
  for (const invalid of [0, -1, NaN, Infinity]) bar.updatePaneWidth(invalid);
  assert.equal(bar.paneWidth, width);
  assert.match(barSource, /this.keyGroup\('left'\)/);
  assert.match(barSource, /this.keyGroup\('right'\)/);
  assert.match(barSource, /Blank\(\)\.layoutWeight\(1\)\.hitTestBehavior\(HitTestMode.None\)/);
  assert.match(barSource, /\.responseRegion\(this.helperResponseRegions\(\)\)/);
});

test('arrow keys use the physical keyboard inverted-T layout with non-interactive empty upper corners', () => {
  const bar = keyBar(), arrows = plain(bar.rightPairs()).slice(0, 3);
  assert.deepEqual(arrows.map(pair => pair.top), ['', '↑', '']);
  assert.deepEqual(arrows.map(pair => pair.bottom), ['←', '↓', '→']);
  assert.deepEqual(arrows.map(pair => bar.columnWidth(pair)), [44, 44, 44]);
  assert.match(barSource, /if \(pair.top.length > 0\) this.keyButton\(pair.top\)/);
  assert.match(barSource, /Blank\(\)\.width\('100%'\)\.height\(ComponentMetrics.touchSize\)\.hitTestBehavior\(HitTestMode.None\)/);
  assert.match(barSource, /\(pair: TerminalKeyPair\) => pair.bottom/);
  const sent = []; bar.inputEnabled = true; bar.onKey = key => sent.push(key);
  bar.press(''); assert.deepEqual(sent, []);
  for (const pair of arrows) { if (pair.top) bar.press(pair.top); bar.press(pair.bottom); }
  assert.deepEqual(sent, ['←', '↑', '↓', '→']);
});

test('navigation labels keep their complete measured fp text at normal and large font sizes', () => {
  for (const scale of [1, 1.4, 2, 3.2]) {
    const bar = keyBar(scale);
    for (const key of ['Home', 'End', 'PgUp', 'PgDn', 'Ctrl', 'Alt', 'F12']) {
      const measured = [...key].length * 12 * 0.6 * scale;
      assert.ok(bar.keyWidth(key) >= measured + 16, key + ' at font scale ' + scale);
    }
    for (const width of [320, 600, 1400]) {
      bar.updatePaneWidth(width);
      const { left, right } = bar.groupWidths();
      assert.ok(left >= Math.max(...bar.leftPairs().map(pair => bar.columnWidth(pair))));
      assert.ok(right - 48 >= Math.max(...bar.rightPairs().map(pair => bar.columnWidth(pair))));
      assert.ok(left + right + 16 <= width);
    }
    bar.updatePaneWidth(1400);
    assert.equal(bar.groupWidths().right - 48, bar.pairsWidth(bar.rightPairs()),
      'wide terminals show every navigation column without clipping its final key');
  }
  assert.doesNotMatch(barSource, /TextOverflow.Ellipsis/);
  assert.match(barSource, /\.width\(this.columnWidth\(pair\)\)/);
  assert.match(barSource, /\.width\('100%'\)\.constraintSize\(\{ minWidth: ComponentMetrics.touchSize \}\)/);
});

test('failed text measurement retains a bounded, readable fallback width', () => {
  const bar = keyBar();
  bar.getUIContext = () => { throw Error('measurement unavailable'); };
  assert.equal(bar.keyWidth('Home'), 60); assert.equal(bar.keyWidth('PgUp'), 60);
  assert.equal(bar.keyWidth('PgDn'), 60); assert.equal(bar.keyWidth('↑'), 44);
  bar.getUIContext = () => ({ px2vp: value => value, getMeasureUtils: () => ({ measureTextSize: () => ({ width: NaN }) }) });
  assert.equal(bar.keyWidth('Home'), 60);
});

test('scroll builders read changing widths and Fn layers reactively instead of capturing initial values', () => {
  assert.match(barSource, /@Builder private keyGroup\(side: TerminalKeySide\)/);
  assert.match(barSource, /ForEach\(side === 'left' \? this.leftPairs\(\) : this.rightPairs\(\)/);
  assert.match(barSource, /\.width\(side === 'left' \? this.groupWidths\(\).left/);
  assert.doesNotMatch(barSource, /keyGroup\(pairs:|this.keyGroup\(this.leftPairs|\.width\(width\)/);
  assert.match(barSource, /\.onSizeChange\([\s\S]*?this.updatePaneWidth\(Number\(newSize.width\)\)/);
});

test('virtual keys and software-keyboard input share one single-use Ctrl modifier without opening the keyboard', async () => {
  const web = createWebTerminal(); await web.whenReady;
  web.api.pressKey('Ctrl'); assert.equal(web.modifiers.at(-1), true); assert.equal(web.input.length, 0);
  web.terminal.input('c'); assert.deepEqual(web.input, ['\x03']); assert.equal(web.modifiers.at(-1), false);
  web.terminal.input('next'); assert.equal(web.input.at(-1), 'next');
  web.api.pressKey('Ctrl'); web.api.pressKey('→'); assert.equal(web.input.at(-1), '\x1b[1;5C');
  web.api.pressKey('Ctrl'); web.api.pressKey('Ctrl'); web.terminal.input('d'); assert.equal(web.input.at(-1), 'd');
  web.api.pressKey('Ctrl'); web.terminal.input('中文'); assert.equal(web.input.at(-1), '中文'); assert.equal(web.modifiers.at(-1), false);
  web.terminal.modes.applicationCursorKeysMode = true;
  web.api.pressKey('↑'); assert.equal(web.input.at(-1), '\x1bOA');
  assert.equal(web.terminal.focusCount, undefined, 'keys neither steal focus nor implicitly open the IME');
});

test('Alt is single-use for software input and helper keys, toggles off and composes with Ctrl', async () => {
  const web = createWebTerminal(); await web.whenReady;
  assert.equal(web.api.pressKey('Alt'), true);
  assert.equal(web.altModifiers.at(-1), true); assert.deepEqual(web.input, []);
  for (const key of ['b', 'f', 'd']) {
    if (key !== 'b') web.api.pressKey('Alt');
    web.terminal.input(key);
    assert.equal(web.input.at(-1), '\x1b' + key);
    assert.equal(web.altModifiers.at(-1), false);
  }
  web.terminal.input('b'); assert.equal(web.input.at(-1), 'b');
  web.api.pressKey('Alt'); web.api.pressKey('Alt'); web.terminal.input('f'); assert.equal(web.input.at(-1), 'f');
  web.api.pressKey('Ctrl'); web.api.pressKey('Alt'); web.terminal.input('c');
  assert.equal(web.input.at(-1), '\x1b\x03'); assert.equal(web.modifiers.at(-1), false);
  assert.equal(web.altModifiers.at(-1), false);
  web.terminal.modes.applicationCursorKeysMode = true;
  for (const [key, sequence] of [['←', '\x1b[1;3D'], ['Home', '\x1b[1;3H'], ['PgUp', '\x1b[5;3~'],
    ['F1', '\x1b[1;3P'], ['F12', '\x1b[24;3~'], ['/', '\x1b/'], ['Tab', '\x1b\t'], ['Esc', '\x1b\x1b']]) {
    web.api.pressKey('Alt'); assert.equal(web.api.pressKey(key), true);
    assert.equal(web.input.at(-1), sequence); assert.equal(web.altModifiers.at(-1), false);
  }
  web.api.pressKey('Alt'); web.api.pressKey('Ctrl'); web.api.pressKey('→');
  assert.equal(web.input.at(-1), '\x1b[1;7C');
  assert.equal(web.modifiers.at(-1), false); assert.equal(web.altModifiers.at(-1), false);
  assert.equal(web.terminal.focusCount, undefined);
});

test('Alt leaves IME, paste and existing escape sequences intact and ignores empty or unknown input', async () => {
  const web = createWebTerminal(); await web.whenReady;
  web.api.pressKey('Alt');
  web.terminal.input(''); assert.equal(web.altModifiers.at(-1), true);
  assert.equal(web.api.pressKey('unknown'), false); assert.equal(web.altModifiers.at(-1), true);
  web.api.clearModifiers(); assert.equal(web.altModifiers.at(-1), false);
  for (const data of ['中', '中文', 'é', 'ß', '😀', 'ls -la\r', '\x1b[A', '\x1bb', '\x1b[200~f\x1b[201~']) {
    web.api.pressKey('Alt'); web.terminal.input(data);
    assert.equal(web.input.at(-1), data); assert.equal(web.altModifiers.at(-1), false);
  }
  web.api.pressKey('Ctrl'); web.api.pressKey('Alt'); web.api.clearModifiers(); web.terminal.input('c');
  assert.equal(web.input.at(-1), 'c');
});

test('hidden, read-only and reset terminals cannot retain a chord or send helper input', async () => {
  for (const state of ['hidden', 'read-only', 'reset']) {
    const web = createWebTerminal(); await web.whenReady;
    web.api.pressKey('Ctrl'); web.api.pressKey('Alt');
    if (state === 'hidden') web.api.setActive(false);
    else if (state === 'read-only') web.api.setReadOnly(true);
    else web.api.reset(8);
    assert.equal(web.modifiers.at(-1), false); assert.equal(web.altModifiers.at(-1), false);
    if (state !== 'reset') {
      assert.equal(web.api.pressKey('Esc'), false); assert.equal(web.api.pressKey('Alt'), false);
      web.api.setAltModifier(true); assert.equal(web.altModifiers.at(-1), false);
      web.terminal.input('c'); assert.deepEqual(web.input, []);
    }
    web.api.setActive(true); web.api.setReadOnly(false); web.terminal.input('c'); assert.equal(web.input.at(-1), 'c');
  }
});

test('only touch devices expose the helper controls, independent of the stored visibility', () => {
  for (const deviceType of ['phone', 'tablet', 'pc', '2in1']) {
    const { pane, calls } = terminalPaneHarness(deviceType);
    const touch = deviceType === 'phone' || deviceType === 'tablet';
    assert.equal(pane.desktop, !touch);
    assert.equal(pane.contentInsets(), 0);
    pane.insetContent = true;
    if (touch) assert.equal(pane.contentInsets(), 0);
    else assert.deepEqual({ ...pane.contentInsets() }, { left: 8, right: 8, top: 8, bottom: 4 });
    pane.state.phase = 'connecting';
    assert.equal(pane.contentInsets(), 0);
    pane.state.phase = 'ready';
    assert.equal(pane.terminalInputReady(), true);
    pane.sendHelperKey('Esc');
    assert.equal(calls.code.length, touch ? 1 : 0);
    pane.setHelperKeysVisible(false);
    assert.equal(pane.helperKeysVisible, !touch);
    pane.helperKeysVisible = false;
    const count = calls.code.length;
    pane.sendHelperKey('Tab');
    assert.equal(calls.code.length, count);
    pane.setHelperKeysVisible(true);
    assert.equal(pane.helperKeysVisible, touch);
    if (!touch) assert.deepEqual(calls.code, []);
  }
});

test('native helper actions guard connection, visibility, foreground and link overlays', () => {
  const h = terminalPaneHarness();
  h.pane.sendHelperKey('Esc'); assert.equal(h.calls.code.at(-1), 'window.terminalApi?.pressKey("Esc")');
  assert.equal(h.calls.focus, 0); assert.equal(h.calls.keyboard, 0);
  for (const [field, value] of [['active', false], ['foreground', false], ['visibleInWorkspace', false], ['webReady', false], ['webPainted', false], ['link', 'https://example.com']]) {
    const saved = h.pane[field]; h.pane[field] = value; const count = h.calls.code.length;
    h.pane.sendHelperKey('Tab'); assert.equal(h.calls.code.length, count); h.pane[field] = saved;
  }
  h.pane.state.phase = 'closed'; h.pane.sendHelperKey('Tab'); assert.equal(h.calls.code.length, 1);
  h.pane.state.phase = 'ready'; h.pane.host.removed = true; h.pane.sendHelperKey('Tab'); assert.equal(h.calls.code.length, 1);
});

test('hiding helper keys clears both modifiers without resetting the PTY, viewport or input focus', () => {
  const h = terminalPaneHarness();
  h.pane.controlActive = true; h.pane.altActive = true; h.pane.setHelperKeysVisible(false);
  assert.equal(h.pane.helperKeysVisible, false); assert.equal(h.pane.controlActive, false); assert.equal(h.pane.altActive, false);
  h.pane.setHelperKeysVisible(true); assert.equal(h.pane.helperKeysVisible, true);
  assert.deepEqual(h.calls.code, ['window.terminalApi?.clearModifiers()', 'window.terminalApi?.clearModifiers()']);
  assert.equal(h.calls.focus, 0); assert.equal(h.calls.keyboard, 0);
  h.pane.controlActive = true; h.pane.altActive = true; h.pane.foreground = false; h.pane.onForegroundChanged();
  assert.equal(h.pane.controlActive, false); assert.equal(h.pane.altActive, false);
});

test('native bridge reflects Alt selection only for a live input-ready pane and is detached on disappearance', () => {
  const h = terminalPaneHarness(); h.pane.aboutToAppear();
  h.pane.bridge.altModifierChanged(true); assert.equal(h.pane.altActive, true);
  h.pane.bridge.controlModifierChanged(true); assert.equal(h.pane.controlActive, true);
  h.pane.bridge.altModifierChanged(false); assert.equal(h.pane.altActive, false);
  assert.equal(h.pane.controlActive, true, 'toggling Alt alone does not clear Ctrl');
  for (const [field, value] of [['foreground', false], ['visibleInWorkspace', false], ['webReady', false],
    ['webPainted', false], ['helperKeysVisible', false], ['link', 'https://example.com']]) {
    const previous = h.pane[field]; h.pane[field] = value;
    h.pane.bridge.altModifierChanged(true); assert.equal(h.pane.altActive, false, field);
    h.pane[field] = previous;
  }
  h.pane.bridge.altModifierChanged(true); h.pane.aboutToDisappear();
  assert.equal(h.pane.altActive, false); assert.equal(h.pane.controlActive, false);
  h.pane.bridge.altModifierChanged(true); assert.equal(h.pane.altActive, false);
  h.pane.bridge.controlModifierChanged(true); assert.equal(h.pane.controlActive, false);
});

test('switching terminals or losing the connection clears pending Alt and Ctrl without focusing the keyboard', () => {
  for (const action of ['switch', 'disconnect']) {
    const h = terminalPaneHarness(); h.pane.aboutToAppear();
    h.pane.bridge.altModifierChanged(true); h.pane.bridge.controlModifierChanged(true);
    if (action === 'switch') { h.pane.visibleInWorkspace = false; h.pane.onVisibilityChanged(); }
    else h.pane.listener({ ...h.pane.state, phase: 'closed' }, '');
    assert.equal(h.pane.altActive, false); assert.equal(h.pane.controlActive, false);
    assert.ok(h.calls.code.includes('window.terminalApi?.clearModifiers()'));
    assert.equal(h.calls.focus, 0); assert.equal(h.calls.keyboard, 0);
  }
});

test('native bar keeps focus on the terminal and uses a scrollable surface rather than shrinking touch targets', () => {
  assert.match(barSource, /scrollable\(ScrollDirection.Horizontal\)/);
  assert.match(barSource, /focusable\(false\)\.focusOnTouch\(false\)/);
  assert.match(barSource, /height\(ComponentMetrics.touchSize\)/);
  const pane = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets', import.meta.url), 'utf8');
  assert.match(pane, /@StorageLink\('terminalHelperKeysVisible'\)/);
  assert.match(pane, /'controlModifierChanged'/); assert.match(pane, /'altModifierChanged'/);
  assert.match(pane, /altActive: this.altActive/);
  assert.match(pane, /onClearModifiers: \(\) => this.clearInputModifiers\(\)/);
  assert.match(pane, /terminal-helper-show/);
});

test('helper controls overlay the Web viewport instead of consuming space in the terminal column', () => {
  const pane = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets', import.meta.url), 'utf8');
  const start = pane.indexOf('        Stack({ alignContent: Alignment.BottomEnd }) {');
  const end = pane.indexOf("        }.width('100%').layoutWeight(1).backgroundColor($r('app.color.terminal_background'))", start);
  assert.ok(start >= 0 && end > start);
  const layer = pane.slice(start, end);
  assert.match(layer, /Stack\(\{ alignContent: Alignment.BottomEnd \}\) \{\s*Web/);
  assert.match(layer, /if \(!this\.desktop && [^\n]+\{\s+if \(this\.helperKeysVisible\) \{\s+TerminalKeyBar\(\{/);
  assert.match(layer, /terminal-helper-overlay/);
  assert.match(layer, /terminal-helper-show/);
  assert.match(layer, /\.width\('calc\(100% - ' \+ ComponentMetrics.spaceXs \* 2 \+ 'vp\)'\)\.margin\(ComponentMetrics.spaceXs\)/);
  const outside = pane.slice(0, start) + pane.slice(end);
  assert.doesNotMatch(outside, /TerminalKeyBar\(\{|terminal-helper-overlay|terminal-helper-show/);
  assert.doesNotMatch(layer, /this\.linkActions\(\)|terminal-font-save-retry|terminal-notice/,
    'the floating keys stay above footer actions instead of covering them');
  assert.match(pane.slice(end), /this\.linkActions\(\)/);
});

test('floating key bar has no panel background or border and keeps labels opaque', () => {
  assert.match(barSource, /\.width\('100%'\)\.padding\(ComponentMetrics.spaceXs\)\.backgroundColor\(Color.Transparent\)/);
  assert.doesNotMatch(barSource, /\.border\(|\.shadow\(|borderRadius\(ComponentMetrics.surfaceRadius\)/);
  assert.doesNotMatch(barSource, /\.opacity\(/, 'only key backgrounds are translucent; do not fade their labels');
  assert.match(barSource, /fontColor\(this.selected\(key\) \? \$r\('app.color.terminal_background'\) : \$r\('app.color.terminal_foreground'\)\)/);
  assert.match(barSource, /height\(ComponentMetrics.touchSize\)/);
});

test('helper key colors use translucent terminal colors with a stronger selected highlight in either App theme', () => {
  const base = JSON.parse(readFileSync(new URL('../../entry/src/main/resources/base/element/color.json', import.meta.url), 'utf8')).color;
  const dark = JSON.parse(readFileSync(new URL('../../entry/src/main/resources/dark/element/color.json', import.meta.url), 'utf8')).color;
  for (const entries of [base, base.concat(dark)]) {
    const colors = Object.fromEntries(entries.map(entry => [entry.name, entry.value]));
    const normal = colors.terminal_helper_key_background, selected = colors.terminal_helper_key_selected_background;
    assert.match(normal, /^#[0-9A-Fa-f]{8}$/); assert.match(selected, /^#[0-9A-Fa-f]{8}$/);
    assert.equal(parseInt(normal.slice(1, 3), 16), 128);
    const selectedAlpha = parseInt(selected.slice(1, 3), 16);
    assert.ok(selectedAlpha > 128 && selectedAlpha < 255, 'Ctrl/Alt/Fn remain translucent but visibly selected');
    assert.equal(normal.slice(3), colors.terminal_control_background.slice(1));
    assert.equal(selected.slice(3), colors.terminal_foreground.slice(1));
  }
  assert.match(barSource, /backgroundColor\(this.selected\(key\) \? \$r\('app.color.terminal_helper_key_selected_background'\) : \$r\('app.color.terminal_helper_key_background'\)\)/);
});

test('hide and reopen controls share the translucent key background without changing focus behavior', () => {
  const pane = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets', import.meta.url), 'utf8');
  for (const [source, id] of [[barSource, 'terminal-helper-hide'], [pane, 'terminal-helper-show']]) {
    const control = source.slice(source.indexOf("}.id('" + id + "')"), source.indexOf('.accessibilityText(', source.indexOf("}.id('" + id + "')")));
    assert.match(control, /backgroundColor\(\$r\('app.color.terminal_helper_key_background'\)\)/);
    assert.match(control, /height\(ComponentMetrics.touchSize\)/);
    assert.match(control, /focusable\(false\)\.focusOnTouch\(false\)/);
    assert.doesNotMatch(control, /\.opacity\(/);
  }
});

test('collapsed helper button is positioned by the Web parent Stack, not by aligning its glyph', () => {
  const pane = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets', import.meta.url), 'utf8');
  assert.match(pane, /Stack\(\{ alignContent: Alignment.BottomEnd \}\) \{\s*Web/);
  const button = pane.slice(pane.indexOf("}.id('terminal-helper-show')"));
  assert.doesNotMatch(button, /\.align\(/, 'Button.align changes its contents, not its position in the parent');
  assert.match(button, /margin\(ComponentMetrics.spaceXs\)/);
});
