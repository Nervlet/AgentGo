/** Real Index controller wired to in-memory runtimes; shared by the workbench navigation tests. */
import { beforeEach } from 'node:test';
import { memorySettingsDrafts } from '../helpers/settings-drafts-harness.mjs';
export const settingsDrafts = memorySettingsDrafts();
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

export const model = loadEts('entry/src/main/ets/core/workspace/WorkbenchModels.ets');
export const workbenchBrowser = loadEts('entry/src/main/ets/core/browser/LocalBrowserRuntime.ets', {
  '@kit.ArkTS': { url: { URL } }, '@kit.BasicServicesKit': { deviceInfo: { deviceType: '2in1', distributionOSApiVersion: 260001 } }
}, { canIUse: () => true, setTimeout });
export const source = readFileSync(new URL('../../entry/src/main/ets/pages/Index.ets', import.meta.url), 'utf8');
export const compiled = compileArkUIController(source, 'Index');
export const plain = value => JSON.parse(JSON.stringify(value));
export const settleCommands = () => new Promise(resolve => setImmediate(resolve));
export const observed = { Observed: value => value };
export const hostEditorModel = loadEts('entry/src/main/ets/features/settings/model/HostEditorState.ets', {
  '../../../core/storage/SettingsDrafts': { SettingsDrafts: settingsDrafts },
  '../../../core/application/ApplicationHosts': applicationHosts,
  '../../../core/ssh/HostProfile': loadEts('entry/src/main/ets/core/ssh/HostProfile.ets')
}, observed);
export const settingsEditorModel = loadEts('entry/src/main/ets/features/settings/model/SettingsEditorState.ets', { './SettingsNavigation': loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets') }, observed);
export const models = {
  '../features/workbench/model/TerminalDock': loadEts('entry/src/main/ets/features/workbench/model/TerminalDock.ets'),
  '../features/workbench/model/TaskToolTabs': loadEts('entry/src/main/ets/features/workbench/model/TaskToolTabs.ets', {
    '../../../core/workspace/WorkbenchModels': model
  }),
  '../core/browser/SessionBrowserTabs': loadEts('entry/src/main/ets/core/browser/SessionBrowserTabs.ets'),
  '../features/chat/model/SideChat': loadEts('entry/src/main/ets/features/chat/model/SideChat.ets'),
  '../shared/model/ComponentMetrics': loadEts('entry/src/main/ets/shared/model/ComponentMetrics.ets'),
  '../core/storage/SettingsDrafts': { SettingsDrafts: settingsDrafts },
  '../features/workspace/model/PortForwardPanelState': loadEts('entry/src/main/ets/features/workspace/model/PortForwardPanelState.ets', {
    '../../../core/forwarding/PortForwarding': loadEts('entry/src/main/ets/core/forwarding/PortForwarding.ets')
  }, observed),
  '../core/workspace/SessionDeletion': {sessionDeletionPending:()=>false},
  '../features/settings/model/HostEditorState': hostEditorModel,
  '../features/settings/model/SettingsEditorState': settingsEditorModel,
  '../core/agent/AgentAccount': agentAccountModel,
  '../core/agent/AgentProviderPolicy': { CODEX_SERVICE_AVAILABLE: true },
  '../core/workspace/AgentConversationProjection': loadEts('entry/src/main/ets/core/workspace/AgentConversationProjection.ets', { './TaskAttachment': loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets'),
    '../../shared/model/ClockTime': loadEts('entry/src/main/ets/shared/model/ClockTime.ets') }),
  '../core/workspace/WorkbenchModels': model,
  '../features/projects/model/SessionMenu': loadEts('entry/src/main/ets/features/projects/model/SessionMenu.ets', {
    '../../../core/workspace/WorkbenchModels': model
  }),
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
  '../features/settings/model/SettingsNavigation': loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets'),
  '../features/projects/model/SessionManagement': loadEts('entry/src/main/ets/features/projects/model/SessionManagement.ets', {
    '../../../core/workspace/WorkbenchModels': model, '../../../core/workspace/WorkbenchManagement': loadEts('entry/src/main/ets/core/workspace/WorkbenchManagement.ets', { './WorkbenchModels': model }) })
};


export function fixture() {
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

export function harness(connectedForSends = false, nativeOverrides = {}) {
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
  const application = { promptSuggestion: () => '' };
  const sentFeedback = new Set();
  const dependencies = {
    '../core/identity/HuaweiIdentity': loadEts('entry/src/main/ets/core/identity/HuaweiIdentity.ets'),
    '../features/settings/service/FeedbackRuntime': { FeedbackRuntime: { sentKeys: () => [...sentFeedback], reportError: async (...args) => {
      if (behavior.feedbackFailure) throw Error('反馈未能发送');
      calls.feedback.push(['reportError', ...args]); await behavior.feedbackWait; sentFeedback.add(args[6]); return '诊断信息已提交';
    } } },
    '../core/agent/local/LocalAgentRuntime': { LocalAgentRuntime: { configure() {}, manager: () => localManager } },
    '../app/ApplicationRuntime': { ApplicationRuntime: {
      configure() {}, workbench: () => new Store(), promptSuggestion: (...args) => application.promptSuggestion(...args),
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
    '@kit.BasicServicesKit': { deviceInfo: { deviceType: '2in1' }, pasteboard: { MIMETYPE_TEXT_PLAIN: 'text/plain',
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
  dependencies['../features/chat/service/AttachmentUploads'] = loadEts('entry/src/main/ets/features/chat/service/AttachmentUploads.ets', {
    './AttachmentFiles': dependencies['../features/chat/service/AttachmentFiles'], '../../../core/workspace/TaskAttachment': dependencies['../core/workspace/TaskAttachment'],
    '../../../core/workspace/WorkbenchModels': model, '../../../core/workspace/WorkbenchManagement': models['../core/workspace/WorkbenchManagement'],
    '../../workspace/service/WorkspaceRuntime': dependencies['../features/workspace/service/WorkspaceRuntime'],
    '../../../core/files/LocalFilesRuntime': dependencies['../core/files/LocalFilesRuntime']
  }, observed);
  dependencies['../app/WorkbenchHistory'] = loadEts('entry/src/main/ets/app/WorkbenchHistory.ets', {
    ...dependencies,
    '../core/workspace/SessionDeletion': loadEts('entry/src/main/ets/core/workspace/SessionDeletion.ets', {
      './WorkbenchModels': model, './WorkbenchManagement': models['../core/workspace/WorkbenchManagement']
    })
  });
  const storage = new Map();
  const module = { exports: {} };
  runEts(compiled, {
    __nativeDependencies: { '../core/browser/LocalBrowserRuntime': workbenchBrowser, ...nativeOverrides },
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
  index.appIdentity = { phase: 'signedIn', failure: '', entry: 'workbench' };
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

export function touchWorkbench() {
  return harness(false, { '@kit.BasicServicesKit': { deviceInfo: { deviceType: 'tablet' } } });
}

export function terminalKeyboardHarness(local = false) {
  const state = fixture();
  if (local) state.tasks[0] = model.newGlobalTask();
  const task = state.tasks[0];
  state.selectedTaskId = task.id;
  state.workspaces[0] = model.addTool(model.newWorkspace(task.hostId, task.directory), 'terminal');
  state.workspaces[0].toolsVisible = true;
  const h = touchWorkbench(); h.open(state);
  h.index.onFocusLayoutChanged();
  return h;
}

export function agentViewFixture(taskId) {
  return { taskId, connected: true, busy: false, status: '就绪', error: '', accountId: 'account', tools: [],
    sshState: { phase: 'ready', requiresInteraction: false },
    snapshot: { sessionId: taskId, status: 'idle', activeRunId: '', latestSeq: 2, messages: [
      { id: 'prompt', role: 'user', text: 'Question', runId: 'run', createdAt: '2026-09-13T02:00:00Z' },
      { id: 'reply', role: 'assistant', text: 'Answer A', content: [{ type: 'text', text: 'Answer A' }], status: 'completed', runId: 'run', createdAt: '2026-09-13T02:01:00Z' }
    ] } };
}

export function beginToolSlide(h) {
  h.open(); h.index.viewportWidth = 940; h.index.projectNavExpanded = true;
  h.index.setToolsVisible(true); h.index.beginSplitResize();
  return h.index.contentWidth() - 1 - 308 - h.index.dragStart;
}

export function uploadFixture(h, { pauseSelection = false } = {}) {
  const state = h.open(); const origin = h.index.task();
  const attachments = loadEts('entry/src/main/ets/core/workspace/TaskAttachment.ets');
  const file = { id: '11111111-1111-4111-a111-111111111111', name: 'sample.txt', size: 3,
    transferred: 0, status: 'uploading', error: '', remotePath: '', target: attachments.attachmentTarget(state.hosts[0], origin.directory) };
  let finish, select; const gate = new Promise(resolve => { finish = resolve; });
  const selection = new Promise(resolve => { select = resolve; }); const calls = { uploads: [], removed: [], closes: 0 };
  h.index.uploads.service = {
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

export function startedRecentFixture() {
  const state = fixture();
  state.tasks.forEach((task, i) => { task.messages = [{ id: 'u-' + i, role: 'user', text: 'Question', time: '10:00' }]; task.draft = 'Keep draft ' + i; });
  return state;
}

export function sendSortFixture() {
  const state = startedRecentFixture(), first = state.tasks[0];
  state.tasks[0].pinned = true;
  Object.assign(state.tasks[1], { projectId: first.projectId, project: first.project, locationId: first.locationId,
    directory: first.directory, pinned: true });
  return state;
}

export function orderedSidebarTasks(index, kind = 'task') {
  // The optional project tree keeps send order. The inbox has its own deduplicated MRU and pins.
  const scope = index.sidebarScope;
  try {
    index.sidebarScope = kind === 'task' ? 'tree' : '';
    return plain(index.navigationRows().filter(row => row.kind === kind).map(row => row.task.id));
  } finally { index.sidebarScope = scope; }
}
