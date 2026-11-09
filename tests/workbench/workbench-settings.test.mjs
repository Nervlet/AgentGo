import assert from 'node:assert/strict';
import { test } from 'node:test';
import { model, source, plain, fixture, harness, startedRecentFixture } from '../helpers/workbench-harness.mjs';

test('real Index credential selection returns to the original direct terminal and host editor without reconnecting', () => {
  for (const choose of [false, true]) {
    const h = harness(); const state = h.open();
    const originalPages = ['overview', 'connections', 'host'];
    h.index.settingsPages = originalPages.slice(); h.index.hostEditor.name = 'Unsaved host name';
    h.index.connectionOpen = true; h.index.connectionSessionId = 'direct';
    h.terminalStates.set('direct', { phase: 'auth', generation: 7, hostId: state.hosts[0].id });
    h.index.openCredentialsForTerminal('direct', 7);
    assert.deepEqual(plain(h.index.settingsPages), ['credentials']);
    assert.equal(h.index.connectionOpen, false);
    if (choose) h.index.selectCredentialFromManager({ id: 'key', kind: 'privateKey', name: 'Key' });
    else h.index.returnFromSettingsPage();
    assert.deepEqual(plain(h.index.settingsPages), originalPages);
    assert.equal(h.index.connectionOpen, true); assert.equal(h.index.connectionSessionId, 'direct');
    assert.equal(h.index.hostEditor.name, 'Unsaved host name');
    assert.equal(h.index.credentialReturnSession, '');
    assert.deepEqual(h.calls.selects, choose ? [['direct', 'key', 'privateKey']] : []);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
  }
});

test('real Index rejects a credential return after the original terminal reconnects or changes host', () => {
  for (const patch of [{ generation: 8 }, { hostId: 'different' }]) {
    const h = harness(); const state = h.open();
    h.terminalStates.set('terminal', { phase: 'auth', generation: 7, hostId: state.hosts[0].id });
    h.index.openCredentialsForTerminal('terminal', 7);
    h.terminalStates.set('terminal', { phase: 'auth', generation: 7, hostId: state.hosts[0].id, ...patch });
    h.index.selectCredentialFromManager({ id: 'key', kind: 'privateKey', name: 'Key' });
    assert.deepEqual(h.calls.selects, []);
    assert.deepEqual(plain(h.index.settingsPages), ['credentials']);
    assert.ok(h.calls.toasts.some(message => message.includes('变化')));
  }
});

test('real Index keeps host drafts without blocking routes and delegates project editor departure', () => {
  const h = harness(); const state = h.open();
  h.index.settingsPages = ['overview', 'connections']; h.index.openHost(state.hosts[0]);
  h.index.hostEditor.name = 'Unsaved name';
  h.index.selectSettingsCategory('credentials');
  assert.equal(h.index.leaveConfirm, false); assert.equal(h.index.activeSettingsPage(), 'credentials');
  h.index.hostEditor.open(state.hosts[0]); assert.equal(h.index.hostEditor.name, 'Unsaved name');
  assert.equal(h.index.activeSettingsPage(), 'credentials');
  h.index.settingsPages = []; h.index.projectPageOpen = true;
  h.index.projectEditorState = { dirty: true, busy: false };
  h.index.selectTask(state.tasks[1]);
  assert.equal(h.index.projectLeaveRequest, 1);
  assert.equal(h.index.selectedTaskId, state.tasks[0].id); assert.equal(h.index.projectPageOpen, true);
  h.index.finishPendingNavigation();
  assert.equal(h.index.selectedTaskId, state.tasks[1].id); assert.equal(h.index.projectPageOpen, false);
});

test('model accounts opened from chat return through the component back contract across fold changes without touching tools or SSH', () => {
  for (const [from, to] of [[480, 940], [940, 480], [940, 940]]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = from;
    const workspaces = plain(h.index.workspaces), toolsOpen = h.index.toolsOpen;
    h.index.openAgentAccounts();
    assert.deepEqual(plain(h.index.settingsPages), ['accounts']);
    h.index.viewportWidth = to;
    assert.equal(h.index.onBackPress(), true);
    assert.equal(h.index.settingsEditors.accountsBack, 1);
    assert.equal(h.index.activeSettingsPage(), 'accounts', 'system back delegates to the account form before leaving');
    h.index.returnFromSettingsPage(); // AgentAccountsPage calls onClose only after its own dirty/busy guard.
    assert.deepEqual(plain(h.index.settingsPages), []);
    assert.equal(h.index.selectedTaskId, state.selectedTaskId);
    assert.equal(h.index.toolsOpen, toolsOpen); assert.deepEqual(plain(h.index.workspaces), workspaces);
    assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.writes, []);
  }
});

test('model account navigation awaits unsaved-form approval and cancellation preserves the current task and workspace', () => {
  const h = harness(); const state = h.open(); h.index.openAgentAccounts();
  const before = plain(h.index.workspaces);
  h.index.settingsEditors.accountsEditorState = { dirty: true, busy: false };
  h.index.selectSettingsCategory('web-access');
  assert.equal(h.index.settingsEditors.accountsLeaveRequest, 1); assert.equal(h.index.activeSettingsPage(), 'accounts');
  assert.equal(typeof h.index.pendingNavigation, 'function');
  h.index.cancelPendingNavigation();
  assert.equal(h.index.activeSettingsPage(), 'accounts'); assert.equal(h.index.pendingNavigation, undefined);
  h.index.selectSettingsCategory('web-access');
  assert.equal(h.index.settingsEditors.accountsLeaveRequest, 2);
  h.index.finishPendingNavigation(); // Real component onLeaveAllowed callback.
  assert.equal(h.index.activeSettingsPage(), 'web-access');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.closes, []);
});

test('saving model accounts never blocks exit; the editor decides and the save continues in the background', () => {
  const h = harness(); h.open(); h.index.openAgentAccounts();
  h.index.settingsEditors.accountsEditorState = { dirty: true, busy: true };
  h.index.exitSettings(); assert.equal(h.index.settingsEditors.accountsLeaveRequest, 1);
  assert.ok(!h.calls.toasts.some(message => message.includes('正在保存')));
  h.index.finishPendingNavigation(); assert.deepEqual(plain(h.index.settingsPages), []);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentConnects, []);
});

test('account refresh and per-session model selection never connect SSH or activate a different workspace tool', async () => {
  const h = harness(); const state = h.open(); const before = plain(h.index.workspaces);
  h.behavior.accounts = [{ id: 'account-1', name: 'Development', provider: 'deepseek', model: 'deepseek-flash',
    baseUrl: 'https://api.example.test/v1', credentialId: 'agent-key-1', validation: 'unverified',
    createdAt: 1, updatedAt: 1, validatedAt: 0 }];
  await h.index.refreshAgentAccounts();
  h.index.selectAgentModel('account-1', 'deepseek-v4-pro');
  assert.deepEqual(h.calls.agentSelects, [[state.selectedTaskId, 'account-1', 'deepseek-v4-pro', undefined, undefined]]);
  assert.equal(h.index.agentAccounts[0].name, 'Development');
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.writes, []);
});

test('configured API-key and Codex accounts are available while unsupported providers stay excluded', async () => {
  const h = harness(); h.open();
  h.behavior.accounts = [{ id: 'anthropic-key', provider: 'anthropic' },
    { id: 'openai-key', provider: 'openai' }, { id: 'codex-login', provider: 'openai-codex', authType: 'oauth' },
    { id: 'unsupported-oauth', provider: 'google-antigravity' },
    { id: 'unknown', provider: 'unknown' },
    { id: 'domestic', name: 'DeepSeek', provider: 'deepseek' }];
  await h.index.refreshAgentAccounts();
  assert.deepEqual(plain(h.index.agentAccounts).map(account => account.id), ['anthropic-key', 'openai-key', 'codex-login', 'domestic']);
  assert.deepEqual(h.calls.agentConnects, []);
});

test('terminal appearance restores globally and saves before live publication without touching SSH', async () => {
  const h = harness(); const state = fixture(); h.behavior.load = async () => state;
  await h.index.restore();
  assert.deepEqual(plain(h.index.terminalPreferences), { fontId: 'hack', fontSize: 16 });
  assert.deepEqual(h.storage.get('terminalPreferences'), { fontId: 'hack', fontSize: 16 });
  const before = plain(h.index.workspaces);
  h.index.viewportWidth = 480; h.index.openSettingsPage('terminal');
  h.calls.terminalPublications.length = 0; h.calls.order.length = 0;
  h.application.configuration.setTerminal({ fontId: 'fira-code', fontSize: 18 }, true);
  assert.equal(h.calls.terminalPublications.length, 1); assert.equal(h.calls.appearances.length, 0);
  assert.deepEqual(plain(h.index.terminalPreferences), { fontId: 'fira-code', fontSize: 18 });
  h.calls.order.length = 0;
  h.application.configuration.setTerminal({ fontId: 'fira-code', fontSize: 18 });
  assert.equal(h.calls.appearances.length, 1); assert.equal(h.calls.terminalPublications.length, 2);
  assert.deepEqual(h.calls.order, ['terminal-save', 'terminal-publish']);
  assert.deepEqual(h.storage.get('terminalPreferences'), { fontId: 'fira-code', fontSize: 18 });
  h.index.viewportWidth = 940;
  assert.equal(h.index.activeSettingsPage(), 'terminal');
  assert.deepEqual(plain(h.index.terminalPreferences), { fontId: 'fira-code', fontSize: 18 });
  h.index.returnFromSettingsPage();
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.writes, []);
});

test('terminal appearance failed persistence leaves selected font and live terminals unchanged', () => {
  const h = harness(); h.open(); h.index.restoreTerminalPreferences();
  h.behavior.appearanceSave = () => { throw Error('disk full'); };
  const publications = h.calls.terminalPublications.length;
  assert.throws(() => h.application.configuration.setTerminal({ fontId: 'fira-code', fontSize: 18 }), /disk full/);
  assert.deepEqual(plain(h.index.terminalPreferences), { fontId: 'hack', fontSize: 16 });
  assert.deepEqual(h.storage.get('terminalPreferences'), { fontId: 'hack', fontSize: 16 });
  assert.deepEqual(h.calls.appearances, []);
  assert.equal(h.calls.terminalPublications.length, publications);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.writes, []);
});

test('settings opened from an overlay drawer dismiss it and returns to the same workspace', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 400;
  const before = plain(h.index.workspaces);
  h.index.openTaskDrawer(); assert.equal(h.index.taskDrawerVisible(), true);
  h.index.openSettings(); assert.equal(h.index.taskDrawerVisible(), false);
  assert.equal(h.index.activeOverlay, ''); assert.equal(h.index.workspaceVisible(), false);
  h.index.viewportWidth = 940; h.index.exitSettings();
  assert.equal(h.index.workspaceVisible(), true); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('opening model settings resolves and closes a sidebar editor before its independent back flow', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 940;
  h.index.openProject(state.projects[0]); h.index.projectEditorState = { dirty: true, busy: false };
  h.index.openAgentAccounts(); assert.equal(h.index.projectLeaveRequest, 1);
  h.index.finishPendingNavigation(); assert.equal(h.index.activeSettingsPage(), 'accounts');
  assert.equal(h.index.projectPageOpen, false); assert.equal(h.index.sidebarFormOpen(), false);
  h.index.returnFromSettingsPage(); assert.equal(h.index.activeSettingsPage(), '');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
});

test('machine settings open the connection editor and return to the same workspace', () => {
  const h = harness(); const state = h.open(); const before = plain(h.index.snapshot());
  h.index.openHost(state.hosts[0]); assert.equal(h.index.hostEditor.id, state.hosts[0].id);
  assert.equal(h.index.activeSettingsPage(), 'host'); h.index.returnFromSettingsPage();
  assert.equal(h.index.settingsPages.length, 0); assert.deepEqual(plain(h.index.snapshot()), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('settings remain mounted behind a connection test so the settings scroller and host draft survive return', () => {
  const h = harness(); const state = h.open(); h.index.settingsPages = ['overview', 'connections'];
  h.index.openHost(state.hosts[0]); h.index.hostEditor.name = 'Unsaved while testing';
  h.index.openConnectionPage(); assert.equal(h.index.connectionOpen, true);
  const request = h.index.settingsScrollRequest; const draft = h.index.hostEditor;
  h.index.closeConnectionPage();
  assert.equal(h.index.connectionOpen, false); assert.equal(h.index.hostEditor, draft);
  assert.equal(h.index.hostEditor.name, 'Unsaved while testing'); assert.equal(h.index.settingsScrollRequest, request);
  assert.doesNotMatch(source, /if \(this\.settingsPages\.length > 0 && !this\.connectionOpen\)/);
  assert.match(source, /Column\(\) \{ this\.settingsPage\(\) \}[\s\S]*?\.visibility\(this\.connectionOpen \? Visibility\.Hidden : Visibility\.Visible\)/);
});

test('network acceleration navigation uses editor authorization and busy state before changing settings routes',()=>{
 const h=harness();h.open();h.index.openSettings();h.index.openSettingsPage('network');
 h.index.settingsEditors.networkEditorState={dirty:true,busy:false};h.index.selectSettingsCategory('accounts');
 assert.equal(h.index.activeSettingsPage(),'network');assert.equal(h.index.settingsEditors.networkLeaveRequest,1);
 h.index.cancelPendingNavigation();assert.equal(h.index.activeSettingsPage(),'network');
 h.index.selectSettingsCategory('accounts');h.index.finishPendingNavigation();assert.equal(h.index.activeSettingsPage(),'accounts');
 h.index.openSettingsPage('network');h.index.settingsEditors.networkEditorState={dirty:false,busy:true};h.index.exitSettings();
 assert.equal(h.index.activeSettingsPage(),'network');h.index.settingsEditors.networkEditorState={dirty:false,busy:false};
 h.index.onBackPress();assert.equal(h.index.settingsEditors.networkBack,1);assert.equal(h.index.activeSettingsPage(),'network');
});

test('feature navigation asks the page and pending changes never block it',()=>{
 const h=harness();h.open();h.index.openSettings();h.index.selectSettingsCategory('web-access');
 h.index.settingsEditors.featureEditorState={dirty:false,busy:true};h.index.selectSettingsCategory('accounts');
 assert.equal(h.index.settingsEditors.featureLeaveRequest,1);assert.equal(h.index.activeSettingsPage(),'web-access');
 h.index.finishPendingNavigation();assert.equal(h.index.activeSettingsPage(),'accounts');
});

test('instructions navigation delegates to its editor instead of showing the generic saving toast',()=>{
 const h=harness();h.open();h.index.openAgentAccounts();h.index.settingsPages=['agents'];
 for(const busy of [false,true]){
  h.index.settingsEditors.instructionsEditorState={dirty:true,busy};
  const before=h.index.settingsEditors.instructionsLeaveRequest;
  h.index.selectSettingsCategory('web-access');
  assert.equal(h.index.settingsEditors.instructionsLeaveRequest,before+1);
  assert.equal(h.index.activeSettingsPage(),'agents');assert.equal(h.calls.toasts.length,0);
  h.index.cancelPendingNavigation();
 }
});

test('ports are a persistent tool destination and system back delegates to its editor without closing terminals', async () => {
  const h = harness(); h.open(); const before = h.index.workspace().tabs.filter(tab => tab.kind === 'terminal').length;
  await h.index.openTool('ports'); const portsId = h.index.workspace().activeTabId;
  h.index.portForwardDrafts.begin(h.index.host().id, 'draft'); h.index.portForwardDrafts.update(h.index.host().id, { targetPort: '3000' });
  h.index.updateViewportWidth(320); h.index.updateViewportWidth(1000);
  assert.equal(h.index.workspace().activeTabId, portsId); assert.equal(h.index.portForwardDrafts.get(h.index.host().id).targetPort, '3000');
  assert.equal(h.index.onBackPress(), true); assert.equal(h.index.portForwardDrafts.backRequest, 1); assert.equal(h.index.toolsOpen, true);
  assert.equal(h.index.workspace().tabs.filter(tab => tab.kind === 'terminal').length, before); assert.deepEqual(h.calls.closes, []);
});

test('desktop card routes wait for workbench restoration and foreground, then open the existing task without replacing drafts or terminals', () => {
  const h = harness(), state = h.open(), target = state.tasks[1];
  h.index.tasks[0].draft = 'Keep unsent input';
  const workspaces = plain(h.index.workspaces); h.index.settingsPages = ['overview', 'task-cards'];
  h.index.taskSurfaceOpenTaskId = target.id; h.index.ready = false; h.index.openTaskSurfaceRequest();
  assert.equal(h.index.selectedTaskId, state.tasks[0].id); assert.equal(h.storage.has('taskSurfaceOpenTaskId'), false);
  h.index.ready = true; h.index.workbenchForeground = false; h.index.openTaskSurfaceRequest();
  assert.equal(h.index.selectedTaskId, state.tasks[0].id); assert.equal(h.storage.has('taskSurfaceOpenTaskId'), false);
  h.index.workbenchForeground = true; h.index.openTaskSurfaceRequest();
  assert.equal(h.index.selectedTaskId, target.id); assert.deepEqual(plain(h.index.settingsPages), []);
  assert.equal(h.storage.get('taskSurfaceOpenTaskId'), ''); assert.equal(h.index.tasks[0].draft, 'Keep unsent input');
  assert.deepEqual(plain(h.index.workspaces), workspaces); assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.disconnects, []);
});

test('native configuration requests survive restoration and background then reach settings with all public draft fields', async () => {
  const h = harness(), state = fixture(); h.behavior.load = async () => state;
  const payload = JSON.stringify({ kind: 'modelAccount', accountId: 'new-service', provider: 'deepseek',
    credentialId: 'saved-reference', baseUrl: 'https://gateway.example.test/v1', config: {} });
  h.index.applicationConfigurationRequest = payload; h.index.workbenchForeground = false;
  h.index.openConfigurationRequest(); assert.equal(h.index.nativeConfigurationRequest, '');
  await h.index.restore(); assert.equal(h.index.nativeConfigurationRequest, '');
  h.index.workbenchForeground = true; h.index.onForegroundChanged();
  assert.equal(h.index.activeSettingsPage(), 'accounts'); assert.equal(h.index.nativeConfigurationRequest, payload);
  assert.equal(h.storage.get('applicationConfigurationRequest'), '');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.deepEqual(h.calls.closes, []);
});

test('native configuration delivery waits for native saves and preserves dirty editors until leave is accepted', () => {
  const h = harness(), state = h.open(); h.index.openHost(state.hosts[0]); h.index.hostEditor.name = 'Unsaved host';
  const payload = JSON.stringify({ kind: 'credentialImport', name: 'Imported machine key' });
  h.index.applicationConfigurationRequest = payload; h.index.hostEditor.saving = true;
  h.index.openConfigurationRequest(); assert.equal(h.index.nativeConfigurationRequest, '');
  assert.equal(h.index.applicationConfigurationRequest, payload);
  h.index.hostEditor.saving = false; h.flushTimers();
  assert.equal(h.index.leaveConfirm, false); assert.equal(h.index.nativeConfigurationRequest, payload);
  assert.equal(h.index.hostEditor.name, 'Unsaved host');
  assert.equal(h.index.activeSettingsPage(), 'credentials'); assert.equal(h.index.nativeConfigurationRequest, payload);
  assert.equal(h.index.hostEditor.name, 'Unsaved host'); assert.equal(h.index.settingsEditors.credentialSelectionMode, false);
});

test('native configuration navigation keeps host drafts without prompting', () => {
  const h = harness(), state = h.open(); h.index.openHost(state.hosts[0]); h.index.hostEditor.name = 'Keep this draft';
  h.index.applicationConfigurationRequest = JSON.stringify({ kind: 'modelLogin', provider: 'openai-codex' });
  h.index.openConfigurationRequest(); assert.equal(h.index.leaveConfirm, false);
  h.index.openConfigurationRequest();
  assert.equal(h.index.activeSettingsPage(), 'accounts'); assert.ok(h.index.nativeConfigurationRequest);
  assert.equal(h.index.hostEditor.name, 'Keep this draft'); assert.equal(h.index.applicationConfigurationRequest, '');
});

test('desktop card navigation opens the task while retaining host drafts', () => {
  const h = harness(), state = h.open(); h.index.settingsPages = ['overview', 'connections']; h.index.openHost(state.hosts[0]);
  h.index.hostEditor.name = 'Unsubmitted host edit'; h.index.taskSurfaceOpenTaskId = state.tasks[1].id;
  h.index.openTaskSurfaceRequest(); assert.equal(h.index.leaveConfirm, false);
  assert.equal(h.index.selectedTaskId, state.tasks[1].id); assert.equal(h.index.activeSettingsPage(), '');
  h.index.openHost(state.hosts[0]); assert.equal(h.index.hostEditor.name, 'Unsubmitted host edit');
});

test('stale task cards cannot reopen removed or archived sessions', () => {
  for (const change of ['remove', 'archive', 'archive-project']) {
    const h = harness(), state = h.open(), target = state.tasks[1]; h.index.taskSurfaceOpenTaskId = target.id;
    if (change === 'remove') h.index.tasks = h.index.tasks.filter(task => task.id !== target.id);
    else if (change === 'archive') h.index.tasks = h.index.tasks.map(task => task.id === target.id ? { ...task, archived: true } : task);
    else h.index.tasks = h.index.tasks.map(task => task.projectId === target.projectId ? { ...task, archived: true } : task);
    h.index.openTaskSurfaceRequest(); assert.equal(h.index.selectedTaskId, state.tasks[0].id);
    assert.equal(h.storage.get('taskSurfaceOpenTaskId'), ''); assert.match(h.calls.toasts.at(-1), /归档或移除/);
    assert.deepEqual(h.calls.connects, []);
  }
});

test('native card editing waits for restoration, validates ownership and preserves pending host edits', () => {
  const h = harness(), state = h.open(); h.behavior.cards = [{ formId: '123', taskId: '', dimension: 3 }];
  h.index.taskSurfaceOpenEditorId = '123'; h.index.ready = false; h.index.openTaskSurfaceEditor();
  assert.equal(h.storage.has('taskSurfaceOpenEditorId'), false);
  h.index.ready = true; h.index.workbenchForeground = false; h.index.openTaskSurfaceEditor();
  assert.equal(h.storage.has('taskSurfaceEditingFormId'), false);
  h.index.workbenchForeground = true; h.index.openTaskSurfaceEditor();
  assert.equal(h.index.activeSettingsPage(), 'task-cards'); assert.equal(h.storage.get('taskSurfaceEditingFormId'), '123');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.deepEqual(h.calls.fullscreen, []);
  h.index.settingsPages = ['overview', 'connections']; h.index.openHost(state.hosts[0]); h.index.hostEditor.name = 'Keep this edit';
  h.index.taskSurfaceOpenEditorId = '123'; h.index.openTaskSurfaceEditor();
  assert.equal(h.index.leaveConfirm, false);
  assert.equal(h.index.activeSettingsPage(), 'task-cards'); assert.equal(h.index.hostEditor.name, 'Keep this edit');
  h.index.taskSurfaceOpenEditorId = '999'; h.index.openTaskSurfaceEditor();
  assert.match(h.calls.toasts.at(-1), /卡片已移除/); assert.equal(h.index.activeSettingsPage(), 'task-cards');
});

test('card list headings reveal the matching sidebar group without changing selected task, MRU order or terminal sessions', () => {
  for (const list of ['pinned', 'recent']) {
    const h = harness(), state = h.open(startedRecentFixture());
    h.index.selectTask(state.tasks[0]); h.index.settingsPages = ['overview', 'task-cards'];
    h.index.pinnedCollapsed = true; h.index.recentCollapsed = true; h.index.railHidden = true;
    const recent = plain(h.index.recentTaskIds), workspaces = plain(h.index.workspaces);
    h.index.taskSurfaceOpenList = list; h.index.openTaskSurfaceList();
    assert.equal(h.index.selectedTaskId, state.tasks[0].id); assert.deepEqual(plain(h.index.recentTaskIds), recent);
    assert.deepEqual(plain(h.index.settingsPages), []); assert.equal(h.index.railHidden, false);
    assert.equal(h.index[list === 'pinned' ? 'pinnedCollapsed' : 'recentCollapsed'], false);
    assert.equal(h.index.navigationRevealId, list + '-sessions'); assert.deepEqual(plain(h.index.workspaces), workspaces);
    assert.deepEqual(h.calls.disconnects, []); assert.deepEqual(h.calls.fullscreen, []);
  }
});

test('card list routes preserve dirty edits and defer until the app is ready and in the foreground', () => {
  const h = harness(), state = h.open(); h.index.taskSurfaceOpenList = 'recent'; h.index.ready = false;
  h.index.openTaskSurfaceList(); assert.equal(h.storage.has('taskSurfaceOpenList'), false);
  h.index.ready = true; h.index.workbenchForeground = false; h.index.openTaskSurfaceList();
  assert.equal(h.storage.has('taskSurfaceOpenList'), false);
  h.index.settingsPages = ['overview', 'connections']; h.index.openHost(state.hosts[0]); h.index.hostEditor.name = 'Keep list route draft';
  h.index.workbenchForeground = true; h.index.openTaskSurfaceList(); assert.equal(h.index.leaveConfirm, false);
  assert.equal(h.index.activeSettingsPage(), '');
  h.index.openHost(state.hosts[0]); assert.equal(h.index.hostEditor.name, 'Keep list route draft');
});
