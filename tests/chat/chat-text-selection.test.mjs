import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

test('native text selection in chat can copy to other apps on the same device', () => {
  for (const name of ['ConversationMessage', 'MarkdownBlockView', 'ConversationError', 'AgentConnectionPane']) {
    const source = readFileSync(new URL(`../../entry/src/main/ets/features/chat/components/${name}.ets`, import.meta.url), 'utf8');
    assert.match(source, /\.copyOption\(CopyOptions\.LocalDevice\)\s*\.attributeModifier\((?:this\.groupedSelection \? groupedSelectionCopy : )?localSelectionCopy\)/, name);
    assert.doesNotMatch(source, /\.copyOption\(CopyOptions\.(?:InApp|CROSS_DEVICE)\)/, name);
  }
});

function clipboardHarness(sdkApiVersion = 26, grouped = false) {
  const writes = [];
  const selectionModes = [];
  const property = { shareOption: 'default' };
  let onWillCopy;
  let fail = false;
  const pasteboard = {
    MIMETYPE_TEXT_PLAIN: 'text/plain', ShareOption: { LOCALDEVICE: 'local-device' },
    createData: (type, text) => ({ type, text, getProperty: () => property, setProperty(value) { this.property = value; } }),
    getSystemPasteboard: () => ({ setDataSync(data) {
      if (fail) throw Error('clipboard busy');
      writes.push({ type: data.type, text: data.text, shareOption: data.property.shareOption });
    } })
  };
  const { localSelectionCopy, groupedSelectionCopy, copySelectionAsPlainText } = loadEts('entry/src/main/ets/shared/components/LocalSelectionCopy.ets', {
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion }, pasteboard }
  }, { TextSelectableMode: { SELECTABLE_FOCUSABLE: 'focusable' } });
  const modifier = grouped ? groupedSelectionCopy : localSelectionCopy;
  modifier.applyNormalAttribute({
    textSelectable: mode => selectionModes.push(mode),
    onWillCopy: callback => { onWillCopy = callback; }
  });
  return { onWillCopy, copySelectionAsPlainText, writes, selectionModes, fail: () => { fail = true; } };
}

test('selectable text can take focus for native Ctrl+C across supported SDKs', () => {
  for (const version of [12, 25, 26]) assert.deepEqual(clipboardHarness(version).selectionModes, ['focusable']);
});

test('copying a native selection writes exactly the selected plain text and prevents a second native write', () => {
  const h = clipboardHarness();
  assert.equal(h.onWillCopy('  选中内容\n📋'), false);
  assert.deepEqual(h.writes, [{ type: 'text/plain', text: '  选中内容\n📋', shareOption: 'local-device' }]);
});

test('grouped children take focus but only the container writes the joined selection', () => {
  const h = clipboardHarness(26, true);
  assert.deepEqual(h.selectionModes, ['focusable']);
  assert.equal(h.onWillCopy, undefined);
  assert.equal(h.copySelectionAsPlainText('上一段结尾\n下一段开头'), false);
  assert.deepEqual(h.writes, [{ type: 'text/plain', text: '上一段结尾\n下一段开头', shareOption: 'local-device' }]);
});

test('older SDKs and an empty selection or failed write retain the native copy path', () => {
  assert.equal(clipboardHarness(25).onWillCopy, undefined);
  const h = clipboardHarness();
  assert.equal(h.onWillCopy(''), true);
  h.fail();
  assert.equal(h.onWillCopy('selected'), true);
  assert.deepEqual(h.writes, []);
});

function harness() {
  class TextController {
    calls = [];
    setTextSelection(start, end, options) {
      this.calls.push(['selection', start, end, options.menuPolicy]);
      this.onSelection?.(start, end);
    }
    closeSelectionMenu() { this.calls.push(['close']); }
  }
  return { TextController, ...loadEts('entry/src/main/ets/features/chat/service/ChatTextSelection.ets', {}, {
    TextController, MenuPolicy: { HIDE: 'hide' }
  }) };
}

test('virtualized text disposal does not dismiss grouped selection; only its owner can release it', () => {
  const { TextController, ChatTextSelection } = harness();
  const child = new TextController();
  let clearCount = 0;
  const clearGroup = () => { clearCount++; };
  ChatTextSelection.groupChanged(clearGroup, true);
  ChatTextSelection.changed(child, 0, 5);
  ChatTextSelection.release(child);
  ChatTextSelection.releaseGroup(() => assert.fail('stale owner'));
  assert.equal(ChatTextSelection.hasSelection(), true);
  assert.equal(clearCount, 0);
  assert.deepEqual(child.calls, []);
  ChatTextSelection.releaseGroup(clearGroup);
  ChatTextSelection.dismiss();
  assert.equal(ChatTextSelection.hasSelection(), false);
  assert.equal(clearCount, 1);
});

test('dismiss clears native selection and handles once even with synchronous native callbacks', () => {
  const { TextController, ChatTextSelection } = harness();
  const controller = new TextController();
  controller.onSelection = (start, end) => {
    ChatTextSelection.changed(controller, start, end);
    ChatTextSelection.dismiss();
  };
  ChatTextSelection.changed(controller, 3, 12);
  assert.deepEqual(controller.calls, [], 'Reading/selecting text must keep the copy menu available');
  ChatTextSelection.dismiss(); ChatTextSelection.dismiss();
  assert.deepEqual(controller.calls, [['selection', 0, 0, 'hide'], ['close']]);
});

test('stale deselection and teardown cannot dismiss another message or table cell selection', () => {
  const { ChatTextSelectionOwner, ChatTextSelection } = harness();
  const first = new ChatTextSelectionOwner(), second = new ChatTextSelectionOwner();
  const old = first.controller(), cell = second.controller('cell');
  first.changed('text', 0, 4); second.changed('cell', 8, 2);
  first.changed('text', -1, -1); first.dispose();
  assert.deepEqual(cell.calls, []);
  ChatTextSelection.dismiss();
  assert.deepEqual(old.calls, []);
  assert.deepEqual(cell.calls, [['selection', 0, 0, 'hide'], ['close']]);
});

test('node controllers are stable, independent, and released when a selected node disappears', () => {
  const { ChatTextSelectionOwner, ChatTextSelection } = harness();
  const owner = new ChatTextSelectionOwner();
  const a = owner.controller('cell-a'), b = owner.controller('cell-b');
  assert.equal(owner.controller('cell-a'), a); assert.notEqual(a, b);
  owner.changed('cell-b', 1, 5); owner.release('cell-a');
  assert.deepEqual(b.calls, []);
  owner.release('cell-b');
  assert.deepEqual(b.calls, [['selection', 0, 0, 'hide'], ['close']]);
  assert.notEqual(owner.controller('cell-b'), b);
  owner.dispose(); ChatTextSelection.dismiss();
  assert.equal(b.calls.length, 2);
});

test('older OS missing reset API still closes the native overlay, and released native nodes cannot block navigation', () => {
  for (const unavailable of [true, false]) {
    const { TextController, ChatTextSelection } = harness();
    const controller = new TextController();
    if (unavailable) controller.setTextSelection = undefined;
    else controller.setTextSelection = () => { throw Error('native node detached'); };
    ChatTextSelection.changed(controller, 0, 8);
    assert.doesNotThrow(() => ChatTextSelection.dismiss());
    assert.deepEqual(controller.calls, [['close']]);
    controller.closeSelectionMenu = () => { throw Error('native node detached'); };
    ChatTextSelection.changed(controller, 0, 8);
    assert.doesNotThrow(() => ChatTextSelection.dismiss());
  }
});

test('selection ownership can defer layout changes without closing the native menu', () => {
  const { TextController, ChatTextSelection } = harness(), controller = new TextController();
  assert.equal(ChatTextSelection.hasSelection(), false);
  ChatTextSelection.changed(controller, 0, 8); assert.equal(ChatTextSelection.hasSelection(), true);
  assert.deepEqual(controller.calls, []);
  ChatTextSelection.changed(controller, 1, 1); assert.equal(ChatTextSelection.hasSelection(), false);
  ChatTextSelection.changed(controller, 0, 8); ChatTextSelection.release(controller);
  assert.equal(ChatTextSelection.hasSelection(), false);
});

test('collapsed or invalid native selections release ownership', () => {
  for (const [start, end] of [[0, 0], [-1, -1], [-1, 8]]) {
    const { TextController, ChatTextSelection } = harness();
    const controller = new TextController();
    ChatTextSelection.changed(controller, 0, 8);
    ChatTextSelection.changed(controller, start, end);
    ChatTextSelection.dismiss();
    assert.deepEqual(controller.calls, []);
  }
});
