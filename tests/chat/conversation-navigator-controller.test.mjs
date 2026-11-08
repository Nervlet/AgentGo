import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { test } from 'node:test';
import { loadEts, runEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
import { conversationListModel, localizedConversationModels, frameModel, conversationPresentation, presentationModel as presentation } from '../helpers/conversation-list-model.mjs';

const navigation = loadEts('entry/src/main/ets/features/chat/model/ConversationNavigation.ets',
  { '../../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') });
const pickerPresentation = loadEts('entry/src/main/ets/features/chat/model/ModelPickerPresentation.ets', { '../../../core/agent/AgentAccount': agentAccountModel });
const sources = new Map();
function compileController(name) {
  const source = readFileSync(new URL('../../entry/src/main/ets/features/chat/components/' + name + '.ets', import.meta.url), 'utf8');
  sources.set(name, source);
  return compileArkUIController(source, name);
}
const paneCode = compileController('ConversationPane');
const navigatorCode = compileController('ConversationNavigator');
const pickerCode = compileController('ModelPickerCard');
const sessionControlCode = compileController('ConversationSessionControl');
const plain = value => JSON.parse(JSON.stringify(value));
const TouchType = { Down: 0, Up: 1, Move: 2, Cancel: 3 };
const ScrollSource = { DRAG: 0, FLING: 1, EDGE_EFFECT: 2, OTHER_USER_INPUT: 3, SCROLL_BAR: 4, SCROLL_BAR_FLING: 5, SCROLLER: 6, SCROLLER_ANIMATION: 7 };
const ScrollState = { Idle: 0, Scroll: 1, Fling: 2 };

function task(id = 'first', rounds = 5) {
  return { id, status: 'idle', draft: '', messages: Array.from({ length: rounds }, (_, index) => [
    { id: id + '-user-' + index, role: 'user', text: 'Question ' + index, time: '10:00' },
    { id: id + '-assistant-' + index, role: 'assistant', text: 'Answer ' + index, content: [{ type: 'text', text: 'Answer ' + index }], status: 'completed', time: '10:01' }
  ]).flat() };
}

function harness(localeState) {
  const localModels = localeState ? localizedConversationModels(localeState) : undefined;
  const calls = { scroll: [], dismiss: 0, dispose: 0, begin: 0, cancel: 0, jump: [], selecting: false, haptics: [] };
  const timers = new Map();
  let nextTimer = 0;
  let pane;
  class Scroller {
    _offset = 0;
    limit = 2000;
    positions = new Map();
    get offset() { return this._offset; }
    set offset(value) {
      this._offset = value;
      if (pane && this === pane.messageScroller) pane.firstVisible = Math.min(pane.listData.totalCount() - 1, Math.max(0, Math.floor(value / (400 / 3))));
    }
    currentOffset() { return { xOffset: 0, yOffset: this.offset }; }
    isAtEnd() { return this.offset >= this.limit; }
    scrollTo(options) { calls.scroll.push({ kind: 'position', ...plain(options) }); this.offset = options.yOffset; }
    scrollEdge(edge) { calls.scroll.push({ kind: 'edge', edge }); this.offset = this.limit; }
    scrollToIndex(index, _smooth, align, options) {
      // The native list has one history header before the message datasource.
      index -= 1;
      calls.scroll.push({ kind: 'index', index, align });
      this.offset = align === 'end' ? this.limit : this.top(index) + (options?.extraOffset ?? 0);
    }
    scrollBy(_x, y) { calls.scroll.push({ kind: 'delta', y }); this.offset += y; }
    top(index) { return this.positions.get(index) ?? index * (400 / 3); }
    getItemRect(index) {
      index -= 1;
      const y = this.top(index) - this.offset, height = 400 / 3;
      return { x: 0, y, width: 300, height: y + height <= 0 || y >= 600 ? 0 : height };
    }
  }
  const branches = new Map();
  const intervals = new Map();
  const workspaceModel = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
  const branchRuntime = {
    hostKey: host => [host.id, host.hostname, host.credentialId].join(':'),
    open(_context, host, _id, directory) {
      const key = this.hostKey(host) + ':' + directory;
      if (!branches.has(key)) {
        const listeners = new Set();
        const handle = { connection: { state: { phase: 'idle' } }, reads: 0, listeners,
          emit(branch, rootPath = '') { listeners.forEach(fn => fn({ branch, rootPath })); },
          controller: { subscribe(fn) { listeners.add(fn); fn({ branch: '', rootPath: '' }); return () => listeners.delete(fn); },
            refreshBranch() { handle.reads++; return Promise.resolve(); } } };
        branches.set(key, handle);
      }
      return branches.get(key);
    }
  };
  const dependencies = {
    '../../../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets'),
    '@kit.BasicServicesKit': { pasteboard: {} },
    '../../../core/settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
    '../../../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    '../../../core/workspace/WorkbenchModels': workspaceModel,
    '../../workspace/service/WorkspaceRuntime': { WorkspaceRuntime: branchRuntime },
    '../../../core/agent/AgentAccount': agentAccountModel,
    '../model/ConversationResources': loadEts('entry/src/main/ets/features/chat/model/ConversationResources.ets'),
    '../model/ConversationNavigation': localModels?.navigation ?? navigation,
    '../model/ConversationPresentation': localModels?.conversation ?? conversationPresentation,
    '../model/ConversationSessionPresentation': loadEts('entry/src/main/ets/features/chat/model/ConversationSessionPresentation.ets'),
    '../model/ModelPickerPresentation': pickerPresentation,
    '../model/VoiceInputWaveform': loadEts('entry/src/main/ets/features/chat/model/VoiceInputWaveform.ets'),
    '../model/MarkdownPresentation': localModels?.messages ?? presentation,
    '../model/ConversationListData': localModels?.list ?? conversationListModel(),
    '../../../shared/model/FrameUpdate': frameModel,
    '../../../shared/model/Haptics': { haptic: kind => calls.haptics.push(kind) },
    '@kit.ArkUI': { LengthMetrics: { vp: value => value } },
    '../service/ChatTextSelection': {
      ChatTextSelection: { hasSelection: () => calls.selecting, dismiss() { calls.dismiss++; calls.selecting = false; } },
      ChatTextSelectionOwner: class { dispose() { calls.dispose++; } }
    }
  };
  const globals = { ScrollAlign: { START: 'start', END: 'end' }, SliderChangeMode: { Begin: 0, Moving: 1, End: 2, Click: 3 }, Scroller, TouchType, ScrollSource, ScrollState, Edge: { Bottom: 'bottom' },
    setTimeout(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); },
    setInterval(callback) { const id = ++nextTimer; intervals.set(id, callback); return id; },
    clearInterval(id) { intervals.delete(id); }
  };
  function load(code, name) {
    const exports = {};
    runEts(code, { ...globals, __testLocaleState: localeState, exports, require(name) {
      if (!(name in dependencies)) throw Error('Unexpected runtime dependency: ' + name);
      return dependencies[name];
    } });
    return new exports[name]();
  }
  const picker = load(pickerCode, 'ModelPickerCard');
  const sessionControl = load(sessionControlCode, 'ConversationSessionControl');
  pane = load(paneCode, 'ConversationPane');
  pane.getUIContext = () => ({ getHostContext: () => ({}), px2vp: value => value / 2.75,
    getMeasureUtils: () => ({ measureTextSize: options => ({ width: Array.from(options.textContent).reduce((sum, character) => sum + (character.codePointAt(0) > 255 ? 1 : 0.55), 0) * parseFloat(options.fontSize) * pane.appearance.fontSize / 14 * 2.75 }) }),
    postFrameCallback: callback => { timers.set(++nextTimer, (layout = () => {}) => {
      callback.onFrame(0); layout(); callback.onIdle(0);
    }); } });
  picker.getUIContext = pane.getUIContext;
  const rail = load(navigatorCode, 'ConversationNavigator');
  rail.trackHeight = 412;
  rail.onBegin = () => { calls.begin++; pane.beginNavigation(); };
  rail.onCancel = () => { calls.cancel++; pane.cancelNavigation(); };
  rail.onJump = id => { calls.jump.push(id); pane.jumpToAnchor(id); };
  rail.onLatest = () => pane.jumpToLatest();
  const contextExpression = sources.get('ConversationPane').match(/contextKey:\s*([^\r\n]+),\s*$/m)?.[1];
  assert.ok(contextExpression, 'production navigator must have an explicit context key');
  const contextKey = new Function('return (' + contextExpression + ')');
  assert.match(sources.get('ConversationNavigator'), /@Watch\('cancelPreview'\)\s+contextKey\b/,
    'the context watcher must cancel the gesture');
  function syncRail() {
    rail.anchors = pane.anchors;
    rail.activeIndex = pane.activeAnchor;
    rail.visibleEndIndex = pane.visibleAnchorEnd;
    rail.availableWidth = pane.historyWidth;
    const next = contextKey.call(pane);
    if (next !== rail.contextKey) { rail.contextKey = next; rail.cancelPreview(); }
  }
  function flush(layout = () => {}) {
    const pending = [...timers.entries()];
    for (const [id, callback] of pending) if (timers.delete(id)) callback(layout);
  }
  function open(next = task()) {
    pane.task = next; pane.agentRunning = next.status === 'running'; pane.onTaskChanged(); syncRail();
    return next;
  }
  function measure() {
    for (let index = 0; index < pane.listData.totalCount(); index++) {
      pane.measureRow(pane.task.id, pane.listData.getData(index).id, 400 / 3);
    }
    syncRail();
  }
  function touch(type, points) {
    let stopped = false;
    rail.touch({ type, changedTouches: points.map(([id, y]) => ({ id, y, x: 20 })), stopPropagation() { stopped = true; } });
    assert.equal(stopped, true, 'rail gestures must not become sidebar swipes');
  }
  function ready() { open(); flush(); measure(); flush(); calls.scroll.length = 0; }
  return { picker, sessionControl, pane, rail, calls, timers, branches, intervals, flush, open, measure, touch, syncRail, ready, scroller: pane.messageScroller };
}

function unreadPane() {
  const h = harness(), next = task('unread', 2), seen = [];
  next.unreadReplyId = next.messages.at(-1).id;
  h.pane.onReplySeen = (taskId, replyId) => seen.push([taskId, replyId]);
  h.open(next); h.flush(); h.pane.followLatest = false; h.pane.scrollViewportHeight = 600;
  const rows = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));
  const body = rows.findIndex(row => row.messageId === next.unreadReplyId && row.kind === 'markdown');
  const header = rows.findIndex(row => row.messageId === next.unreadReplyId && row.kind === 'header');
  assert.ok(body >= 0); assert.ok(header >= 0);
  return { ...h, next, seen, body, header };
}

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

function indexedTask(id='indexed',rounds=60){
 const next=task(id,rounds);next.messages.forEach((message,index)=>{message.piEntryId='entry-'+index;});return next;
}
function directory(next){
 const anchors=next.messages.map((message,messageIndex)=>({...message,messageIndex})).filter(message=>message.role==='user')
  .map(message=>({piEntryId:message.piEntryId,messageIndex:message.messageIndex,role:message.role,text:message.text,preview:'Reply',createdAt:'2026-10-01T09:00:00Z'}));
 return {revision:'r',total:anchors.length,anchors,nextOffset:anchors.length,hasMore:false};
}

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


test('the composer displays provider names even when stored configuration still has an old account alias', () => {
  const { pane } = harness();
  pane.accounts = [{ id: 'saved-provider', provider: 'deepseek', name: 'Old alias', model: 'fixture' }];
  pane.selectedAccountId = 'saved-provider';
  assert.equal(pane.activeAccountName(), 'DeepSeek');
});

test('an active remote run enters queue mode even when task status is settled', () => {
  const h = harness(); h.open(); const p = h.pane;
  p.task.status = 'completed'; p.agentRunning = true; p.agentConnected = true; p.agentBusy = false;
  p.capabilities = ['runs.queue']; p.accounts = [{ id: 'a', provider: 'deepseek' }]; p.selectedAccountId = 'a';
  p.task.draft = 'Follow up'; let mode = '';
  p.onEnqueue = (value) => { mode = value; }; p.onSend = () => { throw new Error('submit path'); };
  assert.equal(p.running(), true);
  assert.equal(p.queueControls(), true);
  assert.equal(p.canSend(), true);
  p.send();
  assert.equal(mode, 'followUp');
});

test('composer selection matches the sender default and requires a configured provider and supported model', () => {
  const h=harness(); h.open(); const pane=h.pane; pane.task.draft='Prompt'; pane.agentConnected=true;
  pane.accounts=[{id:'a',provider:'deepseek'}, {id:'b',provider:'qwen-token-plan-cn'}];
  assert.equal(pane.activeModelId(),agentAccountModel.defaultAgentModel('deepseek'));
  assert.equal(pane.canSend(),true);
  pane.composerComposing=true; assert.equal(pane.canSend(),false);
  pane.composerComposing=false; assert.equal(pane.canSend(),true);
  pane.selectedAccountId='a'; pane.selectedModelId='deepseek-v4-pro';
  assert.equal(pane.activeModelName(),'deepseek-v4-pro');
  assert.equal(pane.isModelSelected('a','deepseek-v4-pro'),true);
  assert.equal(pane.isModelSelected('b','deepseek-v4-pro'),false);
  pane.selectedAccountId='b'; assert.equal(pane.canSend(),true);
  pane.selectedModelId='retired'; assert.equal(pane.canSend(),false);
  pane.selectedAccountId='deleted'; assert.equal(pane.activeModelName(),''); assert.equal(pane.canSend(),false);
  assert.equal(pane.activeAccount(),undefined,'must not silently fall back to another provider');
  assert.deepEqual(h.calls.scroll,[]);
});

test('chat offers only the selected model reasoning levels without changing scroll or starting a task',()=>{
 const h=harness();h.open();const pane=h.pane,choices=[];pane.accounts=[{id:'a',provider:'deepseek'},{id:'b',provider:'ant-ling'}];
 pane.selectedAccountId='a';pane.selectedModelId='deepseek-flash';pane.onSelectModel=(...args)=>choices.push(args);
 assert.deepEqual(Array.from(pane.thinkingOptions()),['off','low','high','max']);
 pane.chooseThinkingLevel('high');assert.deepEqual(choices,[['a','deepseek-flash','high']]);
 pane.selectedThinkingLevel='high';assert.match(pane.composerModelLabel(),/high$/);
 pane.chooseThinkingLevel('medium');assert.equal(choices.length,1);
 pane.agentBusy=true;pane.chooseThinkingLevel('low');assert.equal(choices.length,1);pane.agentBusy=false;
 pane.task.status='running'; pane.agentRunning=true;pane.chooseThinkingLevel('low');assert.equal(choices.length,1);pane.task.status='idle';
 pane.selectedAccountId='b';pane.selectedModelId='Ling-2.6-1T';
 assert.deepEqual(Array.from(pane.thinkingOptions()),['off']);assert.equal(pane.composerModelLabel(),'Ling-2.6-1T');
 assert.deepEqual(h.calls.scroll,[]);
});


test('model picker applies only a supported changed effort and keeps the panel open', () => {
  const { picker } = harness(), changes = [];
  picker.levels = ['off', 'low', 'high', 'max']; picker.thinkingLevel = 'off'; picker.visible = true;
  picker.onSelectThinking = level => { changes.push(level); picker.thinkingLevel = level; };
  picker.chooseThinking('high'); assert.deepEqual(changes, ['high']); assert.equal(picker.visible, true);
  picker.chooseThinking('high'); picker.chooseThinking('invalid'); assert.deepEqual(changes, ['high']);
  picker.selectionEnabled = false; picker.chooseThinking('max'); assert.deepEqual(changes, ['high']);
  picker.selectionEnabled = true; picker.levels = ['high']; picker.chooseThinking('high'); assert.deepEqual(changes, ['high']);
});

test('model picker lists configured providers only, searches API and display names, and submits unchanged IDs', () => {
  const { picker } = harness(), selections = [];
  picker.accounts = [{ id: 'a', provider: 'deepseek' }, { id: 'b', provider: 'ant-ling' }];
  picker.accountId = 'a'; picker.modelId = 'deepseek-flash';
  assert.deepEqual(Array.from(picker.groups(), group => group.accountId), ['a', 'b']);
  picker.query = 'deepseek flash';
  assert.deepEqual(Array.from(picker.groups()[0].models, model => model.id), ['deepseek-flash']);
  picker.query = '  V4 PRO  '; assert.equal(picker.groups()[0].models[0].id, 'deepseek-v4-pro');
  picker.query = 'unknown'; assert.equal(picker.groups().length, 0);
  picker.query = ''; picker.onSelectModel = (...args) => selections.push(args);
  picker.selectModel('a', 'deepseek-v4-pro'); assert.deepEqual(selections, [['a', 'deepseek-v4-pro']]);
  picker.selectionEnabled = false; picker.selectModel('b', 'Ling-2.6-1T'); assert.equal(selections.length, 1);
});

test('resizing model picker keeps search and selection while task navigation dismisses stale popover', () => {
  const h = harness(); h.ready(); const { picker, pane } = h;
  picker.query = 'flash'; picker.availableHeight = 320; picker.accountId = 'a'; picker.modelId = 'deepseek-flash';
  picker.levels = ['off','high']; assert.ok(picker.modelListHeight() >= 48);
  picker.availableHeight = 800; picker.availableWidth = 420;
  assert.equal(picker.query, 'flash'); assert.equal(picker.modelId, 'deepseek-flash');
  pane.modelPickerOpen = true; pane.paneVisible = false; pane.onPaneVisibilityChanged(); assert.equal(pane.modelPickerOpen, false);
  pane.modelPickerOpen = true; h.open(task('next')); assert.equal(pane.modelPickerOpen, false);
});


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

function foreground(h, active) {
  const watcher = sources.get('ConversationPane').match(/@StorageProp\('workbenchForeground'\) @Watch\('([^']+)'\)/)?.[1];
  assert.ok(watcher, 'the production foreground property must dispatch its lifecycle handler');
  h.pane.branchForeground = active; h.pane[watcher]();
}

function visible(h, active) {
  h.pane.paneVisible = active; h.pane.onPaneVisibilityChanged();
}

function readHistory(h, offset) {
  h.pane.userWillScroll(ScrollSource.DRAG); h.scroller.offset = offset;
  h.pane.recordUserScroll(); h.pane.scrollStopped();
}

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

test('composer branch context follows the project, ignores late results and pauses outside the visible foreground', () => {
  const h = harness();
  h.pane.host = { id: 'host', hostname: 'remote', credentialId: 'key' }; h.pane.agentConnected = true;
  h.open({ ...task('one', 0), hostId: 'host', directory: '~/one' });
  const first = [...h.branches.values()][0]; assert.equal(first.reads, 1); first.emit('feature/one');
  assert.equal(h.pane.gitBranch, 'feature/one'); assert.equal(h.intervals.size, 1);
  for (const width of [390, 940, 320]) { h.pane.viewportWidth = width; h.pane.onTaskChanged(); }
  assert.equal(first.reads, 1); assert.equal(h.pane.gitBranch, 'feature/one');
  h.open({ ...task('two', 0), hostId: 'host', directory: '~/two' });
  assert.equal(h.pane.gitBranch, ''); assert.equal(first.listeners.size, 0);
  first.emit('stale'); assert.equal(h.pane.gitBranch, '');
  const second = [...h.branches.values()][1]; second.emit('main'); assert.equal(h.pane.gitBranch, 'main');
  h.pane.branchForeground = false; h.pane.syncBranchContext();
  assert.equal(h.intervals.size, 0); assert.equal(second.listeners.size, 0);
  h.pane.branchForeground = true; second.connection.state.phase = 'closed'; h.pane.syncBranchContext();
  assert.equal(second.reads, 2); assert.equal(h.intervals.size, 1);
  h.pane.paneVisible = false; h.pane.onPaneVisibilityChanged(); assert.equal(h.intervals.size, 0);
  h.pane.paneVisible = true; h.pane.onPaneVisibilityChanged(); assert.equal(h.intervals.size, 1);
  h.pane.aboutToDisappear(); assert.equal(h.intervals.size, 0); assert.equal(second.listeners.size, 0);
});

test('optional branch metadata uses ready connections but does not start manual authentication', () => {
  const h = harness(); h.pane.host = { id: 'host', hostname: 'remote' }; h.pane.agentConnected = true;
  h.open({ ...task('one', 0), hostId: 'host', directory: '~/one' });
  const handle = [...h.branches.values()][0]; assert.equal(handle.reads, 0);
  handle.connection.state.phase = 'auth'; h.pane.refreshBranch(); assert.equal(handle.reads, 0);
  handle.connection.state.phase = 'ready'; h.pane.refreshBranch(); assert.equal(handle.reads, 1);
  h.pane.host = { ...h.pane.host, removed: true }; h.pane.syncBranchContext();
  assert.equal(h.pane.gitBranch, ''); assert.equal(h.intervals.size, 0);
});

test('opening process details stays at the reading position and disclosure survives streaming and width changes', () => {
  const h = harness(); const next = task('process', 0);
  next.messages = [{ id: 'u', role: 'user', text: 'Inspect', time: '' },
    { id: 'p', role: 'assistant', text: '', time: '', content: [{ type: 'toolCall', toolCallId: 't', toolName: 'read', status: 'running' }] }];
  next.status = 'running'; h.open(next); h.flush(); h.calls.scroll.length = 0;
  const process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, false); h.pane.toggleProcess(process); h.flush();
  assert.equal(process.expanded, true); assert.equal(h.pane.followLatest, false); assert.deepEqual(h.calls.scroll, []);
  h.pane.task.messages[1].content[0].output = 'updated output'; h.pane.onTaskChanged();
  h.pane.historyWidth = 350; h.pane.onTaskChanged(); h.flush();
  assert.equal(h.pane.displayedMessages[1], process); assert.equal(process.expanded, true);
  assert.deepEqual(h.calls.scroll, []);
  h.open(task('other')); h.flush(); h.open(next); h.flush();
  assert.equal(h.pane.displayedMessages[1].expanded, true);
});

test('text commentary remains inspectable in the structured process view', () => {
  const h = harness(); const next = task('commentary', 0);
  next.messages = [{ id: 'u', role: 'user', text: 'Inspect', time: '' },
    { id: 'intro', role: 'assistant', text: 'Reading files', content: [{ type: 'text', text: 'Reading files' }], time: '' },
    { id: 'final', role: 'assistant', text: 'Finished', content: [{ type: 'text', text: 'Finished' }], time: '' }];
  h.open(next); h.flush(); assert.equal(h.pane.displayedMessages[1].kind, 'process');
  assert.equal(h.pane.hasStructuredProcess(), false);
  h.pane.followLatest = false; h.pane.executionHistory = ['Read README']; h.pane.onAuxiliaryContentChanged(); h.flush();
  assert.equal(h.pane.hasUnseenOutput, true);
});

test('fold reflow preserves message and reply-footer anchors and scrolling to the top replaces them', () => {
  for (const id of ['first:first-user-1:message', 'first:first-assistant-0:reply-actions']) {
    const h = harness(); h.ready(); const index = h.pane.listData.indexOf(id);
    const top = h.scroller.top(index); h.scroller.offset = top + 23;
    h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
    assert.equal(h.pane.readingAnchorId, id);
    h.scroller.positions.set(index, top + 80); h.pane.viewportSizeChanged({ width: 390, height: 600 });
    h.flush(); assert.ok(Math.abs(h.scroller.offset - (top + 103)) < 0.001); assert.equal(h.pane.followLatest, false);
    h.scroller.offset = 0; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
    assert.equal(h.pane.readingAnchorId, 'first:first-user-0:message'); h.calls.scroll.length = 0;
    h.scroller.positions.set(index, top + 300); h.pane.scheduleMeasurements(); h.flush();
    assert.equal(h.scroller.offset, 0); assert.deepEqual(h.calls.scroll, []);
  }
});


test('composer model measurement follows app font size while keeping action targets separate', () => {
  const h = harness(); h.pane.accounts = [{ id: 'key', provider: 'deepseek' }]; h.pane.selectedAccountId = 'key';
  h.pane.task = task(); h.pane.historyWidth = 800;
  h.pane.activeModelName = () => 'DeepSeek V4 Flash';
  h.pane.appearance.fontSize = 14; const normal = h.pane.modelPillWidth();
  h.pane.appearance.fontSize = 20; assert.ok(h.pane.modelPillWidth() > normal);
  for (const width of [280, 320, 390, 500]) {
    h.pane.historyWidth = width;
    assert.ok(h.pane.modelPillWidth() <= width - 156); assert.ok(h.pane.modelPillWidth() >= 44);
  }
});

test('composer directory shows only the current project root and clears on host or task changes', () => {
  const h = harness(); const first = task(); first.hostId = 'host'; first.directory = '~/';
  h.pane.host = { id: 'host', hostname: 'machine', username: 'user', port: 22, credentialId: 'key' };
  h.pane.agentConnected = true; h.open(first);
  assert.equal(h.pane.displayDirectory(), '连接后显示目录');
  const handle = [...h.branches.values()][0]; handle.emit('main', '/home/user');
  assert.equal(h.pane.displayDirectory(), '/home/user');
  const next = { ...task('next'), hostId: 'host', directory: '/srv/next' }; h.open(next);
  handle.emit('stale', '/home/stale'); assert.equal(h.pane.displayDirectory(), '/srv/next');
});


test('selecting a model preserves the current filter and ignores stale or unknown options', () => {
  const { picker } = harness(), selections = [];
  picker.accounts = [{ id: 'a', provider: 'deepseek' }]; picker.accountId = 'a'; picker.modelId = 'deepseek-flash';
  picker.query = 'pro'; picker.onSelectModel = (...args) => selections.push(args);
  picker.selectModel('a', 'deepseek-v4-pro'); assert.deepEqual(selections, [['a', 'deepseek-v4-pro']]); assert.equal(picker.query, 'pro');
  picker.selectModel('missing', 'deepseek-v4-pro'); picker.selectModel('a', 'invented-model'); assert.equal(selections.length, 1);
});

test('large type and narrow panels grow long model rows while bounding list height', () => {
  const { picker } = harness(); picker.accounts = [{ id: 'a', provider: 'deepseek' }];
  const model = { name: 'DeepSeek V4 Flash Vision experimental preview' };
  picker.availableWidth = 280; picker.appearance.fontSize = 20;
  assert.ok(picker.modelRowHeight(model) >= 2 * 20 * 20 / 14 + 16);
  for (const height of [220, 320, 600, 900]) {
    picker.availableHeight = height; assert.ok(picker.modelListHeight() >= 48); assert.ok(picker.modelListHeight() <= 300);
  }
  picker.availableWidth = 280; picker.levels = ['off','minimal','low','medium','high','xhigh','max'];
  assert.ok(picker.effortWidth() >= picker.levels.length * 44 + 2 * (picker.levels.length - 1) + 4);
});

test('running composer queues follow-ups, preserves stop, and blocks IME or compaction', () => {
  const h=harness(); h.open(); const p=h.pane; p.task.draft='Steering'; p.task.status='running'; p.agentRunning=true; p.agentConnected=true;
  p.accounts=[{id:'a',provider:'deepseek'}]; const calls=[]; p.onEnqueue=mode=>calls.push(mode); p.onSend=()=>calls.push('send');
  assert.equal(p.canSend(),false);
  p.capabilities=['runs.queue']; assert.equal(p.canSend(),true); p.send();
  p.queueMode='steer'; p.send(); assert.deepEqual(calls,['followUp','followUp']);
  p.composerComposing=true; p.send(); assert.equal(calls.length,2);
  p.composerComposing=false; p.activity={type:'compacting'}; assert.equal(p.canSend(),false);
  p.activity={type:'idle'}; p.agentConnected=false; assert.equal(p.canSend(),false);
});
test('send, continue and stop tap once; only a run watched in the visible pane reports its own result', () => {
  const h = harness(); const p = h.pane; p.agentConnected = true; p.accounts = [{ id: 'a', provider: 'deepseek' }];
  let stops = 0; p.onSend = () => {}; p.onStop = () => { stops++; };
  h.open({ ...task('haptic', 1), draft: 'Hello' }); p.send();
  assert.deepEqual(h.calls.haptics, ['tap']);
  p.task.draft = ''; p.send(); assert.deepEqual(h.calls.haptics, ['tap'], 'an empty draft is not sent');
  p.stopRun(); assert.equal(stops, 1); assert.deepEqual(h.calls.haptics, ['tap', 'tap']);
  let continues = 0; p.onContinue = async () => { continues++; }; p.interrupted = true; p.capabilities = ['runs.recover'];
  p.primarySend(); assert.equal(continues, 1); assert.deepEqual(h.calls.haptics, ['tap', 'tap', 'tap']); p.interrupted = false;
  const live = (id, runId) => ({ ...task(id, 1), status: 'running', agentRunId: runId });
  const settled = (source, status, extra = {}) => ({ ...source, status: status === 'completed' ? 'completed' : 'idle', agentRunId: undefined,
    messages: source.messages.concat({ id: source.agentRunId + '-reply', role: 'assistant', text: 'Reply', content: [{ type: 'text', text: 'Reply' }],
      runId: source.agentRunId, status, time: '10:02', ...extra }) });
  const outcome = (source, status, extra, before = () => {}) => {
    h.calls.haptics.length = 0; h.open(source); before(); h.open(settled(source, status, extra)); return [...h.calls.haptics];
  };
  // Switching to an already running or settled session is not a result the user watched.
  h.calls.haptics.length = 0; h.open(settled(live('loaded', 'old'), 'completed')); h.open(live('other', 'run-other'));
  assert.deepEqual(h.calls.haptics, []);
  assert.deepEqual(outcome(live('haptic', 'run-1'), 'completed'), ['success']);
  assert.deepEqual(outcome(live('haptic', 'run-2'), 'failed', { error: 'Worker crashed' }), ['failure']);
  assert.deepEqual(outcome(live('haptic', 'run-3'), 'interrupted', { error: 'Connection lost' }), ['failure']);
  assert.deepEqual(outcome(live('haptic', 'run-4'), 'interrupted'), [], 'a user stop already tapped');
  assert.deepEqual(outcome(live('haptic', 'run-5'), 'completed', {}, () => foreground(h, false)), [], 'background pane');
  foreground(h, true);
  assert.deepEqual(outcome(live('haptic', 'run-6'), 'completed', {}, () => {
    p.agentConnected = false; p.onConnectionChanged(); p.agentConnected = true; p.onConnectionChanged();
  }), [], 'a run settled while disconnected is replayed, not watched');
  assert.deepEqual(outcome(live('haptic', 'run-7'), 'completed', {}, () => h.open(live('elsewhere', 'run-x'))), [], 'another session');
  // A run the user returns to while it is still live is watched again.
  assert.deepEqual(outcome(live('haptic', 'run-8'), 'completed', {}, () => { foreground(h, false); foreground(h, true); h.open(live('haptic', 'run-8')); }), ['success']);
});
test('restoring failed queued input preserves the current draft and never sends it', () => {
  const h=harness();h.open();const p=h.pane;const drafts=[];p.task.draft='Still editing';p.onDraft=(...args)=>drafts.push(args);
  p.restoreQueued('Failed message');assert.deepEqual(drafts,[['Still editing\n\nFailed message',p.task.id]]);
});
test('historical user fork capability is gated by connection and settled run', () => {
  const h=harness();h.open();const p=h.pane;p.capabilities=['session.fork'];p.agentConnected=true;
  assert.equal(p.canFork({role:'user'}),true);assert.equal(p.canFork({role:'assistant'}),false);
  p.task.status='running'; p.agentRunning=true;assert.equal(p.canFork({role:'user'}),false);
});


test('fork preview truncates only the presented history and cancellation restores the original reading anchor', () => {
  const h=harness(); h.ready(); const original=h.pane.task; const messages=original.messages;
  h.scroller.offset=523; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  h.pane.hasUnseenOutput=true;
  const anchor=h.pane.readingAnchorId, offset=h.pane.readingAnchorOffset;
  h.open({...original, draft:'Edited question', forkDraft:{messageId:'first-user-2',sourceLabel:'Original',originalDraft:'Unsent'}});
  h.flush(); assert.equal(h.pane.previewMessages().length,5);
  assert.equal(messages.length,10); assert.equal(h.pane.task.messages,messages);
  assert.equal(h.pane.followLatest,true); assert.equal(h.pane.canFork({role:'user'}),false);
  h.pane.historyWidth=280; h.pane.viewportSizeChanged({width:280,height:400}); h.flush();
  assert.equal(h.pane.inForkPreview(),true); assert.equal(h.pane.task.draft,'Edited question');
  h.open(original); h.flush();
  assert.equal(h.pane.previewMessages().length,10); assert.equal(h.pane.followLatest,false);
  assert.equal(h.pane.hasUnseenOutput,true); assert.equal(h.pane.readingAnchorId,anchor);
  assert.equal(h.pane.readingAnchorOffset,offset); assert.equal(h.scroller.offset,523);
});

test('switching from a fork preview preserves another conversation reading position and returns to the preview', () => {
  const h=harness(); h.open(task('other')); h.flush();
  h.scroller.offset=400; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  const anchor=h.pane.readingAnchorId; const other=h.pane.task;
  const source=task('source'); h.open(source); h.flush();
  const preview={...source,forkDraft:{messageId:'source-user-1',sourceLabel:'Source',originalDraft:''}};
  h.open(preview); h.flush(); h.open(other); h.flush();
  assert.equal(h.pane.followLatest,false); assert.equal(h.pane.readingAnchorId,anchor);
  h.open(preview); h.flush(); assert.equal(h.pane.inForkPreview(),true);
  assert.equal(h.pane.previewMessages().at(-1).id,'source-user-1');
});

test('context and queued send controls retain 44vp hit targets in narrow and large-type panes', () => {
  const h=harness(); h.open(); const p=h.pane; p.capabilities=['session.usage','runs.queue'];
  p.accounts=[{id:'a',provider:'deepseek'}]; p.activeModelName=()=> 'DeepSeek V4 Flash';
  for(const status of ['idle','running']) for(const fontSize of [14,20]) for(const width of [280,320,390,500,800]) {
    p.task.status=status; p.agentRunning=status==='running'; p.appearance.fontSize=fontSize; p.historyWidth=width;
    const actions=44*4+(p.queueControls()?44:0);
    assert.ok(p.modelPillWidth()>=44); assert.ok(p.modelPillWidth()+actions+16<=width,
      status+' '+fontSize+' '+width+' must keep controls separate');
  }
  p.task.status='running'; p.agentRunning=true; p.task.draft='edit'; p.agentConnected=true;
  p.task.forkDraft={messageId:'first-user-1',sourceLabel:'Source',originalDraft:''};
  assert.equal(p.queueControls(),false); assert.equal(p.canSend(),false,'preview may never enqueue into the source run');
});

test('project context control and model width are stable before, during and after remote capability restoration', () => {
  const h = harness(); const p = h.pane;
  p.accounts = [{ id: 'a', provider: 'deepseek' }]; p.activeModelName = () => 'DeepSeek V4 Flash';
  for (const fontSize of [14, 20]) for (const width of [280, 390, 800]) {
    p.appearance.fontSize = fontSize; p.historyWidth = width;
    for (const id of ['first', 'second', 'first']) {
      p.capabilities = []; p.agentConnected = false; p.usage = undefined;
      h.open(task(id));
      assert.equal(p.showSessionControl(), true, 'ring is present on the initial local frame');
      const before = p.modelPillWidth(), reserved = p.composerReservedWidth();
      for (const capabilities of [[], ['sessions.resume'], ['sessions.resume', 'session.usage']]) {
        p.capabilities = capabilities; p.agentConnected = capabilities.length > 0;
        assert.equal(p.showSessionControl(), true);
        assert.equal(p.modelPillWidth(), before, 'capability replies must not shift the model selector');
        assert.equal(p.composerReservedWidth(), reserved);
      }
      p.usage = { contextUsage: { percent: 37 } };
      assert.equal(p.modelPillWidth(), before, 'numeric usage updates keep the same layout');
    }
  }
  h.open({ ...task('global'), scope: 'global' }); p.capabilities = ['app.tools'];
  assert.equal(p.showSessionControl(), false, 'phone sessions still follow their own capabilities');
});

test('context details distinguish connecting, unsupported and unreported usage without inventing zero', () => {
  const { sessionControl: control } = harness();
  assert.equal(control.percent(), '—'); assert.match(control.usageHint(), /连接后/);
  control.connected = true;
  assert.match(control.usageHint(), /暂不提供/); assert.equal(control.percent(), '—');
  control.supported = true;
  assert.match(control.usageHint(), /发送消息后/); assert.equal(control.percent(), '—');
  control.usage = { contextUsage: { percent: 37 } }; control.connected = false;
  assert.equal(control.percent(), '37'); assert.match(control.usageHint(), /最近一次/);
  control.usage = undefined;
  assert.equal(control.percent(), '—'); assert.match(control.usageHint(), /连接后/);
});


function diffTask(id = 'diff', count = 1) {
  return { id, status: 'idle', draft: '', messages: [
    { id: id + '-user', role: 'user', text: 'Edit files', time: '10:00' },
    { id: id + '-assistant', role: 'assistant', text: '', time: '10:01', runId: 'run', content:
      Array.from({ length: count }, (_, index) => ({ type: 'toolCall', toolCallId: 'edit-' + index, toolName: 'edit', status: 'completed',
        diff: { path: 'src/file-' + index + '.ts', patch: '@@ -1 +1 @@\n-old\n+new\n', added: 1, removed: 1, truncated: false } })) }
  ] };
}
function expandDiff(h, next = diffTask()) {
  h.open(next); h.flush();
  const process = h.pane.displayedMessages.find(message => message.kind === 'process');
  if (!process.expanded) h.pane.toggleProcess(process);
  h.pane.beforeDisclosure(); process.items.forEach(block => { block.expanded = true; }); h.pane.contentDisclosureChanged(); h.flush();
  return process;
}

test('tool diff disclosure and its reading slice survive fold resizing and returning from another session', () => {
  const h = harness(), source = diffTask(); expandDiff(h, source);
  const index = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => i).find(i => h.pane.listData.getData(i).kind === 'toolDiff');
  h.scroller.offset = h.scroller.top(index) + 12; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  const anchor = h.pane.readingAnchorId, offset = h.pane.readingAnchorOffset;
  for (const width of [280, 940, 320]) { h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush(); }
  assert.equal(h.pane.displayedMessages[1].items[0].expanded, true);
  h.open(task('other', 1)); h.flush(); h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages[1].expanded, true); assert.equal(h.pane.displayedMessages[1].items[0].expanded, true);
  assert.equal(h.pane.readingAnchorId, anchor); assert.equal(h.pane.readingAnchorOffset, offset);
  assert.equal(h.pane.listData.getData(h.pane.listData.indexOf(anchor)).kind, 'toolDiff');
  assert.equal(h.scroller.offset, h.scroller.top(index) + 12);
});

test('tool disclosure survives cancelled fork preview and explicit collapse stays collapsed after switching', () => {
  const h = harness(), source = diffTask(); expandDiff(h, source);
  h.open({ ...source, forkDraft: { messageId: 'diff-user', sourceLabel: 'Original', originalDraft: '' } }); h.flush();
  assert.equal(h.pane.displayedMessages.length, 1);
  h.open(source); h.flush(); assert.equal(h.pane.displayedMessages[1].items[0].expanded, true);
  h.pane.beforeDisclosure(); h.pane.displayedMessages[1].items[0].expanded = false; h.pane.contentDisclosureChanged();
  h.open(task('other', 1)); h.flush(); h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages[1].items[0].expanded, false);
});

test('disclosure history is bounded and an evicted diff anchor falls back to its visible tool header', () => {
  const h = harness(), first = diffTask('first-diff'); expandDiff(h, first);
  const index = Array.from({ length: h.pane.listData.totalCount() }, (_, i) => i).find(i => h.pane.listData.getData(i).kind === 'toolDiff');
  h.scroller.offset = h.scroller.top(index) + 12; h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped();
  for (let i = 0; i < 34; i++) expandDiff(h, diffTask('later-' + i));
  assert.ok(h.pane.expandedContentByTask.size <= 32); assert.equal(h.pane.expandedContentByTask.has(first.id), false);
  h.open(first); h.flush();
  assert.equal(h.pane.displayedMessages[1].items[0].expanded, false);
  const anchor = h.pane.listData.getData(h.pane.listData.indexOf(h.pane.readingAnchorId));
  assert.equal(anchor.kind, 'content'); assert.equal(anchor.content.toolName, 'edit'); assert.equal(h.pane.readingAnchorOffset, 0);
});

test('one session disclosure cache has a fixed bound, prioritizes its reading block and releases removed history', () => {
  const h = harness(), source = diffTask('many-diffs', 520); expandDiff(h, source);
  const block = h.pane.displayedMessages[1].items[0]; h.pane.readingAnchorId = source.id + ':' + block.id + ':diff:' + block.id + ':chunk-0';
  h.pane.rememberContentDisclosure();
  const retained = h.pane.expandedContentByTask.get(source.id);
  assert.equal(retained.size, 512); assert.equal(retained.has(block.id), true);
  h.open({ ...source, messages: source.messages.slice(0, 1) }); h.flush();
  assert.equal(h.pane.expandedContentByTask.has(source.id), false);
});

test('queue sheet callbacks captured for an old task cannot cancel or restore into the newly selected session', () => {
  const h = harness(); h.open(task('first', 1));
  const source = sources.get('ConversationPane');
  const cancelBody = source.match(/onCancel: \(requestId: string\) => \{([^}]+)\}/)?.[1];
  const restoreBody = source.match(/onRestore: \(entry: AgentQueuedMessage\) => \{([^}]+)\}/)?.[1];
  assert.ok(cancelBody); assert.ok(restoreBody);
  const cancel = new Function('taskId', 'requestId', cancelBody).bind(h.pane, 'first');
  const restore = new Function('taskId', 'entry', restoreBody).bind(h.pane, 'first');
  const calls = []; h.pane.onCancelQueued = id => calls.push(['cancel', id]); h.pane.restoreQueuedEntry = entry => calls.push(['restore', entry.requestId]);
  cancel('queue-1'); restore({ requestId: 'queue-1' });
  assert.deepEqual(calls, [['cancel', 'queue-1'], ['restore', 'queue-1']]);
  h.open(task('second', 1)); calls.length = 0;
  cancel('queue-1'); restore({ requestId: 'queue-1', prompt: 'Old image', images: [{ path: '/work/image.png', mimeType: 'image/png' }] });
  assert.deepEqual(calls, []);
});


test('model selector sizes to content and hides effort before truncating the model during reflow', () => {
  const { pane: p } = harness(); p.task = { ...task(), scope: 'global', draft: 'Keep my draft' };
  p.accounts = [{ id: 'codex', provider: 'openai-codex' }]; p.selectedAccountId = 'codex';
  p.selectedModelId = 'gpt-5.4'; p.selectedThinkingLevel = 'high'; p.modelPickerOpen = true;
  p.thinkingOptions = () => ['off', 'high']; p.activeThinkingLevel = () => 'high';
  p.activeModelName = () => 'GPT-5.4'; p.historyWidth = 350;
  assert.equal(p.showThinking(), true, 'short names can include effort even below the old 420vp breakpoint');
  const shortWidth = p.modelPillWidth();
  p.activeModelName = () => 'GPT 5.4 with a very long model display name'; p.historyWidth = 1000;
  assert.ok(p.modelPillWidth() > 320, 'use available space instead of a fixed 320vp cap');
  assert.equal(p.showThinking(), true); assert.ok(p.modelPillWidth() > shortWidth);
  for (const fontSize of [14, 20]) {
    p.appearance.fontSize = fontSize; p.historyWidth = 320;
    assert.equal(p.showThinking(), false, 'effort yields space to the model name');
    assert.equal(p.showModelName(), true); assert.ok(p.modelPillWidth() <= p.historyWidth - p.composerReservedWidth());
    p.historyWidth = 160;
    assert.equal(p.showModelName(), false, 'only hide the name when even an ellipsis cannot fit');
    assert.ok(p.modelPillWidth() >= 44); assert.equal(p.showThinking(), false);
    p.historyWidth = 1000; assert.equal(p.showThinking(), true); assert.equal(p.showModelName(), true);
  }
  assert.equal(p.modelPickerOpen, true); assert.equal(p.selectedModelId, 'gpt-5.4');
  assert.equal(p.selectedThinkingLevel, 'high'); assert.equal(p.task.draft, 'Keep my draft');
});


test('live process starts folded, survives folding after manual expansion, and collapses all details on completion', () => {
  const h = harness(), source = { ...diffTask('live-tools', 20), status: 'running' };
  h.open(source); h.flush();
  let process = h.pane.displayedMessages.find(m => m.kind === 'process');
  assert.equal(process.expanded, false);
  assert.ok(!mainRows(h).some(row => row.kind === 'content' && row.content?.type === 'toolCall'), 'tool headers stay folded');
  h.pane.toggleProcess(process); h.flush();
  assert.equal(process.expanded, true);
  assert.ok(mainRows(h).some(row => row.kind === 'content' && row.content?.type === 'toolCall'));
  process.items[0].expanded = true; h.pane.contentDisclosureChanged();
  for (const width of [280, 940, 320]) { h.pane.historyWidth = width; h.pane.viewportSizeChanged({width,height:600}); h.pane.onTaskChanged(); h.flush(); }
  assert.equal(process.expanded, true); assert.equal(process.items[0].expanded, true);
  h.pane.toggleProcess(process);
  source.messages[1].content.push({type:'toolCall',toolName:'read',toolCallId:'later',status:'running'});
  h.open(source); h.flush(); assert.equal(process.expanded, false, 'new output respects a manual collapse');
  h.pane.toggleProcess(process); h.pane.jumpToLatest(); h.flush();
  const done = { ...source, status: 'idle', messages: source.messages.concat({id:'final',role:'assistant',text:'All done',content:[{type:'text',text:'All done'}],time:'10:02'}) };
  h.open(done); h.flush(); process = h.pane.displayedMessages.find(m => m.kind === 'process');
  assert.equal(process.expanded, false); assert.ok(process.items.every(b => !b.expanded));
  assert.ok(h.pane.displayedMessages.some(m => m.text === 'All done'));
  h.pane.toggleProcess(process); h.open(done); h.flush();
  assert.equal(process.expanded, true, 'a completed process can be manually reopened');
});

function narrationTask(id = 'narration') {
  const source = { ...diffTask(id, 1), status: 'running' };
  source.messages[1].content.unshift({ type: 'text', text: 'Inspect configuration first.' });
  source.messages[1].content.push({ type: 'thinking', text: 'Check assumptions' });
  source.messages.push({ id: id + '-progress', role: 'assistant', text: '10 streams still fail at 23 seconds.',
    content: [{ type: 'text', text: '10 streams still fail at 23 seconds.' }], status: 'streaming', time: '10:02', runId: 'run' });
  return source;
}
function finishNarration(source, status = 'completed') {
  return { ...source, status: 'idle', messages: source.messages.map(value => ({ ...value, status: 'completed' })).concat({
    id: source.id + '-finish', role: 'assistant', runId: 'run', status, time: '10:03',
    text: status === 'completed' ? 'Final result' : '',
    content: status === 'completed' ? [{ type: 'text', text: 'Final result' }] : [],
    ...(status === 'failed' ? { error: 'Network failure' } : {})
  }) };
}
const mainRows = h => Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));

test('live process starts folded while manual expansion keeps stage and tool disclosure through folding and task switches', () => {
  const h = harness(), source = narrationTask();
  h.open(source); h.flush();
  let process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, false);
  assert.equal(process.items.at(-1).text, '10 streams still fail at 23 seconds.');
  assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === process.items.at(-1).text));
  h.pane.toggleProcess(process); h.flush();
  assert.equal(process.expanded, true);
  const tool = process.items.find(block => block.type === 'toolCall');
  tool.expanded = true; h.pane.contentDisclosureChanged();
  const textRow = mainRows(h).find(row => row.kind === 'markdown' && row.content.id === process.items.at(-1).id);
  assert.ok(textRow);
  for (const width of [280, 940, 320]) {
    h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush();
    assert.equal(mainRows(h).find(row => row.id === textRow.id), textRow);
    assert.equal(process.expanded, true); assert.equal(tool.expanded, true);
  }
  h.open(task('another', 1)); h.flush(); h.open(source); h.flush();
  process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, true);
  assert.equal(process.items.find(block => block.type === 'toolCall').expanded, true);
  assert.ok(mainRows(h).some(row => row.kind === 'markdown' && row.content.text === '10 streams still fail at 23 seconds.'));
});

test('completion folds only after the whole run ends, never after an individual assistant message or tool', () => {
  const h = harness(), source = narrationTask('envelope');
  h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
  source.messages.at(-1).status = 'completed';
  h.open(source); h.flush(); assert.equal(process.running, true); assert.equal(process.expanded, false);
  assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === source.messages.at(-1).text));
  h.pane.jumpToLatest(); h.flush(); h.open(finishNarration(source)); h.flush();
  assert.equal(process.running, false); assert.equal(process.expanded, false);
  assert.deepEqual(mainRows(h).filter(row => row.kind === 'markdown').map(row => row.content.text), ['Final result']);
});

test('reading progress defers automatic completion collapse until returning to latest without changing the reading anchor', () => {
  const h = harness(), source = narrationTask('reading-progress');
  h.open(source); h.flush();
  const process = h.pane.displayedMessages[1];
  h.pane.toggleProcess(process); h.flush();
  const row = mainRows(h).find(row => row.kind === 'markdown');
  const index = h.pane.listData.indexOf(row.id);
  readHistory(h, index * (400 / 3) + 21); h.calls.scroll.length = 0;
  const anchor = h.pane.readingAnchorId;
  assert.equal(anchor, row.id); assert.equal(h.pane.followLatest, false);
  h.open(finishNarration(source)); h.flush();
  assert.equal(process.expanded, true); assert.equal(h.pane.readingAnchorId, anchor);
  assert.ok(h.pane.listData.indexOf(anchor) >= 0);
  assert.ok(!h.calls.scroll.some(call => call.kind === 'edge'));
  h.pane.jumpToLatest(); h.flush();
  assert.equal(process.expanded, false); assert.ok(process.items.every(block => !block.expanded));
  assert.ok(mainRows(h).some(row => row.content?.text === 'Final result'));
});

test('selecting live text keeps the copy menu and process intact when the final answer arrives', () => {
  const h = harness(), source = narrationTask('select-progress');
  h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
  h.pane.toggleProcess(process); h.flush();
  const dismissed = h.calls.dismiss;
  h.calls.selecting = true; h.calls.scroll.length = 0;
  h.open(finishNarration(source)); h.flush();
  assert.equal(process.expanded, true); assert.equal(h.calls.selecting, true); assert.equal(h.calls.dismiss, dismissed);
  assert.equal(h.pane.followLatest, false); assert.ok(!h.calls.scroll.some(call => call.kind === 'edge'));
  h.pane.jumpToLatest(); h.flush();
  assert.equal(process.expanded, false); assert.equal(h.calls.selecting, false);
});

test('a manual completed-process disclosure cancels any deferred automatic collapse', () => {
  const h = harness(), source = narrationTask('manual-progress');
  h.open(source); h.flush();
  const process = h.pane.displayedMessages[1];
  h.pane.toggleProcess(process); h.flush();
  const row = mainRows(h).find(row => row.kind === 'markdown');
  readHistory(h, h.pane.listData.indexOf(row.id) * (400 / 3) + 21);
  const done = finishNarration(source); h.open(done); h.flush(); assert.equal(process.expanded, true);
  h.pane.toggleProcess(process); h.pane.toggleProcess(process);
  h.pane.jumpToLatest(); h.flush(); h.open(done); h.flush();
  assert.equal(process.expanded, true);
});

test('a stopped run between committed messages uses the recovery signal rather than mistaking completed tool steps for success', () => {
  const h = harness(), source = { ...diffTask('between-steps', 3), status: 'running' };
  source.messages[1].content.unshift({ type: 'text', text: 'Work is still in progress.' });
  h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
  const before = JSON.stringify(source.messages);
  h.pane.interrupted = true; h.open({ ...source, status: 'idle' }); h.flush();
  assert.equal(process.status, 'interrupted'); assert.equal(process.expanded, false); assert.match(process.summary, /已中断/);
  assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === 'Work is still in progress.'));
  h.pane.toggleProcess(process); h.flush();
  assert.ok(mainRows(h).some(row => row.kind === 'markdown' && row.content.text === 'Work is still in progress.'));
  assert.equal(h.pane.displayedMessages.at(-1).status, 'interrupted');
  assert.equal(h.pane.recoveryMessageId(), source.messages[1].id);
  assert.equal(JSON.stringify(source.messages), before, 'the display override must not rewrite native completed messages');
});

test('a late interruption keeps the process folded and manual disclosure still works', () => {
  for (const manual of [false, true]) {
    const h = harness(), source = { ...diffTask('late-stop-' + manual, 3), status: 'running' };
    h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
    h.open({ ...source, status: 'idle' }); h.flush(); assert.equal(process.expanded, false);
    if (manual) { h.pane.toggleProcess(process); h.pane.toggleProcess(process); }
    h.pane.interrupted = true; h.pane.onRecoveryChanged(); h.flush();
    assert.equal(process.status, 'interrupted'); assert.equal(process.expanded, false);
    assert.match(process.summary, /已中断/);
    h.pane.toggleProcess(process); h.flush(); assert.equal(process.expanded, true);
  }
});

test('failed and interrupted turns retain progress, errors and recovery instead of collapsing like success', () => {
  for (const status of ['failed', 'interrupted']) {
    const h = harness(), source = narrationTask(status);
    h.open(source); h.flush(); const process = h.pane.displayedMessages[1];
    if (status === 'interrupted') h.pane.interrupted = true;
    const stopped = finishNarration(source, status); h.open(stopped); h.flush();
    assert.equal(process.status, status); assert.equal(process.expanded, false);
    assert.ok(!mainRows(h).some(row => row.kind === 'markdown' && row.content.text === '10 streams still fail at 23 seconds.'));
    h.pane.toggleProcess(process); h.flush();
    assert.ok(mainRows(h).some(row => row.kind === 'markdown' && row.content.text === '10 streams still fail at 23 seconds.'));
    if (status === 'failed') assert.ok(mainRows(h).some(row => row.kind === 'error' && row.text === 'Network failure'));
    else assert.equal(h.pane.recoveryMessageId(), stopped.messages.at(-1).id);
    h.pane.toggleProcess(process); h.open(stopped); h.flush(); assert.equal(process.expanded, false);
    // A fresh authoritative snapshot also exposes the last failed turn after manual expansion.
    const restored = harness(); restored.open(stopped); restored.flush();
    assert.equal(restored.pane.displayedMessages[1].expanded, false);
    restored.pane.toggleProcess(restored.pane.displayedMessages[1]); restored.flush();
    assert.ok(restored.pane.listData.totalCount() > 1);
  }
});

test('a process finished in another session collapses on return while fork previews do not end the live phase', () => {
  const h=harness(), source={...diffTask('away-tools',4),status:'running'};
  h.open(source);h.flush();let process=h.pane.displayedMessages[1];
  h.open({...source,forkDraft:{messageId:'away-tools-user',sourceLabel:'Original',originalDraft:''}});h.flush();
  h.open(source);h.flush();assert.equal(h.pane.displayedMessages[1].expanded,false);
  h.pane.toggleProcess(h.pane.displayedMessages[1]);
  h.open(task('other',1));h.flush();h.open({...source,status:'failed'});h.flush();
  assert.equal(h.pane.displayedMessages[1].expanded,false);
});

test('a successful final answer hides earlier failed attempts in the same turn', () => {
  const h = harness(), source = task('recovered-turn', 0);
  source.status = 'completed';
  source.messages = [
    { id: 'recovered-user', role: 'user', text: 'Deploy', time: '' },
    { id: 'recovered-1', role: 'assistant', runId: 'attempt-1', status: 'failed', error: 'Codex connection interrupted', text: '', time: '' },
    { id: 'recovered-2', role: 'assistant', runId: 'attempt-2', status: 'failed', error: 'Codex connection interrupted', text: '', time: '' },
    { id: 'recovered-3', role: 'assistant', runId: 'attempt-3', status: 'failed', error: 'Codex connection interrupted', text: '', time: '' },
    { id: 'recovered-final', role: 'assistant', runId: 'attempt-4', status: 'completed', text: 'Deployment verified', content: [{ type: 'text', text: 'Deployment verified' }], time: '' }
  ];
  h.open(source); h.flush();
  const assistants = h.pane.displayedMessages.filter(message => message.role === 'assistant');
  assert.equal(assistants.length, 1);
  assert.equal(assistants[0].text, 'Deployment verified');
  assert.equal(assistants.filter(message => message.error).length, 0);
});

test('a continued turn hides earlier failed attempts and keeps the newest run', () => {
  const h = harness(), source = task('continued-runs', 0);
  source.status = 'idle';
  source.messages = [
    { id: 'continued-user', role: 'user', text: 'Deploy', time: '' },
    { id: 'continued-1', role: 'assistant', runId: 'run-1', status: 'failed', error: 'Network failure', text: 'first attempt',
      content: [{ type: 'text', text: 'first attempt' }] },
    { id: 'continued-2', role: 'assistant', runId: 'run-2', status: 'failed', error: 'Network failure', text: 'second attempt',
      content: [{ type: 'text', text: 'second attempt' }] },
    { id: 'continued-3', role: 'assistant', runId: 'run-3', status: 'failed', error: 'Network failure', text: 'latest attempt',
      content: [{ type: 'text', text: 'latest attempt' }] }
  ];
  h.open(source); h.flush();
  const text = h.pane.displayedMessages.map(message => message.text).join('\n');
  assert.ok(!text.includes('first attempt'));
  assert.ok(!text.includes('second attempt'));
  assert.ok(text.includes('latest attempt'));
  assert.equal(h.pane.displayedMessages.filter(message => message.role === 'user').length, 1);
});

test('all changed files expand independently and clicks route the saved turn without scrolling into tool logs', async () => {
  const h = harness(), source = diffTask('summary', 4), opened = [];
  source.messages[1].turnChanges = { turnId: 'native-user', root: '/project', state: 'completed', fileCount: 5, files: Array.from({ length: 5 }, (_, i) =>
    ({ path: 'src/file-' + i + '.ts', previousPath: '', status: 'M', added: i + 1, removed: 1, binary: false })) };
  const savedChanges = source.messages[1].turnChanges; source.messages[1].turnChanges = { ...savedChanges, files: [] };
  h.pane.onReadChanges = async () => savedChanges;
  h.pane.onOpenTurnDiff = (...args) => opened.push(args);
  h.open(source); h.flush();
  const process = h.pane.displayedMessages[1];
  assert.equal(process.expanded, false); assert.equal(process.filesExpanded, false);
  h.pane.toggleFiles(process); await new Promise(resolve => setImmediate(resolve)); h.flush();
  assert.equal(process.filesExpanded, true); assert.equal(process.expanded, false);
  const rows = () => Array.from({ length: h.pane.listData.totalCount() }, (_, i) => h.pane.listData.getData(i));
  assert.equal(rows().filter(r => r.kind === 'changedFile').length, 5);
  const scrolls = h.calls.scroll.length;
  h.pane.openProcessFile(process, 'src/file-4.ts'); h.flush();
  assert.deepEqual(opened, [['summary', 'native-user', 'src/file-4.ts']]);
  assert.equal(h.calls.scroll.length, scrolls);
  assert.equal(rows().filter(r => r.kind === 'toolDiff').length, 0);
  for (const width of [280, 940, 320]) {
    h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush();
    assert.equal(process.filesExpanded, true); assert.equal(process.expanded, false);
  }
  h.open(task('other', 1)); h.flush();
  h.pane.openProcessFile(process, 'src/file-0.ts'); assert.equal(opened.length, 1);
  h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages[1].filesExpanded, true);
  h.pane.toggleFiles(h.pane.displayedMessages[1]); h.flush();
  assert.equal(rows().filter(r => r.kind === 'changedFile').length, 0);
});

test('transport errors are independent of whichever history page is displayed', () => {
  const h = harness(), source = task('error', 1);
  source.messages[1].error = '模型服务暂不可用';
  h.open(source); h.flush();
  h.pane.agentError = '';
  assert.equal(h.pane.connectionError(), '');
  h.pane.agentError = 'SSH 已断开';
  assert.equal(h.pane.connectionError(), 'SSH 已断开');
  h.open(task('healthy', 1)); h.flush();
  assert.equal(h.pane.connectionError(), 'SSH 已断开');
  h.pane.agentError = '';
  assert.equal(h.pane.connectionError(), '');
});

test('expanded historical errors survive folding and switching conversations', () => {
  const h = harness(), source = task('error-disclosure', 2);
  source.messages[1].error = 'HTTP 503'; source.messages[1].status = 'failed';
  h.open(source); h.flush();
  const error = h.pane.displayedMessages.find(message => message.error);
  assert.equal(error.errorCollapsed, true);
  h.pane.beforeDisclosure(); error.errorExpanded = true; h.pane.contentDisclosureChanged(); h.flush();
  for (const width of [280, 940, 320]) {
    h.pane.historyWidth = width; h.pane.viewportSizeChanged({ width, height: 600 }); h.pane.onTaskChanged(); h.flush();
    assert.equal(h.pane.displayedMessages.find(message => message.error).errorExpanded, true);
  }
  h.open(task('other-error', 1)); h.flush(); h.open(source); h.flush();
  assert.equal(h.pane.displayedMessages.find(message => message.error).errorExpanded, true);
});

test('latest-input editing and continuation follow the current tail and execution state', () => {
 const h = harness(), pane = h.pane;
 pane.task = task('edit', 2); pane.history = { revision: '4', total: 4 }; pane.agentConnected = true; pane.capabilities = ['session.edit'];
 const first = { ...pane.task.messages[0], piEntryId: '1' }, last = { ...pane.task.messages[2], piEntryId: '3' };
 assert.equal(pane.canEdit(first), false); assert.equal(pane.canEdit(last), true);
 pane.task.status = 'running'; pane.agentRunning = true; assert.equal(pane.canEdit(last), false); pane.task.status = 'idle'; pane.agentRunning = false;
 pane.interrupted = true; assert.equal(pane.showContinue(), true);
 pane.task.forkDraft = { editing: true, messageId: last.id, entryId: '3' };
 assert.equal(pane.showContinue(), false); assert.match(pane.placeholder(), /重新发送/); pane.task.forkDraft = undefined;
 pane.history.after = '4'; assert.equal(pane.canEdit(last), false);
});

test('language changes relabel cached process rows without replacing scroll anchors, disclosures, drafts, or active state', () => {
  const locale = { language: 'zh-CN' }, h = harness(locale);
  const source = narrationTask('localized-live');
  source.draft = '用户草稿 stays exactly as written';
  source.attachments = [{ id: 'attachment-one', name: '设计.png', status: 'ready' }];
  const process = expandDiff(h, source);
  const tool = process.items.find(block => block.type === 'toolCall');
  process.filesExpanded = true;
  const originalMessages = source.messages, originalAttachments = source.attachments;
  const originalRows = mainRows(h), originalBlocks = process.items.slice();
  const rowIndex = originalRows.findIndex(row => row.kind === 'toolDiff');
  assert.ok(rowIndex >= 0);
  h.scroller.offset = h.scroller.top(rowIndex) + 12;
  h.pane.userWillScroll(ScrollSource.DRAG); h.pane.scrollStopped(); h.flush();
  const readingId = h.pane.readingAnchorId, readingOffset = h.pane.readingAnchorOffset;
  const paneOffset = h.scroller.offset, oldSummary = process.summary;
  h.pane.modelPickerOpen = true; h.pane.queueModeOpen = true; h.pane.composerFocused = true;
  h.pane.queue = [{ requestId: 'queued-one', prompt: '下一个步骤', status: 'queued', mode: 'followUp' }];
  h.pane.voiceInput = { taskId: source.id, busy: true, status: 'listening', seconds: 7, permissionRequired: false, levels: [0.4], levelAvailable: true };
  const queue = h.pane.queue, recording = h.pane.voiceInput;
  const beforeCalls = { dispose: h.calls.dispose, cancel: h.calls.cancel, dismiss: h.calls.dismiss };
  assert.match(oldSummary, /正在处理|执行过程/);

  locale.language = 'en'; h.pane.appLanguageRevision++; h.pane.onLanguageChanged(); h.flush();
  assert.equal(h.pane.task, source);
  assert.equal(source.messages, originalMessages);
  assert.equal(source.attachments, originalAttachments);
  assert.equal(source.draft, '用户草稿 stays exactly as written');
  assert.equal(source.status, 'running');
  assert.equal(h.pane.queue, queue);
  assert.equal(h.pane.voiceInput, recording);
  assert.equal(recording.status, 'listening');
  assert.equal(h.pane.displayedMessages.find(item => item.id === process.id), process);
  assert.equal(process.items[0], originalBlocks[0]);
  assert.equal(process.items.find(item => item.id === tool.id), tool);
  assert.equal(tool.expanded, true);
  assert.equal(process.filesExpanded, true);
  assert.match(process.summary, /Working|Execution/);
  assert.notEqual(process.summary, oldSummary);
  const translatedRows = mainRows(h);
  assert.deepEqual(translatedRows.map(row => row.id), originalRows.map(row => row.id));
  originalRows.forEach((row, index) => assert.equal(translatedRows[index], row));
  assert.equal(h.pane.readingAnchorId, readingId);
  assert.equal(h.pane.readingAnchorOffset, readingOffset);
  assert.equal(h.scroller.offset, paneOffset);
  assert.equal(h.pane.followLatest, false);
  assert.equal(h.pane.modelPickerOpen, true); assert.equal(h.pane.queueModeOpen, true);
  assert.equal(h.pane.composerFocused, true);
  assert.deepEqual({ dispose: h.calls.dispose, cancel: h.calls.cancel, dismiss: h.calls.dismiss }, beforeCalls);

  locale.language = 'zh-CN'; h.pane.appLanguageRevision++; h.pane.onLanguageChanged(); h.flush();
  assert.equal(process.summary, oldSummary);
  assert.equal(h.pane.readingAnchorId, readingId); assert.equal(h.scroller.offset, paneOffset);
});

test('language changes invalidate localized fallback navigation labels while keeping native anchor identities', () => {
  const locale = { language: 'zh-CN' }, h = harness(locale);
  const source = { id: 'empty-label', status: 'idle', draft: 'keep', messages: [{ id: 'empty-user', role: 'user', text: '', time: '10:00' }] };
  h.open(source); h.flush();
  const before = plain(h.pane.anchors);
  assert.equal(before[0].label, '新消息');
  locale.language = 'en'; h.pane.appLanguageRevision++; h.pane.onLanguageChanged(); h.flush();
  assert.equal(h.pane.anchors[0].label, 'New message');
  assert.equal(h.pane.anchors[0].id, before[0].id);
  assert.equal(h.pane.anchors[0].messageId, before[0].messageId);
  assert.equal(source.draft, 'keep');
});

for (const status of ['failed', 'interrupted']) test(`${status} reply and composer use guarded continuation with persistent inline errors`, async () => {
 const h = harness(), pane = h.pane; h.open(task('recovery', 1)); h.flush();
 pane.agentConnected = true; pane.capabilities = ['runs.recover']; pane.failedRun = status === 'failed'; pane.interrupted = status === 'interrupted';
 let count = 0, reject; pane.onContinue = () => { count++; return new Promise((_resolve, fail) => { reject = fail; }); };
 assert.equal(pane.primaryContinue(), true); assert.equal(pane.primaryCanSend(), true);
 const pending = pane.continueExecution(); await pane.continueExecution(); pane.primarySend();
 assert.equal(count, 1); reject(Error('Recovery unavailable')); await pending;
 assert.equal(pane.recoveryError, 'Recovery unavailable'); assert.equal(pane.recovering, false);
 pane.historyWidth = 400; pane.onTaskChanged(); assert.equal(pane.recoveryError, 'Recovery unavailable');
 pane.task.draft = 'keep draft'; pane.task.attachments = [{ id: 'picture', name: 'photo.png' }];
 assert.equal(pane.primaryContinue(), false); pane.onContinue = async () => { count++; };
 await pane.continueExecution(); assert.equal(count, 2); assert.equal(pane.recoveryError, '');
 assert.equal(pane.task.draft, 'keep draft'); assert.equal(pane.task.attachments.length, 1);
 for (const key of ['agentBusy', 'contextChanging', 'recoveryBlocked']) { pane[key] = true; await pane.continueExecution(); assert.equal(count, 2); pane[key] = false; }
 pane.capabilities = []; await pane.continueExecution(); assert.equal(count, 2);
 pane.capabilities = ['runs.recover']; pane.history = { after: 'older', total: 3, revision: '1' }; await pane.continueExecution(); assert.equal(count, 2);
 pane.history = undefined; pane.agentConnected = false; await pane.continueExecution(); assert.equal(count, 2);
});

test('cached final answers remain visible during connection and status refresh instead of becoming live process output', () => {
  const h=harness(), p=h.pane;
  const source=task('cached-final',1);
  source.messages[1].content=[{type:'toolCall',toolCallId:'tool',toolName:'read',status:'completed'},
    {type:'text',text:'The saved final answer'}];
  source.messages[1].text='The saved final answer';
  p.agentConnected=false; p.agentBusy=true; p.agentStatePending=true;
  h.open(source);
  assert.equal(p.running(),false);
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='The saved final answer'));
  assert.equal(p.displayedMessages.some(m=>m.kind==='process'&&m.running),false);
  p.task.status='running'; p.agentRunning=true; p.agentRunning=true; p.agentConnected=true;
  p.onExecutionStateChanged();
  assert.equal(p.running(),false,'an unconfirmed cached run is not live execution');
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='The saved final answer'));
  p.agentRunning=false; p.agentStatePending=false; p.agentBusy=false; p.onExecutionStateChanged();
  assert.equal(p.running(),false,'persisted task status cannot override the authoritative idle state');
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='The saved final answer'));
});
test('confirmed execution changes rebuild the tail without requiring a task message mutation', () => {
  const h=harness(), p=h.pane, source=task('live-tail',1);
  source.messages[1].content=[{type:'toolCall',toolCallId:'tool',toolName:'read',status:'completed'},
    {type:'text',text:'Current output'}];
  source.messages[1].text='Current output';
  h.open(source); p.agentConnected=true; p.agentRunning=true; p.onExecutionStateChanged();
  assert.equal(p.running(),true);
  assert.equal(p.displayedMessages.some(m=>m.kind==='message'&&m.role==='assistant'),false);
  assert.ok(p.displayedMessages.some(m=>m.kind==='process'&&m.running));
  p.agentRunning=false; p.onExecutionStateChanged();
  assert.ok(p.displayedMessages.some(m=>m.kind==='message'&&m.text==='Current output'));
  assert.equal(p.displayedMessages.some(m=>m.kind==='process'&&m.running),false);
});

test('automatic connection progress stays in the composer while errors and required setup remain actionable', () => {
  const h=harness(),p=h.pane;h.open();
  p.accounts=[{id:'a',provider:'deepseek'}];p.agentConnected=false;p.agentConnectionBusy=true;
  assert.equal(p.showConnectionFeedback(),false);
  p.agentNeedsInteraction=true;assert.equal(p.showConnectionFeedback(),true);p.agentNeedsInteraction=false;
  p.agentConnectionBusy=false;p.agentError='Connection failed';assert.equal(p.showConnectionFeedback(),true);
  p.agentConnected=true;p.agentError='';assert.equal(p.showConnectionFeedback(),false);
  p.accounts=[];assert.equal(p.showConnectionFeedback(),true);
});
