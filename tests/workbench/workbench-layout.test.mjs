import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
const { workbenchPaneMode, canSplitWorkbench } = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');

test('folding a split workspace temporarily uses one pane and unfolding restores the split', () => {
  const widths = [940, 700, 599, 480, 599, 700, 940];
  assert.deepEqual(widths.map(width => workbenchPaneMode(width, true, false)),
    ['split', 'split', 'tools', 'tools', 'tools', 'split', 'split']);
});
test('opening tools while folded does not imply a maximized wide-screen workspace', () => {
  assert.equal(workbenchPaneMode(480, false, false), 'chat');
  assert.equal(workbenchPaneMode(480, true, false), 'tools');
  assert.equal(workbenchPaneMode(940, true, false), 'split');
});
test('an explicit maximum survives folding; restoring split view works without closing tools', () => {
  for (const width of [940, 480, 940]) assert.equal(workbenchPaneMode(width, true, true), 'tools');
  assert.equal(workbenchPaneMode(940, true, false), 'split');
});
test('closed tools stay closed across fold and unfold, regardless of previous maximization', () => {
  for (const width of [480, 940]) {
    assert.equal(workbenchPaneMode(width, false, false), 'chat');
    assert.equal(workbenchPaneMode(width, false, true), 'chat');
  }
});
test('the breakpoint is measured in viewport width, so keyboard height cannot maximize tools', () => {
  assert.equal(canSplitWorkbench(599), false);
  assert.equal(canSplitWorkbench(600), true);
  assert.equal(workbenchPaneMode(600, true, false), 'split');
});

const { canDockWorkbenchProjects, workbenchContentWidth, workbenchChatWidth, WORKBENCH_DIVIDER_WIDTH } = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
test('project docking reserves only the project list and both work panes', () => {
  for (const width of [600, 648, 700, 760, 791, 792, 940, 1200]) {
    const docked = canDockWorkbenchProjects(width);
    assert.equal(docked, width >= 792);
    const content = workbenchContentWidth(width, docked);
    assert.equal(workbenchPaneMode(content, true, false), 'split');
    for (const ratio of [-2, 0.2, 0.52, 0.9, 4]) {
      const chat = workbenchChatWidth(content, ratio);
      const tools = content - chat - WORKBENCH_DIVIDER_WIDTH;
      assert.ok(chat >= 280, 'chat stays readable at ' + width);
      assert.ok(tools >= 308, 'tool tabs stay touchable at ' + width);
      assert.equal(chat + tools + WORKBENCH_DIVIDER_WIDTH, content);
    }
  }
});
test('hidden projects leave the entire narrow viewport to the selected pane', () => {
  assert.equal(workbenchContentWidth(400, false), 400);
  assert.equal(workbenchPaneMode(workbenchContentWidth(400, false), true, false), 'tools');
});

const { workbenchBottomExtension } = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
test('workbench reuses only the spare gesture inset and yields it to the keyboard or explicit full screen', () => {
  assert.equal(workbenchBottomExtension(28, false, false), 16);
  assert.equal(workbenchBottomExtension(16, false, false), 4);
  for (const inset of [0, 8, 12, -1, NaN]) assert.equal(workbenchBottomExtension(inset, false, false), 0);
  assert.equal(workbenchBottomExtension(28, true, false), 0);
  assert.equal(workbenchBottomExtension(28, false, true), 0);
});


const { workbenchSplitPreview, WORKBENCH_TOOL_MIN_WIDTH } = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
test('split drag keeps normal minimum widths and adds resisted slide only past the right limit', () => {
  for (const width of [600, 748, 940, 1200]) {
    const start = workbenchChatWidth(width, 0.52);
    const minimumToolsChat = width - WORKBENCH_DIVIDER_WIDTH - WORKBENCH_TOOL_MIN_WIDTH;
    const toLimit = minimumToolsChat - start;
    for (const offset of [-1000, -10, 0, toLimit]) {
      const preview = workbenchSplitPreview(width, start, offset);
      assert.equal(preview.overdrag, 0); assert.ok(preview.chatWidth >= 280);
      assert.ok(width - 1 - preview.chatWidth >= WORKBENCH_TOOL_MIN_WIDTH);
    }
    const resisted = workbenchSplitPreview(width, start, toLimit + 100);
    assert.equal(resisted.chatWidth, minimumToolsChat);
    assert.equal(resisted.overdrag, 78);
    assert.ok(resisted.progress < 0.5);
    const close = workbenchSplitPreview(width, start, toLimit + 210);
    assert.ok(close.progress > 0.5);
    assert.equal(workbenchSplitPreview(width, start, toLimit).overdrag, 0, 'dragging back removes the dismissal preview');
    assert.equal(workbenchSplitPreview(width, start, 1e6).progress, 1, 'cannot slide beyond the screen');
  }
});

test('fullscreen terminal keeps its full width and reserves only 16vp above and below', () => {
  const { fullscreenTerminalInsets } = loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
  const plain = value => JSON.parse(JSON.stringify(value));
  assert.deepEqual(plain(fullscreenTerminalInsets(true)), { top: 16, right: 0, bottom: 16, left: 0 });
  assert.deepEqual(plain(fullscreenTerminalInsets(false)), { top: 0, right: 0, bottom: 0, left: 0 });
});

test('fullscreen tool content reserves only reported cutouts, with no fixed border', () => {
  const {fullscreenToolInsets}=loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets');
  const plain=v=>JSON.parse(JSON.stringify(v));
  assert.deepEqual(plain(fullscreenToolInsets(false,40,30,25,30)),{top:0,right:0,bottom:0,left:0});
  assert.deepEqual(plain(fullscreenToolInsets(true,0,0,0,0)),{top:0,right:0,bottom:0,left:0});
  assert.deepEqual(plain(fullscreenToolInsets(true,3,4,5,6)),{top:3,right:4,bottom:5,left:6});
  assert.deepEqual(plain(fullscreenToolInsets(true,0,32,0,0)),{top:0,right:32,bottom:0,left:0});
  assert.deepEqual(plain(fullscreenToolInsets(true,40,30,25,35)),{top:40,right:30,bottom:25,left:35});
  assert.deepEqual(plain(fullscreenToolInsets(true,NaN,-2,Infinity,-1)),{top:0,right:0,bottom:0,left:0});
});
