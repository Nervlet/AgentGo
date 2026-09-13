import assert from 'node:assert/strict';
import test from 'node:test';
import { resolveLayout } from './layout.js';

function assertGeometry(width, layout) {
  const occupiedProjects = layout.projectMode === 'docked' ? layout.projectWidth : layout.railWidth;
  assert.equal(occupiedProjects + layout.chatWidth + layout.toolsWidth, width);
  for (const dimension of ['railWidth', 'projectWidth', 'chatWidth', 'toolsWidth']) {
    assert.ok(Number.isFinite(layout[dimension]) && layout[dimension] >= 0, dimension);
  }
  assert.ok(layout.projectWidth <= width);
  assert.equal(layout.showSplitter, layout.showChat && layout.showTools);
  if (layout.showSplitter) {
    assert.ok(layout.chatWidth >= 280, 'chat must keep its minimum reading width');
    assert.ok(layout.toolsWidth >= 280, 'tools must keep their minimum working width');
  }
}

test('760px opens projects as an overlay and leaves the existing chat/tools split unchanged', () => {
  const collapsed = resolveLayout({ width: 760 });
  const expanded = resolveLayout({ width: 760, projectsExpanded: true });
  assert.equal(collapsed.projectMode, 'rail');
  assert.equal(expanded.projectMode, 'overlay');
  assert.equal(expanded.projectWidth, 240);
  assert.equal(expanded.railWidth, 48);
  assert.equal(expanded.chatWidth, collapsed.chatWidth);
  assert.equal(expanded.toolsWidth, collapsed.toolsWidth);
  assert.equal(expanded.showChat, true);
  assertGeometry(760, expanded);
});

test('840px and 1024px support a docked project column and two useful panes', () => {
  for (const width of [840, 1024]) {
    const layout = resolveLayout({ width, projectsExpanded: true });
    assert.equal(layout.projectMode, 'docked');
    assert.equal(layout.projectWidth, 240, '240 includes the 48px rail, not an extra 240px');
    assert.equal(layout.railWidth, 48);
    assert.equal(layout.showChat, true); assert.equal(layout.showTools, true);
    assertGeometry(width, layout);
  }
  assert.deepEqual(resolveLayout({ width: 840, projectsExpanded: true }), {
    compact: false, projectMode: 'docked', railWidth: 48, projectWidth: 240,
    chatWidth: 312, toolsWidth: 288, showChat: true, showTools: true, showSplitter: true
  });
});

test('compact 320px/400px uses one selected pane with no rail and an optional project overlay', () => {
  for (const width of [320, 400]) {
    for (const compactPane of ['chat', 'tools']) {
      const layout = resolveLayout({ width, compactPane });
      assert.equal(layout.compact, true); assert.equal(layout.projectMode, 'hidden'); assert.equal(layout.railWidth, 0);
      assert.equal(layout.showChat, compactPane === 'chat'); assert.equal(layout.showTools, compactPane === 'tools');
      assert.equal(layout.showSplitter, false); assertGeometry(width, layout);
      const expanded = resolveLayout({ width, compactPane, projectsExpanded: true });
      assert.equal(expanded.projectMode, 'overlay'); assert.equal(expanded.projectWidth, 240);
      assert.equal(expanded.chatWidth, layout.chatWidth); assert.equal(expanded.toolsWidth, layout.toolsWidth);
      assertGeometry(width, expanded);
    }
  }
});

test('folding uses compactPane without mutating the explicit wide-screen focus preference', () => {
  for (const focus of ['none', 'chat', 'tools']) {
    const preferences = Object.freeze({ projectsExpanded: false, toolsOpen: true, focus, ratio: 0.6 });
    const before = resolveLayout({ ...preferences, width: 1024, compactPane: 'chat' });
    const folded = resolveLayout({ ...preferences, width: 400, compactPane: 'tools' });
    assert.equal(folded.showChat, false); assert.equal(folded.showTools, true);
    const after = resolveLayout({ ...preferences, width: 1024, compactPane: 'tools' });
    assert.deepEqual(after, before);
    assert.equal(preferences.focus, focus);
  }
});

test('explicit focus fills the main region while the rail remains accessible', () => {
  const chat = resolveLayout({ width: 760, focus: 'chat' });
  assert.equal(chat.railWidth, 48); assert.equal(chat.chatWidth, 712); assert.equal(chat.toolsWidth, 0); assert.equal(chat.showSplitter, false);
  const tools = resolveLayout({ width: 760, focus: 'tools' });
  assert.equal(tools.railWidth, 48); assert.equal(tools.toolsWidth, 712); assert.equal(tools.chatWidth, 0); assert.equal(tools.showSplitter, false);
  for (const width of [320, 400, 760, 1024]) {
    const closed = resolveLayout({ width, toolsOpen: false, focus: 'tools', compactPane: 'tools' });
    assert.equal(closed.showChat, true); assert.equal(closed.showTools, false); assert.equal(closed.toolsWidth, 0);
    assertGeometry(width, closed);
  }
});

test('breakpoints and ratio clamps keep both split panes at least 280px with no overflow', () => {
  assert.equal(resolveLayout({ width: 679 }).compact, true);
  assert.equal(resolveLayout({ width: 680 }).compact, false);
  assert.equal(resolveLayout({ width: 799, projectsExpanded: true }).projectMode, 'overlay');
  assert.equal(resolveLayout({ width: 800, projectsExpanded: true }).projectMode, 'docked');
  const minimum = resolveLayout({ width: 800, projectsExpanded: true, ratio: 0.65 });
  assert.equal(minimum.chatWidth, 280); assert.equal(minimum.toolsWidth, 280);
  assert.equal(resolveLayout({ width: 1024, ratio: -4 }).chatWidth, Math.round(976 * 0.35));
  assert.equal(resolveLayout({ width: 1024, ratio: 4 }).chatWidth, Math.round(976 * 0.65));
  for (const width of [320, 400, 679, 680, 760, 799, 800, 840, 1024, 1440]) {
    for (const projectsExpanded of [false, true]) {
      for (const ratio of [-1, 0.35, 0.52, 0.65, 9, NaN]) {
        assertGeometry(width, resolveLayout({ width, projectsExpanded, ratio }));
      }
    }
  }
});

test('hiding the header does not affect horizontal layout and invalid widths never produce negative geometry', () => {
  const preferences = { width: 840, projectsExpanded: true, focus: 'none' };
  assert.deepEqual(resolveLayout({ ...preferences, headerHidden: true }), resolveLayout({ ...preferences, headerHidden: false }));
  for (const width of [NaN, Infinity, -40]) assertGeometry(0, resolveLayout({ width }));
  assertGeometry(120, resolveLayout({ width: 120, projectsExpanded: true }));
});
