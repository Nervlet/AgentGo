import assert from 'node:assert/strict';
import { test } from 'node:test';
import { readFileSync } from 'node:fs';
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { runEts } from '../helpers/ets-loader.mjs';
import { harness, model, models, plain, sendSortFixture, settleCommands, touchWorkbench } from '../helpers/workbench-harness.mjs';

const { projectPaneWidth, workbenchContentWidth } = models['../app/navigation/WorkbenchLayout'];

test('the adjustable project pane preserves enough width for a split after resize', () => {
  for (const w of [830, 850, 960, 1280]) {
    const sidebar = projectPaneWidth(w, 340);
    assert.ok(sidebar <= 340 && sidebar >= 218);
    assert.ok(workbenchContentWidth(w, true, sidebar) >= 600);
  }
  assert.equal(projectPaneWidth(1000, 230), 230);
  assert.equal(projectPaneWidth(1000, -20), 218);
});

test('the inbox deduplicates pins and active rows, and filters by stable IDs without changing selection', () => {
  const h = harness();
  const state = h.open(sendSortFixture());
  const [a,b] = state.tasks;
  b.pinned = false;
  const selected = h.index.selectedTaskId;
  const ids = () => plain(h.index.navigationRows().filter(row => row.task).map(row => row.task.id));
  for (const scope of ['', 'project:' + a.projectId, 'host:' + a.hostId]) {
    h.index.sidebarScope = scope;
    assert.deepEqual(ids(), [a.id, b.id]);
  }
  h.index.sidebarScope = 'local';
  assert.deepEqual(ids(), []);
  assert.equal(h.index.selectedTaskId, selected);
  assert.deepEqual(h.calls.connects, []);
});

function terminalDialogs(index) {
  const dialogs = [];
  const context = index.getUIContext();
  index.getUIContext = () => ({ ...context, showAlertDialog(dialog) { dialogs.push(dialog); } });
  return dialogs;
}

test('cancelling terminal close keeps a shared terminal and both chats intact', () => {
  const h = touchWorkbench();
  const state = sendSortFixture();
  state.workspaces[0] = model.addTool(state.workspaces[0], 'terminal');
  const project = state.workspaces[0];
  const terminal = project.activeTabId;
  const files = project.tabs.find(tab => tab.kind === 'tree').id;
  const [a,b] = state.tasks;
  h.open(state);
  h.index.setDraft('keep in A');
  h.index.restoreWorkspace();
  h.index.selectTool(files);
  h.index.selectTask(b);
  h.index.setDraft('keep in B');
  h.index.selectTool(terminal);
  const dialogs = terminalDialogs(h.index);
  h.index.closeTabView(terminal);
  dialogs[0].primaryButton.action();
  assert.equal(h.index.toolIds.includes(terminal), true);
  assert.ok(h.index.workspace().tabs.some(tab => tab.id === terminal));
  h.index.returnToChat();
  h.index.selectTask(a);
  assert.equal(h.index.toolsOpen, true);
  assert.equal(h.index.task().draft, 'keep in A');
  assert.equal(h.index.workspace().activeTabId, files);
  assert.ok(h.index.toolIds.includes(terminal));
  h.index.selectTask(b);
  assert.equal(h.index.toolsOpen, false);
  assert.equal(h.index.task().draft, 'keep in B');
  assert.deepEqual(h.calls.closes, []);
  assert.deepEqual(h.calls.disconnects, []);
});

test('a code reference appends to the right draft and sends nothing, even after changing tasks', async () => {
  const h = harness();
  const [a,b] = h.open(sendSortFixture()).tasks;
  const focus = [];
  h.index.restoreShortcutFocus = (scope = 'composer') => focus.push(scope);
  h.index.setDraft('keep me');
  await h.index.quoteIntoDraft(a.id, 'src/a.ts:12\n+ x', false);
  assert.equal(h.index.task().draft, 'keep me\n\n> src/a.ts:12\n> + x\n');
  h.index.selectTask(b);
  const before = h.index.task().draft;
  await h.index.quoteIntoDraft(a.id, 'stale', false);
  assert.equal(h.index.task().draft, before);
  assert.deepEqual(focus, ['composer']);
  assert.deepEqual(h.calls.agentSends, []);
});

test('scope search groups names by host and narrows projects using all query terms', () => {
  const { matchingScopeGroups } = models['../features/projects/model/ProjectNavigation'];
  const hosts = [{ id: 'a', name: 'Mac Mini' }, { id: 'b', name: 'Studio' }, { id: 'c', name: 'Empty' }];
  const projects = [
    { id: '1', name: 'Demo', locations: [{ hostId: 'a' }] },
    { id: '2', name: 'Demo', locations: [{ hostId: 'b' }] },
    { id: '3', name: '文档', locations: [{ hostId: 'a' }] }
  ];
  const search = query => plain(matchingScopeGroups(hosts, projects, query)
    .map(group => [group.id, group.projects.map(project => project.id)]));
  assert.deepEqual(search('   '), [['a', ['1', '3']], ['b', ['2']], ['c', []]]);
  assert.deepEqual(search('demo'), [['a', ['1']], ['b', ['2']]]);
  assert.deepEqual(search(' Demo   MINI '), [['a', ['1']]]);
  assert.deepEqual(search('mac'), [['a', ['1', '3']]]);
  assert.deepEqual(search('文档'), [['a', ['3']]]);
  assert.deepEqual(search('empty'), [['c', []]]);
  assert.deepEqual(search('missing'), []);
  assert.deepEqual(search(''), [['a', ['1', '3']], ['b', ['2']], ['c', []]]);
});

test('session day headings use local calendar boundaries and collapsing retains unread count', () => {
  const { sessionInboxRows } = models['../features/projects/model/ProjectNavigation'];
  const state = sendSortFixture();
  const now = new Date(2026, 0, 1, 0, 30);
  const tasks = [0, 1, 2].map(i => ({ ...state.tasks[0], id: 'day' + i, pinned: false,
    lastMessageAt: new Date(2026, 0, 1 - i, 0, 2).getTime(), unreadReplyId: 'reply' }));
  const rows = sessionInboxRows(state.hosts, state.projects, tasks, {}, '', '', ['yesterday'], now);
  assert.deepEqual(plain(rows.map(row => row.id)), ['day-today', 'recent-task-day0', 'day-yesterday', 'day-older', 'recent-task-day2']);
  assert.equal(rows[2].unreadCount, 1);
});

test('a closed default tree starts on the picker, reopening a chosen file tab restores it', () => {
  const { taskToolTabs } = models['../features/workbench/model/TaskToolTabs'];
  const workspace = model.newWorkspace('dev', '~/demo');
  workspace.toolsVisible = false;
  const first = taskToolTabs(workspace, undefined, false, false, false);
  assert.deepEqual(plain(first.ids), []);
  const activeId = workspace.activeTabId;
  const second = taskToolTabs(workspace, { ...first, activeId, ids: [activeId] }, false, false, false);
  assert.deepEqual(plain(second.ids), [activeId]);
});

test('switching, hiding, and restoring tools discard the temporary picker without closing terminal sessions', () => {
  const h = touchWorkbench();
  const state = sendSortFixture();
  state.workspaces[0] = model.addTool(model.addTool(state.workspaces[0], 'terminal'), 'terminal');
  const terminals = state.workspaces[0].tabs.filter(tab => tab.kind === 'terminal');
  const [a, b] = state.tasks;
  const index = h.index;
  h.open(state);
  index.shortcutFrame.request = () => {};
  index.restoreWorkspace();
  index.toggleToolPicker();
  index.selectTool(terminals[0].id);
  assert.equal(index.toolPickerOpen, false);
  assert.equal(index.workspace().activeTabId, terminals[0].id);
  index.toggleToolPicker();
  index.returnToChat();
  index.restoreWorkspace();
  assert.equal(index.toolPickerOpen, false);
  index.toggleToolPicker();
  index.selectTask(b);
  assert.equal(index.toolPickerOpen, false);
  index.selectTask(a);
  assert.equal(index.workspace().activeTabId, terminals[0].id);
  assert.equal(index.toolPickerOpen, false);
  assert.equal(index.workspace().tabs.filter(tab => tab.kind === 'terminal').length, 2);
  assert.deepEqual(h.calls.disconnects, []);
  assert.deepEqual(h.calls.closes, []);
});

test('ending one terminal never renumbers the other terminal tabs in the compact strip', () => {
  let workspace = model.newWorkspace('dev', '~/demo');
  for (let n = 0; n < 3; n++) workspace = model.addTool(workspace, 'terminal');
  const [one, two, three] = workspace.tabs.filter(tab => tab.kind === 'terminal');
  workspace = model.removeTool(workspace, one.id);
  const existing = workspace.tabs.filter(tab => tab.kind === 'terminal');
  assert.deepEqual(plain(existing.map(tab => tab.id)), [two.id, three.id]);
  assert.deepEqual(plain(existing.map(model.terminalSessionNumber)), [2, 3]);
  assert.deepEqual(plain(existing.map(model.toolSessionLabel)), ['终端 2', '终端 3']);
  assert.equal(model.terminalSessionNumber(model.activeWorkspaceTool(model.addTool(workspace, 'terminal'))), 4);
  assert.equal(model.toolSessionLabel({ ...two, label: 'Shell' }), 'Shell');
});

test('closing the last terminal removes the session and its saved view, including after restart', async () => {
  const h = touchWorkbench();
  const state = sendSortFixture();
  state.workspaces[0] = model.addTool(state.workspaces[0], 'terminal');
  const terminal = state.workspaces[0].activeTabId;
  h.open(state);
  h.index.shortcutFrame.request = () => {};
  h.index.restoreWorkspace();
  const dialogs = terminalDialogs(h.index);
  h.index.closeTabView(terminal);
  assert.deepEqual(h.calls.closes, []);
  h.terminalStates.set(terminal, { generation: 2, phase: 'ready' });
  dialogs[0].secondaryButton.action();
  assert.equal(dialogs.length, 2, 'reconnected sessions need fresh confirmation');
  assert.deepEqual(h.calls.closes, []);
  dialogs[1].secondaryButton.action();
  await settleCommands();
  assert.deepEqual(plain(h.index.toolIds), []);
  assert.equal(model.rememberedTerminalId(h.index.workspace()), '');
  const restart = touchWorkbench();
  restart.open(plain(h.index.snapshot()));
  assert.equal(restart.index.surfacePickerVisible(), true);
  assert.deepEqual(plain(restart.index.toolIds), []);
  assert.equal(restart.index.workspace().tabs.some(tab => tab.id === terminal), false);
  assert.deepEqual([h.calls.closes, h.calls.removedViews, restart.calls.connects], [[terminal], [terminal], []]);
});


test('close others ends only the confirmed terminals and keeps the requested file tab', async () => {
  const h = touchWorkbench();
  const state = sendSortFixture();
  state.workspaces[0] = model.addTool(model.addTool(state.workspaces[0], 'terminal'), 'terminal');
  const terminals = state.workspaces[0].tabs.filter(tab => tab.kind === 'terminal').map(tab => tab.id);
  const files = state.workspaces[0].tabs.find(tab => tab.kind === 'tree').id;
  h.open(state);
  const index = h.index;
  index.shortcutFrame.request = () => {};
  index.restoreWorkspace();
  index.selectTool(terminals[0]);
  index.selectTool(files);
  const dialogs = terminalDialogs(index);
  index.closeTabView(files, true);
  assert.equal(dialogs.length, 1);
  assert.deepEqual(h.calls.closes, []);
  dialogs[0].secondaryButton.action();
  await settleCommands();
  assert.deepEqual(h.calls.closes, plain(terminals));
  assert.deepEqual(h.calls.removedViews, plain(terminals));
  assert.deepEqual(plain(index.toolIds), [files]);
  assert.equal(index.workspace().activeTabId, files);
});

test('a terminal confirmation cannot close another task’s session after a switch', async () => {
  const h = touchWorkbench();
  const state = sendSortFixture();
  state.workspaces[0] = model.addTool(state.workspaces[0], 'terminal');
  const terminal = state.workspaces[0].activeTabId;
  h.open(state);
  h.index.restoreWorkspace();
  const dialogs = terminalDialogs(h.index);
  h.index.closeTabView(terminal);
  h.index.selectTask(state.tasks[1]);
  dialogs[0].secondaryButton.action();
  await settleCommands();
  assert.deepEqual(h.calls.closes, []);
  assert.equal(h.index.workspace().tabs.some(tab => tab.id === terminal), true);
});

test('the bottom terminal preserves the right tool, its picker, the draft and SSH connections across collapse and resize', async () => {
  const h = harness();
  h.open();
  const x = h.index;
  x.updateViewportWidth(1480);
  x.shortcutFrame.request = (_, callback) => callback();
  x.restoreWorkspace();
  x.toggleToolPicker();
  x.setDraft('do not send');
  const before = plain(x.workspace());
  const tabs = plain(x.toolIds);
  await x.addDockTerminal(false);
  const first = x.dock.selected;
  assert.ok(first);
  assert.equal(x.dockVisible(), true);
  assert.equal(x.workspace().activeTabId, before.activeTabId);
  assert.equal(x.workspace().toolsVisible, before.toolsVisible);
  assert.deepEqual(plain(x.toolIds), tabs);
  assert.equal(x.activeToolKind(), 'git');
  assert.equal(x.toolPickerOpen, true);
  assert.equal(x.terminalFocusTarget, first);
  await x.addDockTerminal(true);
  const second = x.dock.selected;
  assert.deepEqual(plain(x.dock.pair), [first, second]);
  x.selectDockTerminal(first, false);
  assert.equal(x.dock.selected, first);
  assert.deepEqual(plain(x.dock.pair), [first, second]);
  x.updateViewportWidth(390);
  assert.equal(x.dockVisible(), false);
  x.updateViewportWidth(1480);
  assert.equal(x.dockVisible(), true);
  x.toggleDock();
  assert.equal(x.terminalHeight(), 0);
  assert.equal(x.dock.open, false);
  x.toggleDock();
  assert.equal(x.dock.selected, first);
  assert.deepEqual(plain(x.dock.pair), [first, second]);
  x.splitDockTerminals();
  assert.deepEqual(plain(x.dock.pair), []);
  x.selectDockTerminal(second, true);
  assert.equal(x.terminalFocusTarget, second);
  assert.equal(x.dock.selected, second);
  assert.deepEqual(plain(x.dock.ids), [first, second]);
  assert.deepEqual(plain(x.dock.pair), []);
  assert.deepEqual(plain(x.toolIds), tabs);
  x.selectDockTerminal(first, true);
  assert.equal(x.terminalFocusTarget, first);
  assert.deepEqual([h.calls.closes, h.calls.disconnects, h.calls.writes], [[], [], []]);
  assert.equal(x.task().draft, 'do not send');
  await x.endDockTerminal(first);
  assert.deepEqual(h.calls.closes, [first]);
  assert.equal(x.dock.selected, second);
  assert.equal(x.activeToolKind(), 'git');
  await x.endDockTerminal(second);
  assert.equal(x.dockVisible(), false);
  assert.equal(x.dock.ids.length, 0);
});

test('opening the dock keeps the right side hidden and restores a separate layout for each task in the same project', async () => {
  const h = harness();
  const [one, two] = h.open(sendSortFixture()).tasks;
  const x = h.index;
  x.returnToChat();
  await x.addDockTerminal(false);
  const dockId = x.dock.selected;
  assert.ok(dockId);
  assert.equal(x.toolsOpen, false);
  assert.equal(x.workspace().toolsVisible, false);
  assert.ok(!x.toolIds.includes(dockId));
  x.selectTask(two);
  assert.equal(x.dockVisible(), false);
  assert.equal(x.dock.ids.length, 0);
  await x.addDockTerminal(false);
  assert.notEqual(x.dock.selected, dockId);
  x.selectTask(one);
  assert.equal(x.dock.selected, dockId);
  assert.equal(x.dockVisible(), true);
  await x.openTool('terminal', true);
  assert.notEqual(x.workspace().activeTabId, dockId);
  assert.notEqual(x.dock.selected, dockId);
  assert.deepEqual(plain(x.dock.ids), [dockId, x.dock.selected]);
  assert.ok(!x.toolIds.includes(dockId));
  assert.ok(!x.toolIds.includes(x.dock.selected));
  assert.equal(x.toolsOpen, false);
  assert.deepEqual(h.calls.closes, []);
});

test('a pending dock creation cannot take focus or change tools on a different task', async () => {
  const h = harness();
  const [one, two] = h.open().tasks;
  const x = h.index;
  let finish;
  h.application.workspace.createDockTerminal = () => new Promise(resolve => { finish = resolve; });
  const pending = x.addDockTerminal(false);
  x.selectTask(two);
  finish('late');
  await pending;
  assert.equal(x.dockVisible(), false);
  assert.equal(x.terminalFocusTarget, '');
  x.selectTask(one);
  assert.deepEqual(plain(x.dock.ids), []);
  h.application.workspace.createDockTerminal = async () => { throw Error('failed'); };
  await x.addDockTerminal(false);
  assert.equal(x.dockBusy, false);
  assert.equal(x.dockError, 'failed');
  assert.equal(x.dock.open, false);
});

test('only desktop device types get the dock even at the same wide window size', async () => {
  for (const deviceType of ['2in1', 'pc', 'phone', 'tablet', 'unknown']) {
    const h = harness(false, { '@kit.BasicServicesKit': { deviceInfo: { deviceType } } });
    h.open();
    const x = h.index;
    x.updateViewportWidth(1480);
    x.returnToChat();
    const desktop = ['pc', '2in1'].includes(deviceType);
    assert.equal(x.dockAvailable(), desktop, deviceType);
    if (!desktop) {
      x.toggleDock();
      await x.addDockTerminal(false);
      assert.equal(x.dock.ids.length, 0);
    }
    x.shortcutWorkspace('terminal');
    await settleCommands();
    assert.equal(x.dockVisible(), desktop, deviceType);
    assert.equal(x.toolsOpen, !desktop, deviceType);
    if (!desktop) assert.equal(x.activeToolKind(), 'terminal', deviceType);
  }
});

const dockSource = readFileSync(new URL('../../entry/src/main/ets/features/workbench/components/TerminalDockPane.ets', import.meta.url), 'utf8');
function dockView() {
  const exported = {};
  const dock = models['../features/workbench/model/TerminalDock'];
  runEts(compileArkUIController(dockSource, 'TerminalDockPane'), {
    exports: exported, ScrollAlign: { AUTO: 'auto' }, require: name => name === '../model/TerminalDock' ? dock : {}
  });
  return Object.create(exported.TerminalDockPane.prototype);
}

test('switching tabs, dragging the dock and temporarily narrowing it preserve both split sessions', async () => {
  const h = harness();
  h.open();
  const x = h.index;
  x.returnToChat();
  x.viewportHeight = 864;
  x.updateViewportWidth(1300);
  await x.addDockTerminal(false);
  await x.addDockTerminal(true);
  const [a, b] = x.dock.ids;
  const view = dockView();
  for (const [selected, width, height] of [[a, 1060, 294], [b, 1060, 362], [a, 390, 330], [b, 1060, 294]]) {
    x.selectDockTerminal(selected, true);
    x.dockPreferredHeight = height;
    x.syncApplicationState(x.snapshot());
    view.dock = x.dock;
    view.paneWidth = width;
    assert.equal(x.terminalHeight(), height);
    assert.equal(x.dock.selected, selected);
    assert.deepEqual(plain(view.mountedIds()), [a, b], 'resizing keeps the same web views');
    assert.deepEqual(plain(view.mountedIds().filter(id => view.shown(id))), width < 440 ? [selected] : [a, b]);
    assert.deepEqual(plain(x.dock.pair), [a, b]);
  }
  assert.deepEqual([h.calls.closes, h.calls.disconnects, h.calls.writes], [[], [], []]);
});

test('only fullscreen uses a header, with the same terminal body and a horizontal tab list', () => {
  assert.match(dockSource, /if \(this\.fullscreen\) \{\s+this\.fullscreenHeader\(\)\s+\} else \{\s+this\.grabber\(\)/);
  assert.match(dockSource, /Row\(\) \{\s+this\.body\(\)\s+if \(!this\.fullscreen\)[^}]+this\.sideRail\(\)/);
  assert.equal(dockSource.match(/this\.body\(\)/g).length, 1);
  assert.match(dockSource, /id\('dock-resize'\)\.width\('100%'\)/);
  assert.match(dockSource, /'dock-tabs'\)\.listDirection\(this\.fullscreen \? Axis.Horizontal : Axis.Vertical\)/);
  assert.match(dockSource, /accessibilitySelected\(this\.dock\.selected === id\)/);
  assert.match(dockSource, /this\.onSelect\(id, true\)/);
  assert.match(dockSource, /'dock-close-'[\s\S]*?this\.onEnd\(id\)/);
  const view = dockView();
  view.fullscreen = true;
  view.dock = { ids: ['a', 'b'], selected: 'a' };
  for (const width of [280, 320, 360, 439, 440, 520, 1040]) {
    view.paneWidth = width;
    for (const header of [width, width - 128]) {
      view.headerWidth = header;
      const available = header - view.buttons().length * 44 - 16;
      assert.ok(view.tabWidth() >= 88);
      assert.ok(view.tabWidth() <= available);
      if (available >= 180) assert.ok(2 * view.tabWidth() + 4 <= available);
      assert.ok(view.buttons().includes('fullscreen') || view.overflow().includes('fullscreen'));
    }
  }
});

test('shortening the right rail keeps all terminal commands reachable and leaves room to scroll tabs', () => {
  const view = dockView();
  view.fullscreen = false;
  for (const ids of [['a'], ['a', 'b'], ['a', 'b', 'c']]) {
    view.dock = { ids, selected: 'a' };
    for (const width of [280, 360, 439, 440, 527, 528, 1024]) {
      view.paneWidth = width;
      const expected = ['add', 'fullscreen', 'hide', 'end'];
      if (width >= 440) expected.push('split');
      for (const height of [310, 228, 227, 184, 183, 164, 128, 310]) {
        view.paneHeight = height;
        const columns = ids.length === 1 ? 1 : width < 528 ? 2 : 3;
        assert.equal(view.railWidth(), columns * 44);
        const top = view.buttonGroup('top');
        const bottom = view.buttonGroup('bottom');
        const actions = ids.length === 1 ? view.buttonGroup('all') : [...top, ...bottom];
        assert.equal(actions.includes('more'), view.overflow().length > 0);
        assert.deepEqual([...actions.filter(key => key !== 'more'), ...view.overflow()].sort(), expected.slice().sort());
        const rows = Math.ceil(actions.length / columns);
        const space = height - 8 - rows * 44;
        assert.ok(space >= 0);
        if (ids.length > 1) {
          assert.ok(top.length <= columns && bottom.length <= columns);
          assert.equal(view.tabWidth(), columns * 44);
          assert.ok(space >= (height >= 140 ? 88 : 44));
        }
      }
    }
  }
});

test('the selected terminal is revealed after a layout change without scrolling a removed tab list', () => {
  const view = dockView();
  const scrolls = [];
  let pending;
  view.getUIContext = () => ({});
  view.tabs = { scrollToIndex: (...args) => scrolls.push(args) };
  view.tabFrame = { request: (_, callback) => { pending = callback; }, cancel: () => { pending = undefined; } };
  view.visible = true;
  view.dock = { ids: ['a', 'b', 'c', 'd'], selected: 'd' };
  view.revealSelection();
  pending();
  assert.deepEqual(scrolls, [[3, false, 'auto']]);
  view.dock = { ids: ['a', 'b'], selected: 'a' };
  view.revealSelection();
  view.dock = { ids: ['a'], selected: 'a' };
  view.revealSelection();
  assert.equal(pending, undefined, 'closing the second terminal cancels any pending scroll');
});

test('dock layout protects the composer and falls back from paired terminals when compressed', () => {
  const { dockHeight, dockCanSplit } = models['../features/workbench/model/TerminalDock'];
  assert.equal(dockHeight(900, 0), 306);
  assert.equal(dockHeight(900, 390), 390);
  assert.equal(dockHeight(620, 490), 376);
  assert.equal(dockHeight(340, 390), 0);
  assert.equal(dockCanSplit(390), false);
  assert.equal(dockCanSplit(490), true);
});

test('desktop picker opens a bottom terminal, fullscreen restores split and draft, X ends only the confirmed terminal', async () => {
  for (const deviceType of ['pc', '2in1']) {
    const h = harness(false, { '@kit.BasicServicesKit': { deviceInfo: { deviceType } } });
    h.open();
    const x = h.index;
    x.shortcutFrame.request = () => {};
    x.updateViewportWidth(1460);
    x.restoreWorkspace();
    x.setDraft('unsent');
    const tools = plain(x.toolIds);
    const active = x.workspace().activeTabId;
    x.toggleToolPicker();
    await x.openTool('terminal', true);
    const first = x.dock.selected;
    assert.ok(first);
    assert.equal(x.toolPickerOpen, false);
    assert.equal(x.activeToolKind(), 'git');
    assert.equal(x.toolsOpen, true);
    x.toggleDock();
    x.toggleToolPicker();
    await x.openTool('terminal', true);
    const second = x.dock.selected;
    assert.notEqual(first, second);
    assert.deepEqual(plain(x.toolIds), tools);
    assert.equal(x.workspace().activeTabId, active);
    assert.equal(x.dockVisible(), true);
    x.splitDockTerminals();
    const size = [x.terminalHeight(), x.chatWidth(), x.toolVisibleWidth()];
    let restoreFocus;
    x.shortcutFrame.request = (_, callback) => { restoreFocus = callback; };
    x.toggleDockFullscreen();
    restoreFocus();
    assert.equal(x.dockFullscreen(), true);
    assert.equal(x.chatWidth(), x.viewportWidth);
    assert.equal(x.terminalHeight(), x.viewportHeight);
    assert.equal(x.toolVisibleWidth(), 0);
    assert.equal(x.conversationVisible(), false);
    assert.equal(x.pinnedProjectsVisible(), false);
    assert.equal(x.onBackPress(), true);
    x.selectDockTerminal(first, false); // ArkUI focus fallback as the fullscreen toolbar disappears.
    restoreFocus();
    assert.equal(x.dock.selected, second);
    assert.equal(x.terminalFocusTarget, second);
    assert.deepEqual([x.terminalHeight(), x.chatWidth(), x.toolVisibleWidth()], size);
    assert.deepEqual(plain(x.dock.pair), [first, second]);
    const dialogs = terminalDialogs(x);
    x.confirmTerminalEnd([first], () => { void x.endDockTerminal(first); });
    dialogs[0].secondaryButton.action();
    await settleCommands();
    assert.deepEqual(plain(x.dock.ids), [second]);
    assert.equal(x.dock.selected, second);
    assert.deepEqual(plain(x.dock.pair), []);
    assert.ok(!x.workspace().tabs.some(tab => tab.id === first));
    assert.ok(x.workspace().tabs.some(tab => tab.id === second));
    x.returnToChat();
    assert.equal(x.toolsOpen, false);
    assert.equal(x.task().draft, 'unsent');
    assert.deepEqual([h.calls.closes, h.calls.removedViews, h.calls.writes], [[first], [first], []]);
  }
});

test('desktop restores a stored active terminal into the dock and redirects the narrow tools picker', async () => {
  const h = harness();
  const state = sendSortFixture();
  const workspace = model.addTool(state.workspaces[0], 'terminal');
  state.workspaces[0] = workspace;
  workspace.toolsVisible = true;
  h.open(state);
  const x = h.index;
  x.restoreTaskTools();
  assert.equal(x.dock.selected, workspace.activeTabId);
  assert.equal(x.toolIds.includes(workspace.activeTabId), false);
  x.shortcutFrame.request = () => {};
  x.updateViewportWidth(400);
  x.restoreWorkspace();
  assert.equal(x.chatVisible(), false);
  await x.openTool('terminal', true);
  assert.equal(x.chatVisible(), true);
  assert.equal(x.toolsOpen, false);
  assert.equal(x.dockVisible(), true);
  assert.equal(x.dock.ids.length, 2);
  assert.notEqual(x.dock.selected, workspace.activeTabId);
});
