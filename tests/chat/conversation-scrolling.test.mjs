import assert from 'node:assert/strict';
import { test } from 'node:test';
import { navigation, sources, TouchType, ScrollSource, ScrollState, task, harness, foreground, visible, readHistory } from '../helpers/conversation-pane-harness.mjs';

test('sidebar reflow coalesces visible row measurements into one frame without rebuilding messages', () => {
  const h = harness(); h.ready(); const messages = h.pane.displayedMessages;
  const rows = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));
  h.scroller.limit = 3600;
  for (let i = 0; i < 500; i++) h.pane.measureRow('first', rows[12 + i % 3].id, 100 + i);
  h.pane.viewportSizeChanged({ width: 380, height: 600 });
  assert.equal(h.timers.size, 1); assert.deepEqual(h.calls.scroll, []);
  h.flush(); assert.equal(h.scroller.offset, 3600); assert.equal(h.calls.scroll.length, 1);
  h.flush(); assert.equal(h.calls.scroll.length, 1);
  assert.equal(h.pane.displayedMessages, messages);
  rows.forEach((row, i) => assert.equal(h.pane.listData.getData(i), row));
});

test('hidden panes and invalid viewport sizes cannot reset reading position', () => {
  const h = harness(); h.ready(); h.pane.paneVisible = false;
  h.scroller.offset = 523; h.scroller.limit = 3000;
  h.pane.viewportSizeChanged({ height: 800 });
  for (const height of [0, -1, NaN, Infinity]) h.pane.viewportSizeChanged({ height });
  h.flush(); assert.equal(h.scroller.offset, 523); assert.deepEqual(h.calls.scroll, []);
  assert.equal(h.pane.scrollViewportHeight, 800);
});

test('foreground restores latest after layout without relying on new messages or changed dimensions', () => {
  const h = harness(); h.ready(); const messages = h.pane.displayedMessages;
  foreground(h, false); h.scroller.offset = 0;
  foreground(h, true); h.pane.onTaskChanged();
  h.scroller.isAtEnd = () => true; // Native end flag can still describe the pre-hide layout.
  h.flush(() => {
    assert.deepEqual(h.calls.scroll, [], 'restoration must not run before layout');
    h.scroller.offset = 0;
  });
  assert.equal(h.scroller.offset, h.scroller.limit);
  assert.equal(h.pane.followLatest, true); assert.equal(h.pane.displayedMessages, messages);
  assert.equal(h.calls.scroll.length, 1); h.flush(); assert.equal(h.calls.scroll.length, 1);
});

test('idle native callbacks cannot cancel foreground restoration or overwrite a saved reading anchor', () => {
  for (const following of [true, false]) {
    const h = harness(); h.ready(); if (!following) readHistory(h, 523);
    const anchor = h.pane.readingAnchorId;
    foreground(h, false); h.scroller.offset = 0; foreground(h, true);
    for (const offset of [0, 120]) {
      h.pane.userWillScroll(ScrollSource.OTHER_USER_INPUT, offset, ScrollState.Idle);
      h.pane.recordUserScroll(); h.pane.scrollStopped();
    }
    h.flush(); h.flush();
    assert.equal(h.pane.followLatest, following);
    assert.equal(h.pane.userScrolling, false);
    assert.ok(Math.abs(h.scroller.offset - (following ? h.scroller.limit : 523)) < 0.001);
    if (!following) assert.equal(h.pane.readingAnchorId, anchor);
  }
});

test('wheel and scrollbar input still supersede a pending foreground restore', () => {
  for (const source of [ScrollSource.OTHER_USER_INPUT, ScrollSource.SCROLL_BAR]) {
    const h = harness(); h.ready(); foreground(h, false); foreground(h, true);
    h.pane.userWillScroll(source, -100, ScrollState.Scroll);
    h.scroller.offset = 523; h.pane.recordUserScroll(); h.pane.scrollStopped(); h.flush();
    assert.equal(h.pane.followLatest, false); assert.equal(h.scroller.offset, 523);
    assert.deepEqual(h.calls.scroll, []);
  }
});

test('late foreground reflow checks the end position after native layout has updated it', () => {
  const h = harness(); h.ready(); foreground(h, false); foreground(h, true); h.flush();
  h.calls.scroll.length = 0;
  h.pane.measureRow('first', h.pane.listData.getData(14).id, 200);
  h.flush(() => { h.scroller.limit += 150; });
  assert.equal(h.scroller.offset, h.scroller.limit);
  assert.equal(h.pane.followLatest, true); assert.equal(h.calls.scroll.length, 1);
});

test('initial latest request skipped while hidden is replayed when the pane becomes visible', () => {
  const h = harness(); visible(h, false); h.open(); h.flush(); h.flush();
  assert.equal(h.scroller.offset, 0); assert.deepEqual(h.calls.scroll, []);
  visible(h, true); h.flush();
  assert.equal(h.scroller.offset, h.scroller.limit); assert.equal(h.pane.followLatest, true);
});

test('foreground restores the same historical row across hidden callbacks, output and fold reflow', () => {
  for (const width of [320, 800]) {
    const h = harness(); h.ready(); readHistory(h, 642);
    const row = h.pane.readingAnchorId, offset = h.pane.readingAnchorOffset;
    foreground(h, false); h.scroller.offset = 0;
    h.pane.visibleRowsChanged(0, 3); h.pane.scrollStopped();
    h.pane.userWillScroll(ScrollSource.FLING); // A late gesture callback must not unfreeze the saved position.
    h.pane.task.messages[9].text += '\nNew output'; h.pane.task.messages[9].content[0].text += '\nNew output'; h.pane.onTaskChanged(); h.flush(); h.flush();
    assert.equal(h.pane.readingAnchorId, row); assert.equal(h.pane.readingAnchorOffset, offset);
    assert.deepEqual(h.calls.scroll, []);
    foreground(h, true); h.scroller.positions.set(4, 700);
    h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.scrollStopped();
    h.flush(); h.flush();
    assert.equal(h.pane.readingAnchorId, row); assert.ok(Math.abs(h.scroller.offset - (700 + offset)) < 0.001);
    assert.equal(h.pane.followLatest, false); assert.equal(h.pane.hasUnseenOutput, true);
  }
});

test('background settles an interrupted drag using its last visible position, even without scroll-stop', () => {
  for (const atBottom of [true, false]) {
    const h = harness(); h.ready(); h.pane.userWillScroll(ScrollSource.DRAG);
    if (!atBottom) { h.scroller.offset = 523; h.pane.recordUserScroll(); }
    const expected = atBottom ? h.scroller.limit : 523;
    h.scroller.offset = 0; // Window teardown can invalidate geometry before the foreground watcher runs.
    foreground(h, false); assert.equal(h.pane.userScrolling, false);
    assert.equal(h.pane.followLatest, atBottom);
    foreground(h, true); h.flush(); h.flush();
    assert.ok(Math.abs(h.scroller.offset - expected) < 0.001);
  }
});

test('overlapping foreground and pane visibility changes restore once without saving hidden geometry', () => {
  const h = harness(); h.ready(); readHistory(h, 523);
  foreground(h, false); visible(h, false); h.scroller.offset = 0;
  foreground(h, true); h.pane.viewportSizeChanged({ height: 600 }); h.flush();
  assert.deepEqual(h.calls.scroll, []);
  visible(h, true); foreground(h, true); h.flush(); h.flush();
  assert.ok(Math.abs(h.scroller.offset - 523) < 0.001); assert.equal(h.calls.scroll.length, 1);
});

test('user navigation supersedes a pending foreground restore and stale callbacks cannot affect another session', () => {
  const h = harness(); h.ready(); foreground(h, false); h.scroller.offset = 0; foreground(h, true);
  readHistory(h, 300); h.flush();
  assert.equal(h.scroller.offset, 300); assert.deepEqual(h.calls.scroll, []);
  foreground(h, false); foreground(h, true);
  const stale = [...h.timers.values()];
  h.open(task('second')); h.flush(); readHistory(h, 700); h.calls.scroll.length = 0;
  stale.forEach(callback => callback()); h.flush();
  assert.equal(h.scroller.offset, 700); assert.equal(h.pane.followLatest, false);
  assert.deepEqual(h.calls.scroll, []);
});

test('hiding during navigation cancels preview and reappearance restores the original follow intent', () => {
  for (const following of [true, false]) {
    const h = harness(); h.ready(); if (!following) readHistory(h, 523);
    h.touch(TouchType.Down, [[7, 106]]); foreground(h, false); h.scroller.offset = 0;
    assert.equal(h.pane.navigationActive, false);
    foreground(h, true); h.flush();
    assert.equal(h.pane.followLatest, following);
    assert.ok(Math.abs(h.scroller.offset - (following ? h.scroller.limit : 523)) < 0.001);
  }
});

test('disappearing cancels pending restore frames and a surviving pane restores on reappearance', () => {
  const h = harness(); h.ready(); readHistory(h, 523);
  foreground(h, false); foreground(h, true); const stale = [...h.timers.values()];
  h.pane.aboutToDisappear(); h.scroller.offset = 0;
  stale.forEach(callback => callback()); h.flush(); assert.deepEqual(h.calls.scroll, []);
  h.pane.aboutToAppear(); h.flush();
  assert.ok(Math.abs(h.scroller.offset - 523) < 0.001); assert.equal(h.pane.followLatest, false);
});

test('resizing while reading or scrubbing never forces latest or changes unread state', () => {
  for (const mode of ['history', 'scrubbing', 'dragging']) {
    const h = harness(); h.ready(); h.scroller.offset = 523; h.pane.followLatest = false;
    h.pane.navigationActive = mode === 'scrubbing'; h.pane.userScrolling = mode === 'dragging';
    h.pane.viewportSizeChanged({ width: 400, height: 600 }); h.flush(); h.flush();
    assert.equal(h.scroller.offset, 523); assert.equal(h.pane.followLatest, false);
    assert.equal(h.pane.hasUnseenOutput, false); assert.deepEqual(h.calls.scroll, []);
  }
});

test('late Markdown height growth follows on the next frame while a history reader stays put', () => {
  const h = harness(); h.ready(); h.scroller.limit += 150;
  const row = h.pane.listData.getData(14);
  h.pane.measureRow('first', row.id, 200); h.flush();
  assert.equal(h.scroller.offset, 2150); assert.equal(h.calls.scroll.length, 1);
  h.pane.userWillScroll(ScrollSource.DRAG); h.scroller.offset = 1100; h.pane.scrollStopped();
  h.calls.scroll.length = 0; h.scroller.limit += 200;
  h.pane.measureRow('first', row.id, 400); h.flush();
  assert.equal(h.scroller.offset, 1100); assert.equal(h.pane.followLatest, false); assert.deepEqual(h.calls.scroll, []);
});

// Retain native list/scroller wiring: the controller harness cannot detect a scroll-container replacement.
test('history keeps indexed navigation and visible-position retention on the native lazy list', () => {
  const source = sources.get('ConversationPane');
  assert.match(source, /List\(\{ scroller: this.messageScroller \}\)/);
  assert.match(source, /LazyForEach\(this.listData/);
  assert.match(source, /maintainVisibleContentPosition\(true\)/);
  assert.doesNotMatch(source, /Scroll\(this.messageScroller\)|ForEach\(this.displayedMessages/);
});
