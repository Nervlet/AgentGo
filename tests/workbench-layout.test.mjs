import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from './helpers/ets-loader.mjs';
const { workbenchPaneMode, canSplitWorkbench } = loadEts('entry/src/main/ets/model/WorkbenchLayout.ets');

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

const { canDockWorkbenchProjects, workbenchContentWidth, workbenchChatWidth, WORKBENCH_DIVIDER_WIDTH } = loadEts('entry/src/main/ets/model/WorkbenchLayout.ets');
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
