import { zh } from '../helpers/localization.mjs';
import assert from 'node:assert/strict';
import { test } from 'node:test';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
import { navigation, ScrollSource, task, harness, directory, foreground, visible } from '../helpers/conversation-pane-harness.mjs';

test('session breadcrumbs use the matching machine, project and title in order, including after switching sessions', () => {
  const { pane } = harness();
  pane.task = { ...task(), hostId: 'mac', project: 'AgentGo', title: '调整工作台', titleSource: 'manual' };
  pane.host = { id: 'mac', name: 'mac-mini' };
  assert.equal(pane.sessionPath(), 'mac-mini / AgentGo / 调整工作台');
  pane.host = { id: 'mac', name: 'mac-mini-2' };
  assert.equal(pane.sessionPath(), 'mac-mini-2 / AgentGo / 调整工作台');
  pane.task = { ...pane.task, hostId: 'server' };
  assert.equal(pane.sessionPath(), 'AgentGo / 调整工作台', 'never show a different session’s machine');
  pane.host = { id: 'server', name: '测试机' };
  pane.task.project = '';
  assert.equal(pane.sessionPath(), '测试机 / 调整工作台');
  pane.host = undefined;
  assert.equal(pane.sessionPath(), '调整工作台');
});

test('global chat breadcrumbs exclude project addresses and keep the complete accessible title on narrow layouts', () => {
  const { pane } = harness();
  pane.task = { ...task(), hostId: 'old', scope: 'global', project: 'Old', title: 'Plan / review', titleSource: 'manual' };
  pane.host = { id: 'old', name: 'previous' };
  for (const inline of [false, true]) {
    pane.inlineSessionPath = inline;
    assert.equal(pane.sessionPath(), zh('chat_global_chat') + ' / Plan / review');
  }
});

test('the project menu follows the visible project and closes on task changes', () => {
  const h = harness();
  const p = h.pane;
  const session = { ...task('remote'), hostId: 'one', projectId: 'demo', project: 'Demo', draft: 'keep me' };
  h.open(session);
  p.host = { id: 'one', name: 'Computer' };
  p.modelPickerOpen = true;
  p.toggleProjectMenu();
  assert.equal(p.projectMenuOpen, true);
  assert.equal(p.modelPickerOpen, false);
  assert.equal(p.task.draft, 'keep me');
  h.open({ ...session, id: 'second', hostId: 'two' });
  assert.equal(p.projectMenuOpen, false);
  assert.equal(p.projectMenuAvailable(), false, 'never route to the fallback machine');
  p.host = { id: 'two', name: 'New', removed: true };
  assert.equal(p.projectMenuAvailable(), false);
  p.host.removed = false;
  assert.equal(p.projectMenuAvailable(), true);
  p.toggleProjectMenu();
  p.paneVisible = false;
  p.onPaneVisibilityChanged();
  assert.equal(p.projectMenuOpen, false);
  p.task.scope = 'global';
  assert.equal(p.projectMenuAvailable(), false);
});

test('the header groups only visible actions as screen width and panel ownership change', () => {
  const h = harness();
  const p = h.pane;
  h.open({ ...task('remote'), hostId: 'one', projectId: 'demo', project: 'Demo' });
  p.host = { id: 'one', name: 'Computer' };
  for (const width of [279, 280, 840]) {
    p.historyWidth = width;
    for (const dock of [true, false]) {
      p.showDockToggle = dock;
      for (const tools of [true, false]) {
        p.toolsVisible = tools;
        assert.equal(p.panelActionCount(), Number(width >= 280) + Number(dock) + Number(!tools));
      }
    }
  }
  p.host.removed = true;
  assert.equal(p.panelActionCount(), 1);
});

test('the empty session offers actions only when there is room, leaving the composer last', () => {
  const h = harness();
  const p = h.pane;
  h.open(task('empty', 0));
  p.accounts = [{ id: 'a', provider: 'deepseek' }];
  p.selectedAccountId = 'a';
  p.agentConnected = true;
  p.historyWidth = 540;
  p.historyHeight = 360;
  assert.equal(p.showWelcome(), true);
  assert.equal(p.showWelcomeActions(), true);
  p.historyHeight = 80;
  assert.equal(p.showWelcome(), false);
  p.historyHeight = 210;
  p.historyWidth = 292;
  assert.equal(p.showWelcomeActions(), false);
  p.historyHeight = 360;
  assert.equal(p.showWelcomeActions(), true);
  p.keyboardVisible = true;
  assert.equal(p.showWelcomeActions(), false);
  p.keyboardVisible = false;
  p.historyLoading = true;
  assert.equal(p.showWelcome(), false);
  p.historyLoading = false;
  p.attachmentsBusy = true;
  assert.equal(p.composerActionsEnabled(), false);
  p.agentConnected = false;
  assert.equal(p.showWelcomeActions(), false);
  h.open(task('active', 1));
  assert.equal(p.showWelcome(), false);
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
  assert.equal(pane.activeModelId(),''); assert.equal(pane.canSend(),false,'multiple services require an explicit default or selection');
  pane.selectedAccountId='a';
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
 assert.deepEqual(Array.from(pane.thinkingOptions()),[]);assert.equal(pane.selectedModelId,'Ling-2.6-1T');
 pane.selectedModelId='Ling-3.2-flash';
 assert.deepEqual(Array.from(pane.thinkingOptions()),['off','high']);assert.equal(pane.activeModelId(),'Ling-3.2-flash');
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
  picker.selectionEnabled = false; picker.selectModel('b', 'Ling-3.2-flash'); assert.equal(selections.length, 1);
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
  assert.equal(h.pane.displayDirectory(), zh('chat_directory_available_after_connecting'));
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

test('only anchored users can fork, even while the remote source is running', () => {
  const h=harness();h.open();const p=h.pane;p.capabilities=['session.fork'];p.agentConnected=true;
  const user={role:'user',piEntryId:'historical'};
  assert.equal(p.canFork(user),true);assert.equal(p.canFork({...user,role:'assistant'}),false);
  p.task.status='running';p.agentRunning=true;p.agentBusy=true;
  assert.equal(p.canFork(user),true);assert.equal(p.canFork({role:'user'}),false);
  p.contextChanging=true;assert.equal(p.canFork(user),false);
  p.contextChanging=false;p.agentConnected=false;assert.equal(p.canFork(user),false);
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

test('composer delegates authorization to application routing instead of disabling its normal send action',()=>{
 const h=harness();h.open();const p=h.pane;p.agentConnected=true;p.accounts=[{id:'a',provider:'deepseek'}];p.selectedAccountId='a';
 p.task.draft='Keep my text';assert.equal(p.canSend(),true);
 let stopped=0,sent=0;p.onStop=()=>stopped++;p.onSend=()=>sent++;p.send();p.stopRun();
 assert.equal(stopped,1);assert.equal(sent,1);assert.equal(p.task.draft,'Keep my text');
});

test('the composer follows the measured pane beyond desktop widths and returns to split width without losing the draft', () => {
  const h = harness();
  h.open();
  const pane = h.pane;
  pane.task.draft = 'Keep this text while resizing';
  for (const width of [350, 760, 1024, 1430, 1920, 280, 1430]) {
    pane.historyWidth = width;
    pane.viewportSizeChanged({ width, height: 600 });
    h.flush();
    assert.equal(pane.composerWidth(), width - 24);
    assert.ok(pane.modelPillWidth() + pane.composerReservedWidth() <= pane.composerWidth());
    assert.equal(pane.task.draft, 'Keep this text while resizing');
  }
});
