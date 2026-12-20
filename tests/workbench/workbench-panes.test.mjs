import assert from 'node:assert/strict';
import { test } from 'node:test';
import { model, source, plain, fixture, harness, terminalKeyboardHarness, beginToolSlide } from '../helpers/workbench-harness.mjs';

test('project sidebar buttons and swipe-close dismiss chat selection before moving the layout at either width', () => {
  for (const width of [480, 940]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = width;
    h.index.sidebarHidden = true; h.index.projectNavExpanded = false;
    h.index.tasks[0].draft = 'Keep this draft';
    const workspaces = plain(h.index.workspaces), tasks = plain(h.index.tasks);
    h.index.changeLayout('projects');
    assert.ok(h.calls.selectionDismissals.length > 0);
    assert.equal(h.calls.selectionDismissals[0].sidebar, false);
    assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), true);
    h.calls.selectionDismissals.length = 0;
    h.index.closeProjectNavigation(); // shared by swipe-close and the sidebar's close action
    assert.equal(h.calls.selectionDismissals[0].sidebar, true);
    assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), false);
    assert.deepEqual(plain(h.index.workspaces), workspaces); assert.deepEqual(plain(h.index.tasks), tasks);
    assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('tool layout, page navigation, divider and background clear selection without resetting chat or SSH', () => {
  for (const action of [
    h => h.index.toggleWorkspace(), h => h.index.toggleToolFullscreen(), h => h.index.changeLayout('projects'),
    h => h.index.beginSplitResize(), h => h.index.openSettings(),
    h => h.index.selectTask(h.index.tasks[1]),
    h => { h.index.workbenchForeground = false; h.index.onForegroundChanged(); }
  ]) {
    const h = harness(); h.open(); h.index.viewportWidth = 940;
    h.index.tasks[0].draft = 'Keep this draft';
    const tabs = plain(h.index.workspaces.map(workspace => workspace.tabs));
    action(h);
    assert.ok(h.calls.selectionDismissals.length > 0);
    assert.deepEqual(plain(h.index.workspaces.map(workspace => workspace.tabs)), tabs);
    assert.equal(h.index.tasks[0].draft, 'Keep this draft');
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('only a real width change dismisses selection and folding preserves the settings editor', () => {
  const h = harness(); h.open(); h.index.viewportWidth = 940;
  h.index.settingsPages = ['overview', 'connections', 'host']; h.index.hostEditor.name = 'Unsaved host';
  const workspaces = plain(h.index.workspaces), selected = h.index.selectedTaskId;
  h.index.updateViewportWidth(940); h.index.updateViewportWidth(0); h.index.updateViewportWidth(NaN);
  assert.deepEqual(h.calls.selectionDismissals, []);
  h.index.updateViewportWidth(480); h.index.updateViewportWidth(940);
  assert.deepEqual(h.calls.selectionDismissals.map(call => call.width), [940, 480]);
  assert.equal(h.index.activeSettingsPage(), 'host'); assert.equal(h.index.hostEditor.name, 'Unsaved host');
  assert.equal(h.index.selectedTaskId, selected); assert.equal(h.index.wideToolsMaximized, false);
  assert.deepEqual(plain(h.index.workspaces), workspaces);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('restored workbench defaults to split at expanded width and keeps the session through folding', async () => {
  const h = harness(); const state = fixture();
  state.selectedTaskId = state.tasks[1].id;
  h.behavior.load = async () => state;
  await h.index.restore();
  const workspacesBefore = plain(h.index.workspaces);
  for (const [width, expectedChat] of [[940, true], [480, false], [940, true]]) {
    h.index.viewportWidth = width;
    assert.equal(h.index.chatVisible(), expectedChat, 'chat visibility at ' + width);
    assert.equal(h.index.toolsOpen, true);
    assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    assert.deepEqual(plain(h.index.workspaces), workspacesBefore);
  }
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('binding a live SSH terminal to a project preserves the chosen wide-screen layout', async () => {
  for (const maximized of [false, true]) {
    const h = harness(); const state = h.open();
    h.index.viewportWidth = 940; h.index.wideToolsMaximized = maximized;
    h.index.setupDraft = { step: 2, hostId: state.hosts[0].id, hostname: 'dev.local', username: 'dev',
      port: '22', directory: '~/new-project', prompt: '' };
    h.index.connectionSessionId = 'direct-live'; h.index.connectionReady = true;
    h.index.connectionOpen = true; h.index.setupOpen = true;
    h.terminalStates.set('direct-live', { phase: 'ready', generation: 7, hostId: state.hosts[0].id });
    await h.index.nextSetup();
    assert.equal(h.index.setupError, ''); assert.equal(h.index.setupOpen, false);
    assert.equal(h.index.chatVisible(), !maximized);
    assert.equal(h.index.workspace().activeTabId, 'direct-live');
    assert.equal(h.index.toolsOpen, true);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('independent layout controls preserve terminal data and the selected session', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 940;
  const before = plain(state.workspaces.map(workspace => workspace.tabs));
  h.index.changeLayout('split'); assert.equal(h.index.chatVisible(), true); assert.equal(h.index.toolsOpen, true);
  const openTabs = plain(h.index.toolIds);
  h.index.changeLayout('tools'); assert.equal(h.index.toolsOpen, false);
  h.index.changeLayout('tools'); assert.deepEqual(plain(h.index.toolIds), openTabs);
  h.index.changeLayout('maximize'); assert.equal(h.index.chatVisible(), false);
  h.index.changeLayout('split'); assert.equal(h.index.chatVisible(), true);
  h.index.viewportWidth = 480; h.index.changeLayout('maximize');
  h.index.viewportWidth = 940; assert.equal(h.index.chatVisible(), false);
  h.index.changeLayout('split'); assert.equal(h.index.chatVisible(), true);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(plain(h.index.workspaces.map(workspace => workspace.tabs)), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('opening project navigation at intermediate widths never removes chat or mutates the wide preference', () => {
  const h = harness(); const state = h.open(); h.index.toolsOpen = true;
  const before = plain(h.index.workspaces);
  for (const width of [600, 760, 791, 792, 940, 400, 940]) {
    h.index.viewportWidth = width; h.index.openTaskDrawer();
    assert.equal(h.index.chatVisible(), width >= 600);
    assert.equal(h.index.wideToolsMaximized, false);
    assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  }
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('explicit focus uses the entire width and exit restores the same split, project sidebar and terminal', () => {
  const h = harness(); const state = h.open();
  h.index.viewportWidth = 940; h.index.projectNavExpanded = true;
  h.index.changeLayout('split'); const toolIds = plain(h.index.toolIds); h.index.splitRatio = 0.46;
  h.index.setDraft('unfinished request');
  const before = plain(h.index.workspaces), taskBefore = plain(h.index.task());
  assert.equal(h.index.pinnedProjectsVisible(), true);
  assert.equal(h.index.contentWidth(), 710);
  h.index.toggleToolFullscreen(); h.index.onFocusLayoutChanged();
  assert.equal(h.index.toolFullscreen(), true); assert.equal(h.index.contentWidth(), 940);
  assert.equal(h.index.pinnedProjectsVisible(), false); assert.equal(h.index.taskDrawerVisible(), false);
  assert.equal(h.index.chatVisible(), false); assert.equal(h.index.workspaceVisible(), true);
  for (const width of [480, 940]) {
    h.index.viewportWidth = width;
    assert.equal(h.index.toolFullscreen(), true); assert.equal(h.index.contentWidth(), width);
  }
  assert.equal(h.index.onBackPress(), true); h.index.onFocusLayoutChanged();
  assert.equal(h.index.toolFullscreen(), false); assert.equal(h.index.toolsOpen, true);
  assert.equal(h.index.contentWidth(), 710); assert.equal(h.index.chatVisible(), true);
  assert.equal(h.index.pinnedProjectsVisible(), true); assert.deepEqual(plain(h.index.toolIds), toolIds);
  assert.equal(h.index.splitRatio, 0.46); assert.deepEqual(plain(h.index.task()), taskBefore);
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.fullscreen.slice(-2), [true, false]);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('compact tool layout is not focus mode; explicitly entering focus and exiting keeps tools open', () => {
  const h = harness(); h.open(); h.index.viewportWidth = 400; h.index.restoreWorkspace();
  assert.equal(h.index.chatVisible(), false); assert.equal(h.index.toolFullscreen(), false);
  assert.equal(h.index.contentWidth(), 400);
  h.index.toggleToolFullscreen(); assert.equal(h.index.toolFullscreen(), true);
  assert.equal(h.index.contentWidth(), 400);
  h.index.onBackPress(); assert.equal(h.index.toolFullscreen(), false);
  assert.equal(h.index.toolsOpen, true); assert.equal(h.index.contentWidth(), 400);
  h.index.viewportWidth = 940; assert.equal(h.index.chatVisible(), true);
});

test('a focused tool temporarily hides a sidebar editor and returns without navigating or clearing its draft', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 940; h.index.restoreWorkspace();
  h.index.openProject(state.projects[0]);
  h.index.projectEditorState = { dirty: true, busy: false };
  const draft = plain(h.index.projectDraft);
  h.index.toggleToolFullscreen(); h.index.viewportWidth = 400;
  assert.equal(h.index.taskDrawerVisible(), false); assert.equal(h.index.workspaceVisible(), true);
  assert.equal(h.index.onBackPress(), true);
  assert.equal(h.index.projectPageOpen, true); assert.equal(h.index.taskDrawerVisible(), true);
  assert.equal(h.index.projectEditorState.dirty, true); assert.equal(h.index.projectLeaveRequest, 0);
  assert.deepEqual(plain(h.index.projectDraft), draft);
});

test('credential settings temporarily restore system chrome and returning resumes explicit focus', () => {
  const h = harness(); h.open(); h.index.viewportWidth = 940; h.index.restoreWorkspace();
  h.index.toggleToolFullscreen(); h.index.onFocusLayoutChanged();
  h.index.settingsPages = ['credentials']; h.index.onFocusLayoutChanged();
  assert.equal(h.index.toolFullscreen(), false); assert.equal(h.index.wideToolsMaximized, true);
  h.index.settingsPages = []; h.index.onFocusLayoutChanged();
  assert.equal(h.index.toolFullscreen(), true);
  h.index.toolsOpen = false; h.index.onFocusLayoutChanged();
  assert.equal(h.index.toolFullscreen(), false);
  assert.deepEqual(h.calls.fullscreen.slice(-4), [true, false, true, false]);
});

test('project and tool controls reuse the entire viewport and keep the same workspace at the new docking boundary', () => {
  const h = harness(); const state = h.open(); h.index.restoreWorkspace(); h.index.setDraft('keep composing');
  const before = plain(h.index.workspaces);
  for (const width of [400, 600, 829, 830, 940]) {
    h.index.viewportWidth = width; h.index.closeProjectNavigation();
    assert.equal(h.index.contentWidth(), width);
    h.index.changeLayout('projects');
    assert.equal(h.index.contentWidth(), width >= 830 ? width - 230 : width);
    assert.equal(h.index.pinnedProjectsVisible(), width >= 830);
    assert.equal(h.index.taskDrawerVisible(), width < 830);
    h.index.closeProjectNavigation(); h.index.toggleWorkspace();
    assert.equal(h.index.chatVisible(), true); assert.equal(h.index.toolsOpen, false);
    h.index.toggleWorkspace(); assert.equal(h.index.toolsOpen, true);
    assert.equal(h.index.chatVisible(), width >= 600); assert.equal(h.index.wideToolsMaximized, false);
  }
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.equal(h.index.task().draft, 'keep composing'); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('creation preserves keyboard resize and form when backing out of the directory picker', () => {
  const h = harness(); h.open(); h.index.openProject(); h.index.onCreationDialogChanged();
  h.index.projectDirectoryOpen = true; h.index.projectDirectoryReady = true;
  h.index.updateViewportWidth(400); h.index.onBackPress();
  assert.equal(h.index.projectDirectoryBackRequest, 1); assert.equal(h.index.projectPageOpen, true);
  assert.equal(h.index.projectLeaveRequest, 0); assert.deepEqual(h.calls.keyboardModes, ['resize']);
  h.index.projectDirectoryOpen = false; h.index.closeCreationDialog(); h.index.finishPendingNavigation(); h.index.onCreationDialogChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
});

test('terminal keyboard avoidance resizes the shared native page across folding and fullscreen without reconnecting', () => {
  for (const local of [false, true]) {
    const h = terminalKeyboardHarness(local), before = plain(h.index.snapshot());
    assert.deepEqual(h.calls.keyboardModes, ['resize']);
    for (const width of [400, 940, 400]) {
      h.index.updateViewportWidth(width);
      for (const fullscreen of [false, true, false]) {
        h.index.wideToolsMaximized = fullscreen; h.index.onFocusLayoutChanged();
        assert.equal(h.calls.keyboardModes.at(-1), 'resize');
        assert.equal(h.index.wideToolsMaximized, fullscreen, 'keyboard avoidance does not implicitly enter fullscreen');
      }
      h.index.keyboardVisible = true; assert.equal(h.index.workbenchHeight(), '100%');
      h.index.keyboardVisible = false;
    }
    assert.deepEqual(h.calls.keyboardModes, ['resize'], 'keep a single owner while resizing');
    assert.deepEqual(plain(h.index.snapshot()), before);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.disconnects, []);
    assert.deepEqual(h.calls.writes, []);
  }
});

test('terminal keyboard resize restores the original mode when hidden or another tool is selected', () => {
  const h = terminalKeyboardHarness();
  h.index.toolsOpen = false; h.index.onFocusLayoutChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
  h.index.toolsOpen = true; h.index.onFocusLayoutChanged();
  assert.equal(h.calls.keyboardModes.at(-1), 'resize');
  h.index.workspaces[0] = model.addTool(h.index.workspace(), 'git'); h.index.updateKeyboardAvoidMode();
  assert.equal(h.calls.keyboardModes.at(-1), 'offset');
  assert.equal(h.index.previousKeyboardAvoidMode, undefined);
});

test('keyboard resize follows a terminal-only group selection and stops for a different session', () => {
  const h = terminalKeyboardHarness();
  h.index.workspaces[0].activeTabId = model.TERMINAL_GROUP_ID; h.index.updateKeyboardAvoidMode();
  assert.equal(h.calls.keyboardModes.at(-1), 'resize');
  h.index.selectTask(h.index.tasks[1]); h.index.onFocusLayoutChanged();
  assert.equal(h.calls.keyboardModes.at(-1), 'offset');
});

test('covering the terminal restores keyboard behavior and revealing it acquires resize again', () => {
  for (const [field, covered, uncovered] of [
    ['settingsPages', ['credentials'], []], ['archivesOpen', true, false],
    ['setupOpen', true, false], ['activeOverlay', 'tasks', ''], ['workbenchForeground', false, true]
  ]) {
    const h = terminalKeyboardHarness(); h.index.updateViewportWidth(400);
    h.index[field] = covered; h.index.onFocusLayoutChanged();
    assert.equal(h.calls.keyboardModes.at(-1), 'offset', field);
    h.index[field] = uncovered; h.index.onFocusLayoutChanged();
    assert.equal(h.calls.keyboardModes.at(-1), 'resize', field);
  }
});

test('folding an overlay navigation drawer into a docked list resumes terminal resize', () => {
  const h = terminalKeyboardHarness(); h.index.updateViewportWidth(400);
  h.index.activeOverlay = 'tasks'; h.index.onFocusLayoutChanged();
  assert.equal(h.calls.keyboardModes.at(-1), 'offset');
  h.index.updateViewportWidth(940);
  assert.equal(h.calls.keyboardModes.at(-1), 'resize');
  h.index.updateViewportWidth(400);
  assert.equal(h.calls.keyboardModes.at(-1), 'offset');
});

test('closing a creation dialog does not release keyboard resize still needed by the terminal', () => {
  const h = terminalKeyboardHarness();
  h.index.newTaskPageOpen = true; h.index.onCreationDialogChanged();
  h.index.newTaskPageOpen = false; h.index.onCreationDialogChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize']);
  h.index.toolsOpen = false; h.index.onFocusLayoutChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
});

test('hiding the terminal while a creation dialog is open retains resize until both have closed', () => {
  const h = terminalKeyboardHarness();
  h.index.newTaskPageOpen = true; h.index.onCreationDialogChanged();
  h.index.toolsOpen = false; h.index.onFocusLayoutChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize']);
  h.index.newTaskPageOpen = false; h.index.onCreationDialogChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
});

test('connection-test and temporary SSH terminals resize their native controls too', () => {
  const h = harness(); h.open();
  h.index.connectionOpen = true; h.index.onFocusLayoutChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize']);
  h.index.connectionOpen = false; h.index.onFocusLayoutChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
});

test('keyboard mode acquisition tolerates startup with no workspace and retries a failed request', () => {
  const h = harness();
  assert.doesNotThrow(() => h.index.updateKeyboardAvoidMode());
  h.open();
  h.index.workspaces[0] = model.addTool(h.index.workspace(), 'terminal');
  h.index.toolsOpen = true;
  const ui = h.index.getUIContext();
  h.index.getUIContext = () => ({ ...ui, setKeyboardAvoidMode() { throw Error('not ready'); } });
  h.index.updateKeyboardAvoidMode(); assert.equal(h.index.previousKeyboardAvoidMode, undefined);
  h.index.getUIContext = () => ui; h.index.updateKeyboardAvoidMode();
  assert.deepEqual(h.calls.keyboardModes, ['resize']);
  h.index.restoreKeyboardAvoidMode();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
});

test('restoring terminal keyboard avoidance preserves a pre-existing resize preference', () => {
  const h = harness(); h.open();
  const ui = h.index.getUIContext();
  h.index.getUIContext = () => ({ ...ui, getKeyboardAvoidMode: () => 'resize' });
  h.index.connectionOpen = true; h.index.onFocusLayoutChanged();
  h.index.connectionOpen = false; h.index.onFocusLayoutChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'resize']);
});

test('terminal mode watchers cover tool selection, visibility and folding', () => {
  assert.match(source, /@State @Watch\('updateKeyboardAvoidMode'\) private workspaces:/);
  for (const field of ['projectNavExpanded', 'sidebarHidden', 'archivesOpen']) {
    assert.ok(source.includes("@State @Watch('updateKeyboardAvoidMode') private " + field + ':'), field);
  }
  // The management dialog shares the creation dialogs' keyboard resize and focus handling.
  assert.ok(source.includes("@State @Watch('onCreationDialogChanged') private managedKind:"));
  assert.match(source, /aboutToDisappear\(\): void \{[\s\S]*?this\.restoreKeyboardAvoidMode\(\)/);
});

test('drag past the tool minimum springs back below half and closes only after a committed release animation', () => {
  const h = harness(); const limit = beginToolSlide(h);
  const workspace = plain(h.index.workspace()), task = plain(h.index.task());
  h.index.updateSplitResize(limit + 100);
  assert.ok(Math.abs(h.index.toolContentWidth() - 308) < 1e-6, 'tool content must slide without being squeezed');
  assert.ok(Math.abs(h.index.toolVisibleWidth() - 230) < 1e-6);
  h.index.endSplitResize(limit + 100);
  assert.equal(h.index.toolsOpen, true); assert.equal(h.index.splitOverdrag, 0);
  assert.equal(h.animations.at(-1).curve, 'friction'); h.animations.at(-1).onFinish();
  assert.equal(h.index.splitSettling, false);
  h.index.beginSplitResize(); h.index.updateSplitResize(210);
  assert.equal(h.index.toolsOpen, true, 'crossing half while held must not close');
  h.index.endSplitResize(210);
  assert.equal(h.index.toolsOpen, true, 'slide-out finishes before the view is hidden');
  assert.ok(Math.abs(h.index.toolVisibleWidth()) < 1e-6); assert.equal(h.index.splitSettling, true);
  h.animations.at(-1).onFinish();
  assert.equal(h.index.toolsOpen, false); assert.equal(h.index.workspace().toolsVisible, false);
  assert.equal(h.index.chatWidth(), h.index.contentWidth());
  h.index.setToolsVisible(true);
  assert.ok(Math.abs(h.index.toolVisibleWidth() - 308) < 1e-6); assert.equal(h.index.splitOverdrag, 0);
  assert.deepEqual(plain(h.index.workspace()), workspace); assert.deepEqual(plain(h.index.task()), task);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.disconnects, []);
});

test('drag reversal and gesture cancellation never close tools, even after crossing the threshold', () => {
  for (const cancel of [false, true]) {
    const h = harness(); const limit = beginToolSlide(h);
    h.index.updateSplitResize(limit + 250);
    if (cancel) h.index.cancelSplitResize();
    else { h.index.updateSplitResize(limit + 50); h.index.endSplitResize(limit + 50); }
    h.animations.at(-1).onFinish();
    assert.equal(h.index.toolsOpen, true); assert.equal(h.index.splitOverdrag, 0);
    assert.equal(h.index.splitSettling, false); assert.ok(Math.abs(h.index.toolContentWidth() - 308) < 1e-6);
  }
});

test('ordinary divider resize keeps working without triggering a collapse animation', () => {
  const h = harness(); beginToolSlide(h);
  h.index.updateSplitResize(-40); const width = h.index.chatWidth();
  h.index.endSplitResize(-40);
  assert.equal(h.index.chatWidth(), width); assert.equal(h.index.toolsOpen, true);
  assert.equal(h.index.splitOverdrag, 0); assert.deepEqual(h.animations, []);
});

test('fold, navigation and explicit tool actions invalidate a pending slide-out completion', () => {
  for (const interrupt of [
    h => h.index.updateViewportWidth(480),
    h => h.index.closeProjectNavigation(),
    h => h.index.openSettings(),
    h => { h.index.selectedTaskId = h.index.tasks[1].id; h.index.onSelectedTaskChanged(); },
    h => { h.index.wideToolsMaximized = true; h.index.onFocusLayoutChanged(); },
    h => h.index.setToolsVisible(true),
    h => { h.index.activeOverlay = 'new-task'; h.index.onFocusLayoutChanged(); },
    h => { h.index.workbenchForeground = false; h.index.onForegroundChanged(); }
  ]) {
    const h = harness(); const limit = beginToolSlide(h);
    h.index.endSplitResize(limit + 210); const stale = h.animations.at(-1).onFinish;
    interrupt(h); stale();
    assert.equal(h.index.toolsOpen, true, 'an obsolete animation cannot close the new layout');
    assert.equal(h.index.splitOverdrag, 0); assert.equal(h.index.splitSettling, false);
    assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.disconnects, []);
  }
});

test('folding during a held drag cancels overtravel and unfolding restores a usable split', () => {
  const h = harness(); const limit = beginToolSlide(h);
  h.index.updateSplitResize(limit + 250); h.index.updateViewportWidth(480);
  h.index.endSplitResize(limit + 250);
  assert.equal(h.index.toolsOpen, true); assert.equal(h.index.splitOverdrag, 0);
  assert.equal(h.index.wideToolsMaximized, false); assert.deepEqual(h.animations, []);
  h.index.updateViewportWidth(940);
  assert.equal(h.index.chatVisible(), true); assert.ok(h.index.toolVisibleWidth() >= 308);
});

test('explicit terminal entry requests focus once per click, while tool changes and typing cancel a pending request', async () => {
  const h=harness();const state=h.open();const before=plain(h.index.tasks);
  await h.index.openTool('terminal',true);const id=h.index.dock.selected;
  assert.equal(h.index.terminalFocusTarget,id);const first=h.index.terminalFocusRequest;assert.ok(first>0);
  h.index.selectTool(id);assert.equal(h.index.terminalFocusRequest,first+1);assert.equal(h.index.terminalFocusTarget,id);
  await h.index.openTool('git');assert.equal(h.index.terminalFocusTarget,'');
  h.index.selectTool(id);h.index.setDraft('typing chat');assert.equal(h.index.terminalFocusTarget,'');
  h.index.selectTool(id);h.index.openSettings();assert.equal(h.index.terminalFocusTarget,'');h.index.exitSettings();
  const requests=h.index.terminalFocusRequest;h.index.updateViewportWidth(400);h.index.updateViewportWidth(940);
  assert.equal(h.index.terminalFocusRequest,requests);assert.equal(h.index.terminalFocusTarget,'');
  assert.equal(h.index.selectedTaskId,state.selectedTaskId);assert.equal(h.index.task().draft,'typing chat');
  assert.deepEqual(h.calls.closes,[]);
});
