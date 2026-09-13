import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { runInNewContext } from 'node:vm';
import { test } from 'node:test';
import { loadEts } from './helpers/ets-loader.mjs';

const require = createRequire(import.meta.url);
const ts = require('/Applications/DevEco-Studio.app/Contents/tools/hvigor/hvigor/node_modules/typescript/lib/typescript.js');
const navigation = loadEts('entry/src/main/ets/model/ConversationNavigation.ets');
const presentation = loadEts('entry/src/main/ets/model/MarkdownPresentation.ets', {}, { Observed: target => target });
const sources = new Map();
function compileController(name) {
  const source = readFileSync(new URL('../entry/src/main/ets/components/' + name + '.ets', import.meta.url), 'utf8');
  sources.set(name, source);
  // Compile the production controller, removing only ArkUI view members and decorators.
  const logic = source
    .replace(/^  @Builder\b[\s\S]*?^  }\r?$/gm, '')
    .replace(/^  build\(\) \{[\s\S]*?^  }\r?$/gm, '')
    .replace(/@Watch\([^\r\n)]*\)[ \t]*/g, '')
    .replace(/@(Component|Prop|State)\b[ \t]*/g, '')
    .replace(new RegExp('^export struct ' + name + '\\s*\\{', 'm'), 'export class ' + name + ' {');
  assert.match(logic, new RegExp('export class ' + name));
  assert.equal(/^\s*@\w+/m.test(logic), false, 'new decorators need an explicit controller extraction update');
  const compiled = ts.transpileModule(logic, {
    fileName: name + '.logic.ts', reportDiagnostics: true,
    compilerOptions: { module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2020 }
  });
  assert.deepEqual(compiled.diagnostics.filter(item => item.category === ts.DiagnosticCategory.Error), []);
  return compiled.outputText;
}
const paneCode = compileController('ConversationPane');
const navigatorCode = compileController('ConversationNavigator');
const plain = value => JSON.parse(JSON.stringify(value));
const TouchType = { Down: 0, Up: 1, Move: 2, Cancel: 3 };
const ScrollSource = { DRAG: 0, FLING: 1, SCROLLER: 2, SCROLLER_ANIMATION: 3, EDGE_EFFECT: 4 };

function task(id = 'first', rounds = 5) {
  return { id, status: 'idle', draft: '', messages: Array.from({ length: rounds }, (_, index) => [
    { id: id + '-user-' + index, role: 'user', text: 'Question ' + index, time: '10:00' },
    { id: id + '-assistant-' + index, role: 'assistant', text: 'Answer ' + index, time: '10:01' }
  ]).flat() };
}

function harness() {
  const calls = { scroll: [], dismiss: 0, dispose: 0, begin: 0, cancel: 0, jump: [] };
  const timers = new Map();
  let nextTimer = 0;
  class Scroller {
    offset = 0;
    limit = 2000;
    currentOffset() { return { xOffset: 0, yOffset: this.offset }; }
    isAtEnd() { return this.offset >= this.limit; }
    scrollTo(options) { calls.scroll.push({ kind: 'position', ...plain(options) }); this.offset = options.yOffset; }
    scrollEdge(edge) { calls.scroll.push({ kind: 'edge', edge }); this.offset = this.limit; }
  }
  const dependencies = {
    '../model/ConversationNavigation': navigation,
    '../model/MarkdownPresentation': presentation,
    '../service/ChatTextSelection': {
      ChatTextSelection: { dismiss() { calls.dismiss++; } },
      ChatTextSelectionOwner: class { dispose() { calls.dispose++; } }
    }
  };
  const globals = { Scroller, TouchType, ScrollSource, Edge: { Bottom: 'bottom' },
    setTimeout(callback) { const id = ++nextTimer; timers.set(id, callback); return id; },
    clearTimeout(id) { timers.delete(id); }
  };
  function load(code, name) {
    const exports = {};
    runInNewContext(code, { ...globals, exports, require(name) {
      if (!(name in dependencies)) throw Error('Unexpected runtime dependency: ' + name);
      return dependencies[name];
    } });
    return new exports[name]();
  }
  const pane = load(paneCode, 'ConversationPane');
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
    rail.availableWidth = pane.historyWidth;
    const next = contextKey.call(pane);
    if (next !== rail.contextKey) { rail.contextKey = next; rail.cancelPreview(); }
  }
  function flush() {
    const pending = [...timers.entries()];
    for (const [id, callback] of pending) if (timers.delete(id)) callback();
  }
  function open(next = task()) {
    pane.task = next; pane.onTaskChanged(); syncRail();
    return next;
  }
  function measure() {
    for (let index = 0; index < pane.anchors.length; index++) {
      pane.measureMessage(pane.task.id, pane.anchors[index].messageId, 6 + index * 400);
    }
    syncRail();
  }
  function touch(type, points) {
    let stopped = false;
    rail.touch({ type, changedTouches: points.map(([id, y]) => ({ id, y, x: 20 })), stopPropagation() { stopped = true; } });
    assert.equal(stopped, true, 'rail gestures must not become sidebar swipes');
  }
  function ready() { open(); flush(); measure(); flush(); calls.scroll.length = 0; }
  return { pane, rail, calls, timers, flush, open, measure, touch, syncRail, ready, scroller: pane.messageScroller };
}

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
  assert.deepEqual(h.calls.scroll, [{ kind: 'position', xOffset: 0, yOffset: 1200, animation: false }]);
  assert.equal(h.pane.activeAnchor, 3);
  assert.equal(h.pane.followByTask.get('first'), false);
  assert.equal(h.pane.scrollOffsets.get('first'), 1200);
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
    assert.deepEqual(h.calls.scroll, following ? [{ kind: 'edge', edge: 'bottom' }] : []);
    assert.equal(h.pane.hasUnseenOutput, !following);
    h.rail.cancelPreview(); assert.equal(h.calls.cancel, 1, 'repeated lifecycle cancellation is idempotent');
  }
});

test('streaming output cannot pull a reader or an active preview to latest; explicit latest restores following', () => {
  const h = harness(); h.ready();
  h.touch(TouchType.Down, [[1, 106]]);
  h.pane.task.messages.at(-1).text += ' streaming'; h.pane.onTaskChanged();
  h.flush(); assert.deepEqual(h.calls.scroll, []);
  h.touch(TouchType.Up, [[1, 106]]); h.calls.scroll.length = 0;
  h.pane.task.messages.at(-1).text += ' more'; h.pane.onTaskChanged();
  h.flush(); assert.deepEqual(h.calls.scroll, []);
  assert.equal(h.pane.hasUnseenOutput, true);
  h.pane.jumpToLatest(); h.flush();
  assert.equal(h.pane.followLatest, true); assert.equal(h.pane.hasUnseenOutput, false);
  assert.equal(h.pane.followByTask.get('first'), true);
  assert.deepEqual(h.calls.scroll, [{ kind: 'edge', edge: 'bottom' }]);
  h.calls.scroll.length = 0; h.scroller.limit += 100; h.pane.onAgentContentChanged(); h.flush();
  assert.deepEqual(h.calls.scroll, [{ kind: 'edge', edge: 'bottom' }]);
});

test('starting preview cancels already queued stream scrolling and unavailable anchors restore following', () => {
  const h = harness(); h.ready(); h.pane.onAgentContentChanged();
  assert.equal(h.timers.size, 1);
  h.touch(TouchType.Down, [[1, 106]]); h.flush();
  assert.deepEqual(h.calls.scroll, []);
  h.pane.messagePositions.delete('first-user-1');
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
  assert.equal(h.pane.messagePositions.size, 0, 'positions must be measured in the new session');
  assert.equal(h.pane.scrollOffsets.get(first.id), 523);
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
  h.pane.followLatest = false; h.pane.scheduleScroll(333);
  const staleCallback = [...h.timers.values()][0];
  h.pane.scrollOffsets.set('second', 777); h.pane.followByTask.set('second', false);
  h.open(task('second'));
  assert.equal(h.timers.size, 2, 'switch replaces the old scroll timer and starts an auxiliary baseline batch');
  assert.equal([...h.timers.values()].includes(staleCallback), false);
  h.flush(); assert.equal(h.scroller.offset, 777);
  h.calls.scroll.length = 0;
  staleCallback();
  assert.deepEqual(h.calls.scroll, []); assert.equal(h.scroller.offset, 777);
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
  assert.equal(h.pane.followLatest, false); assert.equal(h.pane.scrollOffsets.get('first'), 500);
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
    { id: 'opening-assistant', role: 'assistant', text: 'Hello', time: '' });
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

test('visibility checks use the final layout batch and ignore measurements from a previous task', () => {
  const h = harness(); h.open(task('old', 20)); h.flush();
  h.pane.historyHeight = 400; h.pane.contentHeight = 1800; h.pane.scheduleMeasurements();
  h.pane.historyHeight = 1000; h.pane.scheduleMeasurements(); h.flush();
  assert.equal(h.pane.showNavigator(), false, 'an intermediate height cannot latch the rail');
  h.pane.historyHeight = 600; h.pane.contentHeight = 2000; h.pane.scheduleMeasurements();
  const stale = [...h.timers.values()][0];
  h.open(task('new', 20));
  assert.equal(h.pane.contentHeight, 0); stale(); h.flush();
  assert.equal(h.pane.showNavigator(), false, 'new task has no measured overflow yet');
});

test('measured anchors follow actual content positions and ignore stale or invalid measurements', () => {
  const h = harness(); h.ready();
  h.pane.measureMessage('old-session', 'first-user-1', 8);
  h.pane.measureMessage('first', 'first-user-1', NaN);
  assert.equal(h.pane.messagePositions.get('first-user-1'), 406);
  h.scroller.offset = 500; h.pane.updateActiveAnchor(); assert.equal(h.pane.activeAnchor, 1);
  h.pane.measureMessage('first', 'first-user-1', 900); h.flush();
  assert.equal(h.pane.activeAnchor, 0, 'late Markdown layout uses the new measured position');
  h.scroller.offset = 1200; h.pane.updateActiveAnchor(); assert.equal(h.pane.activeAnchor, 3);
  h.pane.jumpToAnchor('anchor-first-user-1');
  assert.equal(h.scroller.offset, 894, 'jump uses measured height instead of uniform turn estimates');
});

test('disappearance cancels gestures and timers while retaining the session reading position', () => {
  const h = harness(); h.ready(); h.scroller.offset = 642; h.pane.followLatest = false;
  h.touch(TouchType.Down, [[9, 106]]); h.pane.onAgentContentChanged();
  h.rail.aboutToDisappear(); h.pane.aboutToDisappear(); h.flush();
  assert.equal(h.calls.dispose, 1); assert.equal(h.calls.cancel, 1);
  assert.equal(h.rail.previewId, ''); assert.equal(h.timers.size, 0);
  assert.deepEqual(h.calls.scroll, []);
  assert.equal(h.pane.scrollOffsets.get('first'), 642); assert.equal(h.pane.followByTask.get('first'), false);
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
    assert.match(sources.get('ConversationPane'), /@Watch\('onAuxiliaryContentChanged'\) approvals/);
    for (const phase of ['connecting', 'verify', 'auth', 'bootstrap', 'ready']) {
      h.pane.agentStatus = phase; h.pane.agentBusy = phase !== 'ready'; h.pane.agentConnected = phase === 'ready';
      h.pane.task = { ...h.pane.task, messages: plain(h.pane.task.messages) }; h.pane.onTaskChanged();
      h.pane.executionHistory = []; h.pane.onAuxiliaryContentChanged();
      h.pane.approvals = []; h.pane.onAuxiliaryContentChanged();
      assert.equal(h.timers.size, 1, 'the two auxiliary props share one comparison batch');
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
  h.pane.approvals = [{ approvalId: 'approve-1', toolName: 'bash', input: { command: 'npm test' } }];
  h.pane.onAuxiliaryContentChanged(); h.flush(); h.calls.scroll.length = 0;
  assert.equal(h.pane.auxiliaryBaseline, true); assert.equal(h.pane.hasUnseenOutput, false);
  for (let index = 0; index < 4; index++) {
    h.pane.executionHistory = plain(h.pane.executionHistory); h.pane.onAuxiliaryContentChanged();
    h.pane.approvals = plain(h.pane.approvals); h.pane.onAuxiliaryContentChanged(); h.flush();
  }
  assert.deepEqual(h.calls.scroll, []); assert.equal(h.pane.hasUnseenOutput, false);
});

test('changed tool records or approval content still follow new output or notify an old-history reader', () => {
  for (const following of [true, false]) for (const kind of ['executionHistory', 'approvals']) {
    const h = harness(); h.ready(); h.pane.followLatest = following;
    if (kind === 'executionHistory') h.pane.executionHistory = ['Read README'];
    else h.pane.approvals = [{ approvalId: 'approval', toolName: 'bash', input: { command: 'npm test' } }];
    h.scroller.limit += 100; h.pane.onAuxiliaryContentChanged(); h.flush(); h.flush();
    assert.equal(h.pane.hasUnseenOutput, !following);
    assert.deepEqual(h.calls.scroll, following ? [{ kind: 'edge', edge: 'bottom' }] : []);
    h.calls.scroll.length = 0; h.pane.hasUnseenOutput = false;
    if (kind === 'executionHistory') h.pane.executionHistory = ['Read config'];
    else h.pane.approvals[0].input.command = 'npm lint';
    h.scroller.limit += 100; h.pane.onAuxiliaryContentChanged(); h.flush(); h.flush();
    assert.equal(h.pane.hasUnseenOutput, !following, 'same-length arrays can have changed content');
    assert.deepEqual(h.calls.scroll, following ? [{ kind: 'edge', edge: 'bottom' }] : []);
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
    h.pane.task = plain(h.pane.task); h.pane.task.messages[index][field] = value; h.pane.onTaskChanged();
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
  assert.deepEqual(h.calls.scroll, [{ kind: 'edge', edge: 'bottom' }]);
  h.pane.jumpToLatest(); h.flush(); assert.equal(h.calls.scroll.length, 1);
});
