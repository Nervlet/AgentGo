import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';
import { loadEts } from '../helpers/ets-loader.mjs';
const { scaledTerminalFontSize } = loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets');

test('pinch uses absolute scale, integer steps and the 8–22 range', () => {
  assert.deepEqual([0.1, 0.5, 0.75, 1, 1.2, 1.5, 10].map(scale => scaledTerminalFontSize(14, scale)), [8, 8, 11, 14, 17, 21, 22]);
  for (const scale of [NaN, Infinity, -Infinity, 0, -1]) assert.equal(scaledTerminalFontSize(14, scale), 14);
  assert.equal(scaledTerminalFontSize(8, 1.5), 12);
});

test('terminal uses the Web-supported raw touch event, not unsupported generic gesture bindings', () => {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/terminal/components/TerminalPane.ets', import.meta.url), 'utf8');
  const web = source.slice(source.indexOf('Web({'), source.indexOf('if (this.fontPinching) {'));
  assert.match(web, /\.zoomAccess\(false\)/);
  assert.match(web, /\.onTouch\(\(event: TouchEvent\) => this\.onFontTouch\(event\)\)/);
  assert.doesNotMatch(web, /\.(priorityGesture|parallelGesture|gesture)\(/);
});

test('pinch previews once per frame and saves once on release without changing the selected font', () => {
  const h = terminalPaneHarness(); h.pane.appearance = { fontId: 'hack', fontSize: 14 };
  h.pane.startFontPinch();
  h.pane.updateFontPinch(1.1); h.pane.updateFontPinch(1.3); h.pane.updateFontPinch(1.5);
  assert.equal(h.frames.length, 1); assert.equal(h.calls.saves.length, 0); assert.equal(h.previews().length, 0);
  h.flushFrames(); assert.deepEqual(h.previews(), [{ fontId: 'hack', fontSize: 21 }]);
  h.pane.updateFontPinch(0.5); h.pane.finishFontPinch(); h.flushFrames();
  assert.deepEqual(h.saved(), { fontId: 'hack', fontSize: 8 }); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.previews().at(-1).fontSize, 8); assert.equal(h.pane.fontPinching, false); assert.equal(h.pane.fontPreviewSize, 0);
  assert.ok(h.calls.code.every(code => code.startsWith('window.terminalApi?.setAppearance(')), 'no reset, input or reconnect');
  assert.equal(h.calls.keyboard, 0); assert.equal(h.calls.focus, 0);
});

test('unchanged, repeated or invalid scale does not write preferences or compound rounding', () => {
  const h = terminalPaneHarness(); h.pane.startFontPinch();
  for (const scale of [1, 1.001, 0, NaN, Infinity, -1]) h.pane.updateFontPinch(scale);
  h.pane.finishFontPinch(); assert.equal(h.calls.saves.length, 0);
  h.pane.startFontPinch();
  for (let i = 0; i < 20; i++) h.pane.updateFontPinch(1.2);
  assert.equal(h.pane.fontPreviewSize, 17); h.pane.finishFontPinch(); assert.equal(h.saved().fontSize, 17);
});

test('gesture cancellation, pane changes, backgrounding and disposal retain the last chosen size exactly once', () => {
  for (const end of [h => h.pane.finishFontPinch(),
    h => { h.pane.visibleInWorkspace = false; h.pane.onVisibilityChanged(); },
    h => { h.pane.foreground = false; h.pane.onForegroundChanged(); },
    h => h.pane.aboutToDisappear()]) {
    const h = terminalPaneHarness(); h.pane.startFontPinch(); h.pane.updateFontPinch(1.5); end(h);
    h.pane.finishFontPinch(); h.flushFrames();
    assert.equal(h.saved().fontSize, 21); assert.equal(h.calls.saves.length, 1); assert.equal(h.pane.fontPinching, false);
    assert.equal(h.previews().at(-1).fontSize, 21);
  }
});

test('external preference changes cancel pending scale frames and cannot be overwritten on release', () => {
  const h = terminalPaneHarness(); h.pane.startFontPinch(); h.pane.updateFontPinch(1.5);
  h.pane.appearance = { fontId: 'fira-code', fontSize: 10 }; h.pane.syncAppearance();
  h.flushFrames(); h.pane.updateFontPinch(2); h.pane.finishFontPinch();
  assert.deepEqual(h.previews(), [{ fontId: 'fira-code', fontSize: 10 }]); assert.equal(h.calls.saves.length, 0);
});

test('failed saves preserve the visible draft with retry and explicit restore paths', () => {
  const h = terminalPaneHarness(); h.behavior.save = () => { throw Error('disk full'); };
  h.pane.startFontPinch(); h.pane.updateFontPinch(0.5); h.pane.finishFontPinch();
  assert.equal(h.saved().fontSize, 14); assert.equal(h.pane.fontPreviewSize, 8);
  assert.match(h.pane.fontSaveError, /保留/); assert.equal(h.previews().at(-1).fontSize, 8);
  h.behavior.save = () => {}; h.pane.saveFontPreview();
  assert.equal(h.saved().fontSize, 8); assert.equal(h.pane.fontSaveError, '');
  h.behavior.save = () => { throw Error('disk full'); };
  h.pane.startFontPinch(); h.pane.updateFontPinch(2); h.pane.finishFontPinch();
  assert.equal(h.pane.fontPreviewSize, 16); h.pane.syncAppearance();
  assert.equal(h.previews().at(-1).fontSize, 8); assert.equal(h.saved().fontSize, 8); assert.equal(h.pane.fontSaveError, '');
});

test('hidden, unpainted, background and connection forms cannot resize fonts; read-only terminal history can', () => {
  for (const disable of [h => { h.pane.visibleInWorkspace = false; }, h => { h.pane.active = false; },
    h => { h.pane.foreground = false; }, h => { h.pane.webPainted = false; }, h => { h.pane.webReady = false; },
    h => { h.pane.state.phase = 'auth'; }]) {
    const h = terminalPaneHarness(); disable(h); h.pane.startFontPinch(); h.pane.updateFontPinch(2); h.pane.finishFontPinch();
    assert.equal(h.calls.code.length, 0); assert.equal(h.calls.saves.length, 0);
  }
  const h = terminalPaneHarness(); h.pane.host.removed = true; h.pane.historyAvailable = true; h.pane.state.phase = 'closed';
  h.pane.startFontPinch(); h.pane.updateFontPinch(0.5); h.pane.finishFontPinch(); assert.equal(h.saved().fontSize, 8);
});
