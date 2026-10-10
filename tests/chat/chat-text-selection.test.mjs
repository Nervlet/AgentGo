import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';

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
