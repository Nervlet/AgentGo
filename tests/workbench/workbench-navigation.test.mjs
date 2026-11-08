import { beforeEach } from 'node:test';
import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
const settingsDrafts = memorySettingsDrafts();
beforeEach(() => settingsDrafts.reset());
import { compileArkUIController } from '../helpers/arkui-controller.mjs';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runEts } from '../helpers/ets-loader.mjs';
import { test } from 'node:test';
import { loadEts } from '../helpers/ets-loader.mjs';
import { agentAccountModel } from '../helpers/agent-account-model.mjs';
import { voiceInputHarness } from '../helpers/voice-input-harness.mjs';
import { applicationHosts } from '../helpers/application-hosts.mjs';

const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
const source = readFileSync(new URL('../../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
const compiled = compileArkUIController(source, 'Index');
const plain = value => JSON.parse(JSON.stringify(value));
const settleCommands = () => new Promise(resolve => setImmediate(resolve));
const observed = { Observed: value => value };
const hostEditorModel = loadEts('entry/src/main/ets/features/settings/model/HostEditorState.ets', {
  '../../../core/storage/SettingsDrafts': { SettingsDrafts: settingsDrafts },
  '../../../core/application/ApplicationHosts': applicationHosts,
  '../../../core/ssh/HostProfile': loadEts('entry/src/main/ets/core/ssh/HostProfile.ets')
}, observed);
const settingsEditorModel = loadEts('entry/src/main/ets/features/settings/model/SettingsEditorState.ets', {}, observed);
const models = {
  '../core/storage/SettingsDrafts': { SettingsDrafts: settingsDrafts },
  '../features/workspace/model/PortForwardPanelState': loadEts('entry/src/main/ets/features/workspace/model/PortForwardPanelState.ets', {
    '../../../core/forwarding/PortForwarding': loadEts('entry/src/main/ets/core/forwarding/PortForwarding.ets')
  }, observed),
  '../core/workspace/SessionDeletion': {sessionDeletionPending:()=>false},
  '../features/settings/model/HostEditorState': hostEditorModel,
  '../features/settings/model/SettingsEditorState': settingsEditorModel,
  '../core/agent/AgentAccount': agentAccountModel,
  '../core/workspace/AgentConversationProjection': loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', { './TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    '../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') }),
  '../core/workspace/WorkbenchModels': model,
  '../core/workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets'),
  '../core/settings/TerminalPreferences': loadEts('entry/src/main/ets/core/settings/TerminalPreferences.ets'),
  '../core/ssh/HostProfile': loadEts('entry/src/main/ets/core/ssh/HostProfile.ets'),
  '../core/ssh/HostRemoval': loadEts('entry/src/main/ets/core/ssh/HostRemoval.ets'),
  '../core/workspace/WorkbenchManagement': loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model }),
  '../core/workspace/TerminalHandoff': loadEts('entry/src/main/ets/core/workspace/TerminalHandoff.ets', { './WorkbenchModels': model }),
  '../core/workspace/Onboarding': loadEts('entry/src/main/ets/core/workspace/Onboarding.ets', { './WorkbenchModels': model }),
  '../app/navigation/WorkbenchLayout': loadEts('entry/src/main/ets/app/navigation/WorkbenchLayout.ets'),
  '../features/projects/model/ProjectNavigation': loadEts('entry/src/main/ets/features/projects/model/ProjectNavigation.ets', { '../../../core/workspace/WorkbenchModels': model,
    '../../../core/workspace/SessionActivity': loadEts('entry/src/main/ets/core/workspace/SessionActivity.ets') }),
  '../shared/model/CreationDialogLayout': loadEts('entry/src/main/ets/shared/model/CreationDialogLayout.ets'),
  '../app/navigation/OverlayNavigation': loadEts('entry/src/main/ets/app/navigation/OverlayNavigation.ets'),
  '../features/settings/model/SettingsNavigation': loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets')
};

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

test('failed reporting retains the page and allows retry, while an explicit chat draft request still opens manual feedback', async () => {
  const h = harness(); h.open(); h.behavior.feedbackFailure = true;
  const target = { id: h.index.selectedTaskId + ':message:entry', message: 'timeout' };
  const previous = plain(h.index.settingsPages);
  await h.index.reportAgentError(target);
  assert.deepEqual(plain(h.index.settingsPages), previous); assert.ok(h.calls.toasts.includes('反馈未能发送'));
  assert.equal(h.index.feedbackSendingId, ''); assert.equal(h.index.feedbackSentIds.length, 0);
  h.behavior.feedbackFailure = false; await h.index.reportAgentError(target);
  assert.ok(h.calls.toasts.includes('诊断信息已提交'));
  h.index.feedbackOpenRequest = 1; h.index.openFeedbackRequest();
  assert.equal(h.index.settingsPages.at(-1), 'feedback');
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

function fixture() {
  const host = { id: 'dev', name: 'Dev', hostname: 'dev.local', username: 'dev', port: 22, authentication: 'privateKey', isDemo: false };
  const project = model.bindProjectLocation(model.newProject('Project'), host, '~/first');
  const second = model.bindProjectLocation(model.newProject('Second'), host, '~/second');
  const state = model.emptyWorkbench();
  state.hosts = [host]; state.projects = [project, second];
  state.tasks = state.projects.map((item, index) => model.newProjectTask(item, item.locations[0], host, 'Task ' + index));
  state.workspaces = state.projects.map(item => model.addTool(model.newWorkspace(host.id, item.locations[0].directory), 'git'));
  state.workspaces[0].toolsVisible = false; state.workspaces[1].toolsVisible = true;
  state.workspaces[0].tabs[0].output = 'first terminal history';
  state.selectedTaskId = state.tasks[0].id;
  return state;
}

function harness(connectedForSends = false) {
  const voice = voiceInputHarness();
  const calls = { saves: [], connects: [], closes: [], disconnects: [], selects: [], removedViews: [], toasts: [], copied: [], writes: [],
    workspaceDetaches: [], appearances: [], terminalPublications: [], fullscreen: [], selectionDismissals: [], keyboardModes: [],
    agentConnects: [], agentEnsures: [], agentSelects: [], agentVerifies: [], agentDisconnects: [], agentSends: [], agentForgetChecks: [], agentForgotten: [], order: [] };
  const terminalStates = new Map(), timers = new Map(), animations = [];
  let timerId = 0;
  const behavior = { load: async () => model.emptyWorkbench(), save: async () => {}, accounts: [], agentEnabled: false,
    terminalPreferences: { fontId: 'hack', fontSize: 16 }, appearanceSave: () => {},
    agentSend: async () => {}, forgetBlocked: new Set() };
  class Store {
    current = model.emptyWorkbench();
    stage(value) { this.current = value; }
    snapshot() { return this.current; }
    subscribe() { return () => {}; }
    async commit(base, value) { await this.save(value); this.current = value; }
    async load() { this.current = await behavior.load(); return this.current; }
    async save(value) { calls.saves.push(plain(value)); calls.order.push('save'); return behavior.save(value); }
  }
  class Scroller { scrollTo() {} scrollEdge() {} closeAllSwipeActions() {} }
  const manager = {
    savedHostUpdated() {},
    state(id) { return terminalStates.get(id) ?? { phase: 'idle', generation: 0, hostId: '', credentialId: '' }; },
    hasSession(id) { return terminalStates.has(id); },
    connect(...args) { calls.connects.push(args); return Promise.resolve(); },
    close(id) { calls.closes.push(id); terminalStates.delete(id); },
    disconnect(id) { calls.disconnects.push(id); },
    selectCredential(...args) { calls.selects.push(args); return true; },
    dispose() {}, write(...args) { calls.writes.push(args); return true; }
  };
  const agentManager = {
    view: taskId => ({ taskId, connected: connectedForSends, busy: false, status: connectedForSends ? 'Agent 已连接' : '尚未连接 Agent', error: '', accountId: '', tools: [], capabilities: [],
      sshState: { phase: connectedForSends ? 'ready' : 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } }),
    isEnabled: () => behavior.agentEnabled,
    ensureConnected: async (...args) => { calls.agentEnsures.push(args); },
    savedHostUpdated() {},
    connect: async (...args) => { if (!agentManager.view(args[0].id).connected) calls.agentConnects.push(args); },
    selectModel: async (...args) => { calls.agentSelects.push(args); },
    verify: async (...args) => { calls.agentVerifies.push(args); return 'verified'; },
    send: async (...args) => { calls.agentSends.push(args); return behavior.agentSend(...args); },
    disconnect: id => { calls.agentDisconnects.push(id); },
    assertCanArchive: id => agentManager.assertCanForget(id),
    deleteRemoteSession: async () => { calls.order.push('remote'); },
    eraseLocalHistory: id => { calls.agentForgotten.push(id); calls.order.push('local'); },
    assertCanForget: id => { calls.agentForgetChecks.push(id); if (behavior.forgetBlocked.has(id)) throw Error('远端任务仍在运行，不能删除历史'); },
    forget: id => { calls.agentForgotten.push(id); calls.order.push('forget'); },
    subscribe() {}, unsubscribe() {}, detachAll() {}
  };
  const localSessions = new Map();
  // A phone runtime has its own view; changing a remote fixture must not supply its running task to the phone.
  const initialAgentView = agentManager.view;
  const localManager = {
    open(task) { if (!localSessions.has(task.id)) localSessions.set(task.id, { ...initialAgentView(task.id), connected: true, status: '手机 Agent 已就绪', capabilities: ['app.tools'], queue: [] }); return localSessions.get(task.id); },
    view(id) { return localSessions.get(id) ?? initialAgentView(id); },
    async send(task) { calls.localSends.push(plain(task)); },
    async selectModel(...args) { calls.localSelects.push(args); },
    subscribe() {}, unsubscribe() {}, detach() {}, retryEngine() {}, setForeground() {}, setTools() {}, stop() {}, assertCanForget() {}, forget() {}
  };
  calls.localSends = []; calls.localSelects = []; calls.applicationCommands = []; calls.feedback = [];
  const application = {};
  const sentFeedback = new Set();
  const dependencies = {
    '../features/settings/service/FeedbackRuntime': { FeedbackRuntime: { sentKeys: () => [...sentFeedback], reportError: async (...args) => {
      if (behavior.feedbackFailure) throw Error('反馈未能发送');
      calls.feedback.push(['reportError', ...args]); await behavior.feedbackWait; sentFeedback.add(args[6]); return '诊断信息已提交';
    } } },
    '../app/TaskSurfaceRuntime': { TaskSurfaceRuntime: { cards: () => behavior.cards ?? [] } },
    '../core/agent/local/LocalAgentRuntime': { LocalAgentRuntime: { configure() {}, manager: () => localManager } },
    '../app/ApplicationRuntime': { ApplicationRuntime: {
      configure() {}, workbench: () => new Store(),
      hosts: () => application.hosts, management: () => application.management, workspace: () => application.workspace, sessions: () => application.sessions,
      forks: () => application.forks,
      sessionNaming: () => ({ regenerate: async id => { const title = await agentManager.regenerateTitle(id); index.store.stage(index.snapshot()); return title; } }),
      service: () => ({ setArchiveInputGuard() {}, archiveSessions: async (...args) => { calls.applicationCommands.push(plain(args)); }, execute: async (...args) => { calls.applicationCommands.push(plain(args)); return 'done'; },
        selectSessionModel: async (id, ...args) => models['../core/workspace/WorkbenchModels'].isGlobalTask(index.tasks.find(task=>task.id===id)) ? localManager.selectModel(id,...args) : agentManager.selectModel(id,...args),
        stopSession: async id => agentManager.stop(id) }),
      settings: () => application.settings
    } },
    '../core/application/PluginService': { PluginService: { setHosts() {} } },
    '../core/agent/local/LocalModelPolicy': { supportsLocalProvider: provider => !['amazon-bedrock', 'github-copilot', 'google-vertex', 'radius'].includes(provider) },
    '../features/chat/service/AttachmentFiles': { AttachmentFiles: class { async remove() {} } },
    '../core/files/LocalFilesRuntime': { LocalFilesRuntime: { configure() {}, store: () => ({ importFile: async () => '/workspace/attachments/test' }) } },
    '../core/workspace/TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    '../features/workspace/service/WorkspaceRuntime': { WorkspaceRuntime: { dispose() {}, back: () => false, hasFileEdits: () => behavior.fileEdits === true,
      open: (...args) => { assert.ok(behavior.workspaceHandle, 'Configure a workspace handle for this operation'); calls.workspaceOpen = args; return behavior.workspaceHandle; },
      hostKey: host => JSON.stringify([host.id, host.hostname, host.port, host.username, host.authentication, host.credentialId]), detachHost: id => calls.workspaceDetaches.push(id) } },
    ...models,
    '@kit.BasicServicesKit': { pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain',
      createData: (type, value) => ({ type, value }), getSystemPasteboard: () => ({ setData: async data => calls.copied.push(data) }) } },
    '@kit.IMEKit': { inputMethod: { getController: () => ({ stopInputSession: async () => {} }) } },
    '@kit.ArkTS': { util: { generateRandomUUID: randomUUID } },
    '@kit.ArkUI': { KeyboardAvoidMode: { OFFSET: 'offset', RESIZE: 'resize' } },
    '../app/WorkbenchWindowController': { WorkbenchWindowController: { setFullscreen: value => calls.fullscreen.push(value), refreshSafeAreas() {} } },
    '../features/terminal/service/TerminalViewStateStore': { TerminalViewStateStore: { remove: id => calls.removedViews.push(id), clear() {} } },
    '../features/chat/service/ChatTextSelection': { ChatTextSelection: { dismiss: () => calls.selectionDismissals.push({
      width: index.viewportWidth, sidebar: index.pinnedProjectsVisible() || index.taskDrawerVisible(),
      tools: index.toolsOpen, taskId: index.selectedTaskId
    }) } },
    '../core/ssh/SshRuntime': { SshRuntime: { configure() {}, manager: () => manager } },
    '../core/credentials/CredentialRuntime': { CredentialRuntime: { vault: () => ({ list: async () => [] }) } },
    '../core/agent/AgentRuntime': { AgentRuntime: { configure() {}, manager: () => agentManager } },
    '../core/agent/AgentAccountRuntime': { AgentAccountRuntime: { store: () => ({ list: async () => plain(behavior.accounts) }) } },
    '../features/chat/service/VoiceInputController': voice.module
  };
  dependencies['../app/WorkbenchHistory'] = loadEts('entry/src/main/ets/app/WorkbenchHistory.ets', {
    ...dependencies,
    '../core/workspace/SessionDeletion': loadEts('entry/src/main/ets/core/workspace/SessionDeletion.ets', {
      './WorkbenchModels': model, './WorkbenchManagement': models['../core/workspace/WorkbenchManagement']
    })
  });
  const storage = new Map();
  const module = { exports: {} };
  runEts(compiled, {
    exports: module.exports, Scroller, ListScroller: Scroller, AppStorage: { setOrCreate: (key, value) => {
      storage.set(key, plain(value)); if (key === 'applicationConfigurationRequest') index.applicationConfigurationRequest = value;
    } }, Edge: { Top: 'top', Bottom: 'bottom' },
    KeyboardAvoidMode: { OFFSET: 'offset', RESIZE: 'resize' }, Curve: { EaseOut: 'ease-out', Friction: 'friction' },
    setTimeout(fn) { timers.set(++timerId, fn); return timerId; },
    clearTimeout(id) { timers.delete(id); },
    setInterval() { return ++timerId; }, clearInterval() {},
    require(name) {
      assert.ok(name in dependencies, 'Explicitly map new Index dependency: ' + name);
      return dependencies[name];
    }
  });
  const index = new module.exports.Index();
  index.getUIContext = () => ({
    getHostContext: () => ({}),
    animateTo: (options, update) => { update(); animations.push(options); },
    getKeyboardAvoidMode: () => calls.keyboardModes.at(-1) ?? 'offset',
    setKeyboardAvoidMode: mode => calls.keyboardModes.push(mode),
    getFocusController: () => ({ clearFocus() {} }),
    getPromptAction: () => ({ showToast: ({ message }) => calls.toasts.push(message) })
  });
  index.store = new Store();
  const { ApplicationSettings } = loadEts('entry/src/main/ets/core/application/ApplicationSettings.ets', {
    '../settings/TerminalPreferences': models['../core/settings/TerminalPreferences'],
    '../settings/TerminalPreferencesStore': { TerminalPreferencesStore: class {
      load() { return plain(behavior.terminalPreferences); }
      save(value) { behavior.appearanceSave(value); calls.order.push('terminal-save'); calls.appearances.push(plain(value)); behavior.terminalPreferences = plain(value); }
    } }
  }, { AppStorage: { setOrCreate(key, value) {
    storage.set(key, plain(value)); calls.order.push('terminal-publish'); calls.terminalPublications.push(plain(value));
    if (key === 'terminalPreferences') index.terminalPreferences = plain(value);
  } } });
  application.settings = new ApplicationSettings({});
  const { ApplicationConfiguration } = loadEts('entry/src/main/ets/core/application/ApplicationConfiguration.ets', {
    '../agent/AgentAccount': agentAccountModel,
    '../settings/AppAppearance': loadEts('entry/src/main/ets/core/settings/AppAppearance.ets'),
    '../settings/TerminalPreferences': models['../core/settings/TerminalPreferences'],
    '../settings/AppZoom': loadEts('entry/src/main/ets/core/settings/AppZoom.ets')
  });
  application.configuration = new ApplicationConfiguration({ terminal: () => application.settings.terminal(),
    previewTerminal: value => application.settings.previewTerminal(value), saveTerminal: value => application.settings.saveTerminal(value),
    appearance: () => ({ theme: 'system', accent: 'blue', fontSize: 14 }), zoom: () => 100 });
  const context = { snapshot: () => plain(index.snapshot()), ready: () => index.ready,
    commit: async (base,next) => { await index.store.commit(base,next); index.syncApplicationState(index.store.snapshot()); } };
  application.hosts = new applicationHosts.ApplicationHosts({ ...context, newId: randomUUID, credentials: async () => index.credentials,
    hasFileEdits: () => behavior.fileEdits === true,
    updated(before,previous,host) {
      if (previous && dependencies['../features/workspace/service/WorkspaceRuntime'].WorkspaceRuntime.hostKey(previous) !==
        dependencies['../features/workspace/service/WorkspaceRuntime'].WorkspaceRuntime.hostKey(host)) {
        before.tasks.filter(task=>task.hostId===host.id).forEach(task=>agentManager.disconnect(task.id));
        before.workspaces.filter(workspace=>workspace.hostId===host.id).forEach(workspace=>workspace.tabs.filter(tab=>tab.kind==='terminal').forEach(tab=>manager.disconnect(tab.id)));
        dependencies['../features/workspace/service/WorkspaceRuntime'].WorkspaceRuntime.detachHost(host.id);
      }
      manager.savedHostUpdated(host); agentManager.savedHostUpdated(host);
    },
    async removed(before,next,id) {
      dependencies['../features/workspace/service/WorkspaceRuntime'].WorkspaceRuntime.detachHost(id);
      await dependencies['../app/WorkbenchHistory'].WorkbenchHistory.releaseRemovedHost(before,next,id,fileId=>index.attachmentFiles().remove(fileId));
    } });
  const {ApplicationManagement}=loadEts('entry/src/main/ets/core/application/ApplicationManagement.ets',{
    '../workspace/WorkbenchModels':model,
    '../workspace/WorkbenchManagement':models['../core/workspace/WorkbenchManagement'],
    '../workspace/Onboarding':models['../core/workspace/Onboarding'],
    '../workspace/TerminalHandoff':models['../core/workspace/TerminalHandoff']
  });
  application.management = new ApplicationManagement({ ...context, async deleteSessions(ids,single) {
    index.store.stage(index.snapshot()); const history=dependencies['../app/WorkbenchHistory'].WorkbenchHistory;
    if(single) await history.deleteSession(index.store,ids[0],id=>index.attachmentFiles().remove(id));
    else await history.deleteSessions(index.store,ids,id=>index.attachmentFiles().remove(id));
    index.syncApplicationState(index.store.snapshot());
  } });
  const {ApplicationWorkspace}=loadEts('entry/src/main/ets/core/application/ApplicationWorkspace.ets',{
    '../forwarding/PortForwardRuntime':{PortForwardRuntime:{manager:()=>({list:()=>[]})}},
    '../workspace/TerminalRuntime':{TerminalRuntime:{manager:()=>dependencies['../core/ssh/SshRuntime'].SshRuntime.manager(),connect:(...args)=>dependencies['../core/ssh/SshRuntime'].SshRuntime.manager().connect(...args)}},
    '../agent/local/LocalAgentRuntime':dependencies['../core/agent/local/LocalAgentRuntime'],'../agent/AgentRuntime':dependencies['../core/agent/AgentRuntime'],
    '../workspace/WorkbenchModels':model,'../workspace/SessionDeletion':models['../core/workspace/SessionDeletion']
  });
  application.workspace = new ApplicationWorkspace({ ...context, beforeInput: () => {},
    files: location => ({ context: async () => ({ directory: location.directory, repositoryRoot: location.directory, branch: 'main' }),
      connectionState: () => ({ phase: 'ready' }), subscribe: () => () => {} }),
    workspace(task,host) {
    return dependencies['../features/workspace/service/WorkspaceRuntime'].WorkspaceRuntime.open({},host,model.workspaceKey(host.id,task.directory),task.directory);
  }, releaseTerminal:id=>calls.removedViews.push(id) });
  const {ApplicationSessions}=loadEts('entry/src/main/ets/core/application/ApplicationSessions.ets',{
    '@kit.ArkTS':dependencies['@kit.ArkTS'],'../agent/AgentRuntime':dependencies['../core/agent/AgentRuntime'],
    '../agent/local/LocalAgentRuntime':dependencies['../core/agent/local/LocalAgentRuntime'],'../workspace/WorkbenchModels':model,
    '../workspace/WorkbenchManagement':models['../core/workspace/WorkbenchManagement'],'../workspace/TaskAttachment':dependencies['../core/workspace/TaskAttachment'],
    '../workspace/SessionDeletion':models['../core/workspace/SessionDeletion']
  });
  application.sessions = new ApplicationSessions({ ...context,
    beforeInput: id => application.workspace.assertInputAvailable(index.tasks.find(task => task.id === id)),
    send: (task,operation,guard) => application.management.sendAndRemember(task,operation,true,guard) });
  const { ApplicationForks } = loadEts('entry/src/main/ets/core/application/ApplicationForks.ets', {
    '@kit.ArkTS':dependencies['@kit.ArkTS'], '../agent/AgentRuntime':dependencies['../core/agent/AgentRuntime'],
    '../agent/local/LocalAgentRuntime':dependencies['../core/agent/local/LocalAgentRuntime'],
    '../workspace/WorkbenchModels':model, '../workspace/WorkbenchManagement':models['../core/workspace/WorkbenchManagement'],
    '../workspace/TaskAttachment':dependencies['../core/workspace/TaskAttachment'], '../workspace/SessionDeletion':models['../core/workspace/SessionDeletion']
  });
  application.forks = new ApplicationForks({ ...context,
    beforeInput: id => application.workspace.assertInputAvailable(index.tasks.find(task => task.id === id)),
    removeAttachment: id => index.attachmentFiles().remove(id),
    send: (task,operation) => application.management.sendAndRemember(task,operation),
    selectSession: id => index.selectTask(index.tasks.find(task=>task.id===id)) });
  function flushTimers() {
    const pending = [...timers.values()]; timers.clear(); pending.forEach(callback => callback());
  }
  function open(state = fixture()) { index.applyState(state); index.ready = true; return state; }
  return { index, calls, storage, application, localManager, agentManager, manager, terminalStates, behavior, animations, flushTimers, open, voice };
}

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
    h => h.index.toggleWorkspace(), h => h.index.toggleToolFullscreen(), h => h.index.changeLayout('rail'),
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

test('closing the project chooser does not create a session or require a discard prompt', () => {
  const h = harness(); const state = h.open(); h.index.selectedTaskId = ''; h.index.openNewTask();
  assert.equal(h.index.newTaskPageOpen, true); h.index.closeCreationDialog();
  assert.equal(h.index.newTaskPageOpen, false); assert.equal(h.index.leaveConfirm, false);
  assert.deepEqual(plain(h.index.tasks), plain(state.tasks)); assert.deepEqual(h.calls.connects, []);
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

test('real Index never saves the initial empty snapshot while loading or after a failed load', async () => {
  const h = harness(); let rejectLoad;
  h.behavior.load = () => new Promise((_resolve, reject) => { rejectLoad = reject; });
  const pending = h.index.restore();
  h.index.workbenchForeground = false; h.index.onForegroundChanged();
  h.index.saveSoon(); h.flushTimers();
  assert.deepEqual(h.calls.saves, []);
  rejectLoad(Error('unreadable history')); await pending;
  assert.equal(h.index.ready, false); assert.match(h.index.loadError, /没有被覆盖/);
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
  h.index.changeLayout('rail'); assert.equal(h.index.railHidden, true);
  h.index.changeLayout('tools'); assert.equal(h.index.toolsOpen, false);
  h.index.changeLayout('tools'); assert.equal(h.index.railHidden, true);
  h.index.changeLayout('maximize'); assert.equal(h.index.chatVisible(), false);
  h.index.changeLayout('split'); assert.equal(h.index.chatVisible(), true);
  h.index.viewportWidth = 480; h.index.changeLayout('maximize');
  h.index.viewportWidth = 940; assert.equal(h.index.chatVisible(), false);
  h.index.changeLayout('split'); assert.equal(h.index.chatVisible(), true);
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(plain(h.index.workspaces.map(workspace => workspace.tabs)), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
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
  h.index.selectSettingsCategory('plugins');
  assert.equal(h.index.settingsEditors.accountsLeaveRequest, 1); assert.equal(h.index.activeSettingsPage(), 'accounts');
  assert.equal(typeof h.index.pendingNavigation, 'function');
  h.index.cancelPendingNavigation();
  assert.equal(h.index.activeSettingsPage(), 'accounts'); assert.equal(h.index.pendingNavigation, undefined);
  h.index.selectSettingsCategory('plugins');
  assert.equal(h.index.settingsEditors.accountsLeaveRequest, 2);
  h.index.finishPendingNavigation(); // Real component onLeaveAllowed callback.
  assert.equal(h.index.activeSettingsPage(), 'plugins');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId); assert.deepEqual(plain(h.index.workspaces), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.agentConnects, []); assert.deepEqual(h.calls.closes, []);
});

test('saving model accounts blocks exit and switching sessions until the editor reports idle', () => {
  const h = harness(); const state = h.open(); h.index.openAgentAccounts();
  h.index.settingsEditors.accountsEditorState = { dirty: true, busy: true };
  h.index.exitSettings(); h.index.selectTask(state.tasks[1]);
  assert.equal(h.index.selectedTaskId, state.tasks[0].id);
  assert.equal(h.index.activeSettingsPage(), 'accounts'); assert.equal(h.index.settingsEditors.accountsLeaveRequest, 0);
  assert.equal(h.index.pendingNavigation, undefined);
  assert.ok(h.calls.toasts.some(message => message.includes('正在保存')));
  h.index.settingsEditors.accountsEditorState = { dirty: false, busy: false };
  h.index.exitSettings(); assert.equal(h.index.settingsEditors.accountsLeaveRequest, 1);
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
      assert.equal(to >= 832 ? h.index.pinnedProjectsVisible() : h.index.taskDrawerVisible(), true);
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
test('first launch opens the real empty workbench without a separate landing page route', async () => {
  const h = harness(); await h.index.restore();
  assert.equal(h.index.ready, true); assert.equal(h.index.selectedTaskId, ''); assert.equal(h.index.toolsOpen, false);
  assert.equal('startPageOpen' in h.index, false); assert.equal(typeof h.index.showStartPage, 'undefined');
  assert.deepEqual(plain(h.index.settingsPages), []);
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

test('opening model settings resolves and closes a sidebar editor before its independent back flow', () => {
  const h = harness(); const state = h.open(); h.index.viewportWidth = 940;
  h.index.openProject(state.projects[0]); h.index.projectEditorState = { dirty: true, busy: false };
  h.index.openAgentAccounts(); assert.equal(h.index.projectLeaveRequest, 1);
  h.index.finishPendingNavigation(); assert.equal(h.index.activeSettingsPage(), 'accounts');
  assert.equal(h.index.projectPageOpen, false); assert.equal(h.index.sidebarFormOpen(), false);
  h.index.returnFromSettingsPage(); assert.equal(h.index.activeSettingsPage(), '');
  assert.equal(h.index.selectedTaskId, state.selectedTaskId);
});


test('explicit focus uses the entire width and exit restores the same split, project sidebar and terminal', () => {
  const h = harness(); const state = h.open();
  h.index.viewportWidth = 940; h.index.projectNavExpanded = true;
  h.index.changeLayout('split'); h.index.railHidden = true; h.index.splitRatio = 0.46;
  h.index.setDraft('unfinished request');
  const before = plain(h.index.workspaces), taskBefore = plain(h.index.task());
  assert.equal(h.index.pinnedProjectsVisible(), true);
  assert.equal(h.index.contentWidth(), 708);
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
  assert.equal(h.index.contentWidth(), 708); assert.equal(h.index.chatVisible(), true);
  assert.equal(h.index.pinnedProjectsVisible(), true); assert.equal(h.index.railHidden, true);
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
  for (const width of [400, 600, 831, 832, 940]) {
    h.index.viewportWidth = width; h.index.closeProjectNavigation();
    assert.equal(h.index.contentWidth(), width);
    h.index.changeLayout('projects');
    assert.equal(h.index.contentWidth(), width >= 832 ? width - 232 : width);
    assert.equal(h.index.pinnedProjectsVisible(), width >= 832);
    assert.equal(h.index.taskDrawerVisible(), width < 832);
    h.index.closeProjectNavigation(); h.index.toggleWorkspace();
    assert.equal(h.index.chatVisible(), true); assert.equal(h.index.toolsOpen, false);
    h.index.toggleWorkspace(); assert.equal(h.index.toolsOpen, true);
    assert.equal(h.index.chatVisible(), width >= 600); assert.equal(h.index.wideToolsMaximized, false);
  }
  assert.deepEqual(plain(h.index.workspaces), before);
  assert.equal(h.index.task().draft, 'keep composing'); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});

test('the empty narrow workspace can reopen projects and reach settings with no saved connection or task', async () => {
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
  assert.equal(h.index.task().title, '新会话'); assert.deepEqual(h.calls.connects, []);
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

test('creation preserves keyboard resize and form when backing out of the directory picker', () => {
  const h = harness(); h.open(); h.index.openProject(); h.index.onCreationDialogChanged();
  h.index.projectDirectoryOpen = true; h.index.projectDirectoryReady = true;
  h.index.updateViewportWidth(400); h.index.onBackPress();
  assert.equal(h.index.projectDirectoryBackRequest, 1); assert.equal(h.index.projectPageOpen, true);
  assert.equal(h.index.projectLeaveRequest, 0); assert.deepEqual(h.calls.keyboardModes, ['resize']);
  h.index.projectDirectoryOpen = false; h.index.closeCreationDialog(); h.index.finishPendingNavigation(); h.index.onCreationDialogChanged();
  assert.deepEqual(h.calls.keyboardModes, ['resize', 'offset']);
});

function terminalKeyboardHarness(local = false) {
  const state = fixture();
  if (local) state.tasks[0] = model.newGlobalTask();
  const task = state.tasks[0];
  state.selectedTaskId = task.id;
  state.workspaces[0] = model.addTool(model.newWorkspace(task.hostId, task.directory), 'terminal');
  state.workspaces[0].toolsVisible = true;
  const h = harness(); h.open(state);
  h.index.onFocusLayoutChanged();
  return h;
}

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

test('the unified new-session entry opens a hidden draft in the current environment and keeps global sessions global', async () => {
  const h = harness(); const state = h.open();
  h.index.tasks[0].messages = [{ id: 'first', role: 'user', text: 'Previous request', time: '10:00' }];
  h.index.openNewConversation();
  await settleCommands();
  const projectDraft = h.index.task();
  assert.equal(projectDraft.projectId, state.projects[0].id);
  assert.equal(h.index.creationDialogOpen(), false);
  assert.ok(!h.index.navigationRows().some(row => row.task?.id === projectDraft.id));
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
    if (busy === 'attachments') h.index.attachmentBusy = true;
    if (busy === 'picker') h.index.attachmentPicking = true;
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
  h.index.toggleProject(state.projects[0].id); h.index.workbenchForeground = true; h.index.onForegroundChanged();
  assert.ok(h.index.collapsedProjectIds.includes(state.projects[0].id));
  h.index.selectTask(state.tasks[1]);
  assert.ok(!h.index.collapsedHostIds.includes(state.hosts[0].id)); assert.ok(!h.index.collapsedProjectIds.includes(state.projects[1].id));
  assert.equal(h.index.navigationRevealId, 'task-' + state.tasks[1].id);
});

test('machine settings open the connection editor and return to the same workspace', () => {
  const h = harness(); const state = h.open(); const before = plain(h.index.snapshot());
  h.index.openHost(state.hosts[0]); assert.equal(h.index.hostEditor.id, state.hosts[0].id);
  assert.equal(h.index.activeSettingsPage(), 'host'); h.index.returnFromSettingsPage();
  assert.equal(h.index.settingsPages.length, 0); assert.deepEqual(plain(h.index.snapshot()), before);
  assert.deepEqual(h.calls.connects, []); assert.deepEqual(h.calls.closes, []);
});


test('pinned disclosure preserves the tree, current work and layout while saving only its collapse preference', () => {
  for (const width of [400, 940]) {
    const h = harness(); const state = h.open(); h.index.viewportWidth = width;
    h.index.openTaskDrawer(); h.index.restoreWorkspace(); h.index.setDraft('unfinished request');
    h.index.collapsedHostIds = [state.hosts[0].id]; h.index.collapsedProjectIds = [state.projects[1].id];
    h.index.splitRatio = 0.43; h.index.railHidden = true;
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
      assert.equal(h.index.splitRatio, 0.43); assert.equal(h.index.railHidden, true);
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
      h.index.openSettingsPage('plugins'); assert.equal(h.index.activeSettingsPage(), 'plugins');
      h.index.updateViewportWidth(to);
      if (exit === 'exit') {
        h.index.exitSettings(); assert.equal(h.index.settingsEditors.pluginsLeaveRequest, 1);
        h.index.finishPendingNavigation(); // Plugin editor authorizes departure after checking drafts.
      } else {
        for (let i = 0; i < 5 && h.index.settingsPages.length > 0; i++) h.index.returnFromSettingsPage();
      }
      assert.equal(h.index.settingsPages.length, 0); assert.equal(h.index.pinnedCollapsed, collapsed);
      assert.equal(h.index.pinnedProjectsVisible() || h.index.taskDrawerVisible(), visible);
      assert.equal(h.index.pinnedProjectsVisible(), visible && to >= 832);
      assert.equal(h.index.taskDrawerVisible(), visible && to < 832);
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

test('session entry requests one resume opportunity but repeated Watch property-name calls do not', () => {
  const h = harness(); const state = h.open();
  h.index.onSelectedTaskChanged('selectedTaskId');
  assert.equal(h.calls.agentEnsures.length, 1);
  assert.equal(h.calls.agentEnsures[0][0].id, state.selectedTaskId);
  assert.equal(h.calls.agentEnsures[0][2], true, 'first entry may recover a previously detached connection');
  for (const value of [undefined, false, 'selectedTaskId', 'true']) h.index.onSelectedTaskChanged(value);
  assert.deepEqual(h.calls.agentEnsures.slice(1).map(args => args[2]), [false, false, false, false]);
  h.index.selectedTaskId = state.tasks[1].id; h.index.onSelectedTaskChanged('selectedTaskId');
  assert.equal(h.calls.agentEnsures.at(-1)[0].id, state.tasks[1].id); assert.equal(h.calls.agentEnsures.at(-1)[2], true);
  h.index.onSelectedTaskChanged(); assert.equal(h.calls.agentEnsures.at(-1)[2], false);
});

test('foreground explicitly resumes only a ready selected session and ordinary updates do not impersonate resume', () => {
  const h = harness(); h.open(); h.index.onSelectedTaskChanged(); h.calls.agentEnsures.length = 0;
  h.index.workbenchForeground = false; h.index.onForegroundChanged();
  assert.deepEqual(h.calls.agentEnsures, []);
  h.index.workbenchForeground = true; h.index.onForegroundChanged();
  assert.equal(h.calls.agentEnsures.length, 1); assert.equal(h.calls.agentEnsures[0][2], true);
  h.index.onSelectedTaskChanged('selectedTaskId'); assert.equal(h.calls.agentEnsures.at(-1)[2], false);
  h.index.ready = false; h.index.onForegroundChanged(); assert.equal(h.calls.agentEnsures.length, 2);
});

test('automatic entry skips empty, unavailable and removed host sessions', () => {
  for (const situation of ['not-ready', 'no-task', 'missing-host', 'removed-host']) {
    const h = harness(); h.open();
    if (situation === 'not-ready') h.index.ready = false;
    if (situation === 'no-task') h.index.selectedTaskId = '';
    if (situation === 'missing-host') h.index.hosts = [];
    if (situation === 'removed-host') h.index.hosts[0].removed = true;
    h.index.onSelectedTaskChanged(true);
    assert.deepEqual(h.calls.agentEnsures, [], situation);
  }
});

function agentViewFixture(taskId) {
  return { taskId, connected: true, busy: false, status: '就绪', error: '', accountId: 'account', tools: [],
    sshState: { phase: 'ready', requiresInteraction: false },
    snapshot: { sessionId: taskId, status: 'idle', activeRunId: '', latestSeq: 2, messages: [
      { id: 'prompt', role: 'user', text: 'Question', runId: 'run', createdAt: '2026-09-13T02:00:00Z' },
      { id: 'reply', role: 'assistant', text: 'Answer A', content: [{ type: 'text', text: 'Answer A' }], status: 'completed', runId: 'run', createdAt: '2026-09-13T02:01:00Z' }
    ] } };
}

test('replayed Agent snapshots update transient connection UI without replacing tasks or saving workbench history', () => {
  const h = harness(); h.open(); const view = agentViewFixture(h.index.selectedTaskId);
  h.index.onAgentView(view); h.flushTimers(); h.calls.saves.length = 0;
  const tasks = h.index.tasks, task = h.index.task(), messages = task.messages;
  for (const phase of ['connecting', 'verify', 'auth', 'bootstrap', 'ready']) {
    const update = { ...plain(view), status: phase, busy: phase !== 'ready', connected: phase === 'ready',
      sshState: { phase, requiresInteraction: false } };
    h.index.onAgentView(update); h.flushTimers();
    assert.equal(h.index.agentView, update);
    assert.equal(h.index.tasks, tasks); assert.equal(h.index.task(), task); assert.equal(h.index.task().messages, messages);
    assert.deepEqual(h.calls.saves, []);
  }
  const transportOnly = { ...view, snapshot: undefined, status: '正在恢复连接' };
  h.index.onAgentView(transportOnly); h.flushTimers();
  assert.equal(h.index.agentView, transportOnly); assert.equal(h.index.tasks, tasks); assert.deepEqual(h.calls.saves, []);
});

test('a changed Agent snapshot persists once, whereas subsequent clones do not repeatedly write the same history', () => {
  const h = harness(); h.open(); const view = agentViewFixture(h.index.selectedTaskId);
  h.index.onAgentView(view); h.flushTimers(); h.calls.saves.length = 0;
  const original = h.index.task();
  view.snapshot.messages[0].text = 'Question revised';
  view.snapshot.messages[1].text = 'Answer B';
  h.index.onAgentView(view); h.flushTimers();
  assert.notEqual(h.index.task(), original); assert.equal(h.calls.saves.length, 1);
  assert.equal(h.index.task().messages.at(-1).text, 'Answer B');
  const revised = h.index.task();
  for (let index = 0; index < 3; index++) { h.index.onAgentView(plain(view)); h.flushTimers(); }
  assert.equal(h.index.task(), revised); assert.equal(h.calls.saves.length, 1);
});

test('background-task snapshots preserve the selected connection view and unknown task snapshots do nothing', () => {
  const h = harness(); const state = h.open();
  const selected = agentViewFixture(state.selectedTaskId); h.index.onAgentView(selected); h.flushTimers();
  const background = agentViewFixture(state.tasks[1].id); h.index.onAgentView(background); h.flushTimers();
  assert.equal(h.index.agentView, selected); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.equal(h.index.tasks.find(task => task.id === state.tasks[1].id).messages.at(-1).text, 'Answer A');
  h.calls.saves.length = 0; const tasks = h.index.tasks;
  h.index.onAgentView(agentViewFixture('deleted-task')); h.flushTimers();
  assert.equal(h.index.tasks, tasks); assert.equal(h.index.agentView, selected); assert.deepEqual(h.calls.saves, []);
});

test('authentication visibility depends only on explicit interaction state', () => {
  const h = harness(); h.open();
  for (const phase of ['idle', 'connecting', 'verify', 'auth', 'ready', 'error']) {
    for (const credentialBusy of [false, true]) {
      for (const explicit of [false, true, undefined]) {
        h.index.agentView.sshState = { phase, credentialBusy, requiresInteraction: explicit };
        assert.equal(h.index.agentNeedsInteraction(), explicit === true,
          JSON.stringify({ phase, credentialBusy, explicit }));
      }
    }
  }
});

test('the chat component remains mounted when authentication visibility changes', () => {
  // ArkUI views are not executed by the controller harness. Assert the concrete parent-child topology
  // so restoring a phase-based conditional around ConversationPane cannot reset its scroller again.
  assert.match(source, /Column\(\)\s*\{\s*ConversationPane\(\{/);
  const start = source.indexOf('ConversationPane({');
  const end = source.indexOf("}.id('workbench-chat-pane')", start);
  assert.ok(start > 0 && end > start);
  const chat = source.slice(start, end);
  assert.match(chat, /\.visibility\(this\.agentNeedsInteraction\(\) \? Visibility\.None : Visibility\.Visible\)/);
  assert.match(chat, /if \(this\.agentNeedsInteraction\(\)\) this\.agentAuthentication\(\)/);
  assert.equal((chat.match(/ConversationPane\(/g) ?? []).length, 1);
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


function beginToolSlide(h) {
  h.open(); h.index.viewportWidth = 940; h.index.projectNavExpanded = true;
  h.index.setToolsVisible(true); h.index.beginSplitResize();
  return h.index.contentWidth() - 1 - 308 - h.index.dragStart;
}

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


test('repeated new-session clicks and fold changes reuse the unsent draft without publishing a sidebar row', async () => {
  const h = harness(); const state = h.open(); const taskId = state.selectedTaskId;
  h.index.setDraft('草稿不会因为折叠丢失');
  const workspace = h.index.workspace(); const taskCount = h.index.tasks.length;
  for (const width of [390, 940, 680, 390, 1200]) {
    h.index.updateViewportWidth(width); h.index.openNewTask();
    await settleCommands();
    assert.equal(h.index.selectedTaskId, taskId); assert.equal(h.index.tasks.length, taskCount);
    assert.equal(h.index.task().draft, '草稿不会因为折叠丢失');
    assert.ok(!h.index.navigationRows().some(row => row.task?.id === taskId));
    assert.equal(h.index.navigationRevealId, 'project-' + state.projects[0].id);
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
  assert.ok(!h.index.navigationRows().some(row => row.task?.id === state.selectedTaskId));
  h.index.openNewTask(); await settleCommands(); assert.equal(h.index.selectedTaskId, state.selectedTaskId);
  assert.equal(h.index.tasks.length, state.tasks.length);
});

test('a rejected first send preserves the hidden draft; the accepted turn publishes it only once', async () => {
  const h = harness(); h.open(); h.index.setDraft('第一条问题');
  const original = h.index.task(); const count = h.index.tasks.length;
  h.behavior.agentSend = async () => { throw Error('暂时无法发送'); };
  await h.index.send();
  assert.equal(h.index.task().draft, '第一条问题'); assert.ok(!h.index.navigationRows().some(row => row.task?.id === original.id));
  const view = { ...agentViewFixture(original.id), acceptedPrompt: '第一条问题' };
  view.snapshot.messages[0].text = '第一条问题';
  h.index.onAgentView(view); h.index.onAgentView(view);
  assert.equal(h.index.tasks.length, count); assert.equal(h.index.tasks[0].id, original.id);
  assert.equal(h.index.navigationRows().filter(row => row.kind === 'task' && row.task?.id === original.id).length, 1);
  assert.equal(h.index.navigationRows().filter(row => row.kind === 'recent-task' && row.task?.id === original.id).length, 1);
  assert.equal(h.index.navigationRevealId, 'task-' + original.id); assert.equal(h.index.task().draft, '');
  h.index.openNewTask();
  await settleCommands();
  assert.notEqual(h.index.selectedTaskId, original.id); assert.equal(h.index.tasks.length, count + 1);
  assert.equal(h.index.navigationRows().filter(row => row.kind === 'task').length, 1);
});

function uploadFixture(h, { pauseSelection = false } = {}) {
  const state = h.open(); const origin = h.index.task();
  const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
  const file = { id: '11111111-1111-4111-a111-111111111111', name: 'sample.txt', size: 3,
    transferred: 0, status: 'uploading', error: '', remotePath: '', target: attachments.attachmentTarget(state.hosts[0], origin.directory) };
  let finish, select; const gate = new Promise(resolve => { finish = resolve; });
  const selection = new Promise(resolve => { select = resolve; }); const calls = { uploads: [], removed: [], closes: 0 };
  h.index.attachmentService = {
    select: async () => pauseSelection ? selection : ['file://sample'], prepare: async () => ({ ...file }),
    async remove(id) { calls.removed.push(id); },
    connection(host) { calls.host = host; return { subscribe: () => () => {}, close() { calls.closes++; finish(); } }; },
    async upload(_connection, file, progress, cancelled) {
      calls.uploads.push({ file, cancelled }); progress(1); await gate;
      if (cancelled()) throw Error('cancelled'); progress(3); return '/remote/files/sample.txt';
    }
  };
  return { origin, state, file, calls, finish, select };
}

test('file picker and upload remain bound to the original conversation through navigation and fold changes', async () => {
  const h = harness(); const u = uploadFixture(h, { pauseSelection: true });
  const adding = h.index.addAttachments();
  h.index.selectedTaskId = u.state.tasks.find(task => task.id !== u.origin.id).id;
  h.index.updateViewportWidth(400); h.index.updateViewportWidth(940);
  u.select(['file://sample']);
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  assert.equal(h.index.task().attachments, undefined);
  h.index.setDraft('other conversation'); u.finish(); await adding;
  const original = h.index.tasks.find(task => task.id === u.origin.id);
  assert.equal(original.attachments[0].status, 'ready'); assert.equal(original.attachments[0].remotePath, '/remote/files/sample.txt');
  assert.equal(h.index.task().draft, 'other conversation'); assert.equal(h.index.task().attachments, undefined);
  assert.equal(u.calls.closes, 1);
});

test('removing an uploading file prevents late progress or completion from restoring it', async () => {
  const h = harness(); const u = uploadFixture(h); const adding = h.index.addAttachments();
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  h.index.removeAttachment(u.file.id); u.finish(); await adding;
  assert.deepEqual(plain(h.index.task().attachments), []); assert.deepEqual(u.calls.removed, [u.file.id]);
});

test('background interruption makes uploads retryable without closing workspace or Agent sessions', async () => {
  const h = harness(); const u = uploadFixture(h); const adding = h.index.addAttachments();
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  h.index.workbenchForeground = false; h.index.onForegroundChanged(); await adding;
  assert.equal(h.index.task().attachments[0].status, 'error'); assert.equal(h.index.attachmentBusy, false);
  assert.deepEqual(h.calls.agentDisconnects, []); assert.deepEqual(h.calls.closes, []);
});

test('changing a saved machine during upload rejects late completion instead of associating an old path', async () => {
  const h = harness(); const u = uploadFixture(h); const adding = h.index.addAttachments();
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  h.index.hosts = h.index.hosts.map(host => ({ ...host, hostname: 'another-machine.local' }));
  u.finish(); await adding; assert.equal(h.index.task().attachments[0].status, 'error');
  assert.equal(h.index.task().attachments[0].remotePath, '');
});

test('photo selection carries vision metadata to the original task through navigation', async () => {
  const h = harness(); const u = uploadFixture(h, { pauseSelection: true });
  const service = h.index.attachmentService; let strict;
  service.selectImages = service.select;
  service.prepare = async (_uri, _target, imagesOnly) => { strict = imagesOnly; return { ...u.file, name: 'photo.png', mimeType: 'image/png' }; };
  const adding = h.index.addAttachments(true);
  h.index.selectedTaskId = u.state.tasks.find(task => task.id !== u.origin.id).id;
  h.index.updateViewportWidth(400); u.select(['photo://selected']);
  while (!u.calls.uploads.length) await new Promise(resolve => setImmediate(resolve));
  u.finish(); await adding;
  assert.equal(strict, true); assert.equal(h.index.task().attachments, undefined);
  const original = h.index.tasks.find(task => task.id === u.origin.id);
  assert.equal(original.attachments[0].mimeType, 'image/png'); assert.equal(original.attachments[0].status, 'ready');
});

test('combined photo limit rejects the new photo before upload and preserves existing attachments', async () => {
  const h = harness(); const u = uploadFixture(h); const service = h.index.attachmentService;
  const large = 20 * 1024 * 1024;
  h.index.task().attachments = [{ ...u.file, id: '22222222-2222-4222-a222-222222222222', size: large, transferred: large,
    status: 'ready', mimeType: 'image/png', remotePath: '/remote/existing.png' }];
  service.selectImages = service.select;
  service.prepare = async () => ({ ...u.file, size: large, name: 'large.png', mimeType: 'image/png' });
  await h.index.addAttachments(true);
  assert.equal(h.index.task().attachments.length, 1); assert.deepEqual(u.calls.uploads, []);
  assert.deepEqual(u.calls.removed, [u.file.id]); assert.match(h.calls.toasts.at(-1), /32 MB/);
});

test('restored queued images preserve draft text, use the task location and deduplicate references', () => {
  const h = harness(); h.open(); const task = h.index.task(); task.draft = 'Existing draft';
  const image = { path: '/remote/photo.png', mimeType: 'image/png' };
  const prompt = 'Describe this image\n\nUploaded files (absolute paths on the current machine):\n' + JSON.stringify({ name: 'photo.png', path: image.path });
  const entry = { requestId: 'cancelled-image', status: 'cancelled', prompt, images: [image] };
  h.index.restoreQueuedImages(entry);
  assert.equal(h.index.task().draft, 'Existing draft\n\nDescribe this image');
  assert.equal(h.index.task().attachments.length, 1);
  assert.equal(h.index.task().attachments[0].mimeType, image.mimeType);
  assert.equal(h.index.task().attachments[0].status, 'ready');
  const target = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets').attachmentTarget(h.index.host(), task.directory);
  assert.equal(h.index.task().attachments[0].target, target);
  h.index.restoreQueuedImages(entry); assert.equal(h.index.task().attachments.length, 1);
  assert.deepEqual(h.calls.agentSends, []);
});

test('restoring too many queued images keeps the whole current draft unchanged', () => {
  const h = harness(); h.open(); h.index.task().draft = 'Keep me';
  h.index.task().attachments = Array.from({ length: 10 }, (_, i) => ({ id: 'existing-' + i, remotePath: '/existing/' + i }));
  const before = plain(h.index.task());
  h.index.restoreQueuedImages({ prompt: 'New request', images: [{ path: '/new.png', mimeType: 'image/png' }] });
  assert.deepEqual(plain(h.index.task()), before); assert.match(h.calls.toasts.at(-1), /10/);
});


test('global session works with zero machines, reuses its hidden draft, and sends through the phone runtime', async () => {
  const h = harness(); h.open(model.emptyWorkbench()); h.index.openGlobalTask(); await settleCommands();
  const id = h.index.selectedTaskId; assert.ok(id.startsWith('global-')); assert.equal(h.index.tasks.length,1);
  h.index.onSelectedTaskChanged(); h.index.setDraft('管理项目',id); h.index.openGlobalTask(); await settleCommands();
  assert.equal(h.index.selectedTaskId,id); assert.equal(h.index.task().draft,'管理项目');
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

test('plugin navigation uses editor authorization and busy state before changing settings routes',()=>{
 const h=harness();h.open();h.index.openSettings();h.index.openSettingsPage('plugins');h.index.openSettingsPage('plugin-proxy');
 h.index.settingsEditors.pluginsEditorState={dirty:true,busy:false};h.index.selectSettingsCategory('accounts');
 assert.equal(h.index.activeSettingsPage(),'plugin-proxy');assert.equal(h.index.settingsEditors.pluginsLeaveRequest,1);
 h.index.cancelPendingNavigation();assert.equal(h.index.activeSettingsPage(),'plugin-proxy');
 h.index.selectSettingsCategory('accounts');h.index.finishPendingNavigation();assert.equal(h.index.activeSettingsPage(),'accounts');
 h.index.openSettingsPage('plugin-proxy');h.index.settingsEditors.pluginsEditorState={dirty:false,busy:true};h.index.exitSettings();
 assert.equal(h.index.activeSettingsPage(),'plugin-proxy');h.index.settingsEditors.pluginsEditorState={dirty:false,busy:false};
 h.index.onBackPress();assert.equal(h.index.settingsEditors.pluginsBack,1);assert.equal(h.index.activeSettingsPage(),'plugin-proxy');
});


test('instructions navigation delegates to its editor instead of showing the generic saving toast',()=>{
 const h=harness();h.open();h.index.openAgentAccounts();h.index.settingsPages=['agents'];
 for(const busy of [false,true]){
  h.index.settingsEditors.instructionsEditorState={dirty:true,busy};
  const before=h.index.settingsEditors.instructionsLeaveRequest;
  h.index.selectSettingsCategory('plugins');
  assert.equal(h.index.settingsEditors.instructionsLeaveRequest,before+1);
  assert.equal(h.index.activeSettingsPage(),'agents');assert.equal(h.calls.toasts.length,0);
  h.index.cancelPendingNavigation();
 }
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

test('ports are a persistent tool destination and system back delegates to its editor without closing terminals', async () => {
  const h = harness(); h.open(); const before = h.index.workspace().tabs.filter(tab => tab.kind === 'terminal').length;
  await h.index.openTool('ports'); const portsId = h.index.workspace().activeTabId;
  h.index.portForwardDrafts.begin(h.index.host().id, 'draft'); h.index.portForwardDrafts.update(h.index.host().id, { targetPort: '3000' });
  h.index.updateViewportWidth(320); h.index.updateViewportWidth(1000);
  assert.equal(h.index.workspace().activeTabId, portsId); assert.equal(h.index.portForwardDrafts.get(h.index.host().id).targetPort, '3000');
  assert.equal(h.index.onBackPress(), true); assert.equal(h.index.portForwardDrafts.backRequest, 1); assert.equal(h.index.toolsOpen, true);
  assert.equal(h.index.workspace().tabs.filter(tab => tab.kind === 'terminal').length, before); assert.deepEqual(h.calls.closes, []);
});

test('explicit terminal entry requests focus once per click, while tool changes and typing cancel a pending request', async () => {
  const h=harness();const state=h.open();const before=plain(h.index.tasks);
  await h.index.openTool('terminal',true);const id=h.index.workspace().activeTabId;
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


test('permanent archive deletion removes remote history before local data and keeps shared attachments', async () => {
  const h = harness(); const state = h.open(); const task = state.tasks[0]; task.archived = true;
  task.attachments = [{ id: 'only-here' }, { id: 'shared' }];
  task.forkDraft = { originalAttachments: [{ id: 'fork-only' }] };
  state.tasks[1].attachments = [{ id: 'shared' }];
  state.workspaces[0].tabs.push({ id: 'archive-terminal', kind: 'terminal' });
  const order = [];
  h.agentManager.deleteRemoteSession = async value => { assert.equal(value.id, task.id); order.push('remote'); };
  h.agentManager.eraseLocalHistory = id => { assert.equal(id, task.id); order.push('local'); };
  h.index.attachmentService = { remove: async id => { order.push(id); } };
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
  h.index.attachmentService = { remove: async () => { assert.fail('Attachments must remain'); } };
  await h.index.deleteArchivedSession(task.id);
  assert.match(h.index.archiveError, /SSH unavailable/);
  assert.equal(h.index.sessionActionBusy, false);
  assert.ok(h.index.store.snapshot().tasks.some(item => item.id === task.id));
  assert.equal(h.calls.saves.length, 1); assert.equal(h.index.store.snapshot().tasks.find(item => item.id === task.id).deletion.stage, 'remote_pending');
  assert.deepEqual(h.calls.closes, []); assert.deepEqual(h.calls.removedViews, []);
});

function startedRecentFixture() {
  const state = fixture();
  state.tasks.forEach((task, i) => { task.messages = [{ id: 'u-' + i, role: 'user', text: 'Question', time: '10:00' }]; task.draft = 'Keep draft ' + i; });
  return state;
}

test('background activity stays on existing session rows and completion does not steal selection or reorder recent visits', () => {
  const h = harness(), state = h.open(startedRecentFixture()); h.index.selectTask(state.tasks[0]);
  const id = state.tasks[1].id, view = agentViewFixture(id), recent = plain(h.index.recentTaskIds);
  view.snapshot.status = 'running'; view.snapshot.activeRunId = 'run';
  h.index.onAgentView(view); assert.equal(h.index.sessionActivities.find(entry => entry.taskId === id).state, 'running');
  const active = h.index.sessionActivities; h.index.onAgentView(plain(view)); assert.equal(h.index.sessionActivities, active);
  const before = h.index.tasks;
  h.index.onAgentView({ ...view, snapshot: undefined, connected: false, status: 'Disconnected' });
  assert.equal(h.index.tasks, before); assert.equal(h.index.sessionActivities.find(entry => entry.taskId === id).state, 'syncing');
  assert.ok(h.index.navigationRows().some(row => row.id === 'task-' + id));
  assert.equal(h.index.navigationRows().some(row => row.kind === 'active' || row.kind === 'active-task'), false);
  h.index.onAgentView(agentViewFixture(id));
  assert.equal(h.index.tasks.find(task => task.id === id).unreadReplyId, 'agent-reply');
  assert.ok(h.index.navigationRows().some(row => row.id === 'task-' + id));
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

function sendSortFixture() {
  const state = startedRecentFixture(), first = state.tasks[0];
  state.tasks[0].pinned = true;
  Object.assign(state.tasks[1], { projectId: first.projectId, project: first.project, locationId: first.locationId,
    directory: first.directory, pinned: true });
  return state;
}
function orderedSidebarTasks(index, kind = 'task') {
  return plain(index.navigationRows().filter(row => row.kind === kind).map(row => row.task.id));
}

test('successful explicit sends reorder only main session views; visits and background answers leave main and pins alone', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks, originalIds = state.tasks.map(task => task.id);
  h.index.selectTask(b); await h.index.send();
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]); assert.deepEqual(orderedSidebarTasks(h.index, 'pinned-task'), originalIds);
  assert.deepEqual(plain(h.index.tasks.map(task => task.id)), originalIds, 'sorting must not mutate the backing array');
  const workspaces = plain(h.index.workspaces), messages = h.index.tasks.find(task => task.id === b.id).messages;
  h.index.selectTask(a); assert.equal(h.index.recentTaskIds[0], a.id);
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]);
  h.index.onAgentView(agentViewFixture(a.id));
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]); assert.deepEqual(orderedSidebarTasks(h.index, 'pinned-task'), originalIds);
  assert.equal(h.index.tasks.find(task => task.id === b.id).messages, messages);
  assert.deepEqual(plain(h.index.workspaces), workspaces); assert.deepEqual(h.calls.closes, []);
  h.index.setDraft('Another explicit question'); await h.index.send();
  assert.deepEqual(orderedSidebarTasks(h.index), [a.id, b.id]); assert.deepEqual(orderedSidebarTasks(h.index, 'pinned-task'), originalIds);
});

test('concurrent sends use click order rather than reply arrival and a late acknowledgement preserves newer drafts/history', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  let finishA; h.behavior.agentSend = async task => { if (task.id === a.id) await new Promise(resolve => { finishA = resolve; }); };
  const sendingA = h.index.send(); h.index.setDraft('Do not erase this newer draft');
  h.index.onAgentView(agentViewFixture(a.id));
  h.index.selectTask(b); await h.index.send(); const recent = plain(h.index.recentTaskIds);
  finishA(); await sendingA;
  assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]); assert.deepEqual(plain(h.index.recentTaskIds), recent);
  const currentA = h.index.tasks.find(task => task.id === a.id);
  assert.equal(currentA.lastSentOrder, 1); assert.equal(h.index.task().lastSentOrder, 2);
  assert.equal(currentA.draft, 'Do not erase this newer draft'); assert.equal(currentA.unreadReplyId, 'agent-reply');
  assert.equal(currentA.messages.at(-1).text, 'Answer A'); assert.equal(h.index.selectedTaskId, b.id);
});

test('failed and empty sends do not manufacture successful-send order, while attachment-only sends count', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  a.lastSentOrder = 10; h.index.selectTask(b); h.behavior.agentSend = async () => { throw Error('offline'); };
  await h.index.send(); assert.deepEqual(orderedSidebarTasks(h.index), [a.id, b.id]);
  assert.equal(h.index.task().lastSentOrder, undefined); assert.equal(h.index.task().draft, b.draft);
  h.behavior.agentSend = async () => {}; h.index.setDraft(''); await h.index.send();
  assert.equal(h.index.task().lastSentOrder, undefined);
  h.index.updateTask({ ...h.index.task(), attachments: [{ id: 'file', status: 'ready', remotePath: '/tmp/file' }] });
  await h.index.send(); assert.ok(h.index.task().lastSentOrder > 10); assert.deepEqual(orderedSidebarTasks(h.index), [b.id, a.id]);
});

test('queued steering/follow-up messages update main order without changing this run start; global sends share the same sequence', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  const active = agentViewFixture(a.id); active.snapshot.status = 'running'; active.snapshot.activeRunId = 'run';
  h.index.onAgentView(active); const began = h.index.task().agentRunStartedAt;
  h.agentManager.view = () => active;
  h.agentManager.enqueue = async () => {};
  await h.index.enqueueAgent('steer'); const firstOrder = h.index.task().lastSentOrder;
  assert.ok(firstOrder > 0); assert.equal(h.index.task().agentRunStartedAt, began);
  await h.index.enqueueAgent('followUp'); assert.ok(h.index.task().lastSentOrder > firstOrder);
  assert.equal(h.index.task().agentRunStartedAt, began);
  const global = { ...model.newGlobalTask(), draft: 'Phone work', messages: [{ id: 'u-global', role: 'user', text: 'Earlier', time: '' }] };
  h.index.tasks = h.index.tasks.concat([global]); h.index.selectTask(global); h.localManager.open(global); await h.index.send();
  assert.ok(h.index.task().lastSentOrder > h.index.tasks.find(task => task.id === a.id).lastSentOrder);
  assert.equal(h.calls.localSends.length, 1); assert.equal(h.index.tasks.find(task => task.id === b.id).lastSentOrder, undefined);
});

test('fold/settings/restart retain independent sorting and a restarted counter continues above all persisted send orders', async () => {
  const h = harness(true), state = h.open(sendSortFixture()), [a, b] = state.tasks;
  a.lastSentOrder = 41; h.index.selectTask(b); await h.index.send();
  assert.equal(h.index.task().lastSentOrder, 42);
  const before = plain(h.index.snapshot());
  for (const width of [320, 1000, 390, 900]) h.index.updateViewportWidth(width);
  h.index.openSettings(); h.index.exitSettings(); assert.deepEqual(plain(h.index.snapshot()), before);
  const restored = harness(true); restored.behavior.load = async () => before; await restored.index.restore();
  assert.deepEqual(orderedSidebarTasks(restored.index), [b.id, a.id]);
  assert.deepEqual(orderedSidebarTasks(restored.index, 'pinned-task'), [a.id, b.id]);
  restored.index.selectTask(restored.index.tasks.find(task => task.id === a.id)); await restored.index.send();
  assert.equal(restored.index.task().lastSentOrder, 43); assert.deepEqual(orderedSidebarTasks(restored.index), [a.id, b.id]);
  assert.deepEqual(h.calls.closes, []); assert.deepEqual(restored.calls.closes, []);
});

test('late successful sends cannot resurrect removed sessions, rank an archived task or cross a restore generation', async () => {
  for (const change of ['remove', 'archive', 'restore']) {
    const h = harness(true), state = h.open(sendSortFixture()), id = state.selectedTaskId;
    let finish; h.behavior.agentSend = async () => new Promise(resolve => { finish = resolve; });
    const sending = h.index.send(); await settleCommands();
    if (change === 'remove') h.index.tasks = h.index.tasks.filter(task => task.id !== id);
    if (change === 'archive') h.index.tasks.find(task => task.id === id).archived = true;
    if (change === 'restore') h.index.restoreGeneration++;
    const before = plain(h.index.tasks); finish(); await sending;
    assert.deepEqual(plain(h.index.tasks), before, change);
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
  assert.ok(!h.index.navigationRows().some(row => row.kind === 'recent-task' && row.task.id === global.id));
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

test('a late created session stays saved while a newer session selection and project editor keep their state', async () => {
  for (const global of [false, true]) {
    const h = harness(), state = h.open();
    state.tasks.forEach(task => { task.messages = [{ id: 'earlier-user', role: 'user', text: 'Earlier', time: '' }]; });
    const create = h.application.management.createSession.bind(h.application.management);
    let finish, createdId;
    h.application.management.createSession = async (...args) => {
      const task = await create(...args); createdId = task.id;
      await new Promise(resolve => { finish = resolve; }); return task;
    };
    const pending = global ? h.index.createGlobalTask() : h.index.createTask(state.projects[0].id);
    await settleCommands(); assert.ok(finish); assert.ok(h.index.tasks.some(task => task.id === createdId));
    h.index.selectTask(h.index.tasks.find(task => task.id === state.tasks[1].id));
    h.index.openProject(state.projects[1]); h.index.projectDraft = { ...h.index.projectDraft, name: 'New editor draft' };
    finish(); await pending;
    assert.equal(h.index.selectedTaskId, state.tasks[1].id); assert.equal(h.index.projectPageOpen, true);
    assert.equal(h.index.projectDraft.name, 'New editor draft'); assert.ok(h.index.tasks.some(task => task.id === createdId));
  }
});

test('late session creation cannot navigate across restore or background and the latest creation intent wins', async () => {
  for (const invalidate of ['restore', 'background', 'newCreation']) {
    const h = harness(), state = h.open();
    state.tasks.forEach(task => { task.messages = [{ id: 'earlier-user', role: 'user', text: 'Earlier', time: '' }]; });
    const create = h.application.management.createSession.bind(h.application.management);
    let finish, createdId, first = true;
    h.application.management.createSession = async (...args) => {
      const task = await create(...args);
      if (first) { first = false; createdId = task.id; await new Promise(resolve => { finish = resolve; }); }
      return task;
    };
    const pending = h.index.createGlobalTask(); await settleCommands();
    if (invalidate === 'restore') h.index.restoreGeneration++;
    if (invalidate === 'background') h.index.workbenchForeground = false;
    if (invalidate === 'newCreation') await h.index.createTask(state.projects[1].id);
    const selected = h.index.selectedTaskId; finish(); await pending;
    assert.equal(h.index.selectedTaskId, selected, invalidate); assert.ok(h.index.tasks.some(task => task.id === createdId));
  }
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
