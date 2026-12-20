import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { model, plain, settleCommands, fixture, harness, agentViewFixture, startedRecentFixture,
  settingsDrafts } from '../helpers/workbench-harness.mjs';

test('sidebar pin commands preserve explicit intent rather than toggling a possibly newer state', async () => {
  const h = harness(), state = h.open(), id = state.tasks[0].id;
  for (const current of [true, false]) for (const desired of [false, true]) {
    h.index.tasks = h.index.tasks.map(task => task.id === id ? { ...task, pinned: current } : task);
    await h.index.changeSessionOrganization(id, 'pin', desired);
    assert.deepEqual(h.calls.applicationCommands.at(-1), ['pin_session', { sessionId: id, pinned: desired }, '']);
    assert.equal(h.index.selectedTaskId, id);
  }
  const count = h.calls.applicationCommands.length;
  await h.index.changeSessionOrganization(id, 'pin');
  await h.index.changeSessionOrganization('deleted', 'pin', false);
  h.index.sessionActionBusy = true; await h.index.changeSessionOrganization(id, 'pin', true);
  assert.equal(h.calls.applicationCommands.length, count);
});

test('session actions address the clicked task, including its project root, without selecting it', async () => {
  const h = harness();
  const state = h.open();
  const target = state.tasks[1];
  target.projectDirectory = '/repo';
  target.directory = '/repo/.worktrees/topic';
  target.title = 'Other session';
  target.titleSource = 'manual';
  target.messages = [{ id: 'finished', role: 'assistant', text: 'done', status: 'completed' }];
  for (const command of ['copy-id', 'copy-title', 'copy-path']) await h.index.sessionCommand(target.id, command);
  assert.deepEqual(h.calls.copied.map(data => data.value), [target.id, 'Other session', '/repo']);
  await h.index.sessionCommand(target.id, 'unread');
  assert.equal(h.index.tasks[1].unreadReplyId, 'finished');
  await h.index.sessionCommand(target.id, 'read');
  assert.equal(h.index.tasks[1].unreadReplyId, undefined);
  await h.index.sessionCommand(target.id, 'rename');
  assert.equal(h.index.managedId, target.id);
  assert.equal(h.index.renameOnly, true);
  assert.equal(h.index.managedName, target.title);
  h.index.finishManagement();
  h.index.openManagement('task', state.selectedTaskId);
  assert.equal(h.index.renameOnly, false);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(h.calls.connects, []);
});

test('manual unread survives the visible reply timer until a new answer or another explicit visit', async () => {
  const h = harness();
  const state = h.open();
  const id = state.selectedTaskId;
  h.index.task().messages = [{ id: 'old', role: 'assistant', text: 'done', status: 'completed' }];
  await h.index.sessionCommand(id, 'unread');
  h.index.acknowledgeReply(id, 'old');
  assert.equal(h.index.task().unreadReplyId, 'old');
  h.index.selectTask(h.index.task());
  assert.equal(h.index.task().unreadReplyId, undefined);
  await h.index.sessionCommand(id, 'unread');
  h.index.task().unreadReplyId = 'later';
  h.index.acknowledgeReply(id, 'later');
  assert.equal(h.index.task().unreadReplyId, undefined);
  h.index.task().messages = [{ id: 'pending', role: 'assistant', text: 'still running', status: 'streaming' }];
  await h.index.sessionCommand(id, 'unread');
  assert.equal(h.index.task().unreadReplyId, undefined);
});

test('a fork with further messages can open a valid origin but cannot resurrect a hidden one', async () => {
  const h = harness();
  const state = h.open();
  const [fork, source] = state.tasks;
  fork.forkOrigin = { sourceTaskId: source.id, contextReady: true };
  fork.lastSentOrder = 3;
  source.archived = true;
  await h.index.sessionCommand(fork.id, 'source');
  assert.equal(h.index.selectedTaskId, fork.id);
  source.archived = false;
  await h.index.sessionCommand(fork.id, 'source');
  assert.equal(h.index.selectedTaskId, source.id);
});

test('sidebar and management confirm a regenerated title identical to the original without retrying', async () => {
  const h = harness();
  const state = h.open();
  const target = state.tasks[1];
  const messages = [], ids = [];
  h.index.toast = value => messages.push(value);
  h.agentManager.regenerateTitle = async id => { ids.push(id); return target.title; };
  await h.index.sessionCommand(target.id, 'regenerate');
  h.index.openManagement('task', target.id);
  await h.index.regenerateSessionTitle();
  assert.deepEqual(messages, Array(2).fill(zh('session_title_unchanged')));
  assert.deepEqual(ids, [target.id, target.id]);
  assert.equal(h.index.sessionActionError, '');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
});

test('sidebar regeneration failure stays inline without switching or erasing the previous title', async () => {
  const h = harness();
  const state = h.open();
  const other = state.tasks[1];
  const oldTitle = other.title;
  const requested = [];
  h.agentManager.regenerateTitle = async id => { requested.push(id); throw Error('not connected'); };
  await h.index.sessionCommand(other.id, 'regenerate');
  assert.deepEqual(requested, [other.id]);
  assert.equal(h.index.sessionActionError, 'not connected');
  assert.equal(h.index.generatingTitle, false);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.equal(h.index.tasks[1].title, oldTitle);
});

test('undo targets only the last archived row, restores its pin and expires with no extra writes', async () => {
  const h = harness();
  const state = h.open();
  const other = state.tasks[1];
  other.pinned = true;
  await h.index.changeSessionOrganization(other.id, 'archive');
  assert.equal(h.index.undoArchiveId, other.id);
  h.index.tasks[1] = { ...other, archived: true, pinned: false };
  await h.index.undoSidebarArchive();
  assert.deepEqual(h.calls.applicationCommands.slice(-2), [
    [[other.id], false], ['pin_session', { sessionId: other.id, pinned: true }, '']
  ]);
  assert.equal(h.index.undoArchiveId, '');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  h.index.offerArchiveUndo(other);
  h.flushTimers();
  await h.index.undoSidebarArchive();
  assert.equal(h.calls.applicationCommands.length, 3);
});

test('closing the project chooser does not create a session or require a discard prompt', () => {
  const h = harness(); const state = h.open(); h.index.selectedTaskId = ''; h.index.openNewTask();
  assert.equal(h.index.newTaskPageOpen, true); h.index.closeCreationDialog();
  assert.equal(h.index.newTaskPageOpen, false); assert.equal(h.index.leaveConfirm, false);
  assert.deepEqual(plain(h.index.tasks), plain(state.tasks)); assert.deepEqual(h.calls.connects, []);
});

test('the management dialog leaves project navigation unchanged across both fold directions', () => {
  for (const [from, to] of [[480, 940], [940, 480], [480, 480]]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = from;
    h.index.openTaskDrawer(); h.index.pinnedCollapsed = true;
    const navigation = () => [h.index.activeOverlay, h.index.projectNavExpanded, h.index.sidebarHidden];
    const before = navigation();
    h.index.openManagement('task', state.tasks[1].id);
    assert.equal(h.index.creationDialogOpen(), true); assert.equal(h.index.sidebarFormOpen(), false);
    assert.deepEqual(navigation(), before); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    h.index.viewportWidth = to; h.index.closeManagement();
    assert.equal(h.index.managedKind, ''); assert.equal(h.index.creationDialogOpen(), false);
    assert.equal(h.index.pinnedCollapsed, true); assert.deepEqual(navigation(), before);
    assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    assert.deepEqual(h.calls.connects, []);
  }
});

test('leaving management still protects an unsaved rename before returning to projects', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 480; h.index.openTaskDrawer();
  h.index.openManagement('task', state.tasks[0].id); h.index.managedName = 'Unsaved rename';
  h.index.closeManagement(); assert.equal(h.index.leaveConfirm, true); assert.equal(h.index.managedKind, 'task');
  h.index.cancelPendingNavigation(); assert.equal(h.index.managedName, 'Unsaved rename');
  h.index.closeManagement(); h.index.finishPendingNavigation();
  assert.equal(h.index.managedKind, ''); assert.equal(h.index.taskDrawerVisible(), true);
  assert.equal(h.index.tasks[0].title, state.tasks[0].title);
});

test('directory insertion from details updates the inspected task without opening or executing a terminal', () => {
  const h = harness(); const state = h.open(); const inspected = state.tasks[1];
  h.index.openManagement('task', inspected.id); h.index.insertManagedDirectory();
  assert.equal(h.index.selectedTaskId, inspected.id); assert.equal(h.index.managedKind, '');
  assert.equal(h.index.task().draft, inspected.draft + (inspected.draft && !inspected.draft.endsWith(' ') ? ' ' : '') + inspected.directory + ' ');
  assert.equal(h.index.toolsOpen, false); assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('an overlay project list becomes a docked list on unfold without disabling the visible workspace', () => {
  const h = harness(); h.open(); h.index.viewportWidth = 400; h.index.toolsOpen = true;
  h.index.openTaskDrawer(); assert.equal(h.index.workspaceVisible(), false);
  h.index.viewportWidth = 940;
  assert.equal(h.index.pinnedProjectsVisible(), true); assert.equal(h.index.taskDrawerVisible(), false);
  assert.equal(h.index.workspaceVisible(), true); assert.equal(h.index.chatVisible(), true);
  h.index.closeProjectNavigation(); assert.equal(h.index.activeOverlay, '');
  assert.equal(h.index.workspaceVisible(), true); assert.equal(h.index.pinnedProjectsVisible(), false);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('project editing and saving return to its originating list after a fold change', async () => {
  for (const [from, to] of [[400, 400], [940, 400], [400, 940]]) {
    for (const save of [false, true]) {
      const h = harness(); const state = h.open(); h.index.viewportWidth = from;
      h.index.openTaskDrawer(); h.index.openProject(state.projects[0]);
      h.index.viewportWidth = to;
      if (save) await h.index.saveProject(state.projects[0]);
      else { h.index.closeProjectPage(); h.index.finishPendingNavigation(); }
      assert.equal(h.index.projectPageOpen, false);
      assert.equal(to >= 830 ? h.index.pinnedProjectsVisible() : h.index.taskDrawerVisible(), true);
      assert.equal(h.index.selectedTaskId, state.selectedTaskId);
      assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
    }
  }
});

test('the management dialog keeps the workspace session, tool and draft while folding', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 940; h.index.toolsOpen = true;
  h.index.setDraft('keep this draft'); const before = plain(h.index.workspaces);
  h.index.openTaskDrawer(); h.index.pinnedCollapsed = true;
  h.index.openManagement('task', state.tasks[1].id);
  assert.equal(h.index.creationDialogOpen(), true); assert.equal(h.index.sidebarFormOpen(), false);
  assert.equal(h.index.pinnedProjectsVisible(), true); assert.equal(h.index.workspaceVisible(), true);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.equal(h.index.task().draft, 'keep this draft');
  assert.deepEqual(plain(h.index.workspaces), before); assert.equal(h.index.chatVisible(), true);
  h.index.managedName = 'edited name';
  for (const width of [400, 940, 400]) {
    h.index.viewportWidth = width;
    assert.equal(h.index.managedKind, 'task'); assert.equal(h.index.managedName, 'edited name');
    assert.equal(h.index.creationDialogOpen(), true); assert.equal(h.index.leaveConfirm, false);
    // The dialog covers the workspace instead of replacing it with the project drawer.
    assert.equal(h.index.workspaceVisible(), true); assert.equal(h.index.taskDrawerVisible(), false);
  }
  assert.equal(h.index.task().draft, 'keep this draft'); assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('project editor stays in the same sidebar route while fold changes only its placement', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 940; h.index.openTaskDrawer();
  h.index.openProject(state.projects[0]); h.index.projectEditorState = { dirty: true, busy: false };
  const draft = h.index.projectDraft; const selected = h.index.selectedTaskId;
  for (const width of [400, 940, 400, 940]) {
    h.index.viewportWidth = width;
    assert.equal(h.index.projectPageOpen, true); assert.equal(h.index.projectDraft, draft);
    assert.equal(h.index.projectEditorState.dirty, true); assert.equal(h.index.selectedTaskId, selected);
    assert.equal(h.index.taskDrawerVisible(), width === 400);
    assert.equal(h.index.workspaceVisible(), width === 940);
  }
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('first launch opens a normal new conversation with optional setup', async () => {
  const h = harness(); await h.index.restore();
  assert.equal(h.index.ready, true); assert.ok(h.index.selectedTaskId); assert.equal(h.index.toolsOpen, false);
  assert.equal('startPageOpen' in h.index, false); assert.equal(typeof h.index.showStartPage, 'undefined');
  assert.deepEqual(plain(h.index.settingsPages), []);
  assert.equal(h.index.firstRunStep, 1);
});

test('adding the first connection resolves a sidebar editor before opening the visible host form', () => {
  const h = harness(); h.open(model.emptyWorkbench()); h.index.viewportWidth = 940;
  h.index.openProject(); h.index.projectEditorState = { dirty: true, busy: false };
  h.index.addConnectionFromWorkspace(); assert.equal(h.index.projectLeaveRequest, 1);
  assert.equal(h.index.projectPageOpen, true); assert.equal(h.index.activeSettingsPage(), '');
  h.index.cancelPendingNavigation(); assert.equal(h.index.projectPageOpen, true);
  h.index.addConnectionFromWorkspace(); h.index.finishPendingNavigation();
  assert.equal(h.index.projectPageOpen, false); assert.equal(h.index.activeSettingsPage(), 'host');
  assert.equal(h.index.taskDrawerVisible(), false); assert.equal(h.index.managedKind, '');
});

test('the empty narrow workspace can reopen projects and reach settings with no saved connection or task', async () => {
  settingsDrafts.put('first-run/progress', 'done');
  const h = harness(); h.index.viewportWidth = 390; await h.index.restore();
  h.index.closeProjectNavigation(); h.index.changeLayout('projects');
  assert.equal(h.index.taskDrawerVisible(), true); assert.equal(h.index.projectDrawerWidth(), 296);
  h.index.openSettings(); assert.equal(h.index.activeSettingsPage(), 'overview');
  assert.equal(h.index.taskDrawerVisible(), false);
  h.index.exitSettings();
  assert.equal(h.index.taskDrawerVisible(), true, 'exiting settings restores its originating project drawer'); assert.equal(h.index.selectedTaskId, '');
  h.index.viewportWidth = 300; assert.equal(h.index.projectDrawerWidth(), 256);
  assert.deepEqual(h.calls.connects, []);
});

test('revealing the same hidden project editor keeps dirty, busy and pending state without requesting departure', () => {
  for (const busy of [false, true]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = 400;
    h.index.openProject(state.projects[0]); h.index.projectEditorState = { dirty: true, busy };
    const draft = h.index.projectDraft; h.index.projectSaving = busy;
    const pending = () => {}; h.index.pendingNavigation = pending; h.index.leaveConfirm = !busy;
    h.index.closeProjectNavigation(); h.index.changeLayout('projects');
    assert.equal(h.index.taskDrawerVisible(), true); assert.equal(h.index.projectPageOpen, true);
    assert.equal(h.index.projectDraft, draft); assert.equal(h.index.projectLeaveRequest, 0);
    assert.equal(h.index.projectEditorState.busy, busy); assert.equal(h.index.pendingNavigation, pending);
    assert.equal(h.index.leaveConfirm, !busy);
  }
});

test('the management dialog guards an unsaved rename and closes from back or its scrim', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 400;
  h.index.openManagement('task', state.tasks[0].id); h.index.managedName = 'unsaved rename';
  h.index.openSettings(); assert.equal(h.index.leaveConfirm, true); assert.equal(h.index.activeSettingsPage(), '');
  h.index.cancelPendingNavigation(); assert.equal(h.index.managedKind, 'task'); assert.equal(h.index.managedName, 'unsaved rename');
  h.index.closeCreationDialog(); assert.equal(h.index.leaveConfirm, true);
  h.index.finishPendingNavigation(); assert.equal(h.index.managedKind, ''); assert.equal(h.index.creationDialogOpen(), false);
  h.index.openManagement('task', state.tasks[0].id); h.index.historyDeleteConfirm = true;
  assert.equal(h.index.onBackPress(), true); assert.equal(h.index.historyDeleteConfirm, false); assert.equal(h.index.managedKind, 'task');
  assert.equal(h.index.onBackPress(), true); assert.equal(h.index.managedKind, '');
});

test('project and tool navigation from SSH authentication does not approve, cancel or reconnect authentication', () => {
  for (const phase of ['verify', 'auth']) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = 400;
    h.index.agentView.sshState.phase = phase;
    h.index.changeLayout('projects'); assert.equal(h.index.taskDrawerVisible(), true);
    h.index.closeProjectNavigation(); h.index.toggleWorkspace(); assert.equal(h.index.toolsOpen, true);
    h.index.returnToChat(); assert.equal(h.index.toolsOpen, false);
    assert.equal(h.index.agentView.sshState.phase, phase); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.agentDisconnects, []);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('creation overlays preserve the underlying sidebar and workspace at narrow and wide widths', () => {
  for (const width of [400, 940]) for (const sidebar of [false, true]) {
    const h = harness(); h.open(); h.index.viewportWidth = width;
    if (sidebar) h.index.openTaskDrawer(); else h.index.closeProjectNavigation();
    const before = plain(h.index.snapshot()); h.index.openProject();
    assert.equal(h.index.creationDialogOpen(), true); assert.equal(h.index.sidebarFormOpen(), false);
    for (const nextWidth of [940, 400, width]) h.index.updateViewportWidth(nextWidth);
    h.index.closeCreationDialog(); h.index.finishPendingNavigation();
    assert.equal(h.index.creationDialogOpen(), false); assert.deepEqual(plain(h.index.snapshot()), before);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('canceling project creation returns to the project chooser without creating a session', () => {
  const h = harness(); const state = h.open(); h.index.selectedTaskId = ''; h.index.openNewTask();
  h.index.openProject(undefined, true); assert.equal(h.index.projectInDialog, true);
  h.index.updateViewportWidth(400); h.index.closeCreationDialog(); h.index.finishPendingNavigation();
  assert.equal(h.index.newTaskPageOpen, true); assert.equal(h.index.projectPageOpen, false);
  assert.deepEqual(plain(h.index.tasks), plain(state.tasks)); assert.deepEqual(h.calls.connects, []);
});

test('saving a project from the chooser immediately creates its first conversation', async () => {
  const h = harness(); const state = h.open(); h.index.selectedTaskId = ''; h.index.openNewTask(); h.index.openProject(undefined, true);
  const project = model.bindProjectLocation(h.index.projectDraft, state.hosts[0], '/home/dev/new');
  await h.index.saveProject(project);
  await settleCommands();
  assert.equal(h.index.creationDialogOpen(), false); assert.equal(h.index.tasks.length, state.tasks.length + 1);
  assert.equal(h.index.task().projectId, project.id); assert.equal(h.index.task().directory, '/home/dev/new');
  assert.equal(h.index.task().title, zh('app_new_session_105')); assert.deepEqual(h.calls.connects, []);
});

test('canceling initial project creation with no projects closes the dialog instead of entering an empty session form', () => {
  const h = harness(); h.open(model.emptyWorkbench()); h.index.openNewTask();
  assert.equal(h.index.projectInDialog, true); assert.equal(h.index.newTaskPageOpen, false);
  h.index.closeCreationDialog(); h.index.finishPendingNavigation();
  assert.equal(h.index.creationDialogOpen(), false); assert.equal(h.index.newTaskPageOpen, false);
  assert.equal(h.index.projects.length, 0); assert.deepEqual(h.calls.connects, []);
});

test('a failed or pending project save keeps the editor open', async () => {
  const h = harness(); const state = h.open(); h.index.openProject(state.projects[0], true);
  h.behavior.save = async () => { throw Error('storage unavailable'); };
  await h.index.saveProject(state.projects[0]);
  assert.equal(h.index.projectPageOpen, true); assert.match(h.index.projectError, /保存未完成/);
  h.index.projectSaving = true; h.index.onBackPress();
  assert.equal(h.index.projectLeaveRequest, 0); assert.equal(h.index.projectPageOpen, true);
  assert.deepEqual(h.calls.connects, []);
});

test('machine and project collapse persist without changing session, terminal, draft or fold preferences', () => {
  const h = harness(); const state = h.open(); h.index.tasks[0].draft = 'Do not lose this';
  h.index.wideToolsMaximized = false; h.index.splitRatio = 0.43;
  const tasks = plain(h.index.tasks), workspaces = plain(h.index.workspaces);
  h.index.toggleProject(state.projects[0].id);
  h.index.toggleMachine(state.hosts[0].id);
  const navigation = plain(h.index.snapshot().projectNavigation);
  for (const width of [390, 940, 680, 390]) h.index.updateViewportWidth(width);
  assert.deepEqual(plain(h.index.snapshot().projectNavigation), navigation);
  assert.deepEqual(plain(h.index.tasks), tasks); assert.deepEqual(plain(h.index.workspaces), workspaces);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.equal(h.index.wideToolsMaximized, false); assert.equal(h.index.splitRatio, 0.43);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  h.flushTimers(); assert.deepEqual(h.calls.saves.at(-1).projectNavigation, navigation);
});

test('context project choices ignore stale tasks and preselect the explicitly chosen SSH machine for project creation', () => {
  const h = harness(), state = h.open(), firstId = h.index.selectedTaskId;
  const host = { ...state.hosts[0], id: 'other', name: 'Other SSH' }; h.index.hosts.push(host);
  h.index.chooseSessionProject('stale-task', state.projects[1].id); assert.equal(h.index.selectedTaskId, firstId);
  h.index.createContextProject(firstId, host.id); assert.equal(h.index.projectInitialHostId, host.id);
  assert.equal(h.index.projectPageOpen, true); assert.equal(h.index.newTaskPageOpen, false);
  assert.equal(h.index.selectedTaskId, firstId); assert.deepEqual(h.calls.agentSends, []);
});

test('project creation with pinned sessions collapsed presets the current machine and cancellation preserves navigation and current work', () => {
  const h = harness(); const state = h.open(); const other = { ...state.hosts[0], id: 'second-machine', name: 'Second' };
  h.index.hosts.push(other); h.index.collapsedHostIds = [other.id];
  h.index.togglePinnedSessions();
  const before = plain(h.index.snapshot()); h.index.openProject();
  assert.equal(h.index.projectInDialog, true); assert.equal(h.index.projectInitialHostId, state.hosts[0].id);
  h.index.updateViewportWidth(390); assert.equal(h.index.projectInitialHostId, state.hosts[0].id);
  h.index.closeCreationDialog(); h.index.finishPendingNavigation();
  assert.deepEqual(plain(h.index.snapshot()), before); assert.deepEqual(h.calls.connects, []);
  assert.equal(h.index.pinnedCollapsed, true); assert.equal(h.index.projectPageOpen, false);
});

test('restore and explicit session selection reveal the project but foreground events respect manual collapse', async () => {
  const h = harness(); const state = fixture(); state.projectNavigation = { collapsedHostIds: [state.hosts[0].id], collapsedProjectIds: state.projects.map(p => p.id) };
  state.tasks[1].messages = [{ id: 'previous-question', role: 'user', text: 'Previous question', time: '09:00' }];
  h.behavior.load = async () => state; await h.index.restore();
  assert.ok(!h.index.collapsedHostIds.includes(state.hosts[0].id));
  assert.ok(!h.index.collapsedProjectIds.includes(state.projects[0].id)); assert.ok(h.index.collapsedProjectIds.includes(state.projects[1].id));
  h.index.sidebarScope = 'tree';
  h.index.toggleProject(state.projects[0].id); h.index.workbenchForeground = true; h.index.onForegroundChanged();
  assert.ok(h.index.collapsedProjectIds.includes(state.projects[0].id));
  h.index.selectTask(state.tasks[1]);
  assert.ok(!h.index.collapsedHostIds.includes(state.hosts[0].id)); assert.ok(!h.index.collapsedProjectIds.includes(state.projects[1].id));
  assert.equal(h.index.navigationRevealId, 'task-' + state.tasks[1].id);
});

test('pinned disclosure preserves the tree, current work and layout while saving only its collapse preference', () => {
  for (const width of [400, 940]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = width;
    h.index.openTaskDrawer(); h.index.restoreWorkspace(); h.index.setDraft('unfinished request');
    h.index.collapsedHostIds = [state.hosts[0].id]; h.index.collapsedProjectIds = [state.projects[1].id];
    h.index.splitRatio = 0.43; const tools = plain(h.index.toolIds);
    const before = plain(h.index.snapshot());
    const tree = plain(h.index.navigationRows().filter(row => !row.kind.startsWith('pinned')));
    for (const collapsed of [true, false]) {
      h.index.togglePinnedSessions();
      const expected = { ...before, projectNavigation: { ...before.projectNavigation, pinnedCollapsed: collapsed } };
      assert.equal(h.index.pinnedCollapsed, collapsed);
      assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), true);
      assert.deepEqual(plain(h.index.snapshot()), expected);
      assert.deepEqual(plain(h.index.navigationRows().filter(row => !row.kind.startsWith('pinned'))), tree);
      assert.equal(h.index.toolsOpen, true); assert.equal(h.index.wideToolsMaximized, false);
      assert.equal(h.index.splitRatio, 0.43); assert.deepEqual(plain(h.index.toolIds), tools);
      h.index.updateViewportWidth(width === 400 ? 940 : 400); h.index.updateViewportWidth(width);
      assert.equal(h.index.pinnedCollapsed, collapsed); assert.deepEqual(plain(h.index.snapshot()), expected);
      h.flushTimers(); assert.equal(h.calls.saves.at(-1).projectNavigation.pinnedCollapsed, collapsed);
    }
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.writes, []);
    assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.agentDisconnects, []);
  }
});

test('pinned disclosure handles a temporarily detached controller and does not reset list scroll', () => {
  const h = harness(); h.open(); const before = plain(h.index.snapshot()); let scrolls = 0;
  h.index.projectNavigationScroller = { closeAllSwipeActions() { throw Error('100004: not bound'); }, scrollTo() { scrolls++; } };
  assert.doesNotThrow(() => h.index.togglePinnedSessions()); assert.equal(h.index.pinnedCollapsed, true);
  assert.doesNotThrow(() => h.index.togglePinnedSessions()); assert.equal(h.index.pinnedCollapsed, false);
  assert.equal(scrolls, 0); assert.deepEqual(plain(h.index.snapshot()), before);
});

test('system back dismisses the narrow drawer directly, without a pinned-list navigation step', () => {
  for (const collapsed of [false, true]) {
    const h = harness(); h.open(); h.index.viewportWidth = 400; h.index.pinnedCollapsed = collapsed;
    h.index.restoreWorkspace(); h.index.openTaskDrawer(); const before = plain(h.index.snapshot());
    assert.equal(h.index.onBackPress(), true); assert.equal(h.index.taskDrawerVisible(), false);
    assert.equal(h.index.toolsOpen, true); assert.equal(h.index.pinnedCollapsed, collapsed);
    assert.deepEqual(plain(h.index.snapshot()), before);
    h.index.updateViewportWidth(940); h.index.openTaskDrawer();
    assert.equal(h.index.backFromProjectList(), false, 'docked navigation leaves back to the workspace');
    assert.equal(h.index.pinnedProjectsVisible(), true); assert.equal(h.index.pinnedCollapsed, collapsed);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('a hidden sidebar cannot consume back and reopening keeps its pinned disclosure state', () => {
  for (const width of [400, 940]) for (const collapsed of [false, true]) {
    const h = harness(); h.open(); h.index.viewportWidth = width; h.index.pinnedCollapsed = collapsed;
    h.index.openTaskDrawer(); h.index.closeProjectNavigation();
    assert.equal(h.index.backFromProjectList(), false); assert.equal(h.index.pinnedCollapsed, collapsed);
    h.index.openTaskDrawer(); assert.equal(h.index.pinnedCollapsed, collapsed);
    assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), true);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('detail back preserves pinned disclosure and still guards an unsaved rename', () => {
  for (const width of [400, 940]) for (const collapsed of [false, true]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = width; h.index.pinnedCollapsed = collapsed;
    h.index.restoreWorkspace(); h.index.openTaskDrawer();
    h.index.openManagement('task', state.tasks[1].id); h.index.managedName = 'unsaved rename';
    const before = plain(h.index.snapshot());
    assert.equal(h.index.onBackPress(), true);
    assert.equal(h.index.leaveConfirm, true); assert.equal(h.index.managedKind, 'task');
    assert.equal(h.index.pinnedCollapsed, collapsed); assert.equal(h.index.toolsOpen, true);
    h.index.cancelPendingNavigation(); assert.equal(h.index.managedName, 'unsaved rename');
    h.index.onBackPress(); h.index.finishPendingNavigation();
    assert.equal(h.index.managedKind, ''); assert.equal(h.index.leaveConfirm, false);
    assert.equal(h.index.pinnedCollapsed, collapsed);
    assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), true);
    assert.equal(h.index.toolsOpen, true); assert.deepEqual(plain(h.index.snapshot()), before);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('settings exit preserves pinned disclosure and sidebar visibility across nesting and fold changes', () => {
  for (const [from, to] of [[400, 400], [940, 940], [400, 940], [940, 400]]) {
    for (const collapsed of [false, true]) for (const visible of [false, true]) for (const exit of ['exit', 'back']) {
      const h = harness(); h.open(); h.index.viewportWidth = from; h.index.pinnedCollapsed = collapsed;
      h.index.restoreWorkspace(); h.index.openTaskDrawer();
      if (!visible) h.index.closeProjectNavigation();
      const before = plain(h.index.snapshot());
      h.index.openSettings(); assert.ok(h.index.settingsPages.length > 0);
      h.index.openSettingsPage('network'); assert.equal(h.index.activeSettingsPage(), 'network');
      h.index.updateViewportWidth(to);
      if (exit === 'exit') {
        h.index.exitSettings(); assert.equal(h.index.settingsEditors.networkLeaveRequest, 1);
        h.index.finishPendingNavigation(); // Network editor authorizes departure after checking drafts.
      } else {
        for (let i = 0; i < 5 && h.index.settingsPages.length > 0; i++) h.index.returnFromSettingsPage();
      }
      assert.equal(h.index.settingsPages.length, 0); assert.equal(h.index.pinnedCollapsed, collapsed);
      assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), visible);
      assert.equal(h.index.pinnedProjectsVisible(), visible && to >= 830);
      assert.equal(h.index.taskDrawerVisible(), visible && to < 830);
      assert.equal(h.index.toolsOpen, true); assert.equal(h.index.wideToolsMaximized, false);
      assert.deepEqual(plain(h.index.snapshot()), before);
      assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
    }
  }
});

test('selecting a pinned shortcut leaves its machine collapsed and reveals the shortcut, not a duplicate tree row', () => {
  const h = harness(); const state = h.open(); const task = state.tasks[1];
  task.pinned = true; task.messages = [{ id: 'question', role: 'user', text: 'Question', time: '09:00' }];
  h.index.collapsedHostIds = [task.hostId]; h.index.collapsedProjectIds = [task.projectId];
  h.index.selectTask(task, 'pinned');
  assert.equal(h.index.selectedTaskId, task.id); assert.equal(h.index.navigationRevealId, 'pinned-task-' + task.id);
  assert.deepEqual(plain(h.index.collapsedHostIds), [task.hostId]);
  assert.deepEqual(plain(h.index.collapsedProjectIds), [task.projectId]);
  assert.ok(h.index.navigationRows().some(row => row.id === h.index.navigationRevealId));
  h.index.togglePinnedSessions(); assert.equal(h.index.selectedTaskId, task.id);
  assert.ok(!h.index.navigationRows().some(row => row.kind === 'pinned-task'));
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('remote and global disclosure survives folding and settings without changing sessions or drafts', () => {
  const h=harness();h.open();h.index.setDraft('keep draft');
  const before=plain(h.index.snapshot());
  h.index.toggleSidebarSection('remote');h.index.toggleSidebarSection('global');
  for (const width of [400,940,400]) h.index.updateViewportWidth(width);
  h.index.openSettings();h.index.exitSettings();
  assert.equal(h.index.remoteCollapsed,true);assert.equal(h.index.globalCollapsed,true);
  const after=plain(h.index.snapshot());
  assert.deepEqual(after,{...before,projectNavigation:{...before.projectNavigation,remoteCollapsed:true,globalCollapsed:true}});
  h.flushTimers();assert.equal(h.calls.saves.at(-1).projectNavigation.globalCollapsed,true);
  assert.deepEqual(h.calls.connects,[]);assert.deepEqual(h.calls.closes,[]);
});

test('background activity stays on existing session rows and completion does not steal selection or reorder recent visits', () => {
  const h = harness(), state = h.open(startedRecentFixture()); h.index.selectTask(state.tasks[0]);
  const id = state.tasks[1].id, view = agentViewFixture(id), recent = plain(h.index.recentTaskIds);
  view.snapshot.status = 'running'; view.snapshot.activeRunId = 'run';
  h.index.onAgentView(view); assert.equal(h.index.sessionActivities.find(entry => entry.taskId === id).state, 'running');
  const active = h.index.sessionActivities; h.index.onAgentView(plain(view)); assert.equal(h.index.sessionActivities, active);
  const before = h.index.tasks;
  h.index.onAgentView({ ...view, snapshot: undefined, connected: false, status: 'Disconnected' });
  assert.equal(h.index.tasks, before); assert.equal(h.index.sessionActivities.find(entry => entry.taskId === id).state, 'syncing');
  assert.ok(h.index.navigationRows().some(row => row.id === 'recent-task-' + id));
  assert.equal(h.index.navigationRows().some(row => row.kind === 'active' || row.kind === 'active-task'), false);
  h.index.onAgentView(agentViewFixture(id));
  assert.equal(h.index.tasks.find(task => task.id === id).unreadReplyId, 'agent-reply');
  assert.ok(h.index.navigationRows().some(row => row.id === 'recent-task-' + id));
  assert.equal(h.index.selectedTaskId, state.tasks[0].id); assert.deepEqual(plain(h.index.recentTaskIds), recent);
});

test('recent shortcuts to running sessions share workspace and drafts and keep collapsed parents closed after completion', () => {
  const h = harness(), state = h.open(startedRecentFixture()), target = state.tasks[1], view = agentViewFixture(target.id);
  view.snapshot.status = 'running'; view.snapshot.activeRunId = 'run'; h.index.onAgentView(view);
  h.index.collapsedHostIds = state.hosts.map(host => host.id); h.index.collapsedProjectIds = state.projects.map(project => project.id);
  h.index.remoteCollapsed = true; const workspace = h.index.workspaces;
  h.index.selectTask(target, 'recent'); assert.equal(h.index.navigationRevealId, 'recent-task-' + target.id);
  assert.equal(h.index.task().draft, target.draft); assert.equal(h.index.workspaces, workspace); assert.equal(h.index.remoteCollapsed, true);
  h.index.onAgentView(agentViewFixture(target.id)); const marker = h.index.task().unreadReplyId;
  h.index.selectTask(state.tasks[0], 'recent'); h.index.selectTask(target, 'recent');
  assert.equal(h.index.selectedTaskId, target.id); assert.equal(h.index.navigationRevealId, 'recent-task-' + target.id);
  assert.equal(h.index.task().unreadReplyId, marker, 'selection itself must not acknowledge a reply');
  assert.deepEqual(plain(h.index.collapsedProjectIds), state.projects.map(project => project.id)); assert.deepEqual(h.calls.closes, []);
});

test('pinned disclosure and unread markers survive fold/settings/restart, but a stored run becomes pending synchronization', async () => {
  const h = harness(), state = h.open(startedRecentFixture()), id = state.tasks[1].id, view = agentViewFixture(id);
  view.snapshot.status = 'running'; view.snapshot.activeRunId = 'run'; h.index.onAgentView(view);
  h.index.onAgentView(agentViewFixture(state.selectedTaskId));
  h.index.togglePinnedSessions(); const before = plain(h.index.snapshot());
  for (const width of [320, 1000, 390, 900]) h.index.updateViewportWidth(width);
  h.index.openSettings(); h.index.exitSettings();
  assert.deepEqual(plain(h.index.snapshot()), before); assert.equal(h.index.pinnedCollapsed, true);
  const restored = harness(); restored.behavior.load = async () => before; await restored.index.restore();
  assert.equal(restored.index.pinnedCollapsed, true);
  assert.equal(restored.index.tasks.find(task => task.id === state.selectedTaskId).unreadReplyId, 'agent-reply');
  assert.equal(restored.index.sessionActivities.some(entry => entry.taskId === id), false,
    'an unvisited background run must not inherit a live state from disk');
  assert.equal(restored.index.tasks.find(task => task.id === id).agentRunId, 'run');
  assert.equal(restored.index.navigationRows().some(row => row.kind === 'active'), false);
  assert.deepEqual(h.calls.closes, []);
});

test('recent shortcut navigation uses existing dirty-form guards and rejects deleted or archived stale targets', () => {
  const h = harness(), state = h.open(startedRecentFixture()); h.index.selectTask(state.tasks[0]);
  h.index.openSettings(); h.index.settingsPages = ['accounts']; h.index.settingsEditors.accountsEditorState = { dirty: true, busy: false };
  h.index.selectTask(state.tasks[1], 'recent'); assert.equal(h.index.selectedTaskId, state.tasks[0].id);
  h.index.cancelPendingNavigation(); h.index.settingsPages = [];
  for (const kind of ['archive', 'remove']) {
    const next = harness(), state = next.open(startedRecentFixture()), target = state.tasks[1];
    if (kind === 'archive') target.archived = true; else next.index.tasks = next.index.tasks.filter(task => task.id !== target.id);
    next.index.selectTask(target, 'recent'); assert.equal(next.index.selectedTaskId, state.selectedTaskId);
  }
});

test('recent shortcuts switch the original session without expanding its tree or recreating workspace state', () => {
  const h = harness(), state = h.open(startedRecentFixture());
  h.index.selectTask(state.tasks[1]); h.index.selectTask(state.tasks[0]);
  const before = plain({ tasks: h.index.tasks, workspaces: h.index.workspaces });
  h.index.collapsedHostIds = [state.hosts[0].id]; h.index.collapsedProjectIds = state.projects.map(p => p.id);
  h.index.remoteCollapsed = true;
  h.index.selectTask(state.tasks[1], 'recent');
  assert.equal(h.index.selectedTaskId, state.tasks[1].id); assert.equal(h.index.task(), state.tasks[1]);
  assert.equal(h.index.navigationRevealId, 'recent-task-' + state.tasks[1].id);
  assert.deepEqual(plain(h.index.recentTaskIds), [state.tasks[1].id, state.tasks[0].id]);
  assert.equal(h.index.remoteCollapsed, true); assert.deepEqual(plain(h.index.collapsedHostIds), [state.hosts[0].id]);
  assert.deepEqual(plain(h.index.collapsedProjectIds), state.projects.map(p => p.id));
  assert.deepEqual(plain({ tasks: h.index.tasks, workspaces: h.index.workspaces }), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('recent order and independent disclosure survive folding, settings, restart and sidebar reopening', async () => {
  const h = harness(), state = h.open(startedRecentFixture());
  h.index.selectTask(state.tasks[0]); h.index.selectTask(state.tasks[1]); h.index.toggleSidebarSection('recent');
  const before = plain(h.index.snapshot());
  for (const width of [320, 1000, 390, 900]) h.index.updateViewportWidth(width);
  h.index.openSettings(); h.index.exitSettings(); h.index.openTaskDrawer(); h.index.closeProjectNavigation();
  assert.deepEqual(plain(h.index.snapshot()), before); assert.equal(h.index.recentCollapsed, true);
  h.flushTimers(); assert.deepEqual(h.calls.saves.at(-1).projectNavigation.recentTaskIds, before.projectNavigation.recentTaskIds);
  const restored = harness(); restored.behavior.load = async () => before; await restored.index.restore();
  assert.deepEqual(plain(restored.index.recentTaskIds), before.projectNavigation.recentTaskIds);
  assert.equal(restored.index.recentCollapsed, true); assert.equal(restored.index.task().draft, state.tasks[1].draft);
  assert.deepEqual(h.calls.closes, []); assert.deepEqual(restored.calls.closes, []);
});

test('background snapshots, current-view refresh and transport reconnect do not reorder recent sessions', () => {
  const h = harness(), state = h.open(startedRecentFixture());
  h.index.selectTask(state.tasks[1]); h.index.selectTask(state.tasks[0]); h.index.onSelectedTaskChanged();
  const ids = plain(h.index.recentTaskIds);
  const view = agentViewFixture(state.tasks[1].id);
  h.index.onAgentView(view); view.snapshot.messages[1].text += ' continued'; h.index.onAgentView(view);
  h.index.onSelectedTaskChanged(); h.index.onSelectedTaskChanged(true);
  assert.deepEqual(plain(h.index.recentTaskIds), ids);
});

test('first global send publishes a recent shortcut once and old records seed only the reopened session', async () => {
  const h = harness(), state = startedRecentFixture(); h.behavior.load = async () => state; await h.index.restore();
  assert.deepEqual(plain(h.index.recentTaskIds), [state.selectedTaskId]);
  assert.equal(h.index.navigationRevealId, 'recent-task-' + state.selectedTaskId);
  h.index.openGlobalTask(); await settleCommands(); const global = h.index.task(); h.index.setDraft('Global question');
  assert.equal(h.index.navigationRows().filter(row => row.task?.id === global.id).length, 1);
  assert.ok(!h.index.recentTaskIds.includes(global.id), 'visible draft has no recorded visit until first send');
  const view = agentViewFixture(global.id); h.index.onAgentView(view); h.index.onAgentView(view);
  assert.equal(h.index.recentTaskIds[0], global.id); assert.equal(h.index.recentTaskIds.filter(id => id === global.id).length, 1);
  assert.equal(h.index.tasks.filter(task => task.id === global.id).length, 1);
  assert.equal(h.index.navigationRows().find(row => row.id === 'recent-task-' + global.id).task.scope, 'global');
});

test('cancelled guarded navigation does not record a visit or switch the session', () => {
  const h = harness(), state = h.open(startedRecentFixture()); h.index.selectTask(state.tasks[0]);
  h.index.openSettings(); h.index.settingsPages = ['accounts'];
  h.index.settingsEditors.accountsEditorState = { dirty: true, busy: false };
  const before = plain(h.index.recentTaskIds); h.index.selectTask(state.tasks[1], 'recent');
  assert.equal(h.index.selectedTaskId, state.tasks[0].id); assert.deepEqual(plain(h.index.recentTaskIds), before);
  h.index.cancelPendingNavigation(); assert.deepEqual(plain(h.index.recentTaskIds), before);
});

test('stale recent shortcuts cannot select a removed or newly archived conversation', () => {
  for (const change of ['remove', 'archive', 'archive-project']) {
    const h = harness(), state = h.open(startedRecentFixture()); const target = state.tasks[1];
    h.index.selectTask(state.tasks[0]);
    if (change === 'remove') h.index.tasks = h.index.tasks.filter(task => task.id !== target.id);
    else if (change === 'archive') h.index.tasks = h.index.tasks.map(task => task.id === target.id ? { ...task, archived: true } : task);
    else h.index.tasks = h.index.tasks.map(task => task.projectId === target.projectId ? { ...task, archived: true } : task);
    h.index.selectTask(target, 'recent'); assert.equal(h.index.selectedTaskId, state.tasks[0].id);
    assert.deepEqual(plain(h.index.recentTaskIds), [state.tasks[0].id]);
  }
});

test('recent section toggling only changes disclosure and tolerates a detached list during fold transitions', () => {
  const h = harness(), state = h.open(startedRecentFixture()); h.index.selectTask(state.tasks[0]);
  const before = plain(h.index.snapshot());
  h.index.projectNavigationScroller.closeAllSwipeActions = () => { throw Error('detached'); };
  assert.doesNotThrow(() => h.index.toggleSidebarSection('recent')); assert.equal(h.index.recentCollapsed, true);
  assert.deepEqual(plain(h.index.snapshot()), { ...before, projectNavigation: { ...before.projectNavigation, recentCollapsed: true } });
  h.index.toggleSidebarSection('recent'); assert.deepEqual(plain(h.index.snapshot()), before);
});
