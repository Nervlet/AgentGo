import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { model, source, plain, settleCommands, fixture, harness, agentViewFixture, uploadFixture, startedRecentFixture, sendSortFixture, orderedSidebarTasks } from '../helpers/workbench-harness.mjs';

test('reporting an Agent error stays in chat at either width and retains the session, draft and SSH workspace', async () => {
  for (const width of [390, 1200]) {
    const h = harness(), state = h.open();
    h.index.viewportWidth = width; h.index.tasks[0].draft = 'unsent conversation';
    const before = plain(h.index.snapshot());
    const previous = plain(h.index.settingsPages);
    const id = state.tasks[0].id + ':message:entry';
    await h.index.reportAgentError({ id, message: 'HTTP 429 private response' });
    assert.deepEqual(plain(h.index.settingsPages), previous);
    assert.deepEqual(h.calls.feedback, [['reportError', state.tasks[0].id, '远程 Agent', 'HTTP 429 private response', false, '', '', id]]);
    assert.ok(h.calls.toasts.includes('诊断信息已提交')); assert.equal(h.index.feedbackSendingId, '');
    assert.ok(h.index.feedbackSentIds.includes(id));
    assert.equal(h.index.selectedTaskId, before.selectedTaskId);
    assert.equal(h.index.tasks[0].draft, 'unsent conversation');
    assert.deepEqual(plain(h.index.workspaces), before.workspaces);
    assert.equal(h.calls.connects.length, 0); assert.equal(h.calls.disconnects.length, 0); assert.equal(h.calls.localSends.length, 0);
  }
});

test('failed reporting retains the page and allows retry', async () => {
  const h = harness(); h.open(); h.behavior.feedbackFailure = true;
  const target = { id: h.index.selectedTaskId + ':message:entry', message: 'timeout' };
  const previous = plain(h.index.settingsPages);
  await h.index.reportAgentError(target);
  assert.deepEqual(plain(h.index.settingsPages), previous); assert.ok(h.calls.toasts.includes('反馈未能发送'));
  assert.equal(h.index.feedbackSendingId, ''); assert.equal(h.index.feedbackSentIds.length, 0);
  h.behavior.feedbackFailure = false; await h.index.reportAgentError(target);
  assert.ok(h.calls.toasts.includes('诊断信息已提交'));
});

test('feedback completing after a session switch retains the original receipt without toasting the new conversation', async () => {
  const h = harness(), state = h.open(); let finish;
  h.behavior.feedbackWait = new Promise(resolve => { finish = resolve; });
  const firstId = state.tasks[0].id + ':message:entry';
  const pending = h.index.reportAgentError({ id: firstId, message: 'timeout' });
  h.index.selectedTaskId = state.tasks[1].id;
  finish(); await pending;
  assert.deepEqual(plain(h.index.feedbackSentIds), [firstId]); assert.equal(h.calls.toasts.length, 0);
  await h.index.reportAgentError({ id: firstId, message: 'timeout' }); assert.equal(h.calls.feedback.length, 1);
  await h.index.reportAgentError({ id: state.tasks[1].id + ':message:entry', message: 'timeout' });
  assert.equal(h.calls.feedback.length, 2);
});

test('pending feedback blocks duplicate clicks and does not navigate or interrupt an active voice controller', async () => {
  const h = harness(); h.open(); let finish, cancelled = false;
  const target = { id: h.index.selectedTaskId + ':message:entry', message: 'timeout' };
  h.behavior.feedbackWait = new Promise(resolve => { finish = resolve; });
  h.index.voiceController = { cancel() { cancelled = true; } };
  const first = h.index.reportAgentError(target);
  assert.equal(h.index.feedbackSendingId, target.id);
  await h.index.reportAgentError(target); assert.equal(h.calls.feedback.length, 1);
  assert.equal(cancelled, false); finish(); await first; assert.equal(h.index.feedbackSendingId, '');
  await h.index.reportAgentError(target); assert.equal(h.calls.feedback.length, 1);
});

test('real Index session switching restores workspace visibility without connecting or changing the active tool', () => {
  const h = harness(); const state = h.open(); const before = plain(state.workspaces);
  h.index.selectTask(state.tasks[1]);
  assert.equal(h.index.selectedTaskId, state.tasks[1].id); assert.equal(h.index.toolsOpen, true);
  h.index.selectTask(state.tasks[0]);
  assert.equal(h.index.toolsOpen, false);
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []);
  assert.equal(h.index.workspace().activeTabId, before[0].activeTabId);
});

test('real Index closes a tool in its owning workspace even after another session became current', async () => {
  const h = harness(); const state = fixture();
  state.workspaces[0] = model.addTool(state.workspaces[0], 'terminal'); h.open(state);
  const terminalId = state.workspaces[0].tabs.find(tab => tab.kind === 'terminal').id;
  const secondBefore = plain(state.workspaces[1]);
  h.index.selectTask(state.tasks[1]); await h.index.closeTool(terminalId);
  assert.equal(h.index.selectedTaskId, state.tasks[1].id);
  assert.equal(h.index.workspaces[0].tabs.some(tab => tab.id === terminalId), false);
  assert.deepEqual(plain(h.index.workspaces[1]), secondBefore);
  assert.deepEqual(h.calls.closes, [terminalId]); assert.deepEqual(h.calls.removedViews, [terminalId]);
  assert.deepEqual(h.calls.connects, []);
});

test('real Index never saves the initial empty snapshot while loading or after a failed load', async () => {
  const h = harness(); let rejectLoad;
  h.behavior.load = () => new Promise((_resolve, reject) => { rejectLoad = reject; });
  const pending = h.index.restore();
  h.index.workbenchForeground = false; h.index.onForegroundChanged();
  h.index.saveSoon(); h.flushTimers();
  assert.deepEqual(h.calls.saves, []);
  rejectLoad(Error('unreadable history')); await pending;
  assert.equal(h.index.ready, false); assert.equal(h.index.loadError, 'unreadable history');
  assert.equal(h.index.loadErrorKind, 'other');
  assert.match(zh('app_workbench_records_safe'), /没有被覆盖/);
  h.index.persist(); h.index.saveSoon(); h.flushTimers();
  assert.deepEqual(h.calls.saves, []);
  const stored = fixture(); h.behavior.load = async () => stored;
  await h.index.restore();
  assert.equal(h.index.ready, true); assert.equal(h.index.loadError, '');
  assert.deepEqual(plain(h.index.tasks), plain(stored.tasks));
  h.index.persist(); await Promise.resolve();
  assert.equal(h.calls.saves.length, 1);
  assert.deepEqual(h.calls.saves[0].tasks, plain(stored.tasks));
});

test('late editor events update only their originating task and ignore removed tasks and unchanged text', () => {
  const h = harness(); h.open();
  const first = h.index.task().id;
  h.index.tasks = h.index.tasks.concat([{ ...h.index.task(), id: 'other-draft', draft: 'keep this' }]);
  h.index.selectedTaskId = 'other-draft';
  h.index.setDraft('late edit', first);
  assert.equal(h.index.task().draft, 'keep this');
  assert.equal(h.index.tasks.find(task => task.id === first).draft, 'late edit');
  const unchanged = h.index.tasks;
  h.index.setDraft('late edit', first); h.index.setDraft('ignored', 'deleted-task');
  assert.equal(h.index.tasks, unchanged);
});

test('late acknowledgement of an older Agent message preserves the new draft the user is typing', async () => {
  const h = harness(true); const state = h.open(); let completeSend;
  h.behavior.agentSend = () => new Promise(resolve => { completeSend = resolve; });
  h.index.setDraft('first request'); const pending = h.index.send();
  h.index.setDraft('new draft while reconnecting'); await settleCommands(); completeSend(); await pending;
  assert.equal(h.index.task().draft, 'new draft while reconnecting', 'send completion alone never clears the composer');
  const view = { taskId: state.selectedTaskId, connected: true, busy: false, status: '正在执行', error: '',
    accountId: 'account-1', tools: [], sshState: { phase: 'ready' }, acceptedPrompt: 'first request',
    snapshot: { sessionId: state.selectedTaskId, status: 'running', activeRunId: 'run-1', latestSeq: 1,
      messages: [{ id: 'user-run-1', role: 'user', text: 'first request', runId: 'run-1', createdAt: '2026-09-11T00:00:00Z' }] } };
  h.index.onAgentView(view);
  assert.equal(h.index.task().draft, 'new draft while reconnecting');
  assert.equal(h.index.task().messages[0].text, 'first request');
  h.index.setDraft('first request'); h.index.onAgentView(view);
  assert.equal(h.index.task().draft, '', 'only an acknowledgement matching the current draft clears it');
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentConnects, []);
});

test('editing host identity detaches only that host Agent sessions while a display-name edit preserves connections', async () => {
  for (const field of ['name', 'address', 'port', 'username']) {
    const h = harness(); const state = fixture();
    const otherHost = { ...state.hosts[0], id: 'other-host', hostname: 'other.local' };
    const otherProject = model.bindProjectLocation(model.newProject('Other', false), otherHost, '~/other');
    state.hosts.push(otherHost); state.projects.push(otherProject);
    state.tasks.push(model.newProjectTask(otherProject, otherProject.locations[0], otherHost, 'Other task'));
    h.open(state); const workspaces = plain(h.index.workspaces);
    h.index.openHost(state.hosts[0]);
    h.index.hostEditor[field] = field === 'port' ? '2222' : field === 'address' ? 'changed.local' : 'changed';
    await h.index.saveHost();
    const expected = field === 'name' ? [] : state.tasks.filter(task => task.hostId === state.hosts[0].id).map(task => task.id);
    assert.deepEqual(h.calls.agentDisconnects, plain(expected));
    assert.equal(h.calls.agentDisconnects.includes(state.tasks[2].id), false);
    assert.deepEqual(plain(h.index.workspaces), workspaces);
    assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.connects, []);
  }
});

test('host rebinding and deletion refuse to strand unsaved remote file drafts or interrupt pending saves', async () => {
  const h = harness(), state = h.open(), before = plain(h.index.hosts);
  h.behavior.fileEdits = true; h.index.openHost(state.hosts[0]); h.index.hostEditor.address = 'another-machine.local';
  await h.index.saveHost(); assert.deepEqual(plain(h.index.hosts), before); assert.match(h.index.hostEditor.error, /未保存文件/);
  h.index.hostEditor.deleteConfirm = true; await h.index.deleteSavedHost();
  assert.deepEqual(plain(h.index.hosts), before); assert.deepEqual(h.calls.agentDisconnects, []); assert.deepEqual(h.calls.workspaceDetaches, []);
  h.index.openHost(state.hosts[0]); h.index.hostEditor.address = state.hosts[0].hostname; h.index.hostEditor.name = 'Display name only'; await h.index.saveHost();
  assert.equal(h.index.hosts[0].name, 'Display name only'); assert.deepEqual(h.calls.workspaceDetaches, []);
});

test('removing a saved host releases local history and terminals only after the replacement is persisted', async () => {
  const h = harness(); const state = h.open(); h.index.openHost(state.hosts[0]); h.index.hostEditor.deleteConfirm = true;
  h.behavior.save = async () => { throw Error('disk full'); };
  await h.index.deleteSavedHost();
  assert.deepEqual(h.calls.agentDisconnects, []); assert.deepEqual(h.calls.disconnects, []);
  assert.deepEqual(h.calls.agentForgotten, []); assert.deepEqual(h.calls.closes, []);
  assert.equal(h.index.hosts[0].removed, undefined);
  h.behavior.save = async () => {};
  await h.index.deleteSavedHost();
  assert.deepEqual(h.calls.agentForgotten, plain(state.tasks.map(task => task.id)));
  assert.equal(h.index.hosts.length, 0);
  assert.equal(h.index.tasks.length, 0); assert.equal(h.index.projects.length, 0); assert.equal(h.index.workspaces.length, 0);
  assert.deepEqual(h.calls.closes, state.workspaces.flatMap(workspace => workspace.tabs.filter(tab => tab.kind === 'terminal').map(tab => tab.id)));
  assert.deepEqual(h.calls.removedViews, h.calls.closes);
  assert.deepEqual(h.calls.agentConnects, []);
});

test('removed connection cleanup preserves another machine, the global draft and shared attachments', async () => {
  const h = harness(); const state = fixture(); const originalHost = state.hosts[0];
  const otherHost = { ...originalHost, id: 'other', hostname: 'other.local', credentialId: 'shared-key' };
  const otherProject = model.bindProjectLocation(model.newProject('Other'), otherHost, '/other');
  const otherTask = model.newProjectTask(otherProject, otherProject.locations[0], otherHost, 'Other');
  otherTask.draft = 'keep remote draft';
  const global = model.newGlobalTask(); global.draft = 'keep phone draft';
  const file = id => ({id,name:id+'.txt',size:1,mimeType:'text/plain'});
  state.tasks[0].attachments = [file('unique'),file('shared')];
  otherTask.attachments = [file('shared')];
  state.tasks[1].forkDraft = { originalAttachments: [file('fork-original')] };
  state.hosts = [{ ...originalHost, removed: true },otherHost];
  state.projects.push(otherProject); state.tasks.push(otherTask,global);
  state.workspaces.push(model.newWorkspace(otherHost.id, '/other'));
  const expected = plain({tasks:[otherTask,global],projects:[otherProject],workspaces:[state.workspaces[2]],hosts:[otherHost]});
  h.open(state); const attachments=[]; h.index.attachmentFiles = () => ({remove:async id=>attachments.push(id)});
  await h.index.cleanRemovedHost(originalHost.id);
  for(const key of ['tasks','projects','workspaces','hosts'])assert.deepEqual(plain(h.index[key]),expected[key]);
  assert.deepEqual(attachments,['unique','fork-original']);
  assert.deepEqual(h.calls.agentForgotten, state.tasks.slice(0,2).map(task=>task.id));
  assert.equal(h.index.selectedTaskId, otherTask.id); assert.equal(h.index.archiveError, '');
  assert.deepEqual(h.calls.agentForgetChecks, [], 'local cleanup does not query remote runs');
  const saved = h.calls.saves.length; await h.index.cleanRemovedHost(otherHost.id); assert.equal(h.calls.saves.length,saved);
});

test('deleting history is refused before persistence when a remote run cannot be forgotten', async () => {
  for (const kind of ['task', 'project']) {
    const h = harness(); const state = fixture();
    state.tasks[0].archived = true;
    h.open(state); const before = plain(h.index.snapshot());
    h.behavior.forgetBlocked.add(state.tasks[0].id);
    h.index.openManagement(kind, kind === 'task' ? state.tasks[0].id : state.projects[0].id);
    h.index.historyDeleteConfirm = true;
    await h.index.manageHistory('delete');
    assert.match(h.index.managementError, /仍在运行/);
    assert.deepEqual(h.calls.saves, []); assert.deepEqual(h.calls.agentForgotten, []);
    assert.deepEqual(plain(h.index.snapshot()), before);
    assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.agentDisconnects, []);
  }
});

test('management deletion saves intent before remote deletion and clears local history after acknowledgement', async () => {
  const h = harness(); const state = fixture(); state.tasks[0].archived = true; h.open(state);
  h.index.openManagement('task', state.tasks[0].id); h.index.historyDeleteConfirm = true;
  h.behavior.save = async () => { throw Error('disk full'); };
  await h.index.manageHistory('delete'); assert.deepEqual(h.calls.agentForgotten, []);
  assert.equal(h.index.tasks.some(task => task.id === state.tasks[0].id), true);
  h.behavior.save = async () => {}; h.calls.order.length = 0;
  await h.index.manageHistory('delete');
  assert.deepEqual(h.calls.order, ['save', 'remote', 'save', 'local', 'save']);
  assert.deepEqual(h.calls.agentForgotten, [state.tasks[0].id]);
  assert.equal(h.index.tasks.some(task => task.id === state.tasks[0].id), false);
});

test('project new-session directly inherits its address, reuses tools and opens chat', async () => {
  for (const width of [400, 1200]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = width;
    h.index.tasks[1].messages = [{ id: 'previous-question', role: 'user', text: 'Previous question', time: '09:00' }];
    h.index.openTaskDrawer(); h.index.wideToolsMaximized = true;
    h.index.openNewTask(state.projects[1].id);
    await settleCommands();
    const task = h.index.task();
    assert.equal(h.index.creationDialogOpen(), false); assert.equal(task.projectId, state.projects[1].id);
    assert.equal(task.locationId, state.projects[1].locations[0].id); assert.equal(task.hostId, state.hosts[0].id);
    assert.equal(task.directory, '~/second'); assert.deepEqual(plain(h.index.tasks.slice(1)), plain(state.tasks));
    assert.equal(h.index.wideToolsMaximized, false); if (width === 400) assert.equal(h.index.toolsOpen, false);
    else assert.equal(h.index.toolsOpen, true);
    assert.deepEqual(plain(h.index.workspaces[1].tabs), plain(state.workspaces[1].tabs));
    assert.equal(h.index.workspaces.length, state.workspaces.length); assert.equal(h.index.projects.length, state.projects.length);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.writes, []);
  }
});

test('new session rejects unavailable project bindings rather than silently using another project', async () => {
  for (const invalid of ['missing', 'retired', 'missing-host']) {
    const h = harness(); const state = h.open(); const project = h.index.projects[0];
    if (invalid === 'retired') project.locations[0].retired = true;
    if (invalid === 'missing-host') h.index.hosts = [];
    h.index.openNewTask(invalid === 'missing' ? 'not-a-project' : project.id);
    await settleCommands();
    assert.equal(h.index.tasks.length, state.tasks.length); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    assert.match(h.calls.toasts.at(-1), /项目连接不可用/); assert.deepEqual(h.calls.connects, []);
  }
});

test('global new session uses the active project or the only available project', async () => {
  const h = harness(); const state = h.open();
  h.index.tasks[0].messages = [{ id: 'previous-question', role: 'user', text: 'Previous question', time: '09:00' }];
  h.index.openNewTask();
  await settleCommands();
  assert.equal(h.index.task().projectId, state.projects[0].id); assert.equal(h.index.tasks.length, state.tasks.length + 1);
  h.index.projects = [state.projects[1]]; h.index.selectedTaskId = ''; h.index.openNewTask();
  await settleCommands();
  assert.equal(h.index.task().projectId, state.projects[1].id); assert.equal(h.index.creationDialogOpen(), false);
});

test('the new-session shortcut opens one draft in the current environment and keeps global sessions global', async () => {
  const h = harness(); const state = h.open();
  h.index.tasks[0].messages = [{ id: 'first', role: 'user', text: 'Previous request', time: '10:00' }];
  h.index.openNewConversation();
  await settleCommands();
  const projectDraft = h.index.task();
  assert.equal(projectDraft.projectId, state.projects[0].id);
  assert.equal(h.index.creationDialogOpen(), false);
  assert.equal(h.index.navigationRows().filter(row => row.task?.id === projectDraft.id).length, 1);
  assert.ok(!h.index.recentTaskIds.includes(projectDraft.id));
  h.index.openGlobalTask(); await settleCommands(); h.index.setDraft('手机上的草稿');
  const globalId = h.index.selectedTaskId; const taskCount = h.index.tasks.length;
  h.index.openNewConversation();
  await settleCommands();
  assert.equal(h.index.selectedTaskId, globalId); assert.equal(h.index.task().scope, 'global');
  assert.equal(h.index.task().draft, '手机上的草稿'); assert.equal(h.index.tasks.length, taskCount);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentSends, []);
  const empty = harness(); empty.open(model.emptyWorkbench()); empty.index.openNewConversation();
  await settleCommands();
  assert.equal(empty.index.task().scope, 'global'); assert.equal(empty.index.creationDialogOpen(), false);
});

test('choosing a draft environment across fold changes preserves each project and global draft without publishing or sending them', async () => {
  const h = harness(); const state = h.open();
  h.index.setDraft('第一个项目草稿');
  h.index.tasks[1].draft = '第二个项目草稿';
  const firstId = h.index.selectedTaskId; const terminalIds = h.index.workspaces.map(workspace => workspace.tabs[0].id);
  assert.equal(h.index.canChooseSessionContext(), true);
  for (const width of [390, 940, 680]) h.index.updateViewportWidth(width);
  assert.equal(h.index.selectedTaskId, firstId); assert.equal(h.index.task().draft, '第一个项目草稿');
  assert.equal(h.index.newTaskPageOpen, false);
  h.index.chooseSessionProject(firstId, state.projects[1].id);
  await settleCommands();
  assert.equal(h.index.task().draft, '第二个项目草稿'); assert.equal(h.index.tasks.length, state.tasks.length);
  h.index.chooseGlobalContext(h.index.selectedTaskId); await settleCommands(); h.index.setDraft('全局草稿');
  const globalId = h.index.selectedTaskId;
  h.index.chooseSessionProject(globalId, state.projects[0].id);
  await settleCommands();
  assert.equal(h.index.selectedTaskId, firstId); assert.equal(h.index.task().draft, '第一个项目草稿');
  assert.equal(h.index.tasks.find(task => task.id === globalId).draft, '全局草稿');
  assert.ok(!h.index.navigationRows().some(row => row.kind === 'task'));
  assert.deepEqual(h.index.workspaces.filter(workspace => workspace.hostId).map(workspace => workspace.tabs[0].id), terminalIds);
  assert.equal(h.index.workspaces.filter(workspace => !workspace.hostId).length, 1);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.agentSends, []);
});

test('environment selection is unavailable for established conversations, active work and attachment operations', async () => {
  for (const busy of ['agent', 'attachments', 'picker', 'fork', 'history']) {
    const h = harness(); h.open();
    if (busy === 'agent') h.index.agentView.busy = true;
    if (busy === 'attachments') h.index.uploads.busy = true;
    if (busy === 'picker') h.index.uploads.picking = true;
    if (busy === 'fork') h.index.forkBusy = true;
    if (busy === 'history') h.index.tasks[0].messages = [{ id: 'user', role: 'user', text: 'sent', time: '10:00' }];
    const before = plain(h.index.snapshot());
    h.index.chooseSessionProject(h.index.selectedTaskId, h.index.projects[1].id);
    h.index.chooseGlobalContext(h.index.selectedTaskId);
    await settleCommands();
    assert.equal(h.index.canChooseSessionContext(), false); assert.equal(h.index.creationDialogOpen(), false);
    assert.deepEqual(plain(h.index.snapshot()), before);
  }
  const h = harness(); h.open(); h.index.hosts[0].removed = true;
  const before = plain(h.index.snapshot()); h.index.openNewConversation();
  await settleCommands();
  assert.deepEqual(plain(h.index.snapshot()), before); assert.match(h.calls.toasts.at(-1), /项目连接不可用/);
});

test('branch selection checks current context and running sessions, and blocks sends until the checkout settles', async () => {
  const h = harness(), state = h.open(); const calls = []; let finish;
  h.behavior.workspaceHandle = { connection: { state: { phase: 'ready' } }, controller: {
    branches: async () => ({ currentRef: 'refs/heads/main', head: 'abc', branches: [] }),
    switchBranch: (...args) => { calls.push(args); return new Promise(resolve => { finish = resolve; }); }
  } };
  const taskId = h.index.selectedTaskId;
  const choices = await h.index.loadContextBranches(taskId); assert.equal(choices.head, 'abc');
  assert.equal(h.calls.workspaceOpen[1].id, state.hosts[0].id); assert.equal(h.calls.workspaceOpen[3], '~/first');
  await assert.rejects(h.index.switchContextBranch('stale', 'refs/heads/feature', choices.currentRef, choices.head), /暂时不能/);
  h.index.tasks[1].status = 'running'; h.index.tasks[1].directory = h.index.tasks[0].directory;
  await assert.rejects(h.index.switchContextBranch(taskId, 'refs/heads/feature', choices.currentRef, choices.head), /正在执行/);
  assert.equal(calls.length, 0); h.index.tasks[1].status = 'idle';
  const pending = h.index.switchContextBranch(taskId, 'refs/heads/feature', choices.currentRef, choices.head);
  assert.equal(h.index.canChooseSessionContext(), false); await h.index.send(); assert.equal(h.calls.agentSends.length, 0);
  assert.deepEqual(Array.from(h.index.contextSwitchWorkspaceIds), [model.workspaceKey(state.hosts[0].id, state.tasks[0].directory)]);
  await settleCommands(); assert.equal(calls.length, 1);
  finish(); await pending; assert.equal(h.index.contextSwitchWorkspaceIds.length, 0); assert.equal(h.index.canChooseSessionContext(), true);
  h.behavior.workspaceHandle.controller.switchBranch = async () => { throw Error('dirty worktree'); };
  await assert.rejects(h.index.switchContextBranch(taskId, 'refs/heads/feature', choices.currentRef, choices.head), /dirty/);
  assert.equal(h.index.contextSwitchWorkspaceIds.length, 0); assert.equal(h.index.task().projectId, state.projects[0].id);
});

test('restore creates a missing selected workspace once and persists stable terminal identities', async () => {
  const h = harness(); const state = fixture(); state.workspaces = [];
  h.behavior.load = async () => state;
  await h.index.restore();
  assert.equal(h.index.ready, true); assert.equal(h.index.workspaces.length, 1);
  const workspace = h.index.workspace(); const terminalId = workspace.tabs[0].id;
  for (let i = 0; i < 8; i++) assert.equal(h.index.workspace(), workspace);
  h.index.viewportWidth = 390; h.index.onSelectedTaskChanged(true);
  h.index.viewportWidth = 940; h.index.onSelectedTaskChanged(true);
  assert.equal(h.index.workspace().tabs[0].id, terminalId);
  assert.equal(h.index.workspaces.length, 1);
  h.flushTimers(); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.calls.saves[0].workspaces[0].tabs[0].id, terminalId);
  h.index.selectTask(state.tasks[1]);
  const other = h.index.workspace(); assert.notEqual(other.id, workspace.id);
  h.index.selectTask(state.tasks[0]); assert.equal(h.index.workspace(), workspace);
  assert.equal(h.index.workspaces.length, 2);
});

test('a repeated restore pauses an already-ready workbench and cancels its queued save before loading', async () => {
  const h = harness(); const old = h.open();
  h.index.setDraft('Queued old draft');
  let resolve; h.behavior.load = () => new Promise(done => { resolve = done; });
  const restoring = h.index.restore();
  assert.equal(h.index.ready, false); assert.equal(h.index.saveTimer, -1);
  h.index.persist(); h.flushTimers(); assert.equal(h.calls.saves.length, 0);
  const fresh = plain(old); fresh.tasks[0].draft = 'Loaded draft';
  resolve(fresh); await restoring;
  assert.equal(h.index.ready, true); assert.equal(h.index.task().draft, 'Loaded draft');
  assert.equal(h.calls.saves.length, 0);
  h.index.persist(); assert.equal(h.calls.saves.at(-1).tasks[0].draft, 'Loaded draft');
});

test('restore errors preserve their cause and a late older load cannot replace the newest workspace', async () => {
  const h = harness(); h.open();
  h.behavior.load = async () => { throw Error('不支持的工作区版本 3'); };
  await h.index.restore();
  assert.equal(h.index.ready, false); assert.match(h.index.loadError, /不支持的工作区版本 3/);
  h.index.persist(); assert.equal(h.calls.saves.length, 0);
  let resolveOld; h.behavior.load = () => new Promise(done => { resolveOld = done; });
  const oldRestore = h.index.restore();
  const newest = fixture(); newest.tasks[0].draft = 'Newest';
  h.behavior.load = async () => newest; await h.index.restore();
  const late = fixture(); late.tasks[0].draft = 'Late obsolete';
  resolveOld(late); await oldRestore;
  assert.equal(h.index.task().draft, 'Newest'); assert.equal(h.index.ready, true);
  assert.equal(h.index.loadError, '');
});

test('inline voice previews update and save the originating draft while sending stays blocked', async () => {
  const h = harness(); const state = h.open();
  h.index.setDraft('原有内容'); h.index.startVoice(); assert.equal(h.index.activeOverlay, '');
  const capture = h.voice.calls.starts[0]; capture.onPreview('实时'); capture.onPreview('实时文字');
  assert.equal(h.index.task().draft, '原有内容\n实时文字');
  h.index.persist(); assert.equal(h.calls.saves.at(-1).tasks[0].draft, '原有内容\n实时文字');
  await h.index.send(); await h.index.enqueueAgent('steer');
  assert.deepEqual(h.calls.agentSends, []); assert.deepEqual(h.calls.localSends, []);
  h.index.selectedTaskId = state.tasks[1].id; h.index.onSelectedTaskChanged();
  capture.onText('late text'); capture.onPreview('late partial');
  assert.equal(h.index.tasks[0].draft, '原有内容\n实时文字'); assert.equal(h.index.task().draft, '');
  assert.equal(h.index.voiceInput.busy, false);
});

test('folding preserves live inline voice, while backgrounding keeps the transcript and stops capture', () => {
  const h = harness(); h.open(); h.index.startVoice();
  const capture = h.voice.calls.starts[0]; capture.onStatus('listening'); capture.onPreview('折叠中保留');
  for (const width of [390, 940, 390]) {
    h.index.updateViewportWidth(width);
    for (const timer of h.voice.timers.values()) timer();
    assert.equal(h.index.task().draft, '折叠中保留'); assert.equal(h.index.voiceInput.busy, true);
  }
  assert.equal(h.voice.calls.starts.length, 1); assert.equal(h.index.voiceInput.seconds, 3);
  h.index.workbenchForeground = false; h.index.onForegroundChanged();
  capture.onPreview('后台不应更新'); capture.onText('后台最终文字');
  assert.equal(h.index.voiceInput.busy, false); assert.equal(h.index.task().draft, '折叠中保留');
  assert.equal(h.voice.timers.size, 0);
});

test('cancelling inline voice restores the draft; settings navigation preserves words already shown', () => {
  const h = harness(); h.open(); h.index.setDraft('输入框原稿'); h.index.startVoice();
  h.voice.calls.starts.at(-1).onPreview('不要保留'); h.index.voiceController.cancel(true);
  assert.equal(h.index.task().draft, '输入框原稿');
  h.index.startVoice(); h.voice.calls.starts.at(-1).onPreview('已经说完'); h.index.openSettings();
  assert.equal(h.index.voiceInput.busy, false); assert.equal(h.index.task().draft, '输入框原稿\n已经说完');
});

test('repeated new-session clicks and fold changes reuse the unsent draft without duplicating its inbox row or adding a recent visit', async () => {
  const h = harness(); const state = h.open(); const taskId = state.selectedTaskId;
  h.index.setDraft('草稿不会因为折叠丢失');
  const workspace = h.index.workspace(); const taskCount = h.index.tasks.length;
  for (const width of [390, 940, 680, 390, 1200]) {
    h.index.updateViewportWidth(width); h.index.openNewTask();
    await settleCommands();
    assert.equal(h.index.selectedTaskId, taskId); assert.equal(h.index.tasks.length, taskCount);
    assert.equal(h.index.task().draft, '草稿不会因为折叠丢失');
    assert.equal(h.index.navigationRows().filter(row => row.task?.id === taskId).length, 1);
    assert.ok(!h.index.recentTaskIds.includes(taskId));
    assert.equal(h.index.navigationRevealId, 'recent-task-' + taskId);
    assert.deepEqual(plain(h.index.workspace().tabs), plain(workspace.tabs));
  }
  h.index.selectTask(state.tasks[1]); h.index.openNewTask(state.projects[0].id);
  await settleCommands();
  assert.equal(h.index.selectedTaskId, taskId); assert.equal(h.index.task().draft, '草稿不会因为折叠丢失');
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.agentSends, []);
});

test('restoring a selected draft reveals the project and retains the input without publishing a conversation', async () => {
  const state = fixture(); state.tasks[0].draft = '重启后仍然保留';
  const h = harness(); h.behavior.load = async () => plain(state); await h.index.restore();
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.equal(h.index.task().draft, state.tasks[0].draft);
  assert.equal(h.index.navigationRevealId, 'project-' + state.tasks[0].projectId);
  assert.equal(h.index.navigationRows().filter(row => row.task?.id === state.selectedTaskId).length, 1);
  assert.ok(!h.index.recentTaskIds.includes(state.selectedTaskId));
  h.index.openNewTask(); await settleCommands(); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.equal(h.index.tasks.length, state.tasks.length);
});

test('a rejected first send preserves the draft and the accepted turn reuses its one row', async () => {
  const h = harness(); h.open(); h.index.setDraft('第一条问题');
  const original = h.index.task(); const count = h.index.tasks.length;
  h.behavior.agentSend = async () => { throw Error('暂时无法发送'); };
  await h.index.send();
  assert.equal(h.index.task().draft, '第一条问题'); assert.equal(h.index.navigationRows().filter(row => row.task?.id === original.id).length, 1);
  assert.ok(!h.index.recentTaskIds.includes(original.id));
  const view = { ...agentViewFixture(original.id), acceptedPrompt: '第一条问题' };
  view.snapshot.messages[0].text = '第一条问题';
  h.index.onAgentView(view); h.index.onAgentView(view);
  assert.equal(h.index.tasks.length, count); assert.equal(h.index.tasks[0].id, original.id);
  assert.equal(h.index.navigationRows().filter(row => row.task?.id === original.id).length, 1);
  assert.equal(h.index.recentTaskIds.filter(id => id === original.id).length, 1);
  assert.equal(h.index.navigationRows().filter(row => row.kind === 'recent-task' && row.task?.id === original.id).length, 1);
  assert.equal(h.index.navigationRevealId, 'recent-task-' + original.id); assert.equal(h.index.task().draft, '');
  h.index.openNewTask();
  await settleCommands();
  assert.notEqual(h.index.selectedTaskId, original.id); assert.equal(h.index.tasks.length, count + 1);
  assert.equal(h.index.navigationRows().filter(row => row.task?.id === original.id).length, 1);
  assert.equal(h.index.navigationRows().filter(row => row.task?.id === h.index.selectedTaskId).length, 1);
});

test('global session works with zero machines, reuses its hidden draft, and sends through the phone runtime', async () => {
  const h = harness(); h.open(model.emptyWorkbench()); h.index.openGlobalTask(); await settleCommands();
  const id = h.index.selectedTaskId; assert.ok(id.startsWith('global-')); assert.equal(h.index.tasks.length,1);
  h.index.onSelectedTaskChanged(); h.index.setDraft('管理项目',id); h.index.openGlobalTask(); await settleCommands();
  assert.equal(h.index.selectedTaskId,id); assert.equal(h.index.task().draft,zh('chat_manage_project'));
  assert.equal(h.index.hosts.length,0); assert.equal(h.index.projects.length,0); assert.equal(h.index.workspaces.length,1);assert.equal(h.index.workspaces[0].hostId,'');
  assert.equal(h.index.toolsOpen,false); assert.equal(h.index.navigationRows().filter(r=>r.kind==='task').length,0);
  await h.index.send(); assert.equal(h.calls.localSends.length,1); assert.equal(h.calls.agentSends.length,0); assert.equal(h.calls.agentEnsures.length,0);
  h.index.selectAgentModel('account','model'); await Promise.resolve(); assert.equal(h.calls.localSelects.length,1); assert.equal(h.calls.agentSelects.length,0);
});

test('switching between project and global sessions across fold widths retains each draft, tool selection and layout preference', async () => {
  const h=harness();const state=h.open();const project=state.tasks[1];h.index.selectTask(project);h.index.setDraft('项目草稿',project.id);
  const before=plain(h.index.workspace());h.index.openGlobalTask();await settleCommands();const global=h.index.task();h.index.setDraft('全局草稿',global.id);
  for(const width of [380,980,380])h.index.updateViewportWidth(width);
  assert.equal(h.index.task().scope,'global');assert.equal(h.index.toolsOpen,false);assert.equal(h.index.workspaces.filter(w=>w.hostId==='').length,1);
  h.index.selectTask(h.index.tasks.find(t=>t.id===project.id));assert.equal(h.index.toolsOpen,true);assert.equal(h.index.task().draft,'项目草稿');assert.deepEqual(plain(h.index.workspace()),before);
  h.index.selectTask(h.index.tasks.find(t=>t.id===global.id));assert.equal(h.index.task().draft,'全局草稿');assert.equal(h.index.toolsOpen,false);
  h.index.setToolsVisible(true); h.index.onSelectedTaskChanged();
  for (const width of [380,980,380]) h.index.updateViewportWidth(width);
  assert.equal(h.index.toolsOpen,true); assert.equal(h.index.workspace().toolsVisible,true);
  h.index.onSelectedTaskChanged(); assert.equal(h.index.toolsOpen,true);
});

test('Agent rename refreshes the sidebar without overwriting an open rename form', async () => {
  const h = harness(); const state = h.open(); const task = state.tasks[0];
  h.index.openManagement('task', task.id); h.index.managedName = 'My unfinished title';
  h.index.syncApplicationState({ ...state, tasks: state.tasks.map(item => item.id === task.id ? { ...item, title: 'Renamed by Agent' } : item) });
  assert.equal(h.index.managedTask().title, 'Renamed by Agent');
  assert.equal(h.index.managedName, 'My unfinished title');
  const writesBefore = h.calls.saves.length; await h.index.manageHistory('save');
  assert.match(h.index.managementError, /其他位置修改/);
  assert.equal(h.index.managedName, 'My unfinished title');
  assert.equal(h.index.managedTask().title, 'Renamed by Agent');
  assert.equal(h.calls.saves.length, writesBefore);
});

test('permanent archive deletion removes remote history before local data and keeps shared attachments', async () => {
  const h = harness(); const state = h.open(); const task = state.tasks[0]; task.archived = true;
  task.attachments = [{ id: 'only-here' }, { id: 'shared' }];
  task.forkDraft = { originalAttachments: [{ id: 'fork-only' }] };
  state.tasks[1].attachments = [{ id: 'shared' }];
  state.workspaces[0].tabs.push({ id: 'archive-terminal', kind: 'terminal' });
  const order = [];
  h.agentManager.deleteRemoteSession = async value => { assert.equal(value.id, task.id); order.push('remote'); };
  h.agentManager.eraseLocalHistory = id => { assert.equal(id, task.id); order.push('local'); };
  h.index.uploads.service = { remove: async id => { order.push(id); } };
  h.behavior.save = async () => { order.push('commit'); };
  await h.index.deleteArchivedSession(task.id);
  assert.equal(h.index.archiveError, '');
  assert.deepEqual(order, ['commit', 'remote', 'commit', 'local', 'only-here', 'fork-only', 'commit']);
  assert.ok(!h.index.store.snapshot().tasks.some(item => item.id === task.id));
  assert.deepEqual(h.calls.closes, ['archive-terminal']);
  assert.deepEqual(h.calls.removedViews, h.calls.closes);
});

test('failed remote deletion retains the archive, local history and terminal views for retry', async () => {
  const h = harness(); const state = h.open(); const task = state.tasks[0]; task.archived = true;
  h.agentManager.deleteRemoteSession = async () => { throw Error('SSH unavailable'); };
  h.agentManager.eraseLocalHistory = () => { assert.fail('Local history must remain'); };
  h.index.uploads.service = { remove: async () => { assert.fail('Attachments must remain'); } };
  await h.index.deleteArchivedSession(task.id);
  assert.match(h.index.archiveError, /SSH unavailable/);
  assert.equal(h.index.sessionActionBusy, false);
  assert.ok(h.index.store.snapshot().tasks.some(item => item.id === task.id));
  assert.equal(h.calls.saves.length, 1); assert.equal(h.index.store.snapshot().tasks.find(item => item.id === task.id).deletion.stage, 'remote_pending');
  assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.removedViews, []);
});

test('read acknowledgement validates current task, exact reply, real foreground visibility and fork context', () => {
  const h = harness(), state = h.open(startedRecentFixture()); h.index.toolsOpen = false; h.index.updateViewportWidth(1000);
  const id = state.selectedTaskId; h.index.onAgentView(agentViewFixture(id));
  assert.equal(h.index.conversationVisible(), true); assert.equal(h.index.task().unreadReplyId, 'agent-reply');
  h.index.acknowledgeReply(id, 'older-reply'); h.index.acknowledgeReply(state.tasks[1].id, 'agent-reply');
  assert.equal(h.index.task().unreadReplyId, 'agent-reply');
  for (const block of ['background', 'settings', 'dialog', 'trust', 'fork']) {
    const current = h.index.task();
    if (block === 'background') h.index.workbenchForeground = false;
    if (block === 'settings') h.index.settingsPages = ['root'];
    if (block === 'dialog') h.index.newTaskPageOpen = true;
    if (block === 'trust') h.index.agentView = { ...h.index.agentView, sshState: { phase: 'verify', requiresInteraction: true } };
    if (block === 'fork') current.forkDraft = { messageId: 'agent-prompt', draft: '' };
    h.index.acknowledgeReply(id, 'agent-reply'); assert.equal(h.index.task().unreadReplyId, 'agent-reply', block);
    h.index.workbenchForeground = true; h.index.settingsPages = []; h.index.newTaskPageOpen = false;
    h.index.agentView = agentViewFixture(id); current.forkDraft = undefined;
  }
  h.flushTimers(); h.calls.saves.length = 0; h.index.acknowledgeReply(id, 'agent-reply'); h.flushTimers();
  assert.equal(h.index.task().unreadReplyId, undefined); assert.equal(h.calls.saves.length, 1);
  h.index.onAgentView(agentViewFixture(id)); h.index.acknowledgeReply(id, 'agent-reply'); h.flushTimers();
  assert.equal(h.index.task().unreadReplyId, undefined); assert.equal(h.calls.saves.length, 1);
});

test('editing the latest user prompt stays in the same task, restores the previous draft on cancel and keeps failures editable', async () => {
 for (const global of [false, true]) {
  const h = harness(); h.open();
  if (global) { const task = model.newGlobalTask(); h.index.tasks.push(task); h.index.selectedTaskId = task.id; }
  let task = h.index.task(); const id = task.id, count = h.index.tasks.length;
  task.draft = 'keep my separate draft';
  task.messages = [{ id: 'agent-user-one', role: 'user', text: 'first', piEntryId: '10' },
    { id: 'agent-user-last', role: 'user', text: 'original question', piEntryId: '20' },
    { id: 'agent-answer', role: 'assistant', text: 'original answer' }];
  h.index.agentView = { ...agentViewFixture(id), connected: true, capabilities: ['session.edit'] };
  h.index.agentView.snapshot.messages = task.messages.map(message => ({ ...message, id: message.id.replace(/^agent-/, ''), createdAt: '' }));
  if (global) h.localManager.view = () => h.index.agentView; else h.agentManager.view = () => h.index.agentView;
  await h.index.forkAgent('agent-user-one', true); assert.equal(h.index.task().forkDraft, undefined);
  await h.index.forkAgent('agent-user-last', true);
  assert.equal(h.index.task().draft, 'original question'); assert.equal(h.index.task().forkDraft.entryId, '20');
  assert.equal(h.index.tasks.length, count); assert.equal(h.index.selectedTaskId, id);
  h.index.setDraft('edited question'); await h.index.cancelForkPreview();
  assert.equal(h.index.task().draft, 'keep my separate draft'); assert.equal(h.index.task().messages.at(-1).text, 'original answer');
  await h.index.forkAgent('agent-user-last', true); h.index.setDraft('edited question');
  if (!global) { h.behavior.agentSend = async () => { throw Error('offline'); }; await h.index.send();
    assert.equal(h.calls.agentSends.at(-1)[5], '20'); assert.equal(h.index.task().draft, 'edited question'); assert.equal(h.index.task().forkDraft.editing, true); }
  const view = { ...agentViewFixture(id), acceptedEditEntryId: '20', acceptedPrompt: 'edited question' };
  view.snapshot.messages[0].text = 'edited question';
  h.index.onAgentView(view);
  assert.equal(h.index.task().forkDraft, undefined); assert.equal(h.index.task().draft, 'keep my separate draft');
  assert.equal(h.index.tasks.length, count); assert.equal(h.index.selectedTaskId, id);
 }
});

test('continue submits a dedicated continuation without overwriting an unsent draft or creating another task', async () => {
 const h = harness(); h.open(); const task = h.index.task(), count = h.index.tasks.length;
 task.draft = 'unrelated draft'; task.status = 'idle';
 h.index.agentView = { ...agentViewFixture(task.id), busy: false, capabilities: ['runs.recover'] };
 h.agentManager.view = () => h.index.agentView;
 const continued = []; h.agentManager.continueTask = async (request, host) => continued.push([plain(request), host.id]);
 await h.index.continueAgent();
 assert.equal(continued.length, 1); assert.equal(continued[0][0].id, task.id); assert.equal(continued[0][0].draft, 'unrelated draft');
 assert.equal(h.index.task().draft, 'unrelated draft'); assert.equal(h.index.tasks.length, count);
});

for (const global of [false, true]) for (const status of ['failed', 'interrupted']) {
 test(`${global ? 'phone' : 'remote'} ${status} continuation preserves input, images and drafts without resending`, async () => {
  const h = harness(true); h.open();
  if (global) { const task = model.newGlobalTask(); h.index.tasks.push(task); h.index.selectedTaskId = task.id; }
  const task = h.index.task(); task.draft = 'unsent draft'; task.status = 'idle';
  task.attachments = [{ id: 'draft-image', name: 'draft.png', status: 'ready' }];
  task.messages = [{ id: 'original', role: 'user', text: 'original request', time: '', status: 'completed',
    images: [{ path: '/original.png', mimeType: 'image/png' }] }];
  const before = plain(task);
  h.index.agentView = { ...agentViewFixture(task.id), busy: false, capabilities: ['runs.recover'] };
  h.index.agentView.snapshot.status = status; h.index.agentView.snapshot.activeRunId = null;
  const manager = global ? h.localManager : h.agentManager; manager.view = () => h.index.agentView;
  let release; const recovered = [];
  manager.continueTask = async (...args) => { recovered.push(args); await new Promise(resolve => { release = resolve; }); };
  const first = h.index.continueAgent(); await settleCommands(); await h.index.continueAgent();
  assert.equal(recovered.length, 1); release(); await first;
  assert.deepEqual(plain(task.messages), before.messages); assert.deepEqual(plain(task.attachments), before.attachments);
  assert.equal(h.index.task().draft, before.draft);
  assert.equal(h.calls.agentSends.length, 0); assert.equal(h.calls.localSends.length, 0);
  manager.continueTask = async () => { throw Error('No unfinished request'); };
  await assert.rejects(h.index.continueAgent(), /No unfinished request/);
  assert.equal(h.calls.agentSends.length, 0); assert.equal(h.calls.localSends.length, 0);
  assert.equal(h.calls.toasts.length, 0); assert.equal(h.index.forkBusy, false);
 });
}

test('chat queue steering is wired from ConversationPane into the real session service with the same ID', async () => {
  const h = harness(true); h.open();
  const taskId = h.index.selectedTaskId, calls = [];
  h.agentManager.steerQueued = async (...args) => calls.push(args);
  const binding = source.match(/onSteerQueued: \(requestId: string\) => this\.steerQueuedAgent\(requestId\),/);
  assert.ok(binding, 'ConversationPane must receive the handler instead of its default no-op');
  await h.index.steerQueuedAgent('q1');
  assert.deepEqual(calls, [[taskId, 'q1']]);
});

test('chat execution bindings distinguish connection work and unconfirmed status from a real active run', () => {
  const binding=name=>new Function('return ('+source.match(new RegExp(name+': ([^\\n]+),'))[1]+')');
  const running=binding('agentRunning'), pending=binding('agentStatePending');
  const context={agentView:{connected:false,busy:true,pendingOperation:true}};
  assert.equal(running.call(context),false); assert.equal(pending.call(context),true);
  context.agentView={connected:true,busy:true,pendingOperation:true,snapshot:{status:'idle',activeRunId:null}};
  assert.equal(running.call(context),false); assert.equal(pending.call(context),false);
  context.agentView={connected:true,busy:false,synchronizing:true,snapshot:{status:'running',activeRunId:'cached'}};
  assert.equal(pending.call(context),true);
  context.agentView.synchronizing=false;
  assert.equal(running.call(context),true); assert.equal(pending.call(context),false);
});

test('returning to the original session from an unsent fork preserves both drafts and rejects stale navigation', () => {
  const h = harness();
  const base = fixture();
  const [source, branch] = base.tasks;
  source.draft = 'before fork'; branch.draft = 'edited in branch';
  branch.forkOrigin = { sourceTaskId: source.id, messageId: 'pi-2', contextReady: true };
  base.selectedTaskId = branch.id;
  h.open(base);
  assert.equal(h.index.forkSource().id, source.id);
  h.index.returnToSource('stale'); assert.equal(h.index.selectedTaskId, branch.id);
  h.index.returnToSource(branch.id);
  assert.equal(h.index.task().id, source.id); assert.equal(h.index.task().draft, 'before fork');
  h.index.selectTask(branch);
  assert.equal(h.index.task().draft, 'edited in branch');
  h.index.task().lastSentOrder = 1;
  assert.equal(h.index.forkSource(), undefined);
});

test('a workbench failure is presented only once and a successful retry resets the failure type', async () => {
  const h = harness();
  const message = zh('app_could_not_read_workbench_data_existing_records_are_preserved_148');
  h.behavior.load = async () => { throw Object.assign(Error(message), { workbenchFailure: 'read' }); };
  await h.index.restore();
  assert.equal(h.index.loadError, message); assert.equal(h.index.loadErrorKind, 'read');
  h.index.persist(); assert.equal(h.calls.saves.length, 0);
  h.behavior.load = async () => fixture(); await h.index.restore();
  assert.equal(h.index.loadError, ''); assert.equal(h.index.loadErrorKind, 'other');
});
