import assert from 'node:assert/strict';
import { test } from 'node:test';
import { presentationModel as presentation } from '../helpers/conversation-list-model.mjs';
import { navigation, sources, plain, TouchType, ScrollSource, task, harness, unreadPane, indexedTask, directory, foreground, visible, readHistory, diffTask } from '../helpers/conversation-pane-harness.mjs';

test('unread clears only when the actual reply body is visible, never from a selected title or earlier user message', () => {
  const h = unreadPane();
  h.pane.visibleRowsChanged(0, 0); h.flush(); assert.deepEqual(h.seen, []);
  h.pane.visibleRowsChanged(h.header, h.header); h.flush(); assert.deepEqual(h.seen, []);
  const before = h.calls.scroll.length;
  h.pane.visibleRowsChanged(h.body, h.body); h.flush();
  assert.deepEqual(h.seen, [[h.next.id, h.next.unreadReplyId]]);
  assert.equal(h.calls.scroll.length, before, 'marking read must not move the scroll position');
});

test('background, hidden panes, fork previews and unmeasured/off-screen lists never acknowledge unread replies', () => {
  for (const block of [h => { h.pane.branchForeground = false; }, h => { h.pane.paneVisible = false; },
    h => { h.pane.task = { ...h.next, forkDraft: { messageId: h.next.messages[0].id } }; },
    h => { h.pane.scrollViewportHeight = 0; }, h => { h.pane.lastVisible = -1; }]) {
    const h = unreadPane(); h.pane.visibleRowsChanged(h.body, h.body); block(h); h.flush();
    assert.deepEqual(h.seen, []);
  }
  const h = unreadPane(); h.pane.visibleRowsChanged(h.body, h.body);
  h.pane.paneVisible = false; h.pane.onPaneVisibilityChanged(); h.flush(); assert.deepEqual(h.seen, []);
  h.pane.paneVisible = true; h.pane.onPaneVisibilityChanged(); h.flush();
  assert.deepEqual(h.seen, [], 'visibility first restores the reading position after layout');
  h.flush();
  assert.deepEqual(h.seen, [[h.next.id, h.next.unreadReplyId]]);
});

test('foreground reading restoration precedes unread acknowledgement and ignores a suspended read callback', () => {
  const h = unreadPane(); readHistory(h, h.scroller.top(h.body));
  h.pane.visibleRowsChanged(h.body, h.body);
  const late = [...h.timers.values()]; foreground(h, false);
  h.scroller.offset = 0; late.forEach(callback => callback()); h.flush();
  assert.deepEqual(h.seen, []);
  foreground(h, true); h.pane.scheduleReplySeen();
  h.flush(() => assert.deepEqual(h.seen, [], 'no acknowledgement before the restored layout'));
  assert.equal(h.scroller.offset, h.scroller.top(h.body)); assert.deepEqual(h.seen, []);
  h.pane.visibleRowsChanged(h.body, h.body); h.flush();
  assert.deepEqual(h.seen, [[h.next.id, h.next.unreadReplyId]]);
});

test('late read callbacks cannot clear another task or survive component disposal', () => {
  const h = unreadPane(); h.pane.visibleRowsChanged(h.body, h.body);
  const stale = [...h.timers.values()]; h.open(task('another', 2));
  stale.forEach(callback => callback()); h.flush(); assert.deepEqual(h.seen, []);
  const disposed = unreadPane(); disposed.pane.visibleRowsChanged(disposed.body, disposed.body);
  const late = [...disposed.timers.values()]; disposed.pane.aboutToDisappear(); late.forEach(callback => callback());
  assert.deepEqual(disposed.seen, []);
});

test('a replacement unread reply waits for its own visible row rather than inheriting an earlier timer', () => {
  const h = unreadPane(); h.pane.visibleRowsChanged(h.body, h.body);
  const old = h.next.unreadReplyId; h.pane.task = { ...h.next, unreadReplyId: h.next.messages[1].id };
  h.pane.onTaskChanged(); h.flush(); h.flush(); assert.deepEqual(h.seen, []);
  assert.notEqual(old, h.pane.task.unreadReplyId);
  const firstBody = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => i).find(i =>
    h.pane.listData.getData(i).kind === 'markdown' && h.pane.listData.getData(i).messageId === h.pane.task.unreadReplyId);
  h.pane.visibleRowsChanged(firstBody, firstBody); h.flush();
  assert.deepEqual(h.seen, [[h.next.id, h.pane.task.unreadReplyId]]);
});

test('viewport shading and scrubbing preserve equally spaced slots while jumping still reaches every turn', () => {
  const h = harness(); h.open(task('dense', 101)); h.flush();
  for (const height of [160, 280, 412, 900]) {
    h.rail.trackHeight = height;
    const slots = plain(h.rail.ticks()), positions = slots.map(slot => h.rail.tickSlotY(slot));
    assert.ok(slots.length <= 80);
    const gap = (height - 12) / (slots.length - 1);
    for (let index = 1; index < positions.length; index++) assert.ok(Math.abs(positions[index] - positions[index - 1] - gap) < 1e-8);
    for (const active of [0, 1, 28, 73, 100]) {
      h.rail.activeIndex = active;
      h.rail.visibleEndIndex = Math.min(100, active + 3);
      assert.deepEqual(plain(h.rail.ticks()), slots, 'selection cannot move or replace a tick');
      assert.ok(slots.some(slot => h.rail.visibleTick(slot)), 'a valid viewport always highlights an existing tick');
    }
    h.touch(TouchType.Down, [[1, 6 + 73 / 100 * (height - 12)]]);
    assert.equal(h.rail.selectedIndex(), 73);
    assert.equal(slots.filter(slot => h.rail.previewTick(slot)).length, 1);
    assert.deepEqual(plain(h.rail.ticks()), slots);
    h.touch(TouchType.Up, [[1, 6 + 73 / 100 * (height - 12)]]);
    assert.equal(h.calls.jump.at(-1), 'anchor-dense-user-73');
  }
  h.syncRail(); h.rail.jumpToFirst();
  assert.equal(h.calls.jump.at(-1), 'anchor-dense-user-0');
  const count = h.calls.jump.length;
  h.rail.loading = true; h.rail.jumpToFirst(); assert.equal(h.calls.jump.length, count);
  h.rail.loading = false; h.rail.busy = true; h.rail.jumpToFirst(); assert.equal(h.calls.jump.length, count);
});

test('scrubbing expands neighboring ticks symmetrically without moving the viewport and cancellation restores its range', () => {
  const h = harness(); h.open(task('focus', 20)); h.flush();
  h.pane.visibleRowsChanged(h.pane.listData.messageIndex('focus-user-2'), h.pane.listData.messageIndex('focus-user-5') - 1); h.syncRail();
  const slots = plain(h.rail.ticks()), widths = slots.map(slot => h.rail.tickWidth(slot));
  const opacity = slots.map(slot => h.rail.tickOpacity(slot)), positions = slots.map(slot => h.rail.tickSlotY(slot));
  h.calls.scroll.length = 0;
  const at = turn => 6 + turn / 19 * (h.rail.trackHeight - 12);
  h.touch(TouchType.Down, [[1, at(10)]]);
  for (let distance = 0; distance < 4; distance++) {
    assert.ok(h.rail.tickWidth(10 + distance) > h.rail.tickWidth(11 + distance));
    assert.ok(h.rail.tickOpacity(10 + distance) > h.rail.tickOpacity(11 + distance));
    assert.equal(h.rail.tickWidth(10 - distance), h.rail.tickWidth(10 + distance));
    assert.equal(h.rail.tickOpacity(10 - distance), h.rail.tickOpacity(10 + distance));
  }
  assert.deepEqual(slots.map(slot => h.rail.tickSlotY(slot)), positions);
  assert.deepEqual(h.calls.scroll, [], 'the expanded focus only previews; it cannot scroll the conversation');
  h.touch(TouchType.Move, [[1, at(13)]]);
  assert.equal(h.rail.previewAnchor().messageId, 'focus-user-13');
  assert.ok(h.rail.tickWidth(13) > h.rail.tickWidth(10));
  for (const slot of slots) assert.ok(h.rail.tickWidth(slot) > 0 && h.rail.tickWidth(slot) <= 33);
  h.touch(TouchType.Cancel, [[1, at(13)]]);
  assert.deepEqual(slots.map(slot => h.rail.tickWidth(slot)), widths);
  assert.deepEqual(slots.map(slot => h.rail.tickOpacity(slot)), opacity);
  assert.equal(h.calls.jump.length, 0);
  for (const turn of [0, 19]) {
    h.touch(TouchType.Down, [[1, at(turn)]]);
    assert.equal(h.rail.previewAnchor().messageId, 'focus-user-' + turn);
    assert.equal(h.rail.tickWidth(turn), Math.max(...slots.map(slot => h.rail.tickWidth(slot))));
    h.touch(TouchType.Cancel, [[1, at(turn)]]);
  }
});

test('the viewport highlights all intersecting turns, including reply tails, without counting Markdown rows as turns', () => {
  const h = harness(); h.open(task('range', 20)); h.flush(); h.measure(); h.flush();
  const user = index => h.pane.listData.messageIndex('range-user-' + index);
  h.pane.visibleRowsChanged(user(2), user(5) - 1); h.syncRail();
  assert.equal(h.pane.activeAnchor, 2); assert.equal(h.pane.visibleAnchorEnd, 4);
  assert.deepEqual(plain(h.rail.ticks().filter(slot => h.rail.visibleTick(slot))), [2, 3, 4]);
  const reply = h.pane.listData.messageIndex('range-assistant-2');
  h.pane.visibleRowsChanged(reply + 1, user(3) - 1); h.syncRail();
  assert.deepEqual(plain(h.rail.ticks().filter(slot => h.rail.visibleTick(slot))), [2], 'only the previous reply tail is visible');
  h.pane.visibleRowsChanged(reply + 1, user(3)); h.syncRail();
  assert.deepEqual(plain(h.rail.ticks().filter(slot => h.rail.visibleTick(slot))), [2, 3], 'a partially visible next question counts');
  h.pane.visibleRowsChanged(h.pane.listData.totalCount(), h.pane.listData.totalCount()); h.syncRail();
  assert.deepEqual(plain(h.rail.ticks().filter(slot => h.rail.visibleTick(slot))), [], 'footer alone does not invent visible turns');
  h.open(task('different', 20)); h.syncRail();
  assert.equal(h.rail.visibleEndIndex, -1, 'another conversation cannot inherit the previous viewport');
});

test('right-edge preview opens left within narrow and wide conversation panes', () => {
  const { rail } = harness();
  for (const width of [160, 280, 320, 390, 720, 1000]) {
    rail.availableWidth = width;
    const railLeft = width - 44;
    const previewLeft = railLeft + rail.previewLeft();
    const previewRight = previewLeft + rail.previewWidth();
    assert.ok(previewLeft >= 8, 'preview stays inside the conversation');
    assert.equal(previewRight, railLeft - 4, 'preview cannot cover the scrub target');
    assert.ok(rail.previewWidth() <= 284);
  }
});

test('scrubbing previews the selected turn without moving chat and release jumps to its measured position', () => {
  const h = harness(); h.ready();
  h.touch(TouchType.Down, [[7, 6]]);
  assert.equal(h.rail.previewAnchor().label, 'Question 0');
  h.touch(TouchType.Move, [[7, 206]]);
  assert.equal(h.rail.previewAnchor().preview, 'Answer 2');
  assert.equal(h.rail.selectedIndex(), 2);
  assert.equal(h.pane.followLatest, false);
  assert.deepEqual(h.calls.scroll, []);
  assert.equal(h.timers.size, 0);
  h.touch(TouchType.Up, [[7, 306]]);
  assert.equal(h.rail.previewId, '');
  assert.equal(h.calls.begin, 1);
  assert.deepEqual(h.calls.jump, ['anchor-first-user-3']);
  assert.deepEqual(h.calls.scroll, [{ kind: 'index', index: h.pane.listData.messageIndex('first-user-3'), align: 'start' }]);
  assert.equal(h.pane.activeAnchor, 3);
  assert.equal(h.pane.followByTask.get('first'), false);
  assert.deepEqual(plain(h.pane.readingPositions.get('first')), { rowId: 'first:first-user-3:message', offset: 0 });
  assert.ok(h.calls.dismiss >= 2, 'preview and jump dismiss native text selection');
});

test('cancel restores the original follow preference; an old-history reader remains stationary', () => {
  for (const following of [true, false]) {
    const h = harness(); h.ready(); h.pane.followLatest = following; h.scroller.offset = 500;
    h.touch(TouchType.Down, [[3, 106]]);
    h.pane.onAgentContentChanged();
    assert.equal(h.pane.hasUnseenOutput, true);
    h.touch(TouchType.Cancel, []);
    assert.equal(h.pane.navigationActive, false);
    assert.equal(h.pane.followLatest, following);
    assert.equal(h.rail.previewId, '');
    assert.equal(h.calls.cancel, 1);
    h.flush();
    assert.deepEqual(h.calls.scroll, following ? [{ kind: 'index', index: h.pane.listData.totalCount(), align: 'end' }] : []);
    assert.equal(h.pane.hasUnseenOutput, !following);
    h.rail.cancelPreview(); assert.equal(h.calls.cancel, 1, 'repeated lifecycle cancellation is idempotent');
  }
});

test('streaming output cannot pull a reader or an active preview to latest; explicit latest restores following', () => {
  const h = harness(); h.ready();
  h.touch(TouchType.Down, [[1, 106]]);
  h.pane.task.messages.at(-1).text += ' streaming'; h.pane.task.messages.at(-1).content[0].text += ' streaming'; h.pane.onTaskChanged();
  h.flush(); assert.deepEqual(h.calls.scroll, []);
  h.touch(TouchType.Up, [[1, 106]]); h.calls.scroll.length = 0;
  h.pane.task.messages.at(-1).text += ' more'; h.pane.task.messages.at(-1).content[0].text += ' more'; h.pane.onTaskChanged();
  h.flush(); assert.deepEqual(h.calls.scroll, []);
  assert.equal(h.pane.hasUnseenOutput, true);
  h.pane.jumpToLatest(); h.flush();
  assert.equal(h.pane.followLatest, true); assert.equal(h.pane.hasUnseenOutput, false);
  assert.equal(h.pane.followByTask.get('first'), true);
  assert.deepEqual(h.calls.scroll, [{ kind: 'index', index: h.pane.listData.totalCount(), align: 'end' }]);
  h.calls.scroll.length = 0; h.scroller.limit += 100; h.pane.onAgentContentChanged(); h.flush();
  assert.deepEqual(h.calls.scroll, [{ kind: 'index', index: h.pane.listData.totalCount(), align: 'end' }]);
});

test('starting preview cancels already queued stream scrolling and unavailable anchors restore following', () => {
  const h = harness(); h.ready(); h.pane.onAgentContentChanged();
  assert.equal(h.timers.size, 1);
  h.touch(TouchType.Down, [[1, 106]]); h.flush();
  assert.deepEqual(h.calls.scroll, []);
  h.pane.listData.messageIndexes.delete('first-user-1');
  h.touch(TouchType.Up, [[1, 106]]); h.flush();
  assert.equal(h.pane.followLatest, true);
  assert.deepEqual(h.calls.scroll, [], 'restoring following at the existing bottom need not scroll again');
});

test('only the initiating finger can move or commit a preview, and Cancel abandons it', () => {
  const h = harness(); h.ready();
  h.touch(TouchType.Down, []); assert.equal(h.calls.begin, 0);
  h.touch(TouchType.Down, [[4, 106]]);
  h.touch(TouchType.Down, [[8, 406]]);
  h.touch(TouchType.Move, [[8, 406]]); h.touch(TouchType.Up, [[8, 406]]);
  assert.equal(h.rail.previewId, 'anchor-first-user-1'); assert.equal(h.calls.begin, 1);
  assert.deepEqual(h.calls.jump, []); assert.deepEqual(h.calls.scroll, []);
  h.touch(TouchType.Move, [[8, 406], [4, -20]]);
  assert.equal(h.rail.previewId, 'anchor-first-user-0');
  h.touch(TouchType.Cancel, []); h.touch(TouchType.Up, [[4, 406]]);
  assert.deepEqual(h.calls.jump, []); assert.equal(h.calls.cancel, 1);
});

test('out-of-bounds scrubbing reaches both ends without creating a non-existent anchor', () => {
  const h = harness(); h.ready();
  h.touch(TouchType.Down, [[1, -100]]);
  assert.equal(h.rail.previewId, h.pane.anchors[0].id);
  h.touch(TouchType.Move, [[1, 10000]]);
  assert.equal(h.rail.previewId, h.pane.anchors.at(-1).id);
  h.touch(TouchType.Up, [[1, 10000]]);
  assert.deepEqual(h.calls.jump, [h.pane.anchors.at(-1).id]);
});

test('empty history cancels safely instead of jumping on release', () => {
  const h = harness(); h.open(task('empty', 0)); h.flush(); h.calls.scroll.length = 0;
  h.touch(TouchType.Down, [[1, 206]]); assert.equal(h.rail.previewAnchor(), undefined);
  h.touch(TouchType.Up, [[1, 206]]);
  assert.deepEqual(h.calls.jump, []); assert.equal(h.calls.cancel, 1);
  assert.equal(h.pane.followLatest, true);
});

test('width or either sidebar change cancels the preview through the production context watcher', () => {
  for (const property of ['historyWidth', 'projectsVisible', 'toolsVisible']) {
    for (const following of [true, false]) {
      const h = harness(); h.ready(); h.pane.followLatest = following;
      h.touch(TouchType.Down, [[2, 206]]);
      h.pane[property] = property === 'historyWidth' ? 390 : true; h.syncRail();
      assert.equal(h.rail.previewId, '', property);
      assert.equal(h.calls.cancel, 1, property);
      assert.equal(h.pane.followLatest, following, property);
      h.touch(TouchType.Up, [[2, 206]]);
      assert.deepEqual(h.calls.jump, [], property + ' cannot commit a stale gesture after relayout');
    }
  }
});

test('switching sessions cancels previews and restores each session offset and follow preference', () => {
  const h = harness(); const first = h.open(); h.flush(); h.measure();
  h.scroller.offset = 523; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  h.touch(TouchType.Down, [[4, 106]]);
  const second = h.open(task('second')); h.flush();
  assert.equal(h.rail.previewId, ''); assert.equal(h.pane.navigationActive, false);
  assert.equal(h.pane.followLatest, true); assert.equal(h.scroller.offset, h.scroller.limit);
  assert.equal(h.pane.listData.messageIndex('first-user-1'), -1, 'previous session indexes must be discarded');
  assert.equal(h.pane.readingPositions.get(first.id).offset, 123);
  assert.equal(h.pane.followByTask.get(first.id), false);
  h.scroller.offset = 915; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  h.open(first); h.flush();
  assert.equal(h.pane.followLatest, false); assert.equal(h.scroller.offset, 523);
  h.open(second); h.flush();
  assert.equal(h.pane.followLatest, false); assert.equal(h.scroller.offset, 915);
  h.touch(TouchType.Up, [[4, 206]]); assert.deepEqual(h.calls.jump, []);
});

test('a prior session scroll timer cannot restore its offset into the next session', () => {
  const h = harness(); h.ready();
  h.pane.followLatest = false; h.pane.scheduleScroll();
  const staleCallback = [...h.timers.values()][0];
  const offset = h.scroller.top(h.pane.listData.indexOf('first:first-assistant-1:0:md:0-paragraph-0')) + 77;
  h.pane.readingPositions.set('second', { rowId: 'second:second-assistant-1:0:md:0-paragraph-0', offset: 77 }); h.pane.followByTask.set('second', false);
  h.open(task('second'));
  assert.equal(h.timers.size, 2, 'switch replaces the old scroll timer and starts an auxiliary baseline batch');
  assert.equal([...h.timers.values()].includes(staleCallback), false);
  h.flush(); assert.equal(h.scroller.offset, offset);
  h.calls.scroll.length = 0;
  staleCallback();
  assert.deepEqual(h.calls.scroll, []); assert.equal(h.scroller.offset, offset);
});

test('user scroll completion updates following, while programmatic completion never changes the preference', () => {
  const h = harness(); h.ready();
  for (const source of [ScrollSource.SCROLLER, ScrollSource.SCROLLER_ANIMATION, ScrollSource.EDGE_EFFECT]) {
    h.pane.followLatest = false; h.scroller.offset = h.scroller.limit;
    h.pane.userWillScroll(source); h.pane.scrollStopped(); assert.equal(h.pane.followLatest, false);
  }
  h.pane.hasUnseenOutput = true; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  assert.equal(h.pane.followLatest, true); assert.equal(h.pane.hasUnseenOutput, false);
  h.scroller.offset = 500; h.pane.userWillScroll(ScrollSource.FLING); h.pane.scrollStopped();
  assert.equal(h.pane.followLatest, false); assert.equal(h.pane.readingPositions.get('first').offset, 100);
});

test('history pagination prepends or appends without jumping away from the saved visible row', async () => {
  for (const direction of ['before','after']) for (const following of [true,false]) {
    const h=harness();h.ready();readHistory(h,523);h.pane.followLatest=following;
    const rowId=h.pane.listData.getData(h.pane.firstVisible).id;
    const offset=-h.scroller.getItemRect(h.pane.firstVisible + 1).y;
    h.calls.scroll.length=0;
    h.pane.onHistory=async()=>{
      assert.equal(h.pane.followLatest,false,'following must stop before parent props prepend messages');
      const page=task('page',2).messages,previous=h.pane.task;
      h.pane.task={...previous,messages:direction==='before'?page.concat(previous.messages):previous.messages.concat(page)};
      h.pane.onTaskChanged();
    };
    await h.pane.loadHistory(direction);h.flush();
    const index=h.pane.listData.indexOf(rowId);
    assert.equal(h.pane.readingAnchorId,rowId);assert.equal(h.pane.readingAnchorOffset,offset);
    assert.equal(h.scroller.offset,h.scroller.top(index)+offset);assert.equal(h.pane.followLatest,false);
    assert.ok(!h.calls.scroll.some(call=>call.kind==='edge'||call.align==='end'));
    if(direction==='before')assert.equal(h.pane.hasUnseenOutput,false,'older content is not a new reply');
  }
});

test('deferred parent props after a history promise settles retain the anchor and do not report old messages as new output',async()=>{
 const h=harness();h.ready();readHistory(h,523);const rowId=h.pane.readingAnchorId,previous=h.pane.task;
 h.pane.onHistory=async()=>{};await h.pane.loadHistory('before');h.flush();
 h.pane.task={...previous,messages:task('deferred-old',2).messages.concat(previous.messages)};h.pane.onTaskChanged();h.flush();h.flush();
 assert.equal(h.pane.readingAnchorId,rowId);assert.equal(h.pane.hasUnseenOutput,false);assert.equal(h.pane.followLatest,false);
 const row=h.pane.listData.indexOf(rowId);assert.equal(h.scroller.offset,h.scroller.top(row)+h.pane.readingAnchorOffset);
});

test('loading the question of a partial leading turn keeps its mounted process, details and reading row',async()=>{
 const h=harness(),full=diffTask('partial-turn'),source={...full,messages:full.messages.slice(1)};
 h.open(source);h.flush();const process=h.pane.displayedMessages[0];assert.equal(process.kind,'process');
 h.pane.toggleProcess(process);process.items[0].expanded=true;h.pane.contentDisclosureChanged();
 readHistory(h,23);const rowId=h.pane.readingAnchorId;
 h.pane.onHistory=async()=>{h.pane.task=full;h.pane.onTaskChanged();};
 await h.pane.loadHistory('before');h.flush();
 assert.equal(h.pane.displayedMessages[1],process);assert.equal(process.expanded,true);assert.equal(process.items[0].expanded,true);
 assert.equal(h.pane.readingAnchorId,rowId);assert.ok(h.pane.listData.indexOf(rowId)>=0);
 h.open(task('different',1));h.flush();h.open(full);h.flush();
 assert.equal(h.pane.displayedMessages[1].id,process.id);assert.equal(h.pane.displayedMessages[1].expanded,true);
});

test('live output received with an older page remains below it and notifies the reader without forcing latest',async()=>{
 const h=harness();h.ready();readHistory(h,523);const rowId=h.pane.readingAnchorId;
 h.pane.onHistory=async()=>{
  const previous=h.pane.task;
  h.pane.task={...previous,messages:task('older',1).messages.concat(previous.messages,task('live',1).messages)};
  h.pane.onTaskChanged();
 };
 await h.pane.loadHistory('before');h.flush();
 assert.equal(h.pane.readingAnchorId,rowId);assert.equal(h.pane.followLatest,false);assert.equal(h.pane.hasUnseenOutput,true);
 assert.equal(h.pane.task.messages.at(-1).id,'live-assistant-0');
});

test('only an explicit latest request follows the tail; failed and stale history callbacks preserve the current task',async()=>{
 const h=harness();h.ready();readHistory(h,523);h.pane.onHistory=async()=>{};
 await h.pane.loadHistory('latest');h.flush();assert.equal(h.pane.followLatest,true);assert.equal(h.pane.readingAnchorId,'');
 readHistory(h,523);const rowId=h.pane.readingAnchorId;h.pane.onHistory=async()=>{throw Error('Download failed');};
 await h.pane.loadHistory('before');assert.equal(h.pane.readingAnchorId,rowId);assert.equal(h.pane.historyError,'Download failed');
 let release;h.pane.onHistory=()=>new Promise(resolve=>{release=resolve;});
 const pending=h.pane.loadHistory('latest');h.open(task('other',1));h.flush();h.calls.scroll.length=0;release();await pending;
 assert.equal(h.pane.task.id,'other');assert.deepEqual(h.calls.scroll,[]);assert.equal(h.pane.historyLoading,false);
 const disposed=h.pane.loadHistory('before');h.pane.aboutToDisappear();release();await disposed;
 assert.equal(h.pane.historyLoading,false);
});

test('paginated conversations show and retain navigation even when the current page has fewer than twenty user turns',()=>{
 for(const cursor of ['before','after']){
  const h=harness();const first=h.open(task('paged',3));h.flush();
  h.pane.history={[cursor]:'native-cursor',total:300};h.pane.onHistoryChanged();
  h.pane.historyHeight=600;h.pane.contentHeight=200;h.pane.scheduleMeasurements();h.flush();
  assert.equal(h.pane.showNavigator(),true,'a compact current page does not represent the height of the whole history');
  first.messages=task('paged',1).messages;h.open(first);h.flush();assert.equal(h.pane.showNavigator(),true);
  for(const width of [320,900,320]){h.pane.historyWidth=width;h.pane.historyHeight=400;h.pane.scheduleMeasurements();h.flush();assert.equal(h.pane.showNavigator(),true);}
  h.open({...first,forkDraft:{messageId:first.messages[0].id}});h.flush();assert.equal(h.pane.showNavigator(),false);
  h.open(first);h.flush();assert.equal(h.pane.showNavigator(),true,'fork cancellation restores the latched rail');
  h.pane.history=undefined;h.pane.onHistoryChanged();assert.equal(h.pane.showNavigator(),false,'actually cleared history is ineligible');
 }
});

test('the rail covers the whole conversation, maps partial leading replies and jumps to an unloaded question',async()=>{
 const h=harness(),full=indexedTask();let reads=0,jumps=[];
 h.pane.agentConnected=true;h.pane.history={before:'entry-91',total:120,revision:'r'};
 h.pane.onNavigation=async()=>{reads++;return directory(full);};h.open({...full,messages:full.messages.slice(91)});
 await new Promise(setImmediate);h.flush();h.flush();
 assert.equal(h.pane.anchors.length,60);assert.equal(h.pane.navigationReady,true);assert.equal(reads,1);
 h.pane.visibleRowsChanged(0,3);assert.equal(h.pane.activeAnchor,45,'partial answer belongs to the preceding global question');
 assert.equal(h.pane.visibleAnchorEnd,46,'the viewport includes the next partly visible global question');
 h.pane.onHistory=async(_id,direction,entry)=>{
  jumps.push([direction,entry]);h.pane.history={after:'entry-19',total:120,revision:'r'};
  h.pane.task={...full,messages:full.messages.slice(0,20)};h.pane.onTaskChanged();
 };
 h.pane.jumpToAnchor(h.pane.anchors[0].id);await new Promise(setImmediate);h.flush();h.flush();
 assert.deepEqual(jumps,[['around','entry-0']]);assert.equal(h.pane.task.messages.length,20);
 assert.equal(h.pane.anchors.length,60);assert.equal(reads,1);assert.equal(h.pane.followLatest,false);
 assert.equal(h.pane.readingAnchorId,h.pane.listData.getData(0).id);assert.equal(h.pane.pendingNavigationEntry,'');
});

test('an introductory directory entry remains reachable when its text is inside a collapsed process',async()=>{
 const h=harness(),full=indexedTask('intro');
 const intro=[{id:'intro-1',piEntryId:'intro-1',runId:'intro-run',role:'assistant',text:'Welcome',time:'09:00',content:[{type:'text',text:'Welcome'}],status:'completed'},
  {id:'intro-2',piEntryId:'intro-2',runId:'intro-run',role:'assistant',text:'Ready',time:'09:00',content:[{type:'text',text:'Ready'}],status:'completed'}];
 h.pane.agentConnected=true;h.pane.history={before:'entry-80',total:122,revision:'r'};
 h.pane.onNavigation=async()=>{const index=directory(full);index.anchors.unshift({piEntryId:'intro-1',messageIndex:0,role:'assistant',text:'Welcome',preview:'Ready',createdAt:'2026-10-01T09:00:00Z'});
  index.anchors.slice(1).forEach(anchor=>{anchor.messageIndex+=2;});index.total++;index.nextOffset++;return index;};
 h.open({...full,messages:full.messages.slice(80)});await new Promise(setImmediate);h.flush();
 h.pane.onHistory=async()=>{h.pane.history={after:'entry-7',total:122,revision:'r'};h.pane.task={...full,messages:intro.concat(full.messages.slice(0,8))};h.pane.onTaskChanged();};
 h.pane.jumpToAnchor(h.pane.anchors[0].id);await new Promise(setImmediate);h.flush();h.flush();
 assert.equal(h.pane.pendingNavigationEntry,'');assert.equal(h.pane.activeAnchor,0);
 assert.equal(h.pane.listData.getData(h.pane.firstVisible).message.kind,'process');
});

test('directory and distant jump completions ignore switched tasks and deferred props finish only at their target',async()=>{
 const h=harness(),full=indexedTask();let resolveIndex;
 h.pane.agentConnected=true;h.pane.history={before:'entry-80',total:120,revision:'r'};
 h.pane.onNavigation=()=>new Promise(resolve=>{resolveIndex=resolve;});h.open({...full,messages:full.messages.slice(80)});
 const oldIndex=resolveIndex;h.pane.history=undefined;h.open(task('other',1));oldIndex(directory(full));await new Promise(setImmediate);
 assert.equal(h.pane.navigationReady,false);assert.equal(h.pane.anchors.length,1);
 h.pane.history={before:'entry-80',total:120,revision:'r'};
 h.pane.onNavigation=async()=>directory(full);h.open({...full,messages:full.messages.slice(80)});await new Promise(setImmediate);h.flush();
 h.pane.onHistory=async()=>{};h.pane.jumpToAnchor(h.pane.anchors[10].id);await new Promise(setImmediate);h.flush();
 assert.equal(h.pane.pendingNavigationEntry,'entry-20');assert.equal(h.pane.followLatest,false);
 h.pane.history={before:'entry-12',after:'entry-31',total:120,revision:'r'};
 h.pane.task={...full,messages:full.messages.slice(12,32)};h.pane.onTaskChanged();h.flush();h.flush();
 assert.equal(h.pane.pendingNavigationEntry,'');assert.equal(h.pane.activeAnchor,10);
 assert.equal(h.pane.readingAnchorId,h.pane.listData.getData(h.pane.listData.messageIndex(full.messages[20].id)).id);
});

test('edge paging follows user direction once per cursor, preserves position, and never auto-loads on open or reflow',async()=>{
 for(const direction of ['before','after']){
  const h=harness();h.ready();h.pane.agentConnected=true;h.pane.history={[direction]:'cursor',total:100};
  const requests=[];let release;
  h.pane.onHistory=(_id,requested)=>{requests.push(requested);return new Promise(resolve=>{release=resolve;});};
  h.pane.scheduleMeasurements();h.pane.scheduleEdgeHistory();h.flush();assert.deepEqual(requests,[]);
  h.scroller.offset=direction==='before'?0:h.scroller.limit;
  h.pane.firstVisible=direction==='before'?0:50;h.pane.lastVisible=h.pane.listData.totalCount()-1;
  h.pane.userWillScroll(ScrollSource.SCROLLER,direction==='before'?-20:20);h.flush();assert.deepEqual(requests,[]);
  h.pane.userWillScroll(ScrollSource.DRAG,direction==='before'?20:-20);h.pane.checkEdgeHistory();assert.deepEqual(requests,[]);
  h.pane.userWillScroll(ScrollSource.DRAG,direction==='before'?-20:20);h.pane.checkEdgeHistory();h.pane.checkEdgeHistory();
  assert.deepEqual(requests,[direction]);const reading=h.pane.readingAnchorId;
  h.pane.historyPresentationPending=false;release();await new Promise(setImmediate);h.pane.checkEdgeHistory();
  assert.deepEqual(requests,[direction],'unchanged cursors must not reload repeatedly');assert.equal(h.pane.readingAnchorId,reading);
  h.pane.scrollStopped();assert.equal(h.pane.followLatest,false,'loaded window end is not the actual latest while newer history exists or geometry is away');
 }
});

test('short collapsed pages retain native edge gestures and explicit keyboard/mouse paging actions',async()=>{
 const source=sources.get('ConversationPane');
 assert.match(source,/\.edgeEffect\(EdgeEffect.Spring, \{ alwaysEnabled: true \}\)/);
 assert.match(source,/actionId: 'conversation-load-' \+ direction/);
 assert.match(source,/onAction: \(\) => \{ this.loadHistory\(direction\); \}/);
 for(const direction of ['before','after']){
  const h=harness();h.open(task('compact',1));h.flush();h.pane.agentConnected=true;
  h.pane.history={[direction]:'compact-cursor',total:300};h.pane.historyHeight=900;h.pane.contentHeight=200;
  h.scroller.limit=0;h.pane.firstVisible=0;h.pane.lastVisible=h.pane.listData.totalCount()-1;
  const requests=[];h.pane.onHistory=async(_id,requested)=>{requests.push(requested);};
  h.pane.userWillScroll(ScrollSource.DRAG,direction==='before'?-10:10);h.pane.checkEdgeHistory();
  await new Promise(setImmediate);assert.deepEqual(requests,[direction]);
 }
});
test('edge paging stops after failure, retries explicitly and cannot fetch from a hidden or forked pane',async()=>{
 const h=harness();h.ready();h.pane.agentConnected=true;h.pane.history={before:'cursor',total:100};
 let requests=0;h.pane.onHistory=async()=>{requests++;throw Error('Connection interrupted');};
 h.pane.firstVisible=0;h.pane.userWillScroll(ScrollSource.DRAG,-20);h.pane.checkEdgeHistory();await new Promise(setImmediate);
 h.pane.checkEdgeHistory();assert.equal(requests,1);assert.equal(h.pane.historyError,'Connection interrupted');
 await h.pane.loadHistory('before');assert.equal(requests,2);
 h.pane.historyError='';h.pane.edgeRequest='';h.pane.paneVisible=false;h.pane.checkEdgeHistory();assert.equal(requests,2);
 h.pane.paneVisible=true;h.pane.task={...h.pane.task,forkDraft:{messageId:h.pane.task.messages[0].id}};
 h.pane.checkEdgeHistory();assert.equal(requests,2);
});

test('returning to latest waits for deferred history metadata and then follows the true tail',async()=>{
 const h=harness();h.ready();readHistory(h,400);h.pane.history={after:'later',total:100};h.pane.onHistory=async()=>{};
 h.pane.returnToLatest();await new Promise(setImmediate);h.flush();assert.equal(h.pane.followLatest,false);
 h.pane.history={before:'current',total:100};h.pane.onHistoryChanged();h.flush();
 assert.equal(h.pane.followLatest,true);assert.equal(h.pane.pendingLatest,false);
});

test('navigator requires at least twenty user turns and strictly more than two screens', () => {
  for (const [rounds, height, content, visible] of [
    [19, 600, 5000, false], [20, 600, 1200, false], [20, 600, 1201, true],
    [21, 600, 1000, false], [21, 600, 1201, true], [20, 0, 5000, false], [20, 239, 5000, false],
    [20, 240, 480, false], [20, 240, 481, true],
    [20, NaN, 5000, false], [20, 600, Infinity, false]
  ]) {
    const h = harness(); h.open(task('threshold', rounds)); h.flush();
    h.pane.historyHeight = height; h.pane.contentHeight = content;
    h.pane.scheduleMeasurements(); h.flush();
    assert.equal(h.pane.showNavigator(), visible, JSON.stringify({ rounds, height, content }));
  }
});

test('opening system and assistant content do not count as user turns', () => {
  const h = harness(); const next = task('opening', 19);
  next.messages.unshift({ id: 'system', role: 'system', text: 'Session ready', time: '' },
    { id: 'opening-assistant', role: 'assistant', text: 'Hello', content: [{ type: 'text', text: 'Hello' }], time: '' });
  h.open(next); h.flush();
  assert.equal(h.pane.anchors.length, 20, 'opening content still has a navigation anchor');
  h.pane.historyHeight = 600; h.pane.contentHeight = 5000;
  h.pane.scheduleMeasurements(); h.flush(); assert.equal(h.pane.showNavigator(), false);
});

test('visibility latches across keyboard and fold resizing, with a tiny-window safety floor', () => {
  const h = harness(); h.open(task('long', 20)); h.flush();
  h.pane.historyHeight = 600; h.pane.contentHeight = 1201;
  h.pane.scheduleMeasurements(); h.flush(); assert.equal(h.pane.showNavigator(), true);
  for (const [height, content] of [[1000, 1500], [200, 700], [600, 600]]) {
    h.pane.historyHeight = height; h.pane.contentHeight = content;
    h.pane.scheduleMeasurements(); h.flush(); assert.equal(h.pane.showNavigator(), true);
  }
  h.pane.historyHeight = 100; h.pane.scheduleMeasurements(); h.flush();
  assert.equal(h.pane.showNavigator(), false, 'two 44vp controls must not overflow a tiny viewport');
  h.pane.historyHeight = 600; h.pane.scheduleMeasurements(); h.flush();
  assert.equal(h.pane.showNavigator(), true, 'recovery does not require crossing the threshold again');
});

test('visibility belongs to each task and short tasks never inherit an earlier long conversation', () => {
  const h = harness(); const first = h.open(task('long', 20)); h.flush();
  h.pane.historyHeight = 600; h.pane.contentHeight = 1201;
  h.pane.scheduleMeasurements(); h.flush(); assert.equal(h.pane.showNavigator(), true);
  h.open(task('short', 1)); h.flush(); h.pane.contentHeight = 4000;
  h.pane.scheduleMeasurements(); h.flush(); assert.equal(h.pane.showNavigator(), false);
  h.open(first); h.flush(); h.pane.contentHeight = 500;
  h.pane.scheduleMeasurements(); h.flush(); assert.equal(h.pane.showNavigator(), true);
  first.messages = task('long', 1).messages;
  h.open(first); h.flush(); assert.equal(h.pane.showNavigator(), false, 'cleared history loses eligibility');
});

test('visibility checks use the final frame and ignore callbacks from a previous task', () => {
  const h = harness(); h.open(task('old', 20)); h.flush();
  h.pane.historyHeight = 400; h.pane.contentHeight = 1800; h.pane.scheduleMeasurements();
  h.pane.historyHeight = 1000; h.pane.scheduleMeasurements(); h.flush();
  assert.equal(h.pane.showNavigator(), false);
  h.pane.historyHeight = 600; h.pane.contentHeight = 2000; h.pane.scheduleMeasurements();
  const stale = [...h.timers.values()][0];
  h.open(task('new', 1)); const height = h.pane.contentHeight; stale(); h.flush();
  assert.equal(h.pane.contentHeight, height); assert.equal(h.pane.showNavigator(), false);
});

test('navigation reaches an unmounted turn by index and ignores stale row measurements', () => {
  const h = harness(); h.ready();
  const row = h.pane.listData.getData(3); const height = h.pane.contentHeight;
  h.pane.measureRow('old-session', row.id, 9999); h.pane.measureRow('first', row.id, NaN);
  assert.equal(h.pane.contentHeight, height);
  h.scroller.offset = h.scroller.top(h.pane.listData.messageIndex('first-user-1')) + 100;
  h.pane.updateActiveAnchor(); assert.equal(h.pane.activeAnchor, 1);
  h.pane.jumpToAnchor('anchor-first-user-4');
  const target = h.pane.listData.messageIndex('first-user-4');
  assert.equal(h.pane.activeAnchor, 4); assert.equal(h.scroller.offset, h.scroller.top(target));
  assert.deepEqual(h.calls.scroll.at(-1), { kind: 'index', index: target, align: 'start' });
});

test('disappearance cancels gestures and timers while retaining the session reading position', () => {
  const h = harness(); h.ready(); h.scroller.offset = 642; h.pane.followLatest = false;
  h.touch(TouchType.Down, [[9, 106]]); h.pane.onAgentContentChanged();
  h.rail.aboutToDisappear(); h.pane.aboutToDisappear(); h.flush();
  assert.equal(h.calls.dispose, 1); assert.equal(h.calls.cancel, 1);
  assert.equal(h.rail.previewId, ''); assert.equal(h.timers.size, 0);
  assert.deepEqual(h.calls.scroll, []);
  assert.ok(Math.abs(h.pane.readingPositions.get('first').offset - (642 - 4 * (400 / 3))) < 0.001); assert.equal(h.pane.followByTask.get('first'), false);
});

test('height changes cancel an active scrub, while unchanged measurement leaves it usable', () => {
  const h = harness(); h.ready();
  const body = sources.get('ConversationNavigator').match(/\.onAreaChange\(\(_old: Area, area: Area\) => \{\n([\s\S]*?)^        \}\)/m)?.[1];
  assert.ok(body, 'track measurement must have an explicit layout callback');
  const resizeTrack = new Function('area', body);
  h.touch(TouchType.Down, [[1, 206]]);
  resizeTrack.call(h.rail, { height: 412 });
  assert.equal(h.calls.cancel, 0); assert.equal(h.rail.previewId, 'anchor-first-user-2');
  resizeTrack.call(h.rail, { height: 280 });
  assert.equal(h.calls.cancel, 1); assert.equal(h.rail.previewId, '');
  assert.equal(h.rail.trackHeight, 280); assert.equal(h.pane.followLatest, true);
  h.touch(TouchType.Up, [[1, 206]]); assert.deepEqual(h.calls.jump, []);
});

test('preview placement stays inside the history track after real card-height measurement', () => {
  const h = harness(); h.ready();
  for (const height of [152, 220, 500]) for (const previewHeight of [70, 140, Math.min(170, height)]) {
    h.rail.trackHeight = height; h.rail.previewHeight = previewHeight;
    for (const y of [-10, 6, height / 2, height - 6, height + 100]) {
      h.rail.previewY = y;
      assert.ok(h.rail.previewTop() >= 0);
      assert.ok(h.rail.previewTop() + previewHeight <= height,
        JSON.stringify({ height, previewHeight, y }) + ' cannot overlap the composer');
    }
  }
});

test('transport status and cloned empty arrays keep message instances, scrolling and unread state unchanged', () => {
  for (const following of [true, false]) {
    const h = harness(); h.ready(); h.pane.followLatest = following;
    const messages = h.pane.displayedMessages, anchors = h.pane.anchors;
    const instances = [...messages];
    assert.match(sources.get('ConversationPane'), /@Watch\('onAuxiliaryContentChanged'\) executionHistory/);
    for (const phase of ['connecting', 'verify', 'auth', 'bootstrap', 'ready']) {
      h.pane.agentStatus = phase; h.pane.agentBusy = phase !== 'ready'; h.pane.agentConnected = phase === 'ready';
      h.pane.task = { ...h.pane.task, messages: plain(h.pane.task.messages) }; h.pane.onTaskChanged();
      h.pane.executionHistory = []; h.pane.onAuxiliaryContentChanged();
      assert.equal(h.timers.size, 1, 'auxiliary updates share one comparison batch');
      h.flush(); h.flush();
      assert.equal(h.pane.displayedMessages, messages);
      assert.equal(h.pane.anchors, anchors);
      for (let index = 0; index < instances.length; index++) assert.equal(h.pane.displayedMessages[index], instances[index]);
      assert.equal(h.pane.hasUnseenOutput, false); assert.equal(h.pane.followLatest, following);
      assert.deepEqual(h.calls.scroll, []);
    }
  }
});

test('auxiliary baseline absorbs initial props and identical nonempty clones without reporting new output', () => {
  const h = harness(); h.pane.followByTask.set('initial', false); h.open(task('initial'));
  h.pane.executionHistory = ['Read README']; h.pane.onAuxiliaryContentChanged();
  h.pane.onAuxiliaryContentChanged(); h.flush(); h.calls.scroll.length = 0;
  assert.equal(h.pane.auxiliaryBaseline, true); assert.equal(h.pane.hasUnseenOutput, false);
  for (let index = 0; index < 4; index++) {
    h.pane.executionHistory = plain(h.pane.executionHistory); h.pane.onAuxiliaryContentChanged(); h.flush();
  }
  assert.deepEqual(h.calls.scroll, []); assert.equal(h.pane.hasUnseenOutput, false);
});

test('changed tool records still follow new output or notify an old-history reader', () => {
  for (const following of [true, false]) {
    const h = harness(); h.ready(); h.pane.followLatest = following;
    h.pane.executionHistory = ['Read README'];
    h.scroller.limit += 100; h.pane.onAuxiliaryContentChanged(); h.flush(); h.flush();
    assert.equal(h.pane.hasUnseenOutput, !following);
    assert.deepEqual(h.calls.scroll, following ? [{ kind: 'index', index: h.pane.listData.totalCount(), align: 'end' }] : []);
    h.calls.scroll.length = 0; h.pane.hasUnseenOutput = false;
    h.pane.executionHistory = ['Read config'];
    h.scroller.limit += 100; h.pane.onAuxiliaryContentChanged(); h.flush(); h.flush();
    assert.equal(h.pane.hasUnseenOutput, !following, 'same-length arrays can have changed content');
    assert.deepEqual(h.calls.scroll, following ? [{ kind: 'index', index: h.pane.listData.totalCount(), align: 'end' }] : []);
  }
});

test('auxiliary comparison observes the final batch rather than temporary empty reconnect props', () => {
  const h = harness(); h.open(); h.pane.executionHistory = ['Existing tool'];
  h.pane.onAuxiliaryContentChanged(); h.flush(); h.pane.followLatest = false; h.calls.scroll.length = 0;
  h.pane.executionHistory = []; h.pane.onAuxiliaryContentChanged();
  h.pane.executionHistory = ['Existing tool']; h.pane.onAuxiliaryContentChanged(); h.flush();
  assert.equal(h.pane.hasUnseenOutput, false); assert.deepEqual(h.calls.scroll, []);
});

test('session switch and disappearance cancel auxiliary timers without carrying old unread state', () => {
  const h = harness(); h.ready(); h.pane.followLatest = false;
  h.pane.executionHistory = ['old update']; h.pane.onAuxiliaryContentChanged();
  const stale = h.timers.get(h.pane.auxiliaryTimer);
  h.pane.followByTask.set('second', false); h.open(task('second'));
  h.pane.executionHistory = ['second baseline']; h.pane.onAuxiliaryContentChanged();
  stale(); h.flush(); h.flush();
  assert.equal(h.pane.hasUnseenOutput, false); assert.equal(h.pane.visibleTaskId, 'second');
  h.pane.executionHistory = ['not delivered']; h.pane.onAuxiliaryContentChanged();
  h.pane.aboutToDisappear(); h.flush();
  assert.equal(h.pane.hasUnseenOutput, false); assert.equal(h.timers.size, 0);
});

test('same-length edits and changes before the final message update content while retaining unaffected message instances', () => {
  for (const [index, field, value] of [[1, 'text', 'Answer X'], [9, 'text', 'Answer Y'],
    [0, 'text', 'Question X'], [1, 'time', '11:42'], [1, 'role', 'system']]) {
    const h = harness(); h.ready(); h.pane.followLatest = false;
    const messages = h.pane.displayedMessages, first = messages[0], last = messages[9];
    h.pane.task = plain(h.pane.task); h.pane.task.messages[index][field] = value;
    if (field === 'text' && h.pane.task.messages[index].role === 'assistant') h.pane.task.messages[index].content[0].text = value;
    h.pane.onTaskChanged();
    assert.equal(h.pane.hasUnseenOutput, true, JSON.stringify({ index, field }));
    assert.notEqual(h.pane.displayedMessages, messages);
    assert.equal(h.pane.displayedMessages[index][field], value);
    assert.equal(h.pane.displayedMessages[0], first); assert.equal(h.pane.displayedMessages[9], last);
    h.flush(); assert.deepEqual(h.calls.scroll, []);
  }
});

test('status-only task changes never recreate the Markdown presentation array or its messages', () => {
  const h = harness(); h.ready(); const messages = h.pane.displayedMessages;
  for (const status of ['running', 'waiting', 'completed', 'idle']) {
    h.pane.task = { ...plain(h.pane.task), status }; h.pane.onTaskChanged();
    assert.equal(h.pane.displayedMessages, messages); assert.equal(h.timers.size, 0);
    assert.equal(h.pane.hasUnseenOutput, false);
  }
});

test('scheduled latest scrolling is idempotent at the bottom and resumes only when content extends it', () => {
  const h = harness(); h.ready();
  for (let index = 0; index < 5; index++) { h.pane.onAgentContentChanged(); h.flush(); }
  assert.deepEqual(h.calls.scroll, [], 'an unchanged bottom must not receive repeated scrollEdge calls');
  h.scroller.limit += 200; h.pane.onAgentContentChanged(); h.flush();
  assert.deepEqual(h.calls.scroll, [{ kind: 'index', index: h.pane.listData.totalCount(), align: 'end' }]);
  h.pane.jumpToLatest(); h.flush(); assert.equal(h.calls.scroll.length, 1);
});
