import test from 'node:test';
import assert from 'node:assert/strict';
import { bindTerminalClipboard } from '../../packages/web-terminal/src/terminal-clipboard.js';
import { loadEts } from '../helpers/ets-loader.mjs';
import { flushTerminalTasks, terminalPaneHarness } from '../helpers/terminal-pane-harness.mjs';

function webTerminal() {
  let active = true, generation = 4, keyHandler, selectionHandler, domSelection, copyHandler;
  const writes = [], updates = [], inside = {}, outside = {};
  const root = { contains: node => node === inside, addEventListener: (_event, handler) => { copyHandler = handler; },
    ownerDocument: { getSelection: () => domSelection, addEventListener() {} } };
  const terminal = { selection: '', hasSelection() { return !!this.selection; }, getSelection() { return this.selection; },
    onSelectionChange: handler => { selectionHandler = handler; }, attachCustomKeyEventHandler: handler => { keyHandler = handler; } };
  const bridge = { copyTerminalSelection: (...args) => writes.push(args), terminalSelectionChanged: (...args) => updates.push(args) };
  const clipboard = bindTerminalClipboard(terminal, root, { active: () => active, generation: () => generation, bridge: () => bridge });
  return { terminal, clipboard, writes, updates, setActive: value => { active = value; generation++; clipboard.refresh(); },
    select(text) { terminal.selection = text; selectionHandler(); },
    selectDom(text, scoped) { domSelection = { isCollapsed: false, anchorNode: inside, focusNode: scoped ? inside : outside, toString: () => text }; clipboard.refresh(); },
    key(patch = {}) {
      let prevented = false;
      const pass = keyHandler({ type: 'keydown', key: 'c', ctrlKey: true, metaKey: false, altKey: false,
        preventDefault() { prevented = true; }, ...patch });
      return { pass, prevented };
    },
    copyEvent(isTrusted) {
      let prevented = false;
      copyHandler({ isTrusted, preventDefault() { prevented = true; }, stopImmediatePropagation() {} });
      return prevented;
    }
  };
}

test('Ctrl+C sends through xterm with no selection and copies only selected buffer text otherwise', () => {
  const h = webTerminal();
  assert.deepEqual(h.key(), { pass: true, prevented: false });
  const selected = '  中🙂\n  keep whitespace  ';
  h.select(selected);
  assert.deepEqual(h.updates, [[true, 4]]);
  assert.deepEqual(h.writes, [], 'selecting does not copy');
  assert.deepEqual(h.key({ altKey: true }), { pass: true, prevented: false });
  assert.deepEqual(h.key({ isComposing: true }), { pass: true, prevented: false });
  assert.deepEqual(h.key({ type: 'keyup' }), { pass: true, prevented: false });
  assert.deepEqual(h.key(), { pass: false, prevented: true });
  assert.deepEqual(h.key({ ctrlKey: false, metaKey: true }), { pass: false, prevented: true });
  assert.deepEqual(h.writes, [[selected, 4], [selected, 4]]);
});

test('Web copy handles a scoped native selection or a direct button request but not a hidden pane or a synthetic event', () => {
  const h = webTerminal();
  h.selectDom('outside', false);
  assert.equal(h.clipboard.copy(), false);
  h.selectDom('on screen', true);
  assert.equal(h.copyEvent(false), false);
  assert.equal(h.copyEvent(true), true);
  assert.equal(h.clipboard.copy(), true);
  assert.deepEqual(h.writes, [['on screen', 4], ['on screen', 4]]);
  h.setActive(false);
  assert.deepEqual(h.updates.at(-1), [false, 5]);
  assert.equal(h.clipboard.copy(), false);
  assert.equal(h.copyEvent(true), false);
});

test('native clipboard is plain text, same device only, and rejects invalid or giant input', async () => {
  const values = [];
  const pasteboard = {
    MIMETYPE_TEXT_PLAIN: 'text/plain', ShareOption: { LOCALDEVICE: 'local' },
    createData(mime, text) { return { mime, text, property: {}, getProperty() { return this.property; }, setProperty(value) { this.property = value; } }; },
    getSystemPasteboard: () => ({ setData: async value => values.push(value) })
  };
  const { writeTerminalSelection, TERMINAL_COPY_MAX_LENGTH } = loadEts('entry/src/main/ets/features/terminal/service/TerminalClipboard.ets', {
    '@kit.BasicServicesKit': { pasteboard }
  });
  await writeTerminalSelection('  \n你好 ');
  assert.equal(values[0].mime, 'text/plain');
  assert.equal(values[0].text, '  \n你好 ');
  assert.equal(values[0].property.shareOption, 'local');
  await assert.rejects(writeTerminalSelection(''));
  await assert.rejects(writeTerminalSelection('x'.repeat(TERMINAL_COPY_MAX_LENGTH + 1)));
  assert.equal(values.length, 1);
});

test('native selection copy is scoped to a visible current generation and keeps retained read-only history copyable', async () => {
  const h = terminalPaneHarness();
  const { pane, calls } = h;
  pane.state.generation = 8;
  pane.aboutToAppear();
  pane.bridge.terminalSelectionChanged(true, 7);
  assert.equal(pane.selectionAvailable, false);
  pane.bridge.terminalSelectionChanged(true, 8);
  assert.equal(pane.selectionAvailable, true);
  pane.requestSelectionCopy();
  assert.equal(calls.code.at(-1), 'window.terminalApi?.copySelection()');
  assert.deepEqual(calls.copied, []);
  pane.bridge.copyTerminalSelection('old session', 7);
  pane.visibleInWorkspace = false;
  pane.bridge.copyTerminalSelection('hidden', 8);
  pane.visibleInWorkspace = true;
  pane.foreground = false;
  pane.bridge.copyTerminalSelection('background', 8);
  assert.deepEqual(calls.copied, []);
  pane.foreground = true;
  pane.host = { removed: true };
  pane.historyAvailable = true;
  pane.state.phase = 'idle';
  pane.bridge.copyTerminalSelection('current history', 8);
  await flushTerminalTasks();
  assert.deepEqual(calls.copied, ['current history']);
  assert.equal(calls.toasts.length, 1);
  pane.aboutToDisappear();
  pane.bridge.copyTerminalSelection('retired view', 8);
  assert.equal(calls.copied.length, 1);
});

test('native clipboard failures stay inline and are not reported as success', async () => {
  const h = terminalPaneHarness();
  h.pane.state.generation = 2;
  h.pane.aboutToAppear();
  h.behavior.copy = async () => { throw Error('clipboard unavailable'); };
  h.pane.bridge.copyTerminalSelection('selection', 2);
  await flushTerminalTasks();
  assert.deepEqual(h.calls.toasts, []);
  assert.match(h.pane.notice, /复制失败/);
});
