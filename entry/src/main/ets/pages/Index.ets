import { AppIdentityRuntime } from '../core/identity/AppIdentityRuntime';
import { IdentityFailure, IdentityView, identityFailureText } from '../core/identity/HuaweiIdentity';
import { HuaweiLoginPage } from '../features/settings/components/HuaweiLoginPage';
import { AppKeyboardFocus, KeyboardScope, ShortcutKeyLatch, appShortcut } from '../shared/model/AppKeyboard';
import { FrameUpdate } from '../shared/model/FrameUpdate';
import { QuickSwitchItem } from '../features/projects/model/QuickSwitch';
import { QuickSwitcher } from '../features/projects/components/QuickSwitcher';
import { WindowHeader } from '../shared/components/WindowHeader';
import { localized, localizedQuantity } from '../shared/i18n/Localization';
import { ConfigurationInteraction } from '../core/application/ApplicationConfiguration';
import { AgentTurnChanges } from '../core/agent/AgentProtocol';
import { FeedbackRuntime } from '../features/settings/service/FeedbackRuntime';
import { FeedbackTarget } from '../features/settings/model/FeedbackTarget';
import { PortForwardPanelState } from '../features/workspace/model/PortForwardPanelState';
import { ArchivedSessionsPage } from '../features/archives/components/ArchivedSessionsPage';
import { sessionDeletionPending } from '../core/workspace/SessionDeletion';
import { LocalAgentHost } from '../features/chat/components/LocalAgentHost';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
import { HistoryAction, WorkbenchHistory } from '../app/WorkbenchHistory';
import { ApplicationRuntime } from '../app/ApplicationRuntime';
import { ApplicationWorkbench, ApplicationChangeSource } from '../core/application/ApplicationWorkbench';
import { supportsLocalProvider } from '../core/agent/local/LocalModelPolicy';
import { isGlobalTask } from '../core/workspace/WorkbenchModels';
import { AppBrand } from '../shared/components/AppBrand';
import { AttachmentFiles } from '../features/chat/service/AttachmentFiles';
import { AttachmentUploads, AttachmentWorkbench } from '../features/chat/service/AttachmentUploads';
import { TaskAttachment, MAX_ATTACHMENTS, attachmentDraftFromPrompt, attachmentsFromHistoryImages } from '../core/workspace/TaskAttachment';
import { WorkspaceRuntime } from '../features/workspace/service/WorkspaceRuntime';
import { LocalBrowserContinuation, LocalBrowserRuntime, workspaceArkWebAvailable } from '../core/browser/LocalBrowserRuntime';
import { SessionBrowserTab, sessionBrowserTab, showSessionBrowser, hideSessionBrowser } from '../core/browser/SessionBrowserTabs';
import { GitBranchChoices } from '../features/workspace/service/WorkspaceService';
import { ProjectSessionPicker } from '../features/projects/components/ProjectSessionPicker';
import { NavigationGuardBar } from '../shared/components/NavigationGuardBar';
import { SettingsPage } from '../features/settings/components/SettingsPage';
import { HostEditorState } from '../features/settings/model/HostEditorState';
import { SettingsEditorState } from '../features/settings/model/SettingsEditorState';
import { TerminalPreferences, defaultTerminalPreferences } from '../core/settings/TerminalPreferences';
import { AgentRuntime, AgentView } from '../core/agent/AgentRuntime';
import { AgentRemoteError } from '../core/agent/AgentRpcClient';
import { remoteErrorMessage } from '../core/agent/RemoteAgentMessages';
import { AgentAccountRuntime } from '../core/agent/AgentAccountRuntime';
import { AgentAccountInfo, AgentAccountValidation, validAgentProvider } from '../core/agent/AgentAccount';
import { selectableAccounts } from '../core/agent/AgentProviderPolicy';
import { AgentImageInput, AgentQueuedMessage, AgentResource } from '../core/agent/AgentProtocol';
import { util } from '@kit.ArkTS';
import { SshConnectionPane } from '../features/connections/components/SshConnectionPane';
import { activeWorkspaceTool } from '../core/workspace/WorkbenchModels';
import { common } from '@kit.AbilityKit';
import { SettingsDrafts } from '../core/storage/SettingsDrafts';
import { inputMethod } from '@kit.IMEKit';
import { KeyboardAvoidMode as PageKeyboardAvoidMode } from '@kit.ArkUI';
import { HostProfile, LocalHostEnvironment } from '../core/ssh/HostProfile';
import {
  TaskSession, ProjectNavigationState, ProjectWorkspace, ProjectProfile, ProjectLocation, ToolKind, PersistedWorkbench,
  newProject, newWorkspace, workspaceKey, activateTool,
  CURRENT_WORKBENCH_VERSION, activeProjectLocations, isTaskDraft
} from '../core/workspace/WorkbenchModels';
import { copyTaskSession } from '../core/workspace/WorkbenchManagement';
import { ManagedTarget, managedTask, managedDirectory, managedHost, managedArchived, managedArchiveTargets, managedLocalOnly, managedLastRecords } from '../features/projects/model/SessionManagement';
import { SessionManagementPanel } from '../features/projects/components/SessionManagementPanel';
import { SshConnectionState } from '../core/ssh/SshConnectionState';
import { EditorStatus } from '../shared/model/EditorStatus';
import { TerminalViewStateStore } from '../features/terminal/service/TerminalViewStateStore';
import { WorkbenchWindowController } from '../app/WorkbenchWindowController';
import { VoiceInputController, VoiceInputState, emptyVoiceInputState } from '../features/chat/service/VoiceInputController';
import { ProjectSidebarHandle } from '../features/projects/components/ProjectSidebarHandle';
import { ConversationPane } from '../features/chat/components/ConversationPane';
import { SideChatPane } from '../features/chat/components/SideChatPane';
import { SideChatFlow, SideChatView, SIDE_QUESTION_MAX, emptySideChat, sideChatCommand } from '../features/chat/model/SideChat';
import { windowSizeClass } from '../shared/model/WindowLayout';
import { projectAgentConversation } from '../core/workspace/AgentConversationProjection';
import { SessionActivityEntry, updateSessionActivity } from '../core/workspace/SessionActivity';
import { ChatTextSelection } from '../features/chat/service/ChatTextSelection';
import { CreationDialog } from '../shared/components/CreationDialog';
import { creationDialogSize, managementDialogSize } from '../shared/model/CreationDialogLayout';
import { DirectConnectionPage } from '../features/terminal/components/DirectConnectionPage';
import { EmptyWorkspace } from '../features/workbench/components/EmptyWorkspace';
import { FirstRunGuide } from '../features/workbench/components/FirstRunGuide';
import { ToolWorkspacePane } from '../features/workbench/components/ToolWorkspacePane';
import { AppZoomSurface } from '../features/workbench/components/AppZoomSurface';
import { WorkbenchSplitter } from '../features/workbench/components/WorkbenchSplitter';
import { WorkbenchIcon } from '../shared/components/WorkbenchIcon';
import { ActionLabel } from '../shared/components/ActionLabel';
import { FormAction } from '../shared/components/FormAction';
import { PageHeader } from '../shared/components/PageHeader';
import { ComponentMetrics } from '../shared/model/ComponentMetrics';
import { ProjectEditor } from '../features/projects/components/ProjectEditor';
import { ProjectNavigation } from '../features/projects/components/ProjectNavigation';
import { ProjectSidebarFooter } from '../features/projects/components/ProjectSidebarFooter';
import { ProjectNavigationRow, ProjectSessionShortcut, sidebarNavigationRows, cleanProjectNavigation,
  restoreProjectNavigation, revealProjectNavigation, toggleNavigationId, rememberRecentSession } from '../features/projects/model/ProjectNavigation';
import { SshRuntime } from '../core/ssh/SshRuntime';
import { CredentialRuntime } from '../core/credentials/CredentialRuntime';
import { CredentialInfo } from '../core/credentials/Credential';
import { SetupPane } from '../features/settings/components/SetupPane';
import { SetupDraft, emptySetup, cleanSetup } from '../core/workspace/Onboarding';

import { workbenchPaneMode, WorkbenchLayoutAction,
  canDockWorkbenchProjects, workbenchContentWidth, workbenchChatWidth, workbenchBottomExtension, workbenchSplitPreview,
  WORKBENCH_PROJECT_WIDTH, WORKBENCH_DIVIDER_WIDTH, WORKBENCH_TOOL_MIN_WIDTH } from '../app/navigation/WorkbenchLayout';
import { Overlay, openOverlayRoute, closeOverlayRoute } from '../app/navigation/OverlayNavigation';
import {
  SettingsPageRoute, SettingsCategory, openSettingsPage, backSettingsPage, selectSettingsCategory, adaptSettingsPages
} from '../features/settings/model/SettingsNavigation';
import { settingsResultMessage } from '../features/settings/model/SettingsBackgroundWork';

// Full-page overlays (settings, archives, setup, temporary terminal) enter and leave with one motion.
// Created on use: controller tests load this module without ArkUI globals.
function pageTransition(): TransitionEffect {
  return TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: 24 })).animation({ duration: 220, curve: Curve.FastOutSlowIn });
}
function scrimTransition(): TransitionEffect {
  return TransitionEffect.OPACITY.animation({ duration: 200, curve: Curve.Friction });
}

@Entry
@Component
struct Index {
  @StorageProp('appLanguageRevision') @Watch('onLanguageChanged') private appLanguageRevision: number = 0;
  private onLanguageChanged(): void {
    if (!this.ready || !this.selectedTaskId) return;
    const task = this.tasks.find((item: TaskSession): boolean => item.id === this.selectedTaskId);
    if (!task) return;
    // Read presentation state only: do not reopen a session or replay accepted prompts.
    this.agentView = isGlobalTask(task) ? LocalAgentRuntime.manager().view(task.id) : AgentRuntime.manager().view(task.id);
  }
  private localized(resource: Resource, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localized(resource, ...args);
  }
  private localizedQuantity(resource: Resource, quantity: number, ...args: Array<string | number>): string {
    this.appLanguageRevision;
    return localizedQuantity(resource, quantity, ...args);
  }

  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged')
  private workbenchForeground: boolean = true;
  @StorageProp('imagePreviewActive') private imagePreviewActive: boolean = false;
  @StorageProp('applicationOpenSessionId') @Watch('openSessionRequest')
  private applicationOpenSessionId: string = '';
  @StorageProp('applicationConfigurationRequest') @Watch('openConfigurationRequest')
  private applicationConfigurationRequest: string = '';
  @StorageProp('settingsBackgroundResult') @Watch('showSettingsBackgroundResult')
  private settingsBackgroundResult: string = '';
  @State private nativeConfigurationRequest: string = '';
  private configurationNavigationRequest: string = '';
  private configurationRequestTimer: number = -1;
  private creationNavigationRequest: number = 0;
  @State @Watch('pruneBrowserTabs') private hosts: HostProfile[] = [];
  @State @Watch('pruneBrowserTabs') private tasks: TaskSession[] = [];
  @State private browserTabs: SessionBrowserTab[] = [];
  private browserSelectionEpoch: number = 0;
  private browserScopeTaskId: string = '';
  @State private projects: ProjectProfile[] = [];
  @State private collapsedProjectIds: string[] = [];
  @State private collapsedHostIds: string[] = [];
  @State private recentTaskIds: string[] = [];
  @State private recentCollapsed: boolean = false;
  @State private sessionActivities: SessionActivityEntry[] = [];
  @State private pinnedCollapsed: boolean = false;
  @State private sidebarRowsRevision: number = 0;
  @State private remoteCollapsed: boolean = false;
  @State private globalCollapsed: boolean = false;
  @State private navigationRevealId: string = '';
  @State private contextSwitchWorkspaceIds: string[] = [];
  @State private projectInitialHostId: string = '';
  private projectNavigationScroller: ListScroller = new ListScroller();
  @State private projectDraft: ProjectProfile = newProject(this.localized($r('app.string.app_new_project_31')));
  private createAfterProject: boolean = false;
  @State @Watch('updateKeyboardAvoidMode') private workspaces: ProjectWorkspace[] = [];
  @State @Watch('onSelectedTaskChanged') private selectedTaskId: string = '';
  @State private sideChatOpenId: string = '';
  @State private sideChatView: SideChatView = emptySideChat();
  private sideChats: SideChatFlow = new SideChatFlow((view: SideChatView) => {
    if (view.taskId === this.sideChatOpenId) this.sideChatView = view;
  });
  @State private ready: boolean = false;
  @State private loadError: string = '';
  @State private viewportWidth: number = 700;
  @State private viewportHeight: number = 800;
  @StorageProp('workbenchNavigationBottom') private navigationBottom: number = 0;
  @StorageProp('workbenchKeyboardVisible') private keyboardVisible: boolean = false;
  @State @Watch('onFocusLayoutChanged') private toolsOpen: boolean = false;
  @State private terminalFocusRequest: number = 0;
  @State private terminalFocusTarget: string = '';
  // Explicit focus is independent of width; compact single-pane layout never enables it.
  @State @Watch('onFocusLayoutChanged') private wideToolsMaximized: boolean = false;
  @State @Watch('updateKeyboardAvoidMode') private projectNavExpanded: boolean = false;
  @State @Watch('updateKeyboardAvoidMode') private sidebarHidden: boolean = false;
  @State private sessionActionBusy: boolean = false;
  @State private archiveError: string = '';
  @State @Watch('updateKeyboardAvoidMode') private archivesOpen: boolean = false;
  @State private archiveBackRequest: number = 0;
  private archivesReturnToNavigation: boolean = false;
  private settingsReturnToProjectNavigation: boolean = false;
  @State @Watch('onCreationDialogChanged') private projectPageOpen: boolean = false;
  @State @Watch('onCreationDialogChanged') private newTaskPageOpen: boolean = false;
  @State @Watch('onCreationDialogChanged') private projectInDialog: boolean = false;
  @State private projectSaveRequest: number = 0;
  @State private projectExitPending: boolean = false;
  @State private projectDirectoryOpen: boolean = false;
  @State private projectDirectoryReady: boolean = false;
  @State private projectDirectoryBackRequest: number = 0;
  @State private projectDirectoryUseRequest: number = 0;
  @State private setupDirectoryOpen: boolean = false;
  @State private setupDirectoryBackRequest: number = 0;
  private projectReturnSession: boolean = false;
  private previousKeyboardAvoidMode?: PageKeyboardAvoidMode;
  @State private projectSaving: boolean = false;
  @State private projectEditorState: EditorStatus = { dirty: false, busy: false };
  @State private projectLeaveRequest: number = 0;
  @State private leaveConfirm: boolean = false;
  @State @Watch('onCreationDialogChanged') private managedKind: string = '';
  @State private managedId: string = '';
  @State private managedName: string = '';
  @State private historyDeleteConfirm: boolean = false;
  @State private managementBusy: boolean = false;
  @State private managementError: string = '';
  private pendingNavigation?: () => void;
  private credentialReturnSession: string = '';
  private credentialReturnSettings: SettingsPageRoute[] = [];
  private projectReturnManagement: string = '';
  private projectReturnToProjects: boolean = false;
  private projectScroller: Scroller = new Scroller();
  private credentialReturnGeneration: number = 0;
  private credentialReturnHost: string = '';
  private credentialReturnToConnection: boolean = false;
  @State private railHidden: boolean = false;
  @State private splitRatio: number = 0.52;
  @State private splitOverdrag: number = 0;
  @State private splitSettling: boolean = false;
  private splitDragging: boolean = false;
  private splitDragWidth: number = 0;
  private splitDragTaskId: string = '';
  private splitAnimationId: number = 0;
  @State @Watch('onFocusLayoutChanged') private activeOverlay: Overlay = '';
  @State private overlayParents: Overlay[] = [];
  @StorageProp('appIdentity') @Watch('identityChanged') private appIdentity: IdentityView =
    { phase: 'checking', failure: '', entry: 'restoring' };
  @StorageProp('identityLoginRequest') @Watch('openIdentityLogin') private identityLoginRequest: number = 0;
  @State private identityLoginOpen: boolean = false;
  @State private identityNoticeOpen: boolean = false;
  @State private identitySendTask: string = '';
  @State private identitySendFailure: IdentityFailure = '';
  private identitySendEpoch: number = 0;
  private identityPageVisible(): boolean { return this.appIdentity.entry !== 'workbench' || this.identityLoginOpen; }
  private identityChanged(): void {
    if (this.appIdentity.phase === 'signedIn' || this.appIdentity.entry === 'welcome') {
      this.identityLoginOpen = false; this.identityNoticeOpen = false;
      this.identitySendFailure = '';
    }
    if (this.identityPageVisible()) this.dismissKeyboard();
  }
  private openIdentityLogin(): void {
    this.cancelSendIdentity(); this.identitySendFailure = '';
    this.dismissKeyboard(); ChatTextSelection.dismiss();
    this.identityNoticeOpen = false; this.identityLoginOpen = true;
  }
  private identityBack(): boolean {
    if (this.identityNoticeOpen) { this.identityNoticeOpen = false; return true; }
    if (this.identityLoginOpen) { AppIdentityRuntime.cancelSignIn(); this.identityLoginOpen = false; return true; }
    return false;
  }
  private requireAppIdentity(): boolean {
    if (AppIdentityRuntime.signedIn()) return true;
    this.openIdentityLogin(); return false;
  }
  private cancelSendIdentity(): void {
    this.identitySendEpoch++;
    this.identitySendTask = '';
  }
  private identitySendError(): string { this.appLanguageRevision; return identityFailureText(this.identitySendFailure); }
  private async waitForSendIdentity(task: TaskSession): Promise<boolean> {
    const epoch = ++this.identitySendEpoch;
    const runId = this.agentView.snapshot?.activeRunId;
    this.identitySendTask = task.id; this.identitySendFailure = '';
    const result = await AppIdentityRuntime.restoreForSend();
    if (epoch !== this.identitySendEpoch) return false;
    this.cancelSendIdentity();
    const current = this.task();
    if (!this.conversationVisible() || this.selectedTaskId !== task.id || this.voiceInput.busy || this.forkBusy ||
      !current || current.archived || current.deletion || current.hostId !== task.hostId || current.directory !== task.directory ||
      current.projectId !== task.projectId || current.draft !== task.draft || this.sessionContextChanging(current) ||
      runId !== this.agentView.snapshot?.activeRunId ||
      JSON.stringify(current.attachments ?? []) !== JSON.stringify(task.attachments ?? []) ||
      JSON.stringify(current.forkDraft ?? null) !== JSON.stringify(task.forkDraft ?? null)) return false;
    if (result === 'ready') return true;
    if (result === 'signIn') this.openIdentityLogin();
    else if (result !== 'cancelled') this.identitySendFailure = result;
    return false;
  }
  @State @Watch('onFocusLayoutChanged') private settingsPages: SettingsPageRoute[] = [];
  @State @Watch('onFocusLayoutChanged') private connectionOpen: boolean = false;
  @State private connectionHost: HostProfile = { id: '', name: '', hostname: '', port: 22, username: '', authentication: 'password' };
  private connectionSessionId: string = '';
  @State private connectionReady: boolean = false;
  @State private connectionCloseConfirm: boolean = false;
  @State private connectionOriginSetup: boolean = false;
  @State private setupCredentialId: string = '';
  @State private setupSaving: boolean = false;
  @State @Watch('onFocusLayoutChanged') private setupOpen: boolean = false;
  @State private setupPending: boolean = false;
  @State private firstRunStep: number = 0;
  @State private firstRunBusy: boolean = false;
  @State private firstRunError: string = '';
  private firstRunEditing: string = '';
  private firstRunAccountSnapshot: string = '';
  @State private setupDraft: SetupDraft = emptySetup();
  @State private setupError: string = '';
  @State private portForwardDrafts: PortForwardPanelState = new PortForwardPanelState();
  @State private credentials: CredentialInfo[] = [];
  @State private projectError: string = '';
  @State private hostEditor: HostEditorState = new HostEditorState();
  @State private settingsEditors: SettingsEditorState = new SettingsEditorState();
  @State private newHostId: string = '';
  @StorageLink('terminalPreferences') private terminalPreferences: TerminalPreferences = defaultTerminalPreferences();
  private store?: ApplicationWorkbench;
  @State private voiceInput: VoiceInputState = emptyVoiceInputState();
  private voiceController?: VoiceInputController;
  private saveTimer: number = -1;
  private dragStart: number = 0;
  @State private settingsScrollRequest: number = 0;
  private saveErrorShown: boolean = false;
  @StorageProp('promptSuggestionsEnabled') private promptSuggestionsEnabled: boolean = false;
  @StorageProp('promptSuggestionRevision') private promptSuggestionRevision: number = 0;
  @State private agentAccounts: AgentAccountInfo[] = [];
  @State private agentView: AgentView = { taskId: '', connected: false, busy: false, status: this.localized($r('app.string.app_agent_not_connected_32')), error: '', accountId: '', modelId: '', thinkingLevel: '', tools: [], capabilities: [], queue: [],
    sshState: { phase: 'idle', message: this.localized($r('app.string.app_not_connected_33')), fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
  private unsubscribeApplication?: () => void;
  private agentListener: (view: AgentView) => void = (view: AgentView): void => this.onAgentView(view);
  private previousRealTaskId: string = '';
  private lastAgentEntryTaskId: string = '';
  private restoreGeneration: number = 0;
  @State private uploads: AttachmentUploads = new AttachmentUploads();

  @State private quickSwitchOpen: boolean = false;
  private shortcutKeys: ShortcutKeyLatch = new ShortcutKeyLatch();
  private shortcutFrame: FrameUpdate = new FrameUpdate(true);
  private quickReturnScope: KeyboardScope = '';

  private restoreShortcutFocus(scope: KeyboardScope = 'composer'): void {
    const taskId = this.selectedTaskId;
    this.shortcutFrame.request(this.getUIContext(), (): void => {
      if (taskId !== this.selectedTaskId || this.quickSwitchOpen || !this.workbenchForeground) return;
      if (scope === 'terminal' && this.workspaceVisible()) { this.requestTerminalFocus(); return; }
      if (scope === 'composer' && (!this.conversationVisible() ||
        AppKeyboardFocus.scope() === 'terminal' || AppKeyboardFocus.scope() === 'editor')) return;
      if (!scope || scope === 'switcher') return;
      try { this.getUIContext().getFocusController().requestFocus(scope === 'editor' ? 'remote-file-editor' : 'session-draft-input'); } catch { }
    });
  }
  private closeQuickSwitcher(restoreFocus: boolean = true): void {
    this.quickSwitchOpen = false;
    if (restoreFocus) this.restoreShortcutFocus(this.quickReturnScope);
  }
  private chooseQuickSwitch(item: QuickSwitchItem): void {
    this.closeQuickSwitcher(false);
    if (item.kind === 'global') { this.openGlobalTask(true); return; }
    if (item.kind === 'task') {
      const task = this.tasks.find((value: TaskSession): boolean => value.id === item.targetId);
      if (task) this.selectTask(task, '', true);
    } else if (item.kind === 'project') {
      const recent = this.recentTaskIds.map((id: string): TaskSession | undefined => this.tasks.find((task: TaskSession): boolean => task.id === id))
        .find((task: TaskSession | undefined): boolean => !!task && task.projectId === item.targetId && !task.archived && !task.forkDraft);
      const task = recent ?? this.tasks.find((value: TaskSession): boolean => value.projectId === item.targetId && !value.archived && !value.forkDraft);
      if (task) this.selectTask(task, '', true);
      else this.navigateSafely((): void => {
        this.settingsPages = []; this.archivesOpen = false; this.setupOpen = false;
        this.createTask(item.targetId).then((): void => this.restoreShortcutFocus());
      });
    }
    this.restoreShortcutFocus();
  }
  private shortcutWorkspace(action: string): void {
    const perform = (): void => {
      this.settingsPages = []; this.archivesOpen = false; this.setupOpen = false;
      this.projectPageOpen = false; this.managedKind = ''; this.newTaskPageOpen = false;
      if (action === 'sidebar') {
        if (this.pinnedProjectsVisible() || this.taskDrawerVisible()) this.closeProjectNavigation();
        else { this.wideToolsMaximized = false; this.ensureProjectNavigation(); }
      } else if (action === 'terminal' && this.toolsOpen && this.activeToolKind() === 'terminal' &&
        AppKeyboardFocus.scope() === 'terminal') {
        this.returnToChat(); this.restoreShortcutFocus();
      } else this.openTool(action === 'files' ? 'tree' : 'terminal');
    };
    if (this.settingsPages.length || this.archivesOpen || this.setupOpen || this.projectPageOpen || this.newTaskPageOpen) this.navigateSafely(perform);
    else perform();
  }
  private handleShortcut(event: KeyEvent): boolean {
    if (event.type === KeyType.Up) return this.shortcutKeys.release(event.keyCode);
    if (this.identityPageVisible()) {
      if (event.type === KeyType.Down && appShortcut(event, '') === 'escape') return this.identityBack();
      return false;
    }
    if (!this.ready || !this.workbenchForeground || this.imagePreviewActive) return false;
    if (this.shortcutKeys.has(event.keyCode)) return true;
    const scope = AppKeyboardFocus.scope();
    const action = appShortcut(event, scope);
    if (!action) return false;
    if (this.quickSwitchOpen) {
      if (action === 'escape' && scope === 'switcher') return false;
      if (action !== 'switch' && action !== 'escape') return false;
      if (event.type === KeyType.Down && this.shortcutKeys.press(event.keyCode)) this.closeQuickSwitcher();
      return true;
    }
    if (action === 'escape') {
      if (this.connectionCloseConfirm) {
        if (event.type === KeyType.Down && this.shortcutKeys.press(event.keyCode)) this.connectionCloseConfirm = false;
        return true;
      }
      const transient = this.leaveConfirm || this.hostEditor.deleteConfirm || this.historyDeleteConfirm ||
        this.creationDialogOpen() || this.agentNeedsInteraction();
      if (!transient && (scope === 'terminal' || scope === 'editor')) return false;
      if (!transient && !this.archivesOpen && !this.settingsPages.length && !this.setupOpen && !this.connectionOpen &&
        !this.projectPageOpen && !this.activeOverlay) return false;
      if (event.type === KeyType.Down && this.shortcutKeys.press(event.keyCode)) this.onBackPress();
      return true;
    }
    if (this.connectionOpen || this.creationDialogOpen() || this.leaveConfirm ||
      this.hostEditor.saving || this.projectSaving || this.managementBusy) return false;
    if (event.type !== KeyType.Down || !this.shortcutKeys.press(event.keyCode)) return true;
    if (action === 'new') this.openNewConversation(true);
    else if (action === 'global') this.openGlobalTask(true);
    else if (action === 'settings') this.openSettings();
    else if (action === 'switch') {
      this.quickReturnScope = scope; this.dismissKeyboard(); this.quickSwitchOpen = true;
    } else this.shortcutWorkspace(action);
    return true;
  }

  private detachBrowserPresenter?: () => void;

  aboutToAppear(): void {
    this.detachBrowserPresenter = LocalBrowserRuntime.attachPresenter({
      available: (hostId: string, taskId: string): boolean => !this.localBrowserBlock(hostId, taskId),
      unavailableReason: (hostId: string, taskId: string): string => this.localBrowserBlock(hostId, taskId),
      epoch: (): number => this.browserSelectionEpoch,
      continuationAllowed: (hostId: string, taskId: string): boolean => this.canContinueBrowser(hostId, taskId),
      prepareHidden: (hostId: string, taskId: string): void => { this.prepareHiddenBrowser(hostId, taskId); },
      show: (hostId: string, taskId: string, current: () => boolean): Promise<void> => this.showLocalBrowser(hostId, taskId, current)
    });
    this.restore();
  }

  aboutToDisappear(): void {
    this.detachBrowserPresenter?.(); this.detachBrowserPresenter = undefined;
    this.closeSideChat(); this.sideChats.retain([]);
    this.cancelSendIdentity(); this.identitySendFailure = '';
    this.shortcutKeys.clear(); this.shortcutFrame.cancel();
    if (this.configurationRequestTimer !== -1) clearTimeout(this.configurationRequestTimer);
    this.configurationRequestTimer = -1;
    this.voiceController?.cancel();
    ApplicationRuntime.service().setArchiveInputGuard((): void => {});
    this.unsubscribeApplication?.(); this.unsubscribeApplication = undefined;
    this.cancelAttachmentUploads();
    this.resetSplitResize();
    this.restoreGeneration += 1;
    ChatTextSelection.dismiss();
    this.restoreKeyboardAvoidMode();
    WorkbenchWindowController.setFullscreen(false);
    if (this.saveTimer !== -1) clearTimeout(this.saveTimer);
    this.persist();
    LocalAgentRuntime.manager().unsubscribe(this.agentListener);
    LocalAgentRuntime.manager().detach();
    AgentRuntime.manager().unsubscribe(this.agentListener);
    AgentRuntime.manager().detachAll();
    WorkspaceRuntime.dispose();
    SshRuntime.manager().dispose();
    TerminalViewStateStore.clear();
  }

  private onForegroundChanged(): void {
    this.shortcutKeys.clear();
    // Execution lifecycle is owned by ApplicationRuntime, independent of this page.
    if (!this.workbenchForeground) {
      this.browserSelectionEpoch++;
      this.cancelSendIdentity();
      if (this.uploads.busy) this.cancelAttachmentUploads();
      this.resetSplitResize();
      ChatTextSelection.dismiss();
      this.voiceController?.cancel();
      this.persist();
    } else if (this.ready) {
      this.openSessionRequest();
      this.openConfigurationRequest();
      this.onSelectedTaskChanged(true);
    }
    this.updateKeyboardAvoidMode();
  }

  onBackPress(): boolean {
    if (this.identityPageVisible()) return this.identityBack();
    if (this.quickSwitchOpen) { this.closeQuickSwitcher(); return true; }
    if (this.voiceInput.busy) { this.voiceController?.cancel(); return true; }
    if (this.archivesOpen) { this.archiveBackRequest++; return true; }
    if (this.creationDialogOpen()) {
      if (this.leaveConfirm) this.cancelPendingNavigation();
      else if (this.managedKind && this.historyDeleteConfirm) { if (!this.managementBusy) this.historyDeleteConfirm = false; }
      else this.closeCreationDialog();
      return true;
    }
    if (this.toolFullscreen()) { this.toggleToolFullscreen(); return true; }
    if (this.hostEditor.saving || this.hostEditor.deleteBusy || this.managementBusy || this.projectSaving || this.setupSaving) return true;
    if (this.leaveConfirm) { this.cancelPendingNavigation(); return true; }
    if (this.hostEditor.deleteConfirm) { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; return true; }
    if (this.connectionOpen) { this.closeConnectionPage(); return true; }
    if (this.settingsEditors.requestBack(this.activeSettingsPage())) return true;
    if (this.setupOpen) { this.setupBack(); return true; }
    if (this.settingsPages.length > 0) { this.returnFromSettingsPage(); return true; }
    if (this.projectPageOpen) { this.closeProjectPage(); return true; }
    if (this.sideChatShown()) { this.closeSideChat(); return true; }
    if (this.agentNeedsInteraction()) { this.cancelAgentConnection(); return true; }
    if (this.activeOverlay !== '' && this.activeOverlay !== 'tasks') { this.closeOverlay(); return true; }
    if (this.backFromProjectList()) return true;
    if (this.activeOverlay !== '') { this.closeOverlay(); return true; }
    if (this.toolsOpen && !isGlobalTask(this.task()) && this.activeToolKind() === 'ports') { this.portForwardDrafts.backRequest++; return true; }
    if (this.toolsOpen && this.activeToolKind() !== 'browser' &&
      WorkspaceRuntime.back(this.workspaceHost(), this.workspace().id, this.workspace().directory, this.activeToolKind())) { this.dismissKeyboard(); return true; }
    // System edge-back dismisses the workspace after its current detail and transient surfaces.
    if (this.toolsOpen) {
      this.returnToChat(); return true;
    }
    return false;
  }

  private async restore(): Promise<void> {
    const generation = ++this.restoreGeneration;
    this.ready = false; this.loadError = ''; this.sessionActivities = []; this.browserTabs = [];
    if (this.saveTimer !== -1) clearTimeout(this.saveTimer);
    this.saveTimer = -1;
    let workspaceAdded = false;
    SshRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.refreshCredentials();
    AgentRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    AgentRuntime.manager().subscribe(this.agentListener);
    LocalAgentRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    LocalAgentRuntime.manager().subscribe(this.agentListener);
    ApplicationRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    ApplicationRuntime.service().setArchiveInputGuard((id: string): void => {
      if ((this.voiceInput.busy && this.voiceInput.taskId === id) || (this.selectedTaskId === id &&
        (this.attachmentsBusy() || this.forkBusy)))
        throw new Error(this.localized($r('app.string.app_finish_uploading_forking_or_voice_input_in_this_session_34')));
    });
    this.feedbackSentIds = FeedbackRuntime.sentKeys();
    this.store = ApplicationRuntime.workbench();
    this.unsubscribeApplication?.();
    this.unsubscribeApplication = this.store.subscribe((state: PersistedWorkbench, source: ApplicationChangeSource): void => {
      if (this.ready && source !== 'ui') this.syncApplicationState(state);
    });
    this.restoreTerminalPreferences();
    const accountsReady = this.refreshAgentAccounts();
    try {
      const draftsReady = SettingsDrafts.ready();
      const data = await this.store.load();
      await draftsReady;
      await accountsReady;
      if (generation !== this.restoreGeneration) return;
      this.hosts = data.hosts;
      this.tasks = data.tasks;
      this.projects = data.projects;
      this.workspaces = data.workspaces;
      this.selectedTaskId = data.selectedTaskId;
      this.setProjectNavigation(restoreProjectNavigation(data.projectNavigation, this.hosts, this.projects,
        this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)));
      const selected = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
      this.navigationRevealId = selected ? (isTaskDraft(selected) ? 'project-' + selected.projectId : 'task-' + selected.id) : '';
      workspaceAdded = this.ensureTaskWorkspace();
      this.toolsOpen = this.selectedTaskId ? this.workspace().toolsVisible !== false : false;
      const savedSetup = cleanSetup(data.setupDraft);
      if (savedSetup) { this.setupDraft = savedSetup; this.setupPending = true; }
      this.restoreFirstRun();
    } catch (error) {
      if (generation !== this.restoreGeneration) return;
      const reason = (error as Error).message || this.localized($r('app.string.app_could_not_read_local_data_35'));
      this.loadError = this.localized($r('app.string.app_read_failed_records_preserved'), reason); return;
    }
    this.projectNavExpanded = true;
    this.ready = true;
    if (workspaceAdded) this.saveSoon();
    this.tasks.filter((task: TaskSession) => isGlobalTask(task)).forEach((task: TaskSession) => {
      try { this.onAgentView(LocalAgentRuntime.manager().open(task)); } catch (error) { this.toast((error as Error).message); }
    });
    this.onSelectedTaskChanged();
    if (this.firstRunStep > 0 && !this.selectedTaskId) await this.createGlobalTask();
    this.openSessionRequest();
    this.openConfigurationRequest();
    if (!this.recentCollapsed && this.recentTaskIds.includes(this.selectedTaskId))
      this.navigationRevealId = 'recent-task-' + this.selectedTaskId;
  }

  private restoreTerminalPreferences(): void {
    try { ApplicationRuntime.settings().previewTerminal(ApplicationRuntime.settings().terminal()); }
    catch (_) { this.toast(this.localized($r('app.string.app_could_not_read_terminal_appearance_settings_using_the_default_37'))); }
  }

  private restoreFirstRun(): void {
    const progress = SettingsDrafts.get('first-run/progress');
    const hasConfiguration = this.configuredHosts().length > 0 || this.tasks.length > 0 || this.agentAccounts.length > 0;
    if (progress === 'done' || (!progress && hasConfiguration)) {
      this.firstRunStep = 0;
      if (!progress) SettingsDrafts.put('first-run/progress', 'done');
      return;
    }
    this.firstRunStep = progress === 'model' ? 2 : 1;
    SettingsDrafts.put('first-run/progress', this.firstRunStep === 1 ? 'ssh' : 'model');
  }

  private async advanceFirstRun(): Promise<void> {
    if (this.firstRunBusy) return;
    this.firstRunBusy = true; this.firstRunError = '';
    try {
      SettingsDrafts.put('first-run/progress', 'model');
      await SettingsDrafts.flush();
      this.firstRunStep = 2;
    } catch (error) { this.firstRunError = (error as Error).message; }
    finally { this.firstRunBusy = false; }
  }

  private backFirstRun(): void {
    if (this.firstRunBusy) return;
    this.firstRunError = '';
    this.firstRunStep = 1;
    SettingsDrafts.put('first-run/progress', 'ssh');
    SettingsDrafts.flush();
  }

  private async finishFirstRun(): Promise<void> {
    if (this.firstRunBusy || this.hostEditor.saving) return;
    this.firstRunBusy = true; this.firstRunError = '';
    try {
      if (!this.selectedTaskId) await this.createGlobalTask();
      if (!this.selectedTaskId) throw new Error(this.localized($r('app.string.first_run_session_failed')));
      SettingsDrafts.put('first-run/progress', 'done');
      await SettingsDrafts.flush();
      this.firstRunStep = 0; this.firstRunEditing = '';
    } catch (error) { this.firstRunError = (error as Error).message; }
    finally { this.firstRunBusy = false; }
  }

  private syncApplicationState(next: PersistedWorkbench): void {
    const changedSelection = this.selectedTaskId !== next.selectedTaskId;
    this.hosts = next.hosts; this.projects = next.projects; this.tasks = next.tasks; this.workspaces = next.workspaces;
    this.setProjectNavigation(cleanProjectNavigation(next.projectNavigation ?? this.navigationSnapshot(), this.hosts, this.projects));
    this.selectedTaskId = next.selectedTaskId;
    if (this.ensureTaskWorkspace()) this.saveSoon();
    this.setupPending = next.setupDraft !== undefined; this.setupDraft = next.setupDraft ?? emptySetup();
    if (changedSelection) this.restoreTaskTools();
  }

  private snapshot(): PersistedWorkbench {
    return { version: CURRENT_WORKBENCH_VERSION, hosts: this.hosts, projects: this.projects, tasks: this.tasks, workspaces: this.workspaces,
      selectedTaskId: this.selectedTaskId, setupDraft: this.setupPending ? this.setupDraft : undefined, projectNavigation: this.navigationSnapshot() };
  }

  private persist(): void {
    // Backgrounding during restore must never overwrite an existing snapshot with the initial empty arrays.
    if (!this.ready) return;
    this.store?.save(this.snapshot()).catch(() => {
      if (!this.saveErrorShown) { this.saveErrorShown = true; this.toast(this.localized($r('app.string.app_could_not_save_to_this_device_check_available_storage_38'))); }
    });
  }

  private saveSoon(): void {
    if (!this.ready) return;
    this.store?.stage(this.snapshot());
    if (this.saveTimer !== -1) clearTimeout(this.saveTimer);
    this.saveTimer = setTimeout(() => { this.saveTimer = -1; this.persist(); }, 250);
  }

  private toast(message: string): void {
    try { this.getUIContext().getPromptAction().showToast({ message, duration: 2500 }); } catch (_) {}
  }

  private openOverlay(target: Overlay, replaceCurrent: boolean = false): void {
    ChatTextSelection.dismiss();
    const next = openOverlayRoute({ active: this.activeOverlay, parents: this.overlayParents }, target, replaceCurrent);
    this.overlayParents = next.parents;
    this.activeOverlay = next.active;
  }

  private dismissOverlays(): void {
    this.overlayParents = [];
    this.activeOverlay = '';
  }

  private closeOverlay(): void {
    this.dismissKeyboard();
    const next = closeOverlayRoute({ active: this.activeOverlay, parents: this.overlayParents });
    this.overlayParents = next.parents;
    this.activeOverlay = next.active;
  }

  private taskDrawerVisible(): boolean {
    return !this.archivesOpen && !this.toolFullscreen() &&
      this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen && !this.canPinProjects() &&
      !this.sidebarHidden && (this.activeOverlay === 'tasks' || this.overlayParents.includes('tasks') || this.sidebarFormOpen());
  }

  private dismissKeyboard(): void {
    this.terminalFocusTarget = '';
    ChatTextSelection.dismiss();
    try {
      this.getUIContext().getFocusController().clearFocus();
      inputMethod.getController().stopInputSession().catch(() => {});
    } catch (_) {}
  }

  private ensureProjectNavigation(): void {
    this.resetSplitResize();
    this.sidebarHidden = false;
    if (this.canPinProjects()) this.projectNavExpanded = true;
    else this.openOverlay('tasks');
  }

  private sidebarFormOpen(): boolean {
    return this.projectPageOpen && !this.projectInDialog;
  }

  private creationDialogOpen(): boolean {
    return this.newTaskPageOpen || (this.projectPageOpen && this.projectInDialog) || this.managedKind !== '';
  }

  private onCreationDialogChanged(): void {
    if (this.creationDialogOpen()) ChatTextSelection.dismiss();
    this.onFocusLayoutChanged();
  }

  private updateKeyboardAvoidMode(): void {
    const task = this.tasks.find((item: TaskSession) => item.id === this.selectedTaskId);
    const workspace = task ? this.workspaces.find((item: ProjectWorkspace) =>
      item.id === workspaceKey(task.hostId, task.directory)) : undefined;
    const terminalVisible = this.toolsOpen && workspace !== undefined && this.workspaceVisible() &&
      !this.selectedBrowserTab() && (activeWorkspaceTool(workspace)?.kind ?? 'terminal') === 'terminal';
    if (!this.creationDialogOpen() && !this.connectionOpen && !terminalVisible) {
      this.restoreKeyboardAvoidMode();
      return;
    }
    // Web-only avoidance leaves native helper controls under the IME. Resize their shared page instead.
    // Dialogs and terminals share one owner, so closing either cannot restore the mode while the other needs it.
    try {
      if (this.previousKeyboardAvoidMode === undefined) {
        const ui = this.getUIContext();
        const previous = ui.getKeyboardAvoidMode();
        ui.setKeyboardAvoidMode(PageKeyboardAvoidMode.RESIZE);
        this.previousKeyboardAvoidMode = previous;
      }
    } catch (_) {}
  }

  private restoreKeyboardAvoidMode(): void {
    const mode = this.previousKeyboardAvoidMode;
    this.previousKeyboardAvoidMode = undefined;
    if (mode !== undefined) {
      try { this.getUIContext().setKeyboardAvoidMode(mode); } catch (_) {}
    }
  }

  private closeCreationDialog(): void {
    if (this.managedKind) { if (!this.managementBusy) this.closeManagement(); return; }
    if (this.projectDirectoryOpen) { this.projectDirectoryBackRequest++; return; }
    if (this.projectSaving || this.projectEditorState.busy || this.projectExitPending) return;
    if (this.projectPageOpen) this.closeProjectPage();
    else this.navigateSafely(() => { this.newTaskPageOpen = false; });
  }

  private openTaskDrawer(): void {
    // Revealing the same editor is a layout change, not navigation away from its draft.
    if (this.sidebarFormOpen()) {
      this.dismissKeyboard(); this.ensureProjectNavigation(); return;
    }
    this.navigateSafely(() => {
      this.dismissKeyboard(); this.dismissOverlays();
      this.ensureProjectNavigation();
    });
  }

  private navigateSafely(action: () => void): void {
    if (this.hostEditor.saving || this.hostEditor.deleteBusy || this.managementBusy || this.projectSaving || this.setupSaving || this.settingsEditors.credentialsEditorState.busy) {
      // Other settings writes continue after their page closes and report their result as a toast.
      this.toast(this.localized($r('app.string.app_saving_please_wait_39'))); return;
    }
    this.creationNavigationRequest += 1;
    this.dismissKeyboard();
    // An editor guard answers through finishPendingNavigation or cancelPendingNavigation.
    const previous = this.pendingNavigation; this.pendingNavigation = action;
    if (this.settingsEditors.requestLeave(this.activeSettingsPage())) return;
    this.pendingNavigation = previous;
    if (this.projectPageOpen) {
      if (!this.projectInDialog) this.ensureProjectNavigation();
      this.pendingNavigation = action; this.projectExitPending = true; this.projectLeaveRequest += 1;
      this.projectScroller.scrollEdge(Edge.Top); return;
    }
    const originalName = this.managedKind === 'task' ? this.tasks.find((task: TaskSession) => task.id === this.managedId)?.title :
      this.projects.find((project: ProjectProfile) => project.id === this.managedId)?.name;
    if (this.activeSettingsPage() === 'host') { this.hostEditor.keepDraft(); SettingsDrafts.flush(); }
    if (this.managedKind !== '' && this.managedName !== originalName) {
      this.pendingNavigation = action; this.leaveConfirm = true;
      return;
    }
    this.voiceController?.cancel(); action();
  }
  private showSettingsBackgroundResult(): void {
    const message = settingsResultMessage(this.settingsBackgroundResult);
    if (message) this.toast(message);
  }

  @State private feedbackSendingId: string = '';
  @State private feedbackSentIds: string[] = [];
  private connectionFeedbackId(): string {
    return FeedbackRuntime.connectionKey(this.task().id, isGlobalTask(this.task()) ? '手机 Agent' : '远程 Agent',
      this.agentView.connectionError ?? '');
  }
  private async reportAgentError(target: FeedbackTarget): Promise<void> {
    if (this.feedbackSendingId || this.feedbackSentIds.includes(target.id)) return;
    const taskId = this.task().id;
    if (!target.id.startsWith(taskId + ':')) return;
    const message = target.message;
    const source = isGlobalTask(this.task()) ? '手机 Agent' : '远程 Agent';
    const connected = this.agentView.connected;
    const error = this.agentView.snapshot?.lastError;
    const code = error?.message === message ? error.code : '';
    const modelId = this.agentView.error === message ? this.agentView.modelId : '';
    this.feedbackSendingId = target.id;
    try {
      const result = await FeedbackRuntime.reportError(taskId, source, message, connected, code, modelId, target.id);
      this.feedbackSentIds = FeedbackRuntime.sentKeys();
      if (this.task().id === taskId) this.toast(result);
    } catch (error) { if (this.task().id === taskId) this.toast((error as Error).message); }
    finally { this.feedbackSendingId = ''; }
  }

  private finishPendingNavigation(): void {
    const action = this.pendingNavigation; this.pendingNavigation = undefined; this.leaveConfirm = false; this.projectExitPending = false;
    action?.();
  }
  private cancelPendingNavigation(): void {
    this.pendingNavigation = undefined; this.leaveConfirm = false; this.projectExitPending = false;
    if (this.configurationNavigationRequest === this.applicationConfigurationRequest) AppStorage.setOrCreate('applicationConfigurationRequest', '');
    this.configurationNavigationRequest = '';
  }
  private canPinProjects(): boolean { return canDockWorkbenchProjects(this.viewportWidth); }
  private pinnedProjectsVisible(): boolean {
    return !this.archivesOpen && !this.toolFullscreen() && !this.sidebarHidden && this.canPinProjects() &&
      (this.projectNavExpanded || this.activeOverlay === 'tasks' || this.overlayParents.includes('tasks') || this.sidebarFormOpen());
  }
  private projectNavWidth(): number { return WORKBENCH_PROJECT_WIDTH; }
  private projectDrawerWidth(): number {
    return this.canPinProjects() ? this.projectNavWidth() : Math.min(296, Math.max(0, this.viewportWidth - 44));
  }
  private contentWidth(): number {
    return this.toolFullscreen() ? this.viewportWidth : workbenchContentWidth(this.viewportWidth, this.pinnedProjectsVisible());
  }
  private updateViewportWidth(width: number): void {
    if (!Number.isFinite(width) || width <= 0) return;
    WorkbenchWindowController.refreshSafeAreas();
    if (width !== this.viewportWidth) { this.resetSplitResize(); ChatTextSelection.dismiss(); }
    this.viewportWidth = width;
    const pages = adaptSettingsPages(this.settingsPages, width);
    if (pages !== this.settingsPages) this.settingsPages = pages;
    this.updateKeyboardAvoidMode();
  }
  private workbenchHeight(): string {
    // expandSafeArea only paints beyond the inset; the working panes also need the recovered layout height.
    const extension = workbenchBottomExtension(this.navigationBottom, this.keyboardVisible, this.toolFullscreen());
    return extension > 0 ? 'calc(100% + ' + extension + 'vp)' : '100%';
  }
  private beginSplitResize(): void {
    ChatTextSelection.dismiss();
    if (this.splitSettling || workbenchPaneMode(this.contentWidth(), this.toolsOpen, this.wideToolsMaximized) !== 'split') return;
    this.resetSplitResize();
    this.splitDragging = true;
    this.splitDragWidth = this.contentWidth(); this.splitDragTaskId = this.selectedTaskId;
    this.dragStart = this.chatWidth();
  }

  private splitResizeContextValid(): boolean {
    return this.splitDragTaskId !== '' && this.splitDragTaskId === this.selectedTaskId &&
      this.splitDragWidth === this.contentWidth() && this.workspaceVisible() &&
      this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen && !this.creationDialogOpen() &&
      workbenchPaneMode(this.contentWidth(), this.toolsOpen, this.wideToolsMaximized) === 'split';
  }

  private updateSplitResize(offsetX: number): void {
    if (!this.splitDragging) return;
    if (!this.splitResizeContextValid()) { this.resetSplitResize(); return; }
    if (!Number.isFinite(offsetX)) return;
    const preview = workbenchSplitPreview(this.splitDragWidth, this.dragStart, offsetX);
    this.splitRatio = preview.chatWidth / (this.splitDragWidth - WORKBENCH_DIVIDER_WIDTH);
    this.splitOverdrag = preview.overdrag;
  }

  private endSplitResize(offsetX: number): void {
    this.updateSplitResize(offsetX);
    if (!this.splitDragging) return;
    this.settleSplitResize(this.splitOverdrag > WORKBENCH_TOOL_MIN_WIDTH / 2);
  }

  private cancelSplitResize(): void {
    if (this.splitDragging) this.settleSplitResize(false);
  }

  private settleSplitResize(close: boolean): void {
    this.splitDragging = false;
    if (!this.splitResizeContextValid() || this.splitOverdrag === 0) { this.resetSplitResize(); return; }
    const animationId = ++this.splitAnimationId;
    this.splitSettling = true;
    this.getUIContext().animateTo({ duration: close ? 180 : 220, curve: close ? Curve.EaseOut : Curve.Friction,
      onFinish: () => {
        if (animationId !== this.splitAnimationId) return;
        const shouldClose = close && this.splitResizeContextValid();
        this.resetSplitResize();
        if (shouldClose) this.setToolsVisible(false);
      } }, () => { this.splitOverdrag = close ? WORKBENCH_TOOL_MIN_WIDTH : 0; });
  }

  private resetSplitResize(): void {
    this.splitAnimationId += 1; this.splitDragging = false; this.splitSettling = false;
    this.splitOverdrag = 0; this.splitDragWidth = 0; this.splitDragTaskId = '';
  }

  private toolContentWidth(): number {
    return this.chatVisible() ? Math.max(0, this.contentWidth() - WORKBENCH_DIVIDER_WIDTH -
      workbenchChatWidth(this.contentWidth(), this.splitRatio)) : this.contentWidth();
  }

  private toolVisibleWidth(): number {
    return this.toolsOpen ? Math.max(0, this.toolContentWidth() - this.splitOverdrag) : 0;
  }
  private backFromProjectList(): boolean {
    if (!this.pinnedProjectsVisible() && !this.taskDrawerVisible()) return false;
    if (!this.canPinProjects()) { this.closeProjectNavigation(); return true; }
    return false;
  }

  private closeProjectNavigation(): void {
    this.resetSplitResize();
    this.dismissKeyboard();
    this.sidebarHidden = true;
    if (this.canPinProjects()) this.projectNavExpanded = false;
    this.dismissOverlays();
  }

  private beginSetup(): void {
    this.navigateSafely(() => {
      this.dismissKeyboard(); this.settingsPages = []; this.setupError = ''; this.refreshCredentials();
      if (!this.setupPending) this.setupDraft = emptySetup();
      const draft = cleanSetup(this.setupDraft)!;
      if (!this.configuredHosts().some((host: HostProfile) => host.id === draft.hostId)) draft.hostId = '';
      draft.step = this.connectionOriginSetup && this.connectionReady ? 2 : 1;
      this.setupDraft = draft; this.setupCredentialId = this.hosts.find((host: HostProfile) => host.id === draft.hostId)?.credentialId ?? '';
      this.setupPending = true; this.setupOpen = true; this.connectionOpen = false; this.persist();
    });
  }

  private updateSetup(field: string, value: string): void {
    const next = cleanSetup(this.setupDraft)!;
    if (field === 'hostname') next.hostname = value;
    else if (field === 'username') next.username = value;
    else if (field === 'port') next.port = value;
    else if (field === 'directory') next.directory = value;
    else if (field === 'prompt') next.prompt = value;
    this.setupDraft = next; this.setupError = ''; this.saveSoon();
  }

  private setupCredentials(): CredentialInfo[] {
    const local = this.configuredHosts().some((host: HostProfile) => host.id === this.setupDraft.hostId && !!host.localEnvironment);
    return this.credentials.filter((item: CredentialInfo) => local || !item.deviceOnly);
  }

  private selectSetupHost(id: string): void {
    const next = cleanSetup(this.setupDraft)!;
    const host = this.configuredHosts().find((item: HostProfile) => item.id === id);
    if (next.hostId !== (host?.id ?? '')) next.directory = '';
    next.hostId = host?.id ?? ''; next.hostname = host?.hostname ?? '';
    next.username = host?.username ?? ''; next.port = host ? host.port.toString() : '22';
    this.setupCredentialId = host?.credentialId ?? '';
    this.setupDraft = next; this.setupError = ''; this.saveSoon();
  }

  private pauseSetup(): void {
    if (this.setupSaving) return;
    this.dismissKeyboard(); this.setupOpen = false; this.setupError = '';
    if (this.connectionOriginSetup && SshRuntime.manager().hasSession(this.connectionSessionId)) this.connectionOpen = true;
    this.persist();
  }

  private setupBack(): void { if (this.setupDirectoryOpen) { this.setupDirectoryBackRequest++; return; } this.pauseSetup(); }

  private async nextSetup(): Promise<void> {
    if (this.setupSaving || !this.store) return;
    this.setupSaving = true; this.setupError = '';
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    try {
      const draft = cleanSetup(this.setupDraft)!;
      if (draft.step === 1) {
        const credential = this.credentials.find((item: CredentialInfo) => item.id === this.setupCredentialId);
        const saved = await ApplicationRuntime.hosts().prepareSetup(draft, this.setupCredentialId,
          credential?.kind === 'password' || credential?.kind === 'privateKey' ? credential.kind : undefined);
        this.applyState(this.store.snapshot()); this.startDirectConnection(saved.host, true);
      } else {
        if (!this.connectionReady || SshRuntime.manager().state(this.connectionSessionId).phase !== 'ready')
          throw new Error(this.localized($r('app.string.app_the_terminal_is_disconnected_reconnect_it_before_linking_a_42')));
        await ApplicationRuntime.management().completeSetup(draft, this.connectionSessionId);
        this.applyState(this.store.snapshot()); this.connectionSessionId = ''; this.connectionReady = false; this.connectionOriginSetup = false;
        this.connectionOpen = false; this.setupOpen = false;
        this.toolsOpen = true; this.dismissOverlays();
        this.toast(this.localized($r('app.string.app_project_linked_the_current_terminal_stays_in_place_43')));
      }
      this.dismissKeyboard();
    } catch (error) { this.setupError = (error as Error).message || this.localized($r('app.string.app_could_not_save_try_again_44')); }
    this.setupSaving = false;
  }

  private startDirectConnection(host: HostProfile, fromSetup: boolean, initialPassword: string = ''): void {
    if (host.removed) return;
    this.connectionHost = host; this.connectionOriginSetup = fromSetup; this.connectionReady = false;
    this.connectionCloseConfirm = false; this.connectionSessionId = 'direct-' + Date.now();
    this.setupOpen = false; this.connectionOpen = true;
    SshRuntime.manager().connect(this.connectionSessionId, host, '~/', initialPassword);
  }

  private openConfigurationRequest(): void {
    if (!this.ready || !this.workbenchForeground || !this.applicationConfigurationRequest) return;
    if (this.configurationNavigationRequest) return;
    // A tool can finish during a native save. Keep its request until navigation can protect the current draft.
    if (this.hostEditor.saving || this.hostEditor.deleteBusy || this.managementBusy || this.projectSaving || this.setupSaving ||
      this.settingsEditors.credentialsEditorState.busy || this.pendingNavigation) {
      if (this.configurationRequestTimer === -1) this.configurationRequestTimer = setTimeout((): void => {
        this.configurationRequestTimer = -1; this.openConfigurationRequest();
      }, 250);
      return;
    }
    const payload = this.applicationConfigurationRequest;
    try {
      const request = JSON.parse(payload) as ConfigurationInteraction;
      if (!['credentialImport', 'credentialPassword', 'credentialUnlock', 'modelAccount', 'modelLogin'].includes(request.kind)) throw new Error(this.localized($r('app.string.app_invalid_configuration_interaction_type_45')));
      this.configurationNavigationRequest = payload;
      this.navigateSafely(() => {
        this.configurationNavigationRequest = '';
        if (!this.ready || !this.workbenchForeground) return;
        if (payload !== this.applicationConfigurationRequest) { this.openConfigurationRequest(); return; }
        this.openSettingsPage(request.kind.startsWith('credential') ? 'credentials' : 'accounts');
        this.settingsEditors.credentialSelectionMode = false; this.settingsEditors.credentialSelectionKind = '';
        this.nativeConfigurationRequest = payload;
        AppStorage.setOrCreate('applicationConfigurationRequest', '');
        this.toast(request.kind === 'credentialUnlock' ? this.localized($r('app.string.app_unlock_credentials_on_this_page_then_continue_the_task_46')) : this.localized($r('app.string.app_complete_setup_on_this_page_then_continue_the_task_47')));
      });
    } catch (_) { this.configurationNavigationRequest = ''; AppStorage.setOrCreate('applicationConfigurationRequest', ''); }
  }

  private openArchives(): void {
    this.navigateSafely(() => {
      this.archivesReturnToNavigation = this.pinnedProjectsVisible() || this.taskDrawerVisible();
      this.dismissKeyboard(); this.dismissOverlays(); this.archiveError = ''; this.archivesOpen = true;
    });
  }
  private closeArchives(): void {
    if (this.sessionActionBusy) return;
    this.dismissKeyboard(); this.archivesOpen = false;
    if (this.archivesReturnToNavigation) this.ensureProjectNavigation();
    this.archivesReturnToNavigation = false;
  }
  private async deleteArchivedSession(id: string): Promise<void> {
    await this.deleteArchivedSessions([id]);
  }
  private async deleteArchivedSessions(ids: string[]): Promise<void> {
    if (this.sessionActionBusy || !this.store) return;
    this.sessionActionBusy = true; this.archiveError = ''; this.dismissKeyboard();
    try {
      this.store.stage(this.snapshot());
      const selected = this.tasks.filter((item: TaskSession) => ids.includes(item.id));
      const localOnly = selected.every((task: TaskSession) => !isGlobalTask(task) &&
        !this.hosts.some((host: HostProfile) => host.id === task.hostId && !host.removed));
      await ApplicationRuntime.management().deleteSessions(ids, ids.length === 1);
      this.toast(localOnly ? this.localized($r('app.string.app_local_archives_removed_remote_content_is_preserved_48')) : this.localized($r('app.string.app_selected_sessions_permanently_deleted_49')));
    } catch (error) { this.archiveError = (error as Error).message || this.localized($r('app.string.app_deletion_is_incomplete_continue_cleanup_50')); }
    finally { this.sessionActionBusy = false; }
  }
  private async cleanRemovedHost(id: string): Promise<void> {
    if (this.sessionActionBusy || !this.store || this.hosts.some((host: HostProfile) => host.id === id && !host.removed)) return;
    this.sessionActionBusy = true; this.archiveError = ''; this.dismissKeyboard();
    try { await this.removeHostFromPhone(id); }
    catch (error) { this.archiveError = (error as Error).message || this.localized($r('app.string.app_local_cleanup_is_incomplete_try_again_51')); }
    finally { this.sessionActionBusy = false; }
  }
  private openSettings(): void {
    this.navigateSafely(() => { this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = ''; this.openSettingsPage('overview'); });
  }

  private openSettingsPage(page: SettingsPageRoute, parent?: SettingsPageRoute): void {
    if (this.settingsPages.length === 0) {
      this.settingsReturnToProjectNavigation = this.pinnedProjectsVisible() || this.taskDrawerVisible();
    }
    // Callers resolve dirty editors first; settings must not retain an invisible sidebar guard.
    this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
    this.hostEditor.deleteConfirm = false;
    this.dismissKeyboard(); this.dismissOverlays();
    this.settingsPages = adaptSettingsPages(openSettingsPage(this.settingsPages, page, parent), this.viewportWidth);
    this.settingsScrollRequest += 1;
  }

  private selectSettingsCategory(category: SettingsCategory): void {
    if (this.hostEditor.deleteBusy) return;
    const next = selectSettingsCategory(this.settingsPages, category);
    if (next === this.settingsPages) return;
    this.navigateSafely(() => {
      this.hostEditor.deleteConfirm = false; this.settingsEditors.credentialSelectionMode = false; this.settingsEditors.credentialSelectionKind = '';
      this.dismissKeyboard(); this.settingsPages = next; this.settingsScrollRequest += 1;
    });
  }

  private exitSettings(): void {
    if (this.hostEditor.deleteBusy) return;
    this.navigateSafely(() => {
      this.hostEditor.deleteConfirm = false; this.dismissKeyboard(); this.settingsPages = [];
      this.finishSettingsReturn();
    });
  }

  private finishSettingsReturn(): void {
    this.finishCredentialReturn();
    if (this.settingsPages.length > 0 || this.connectionOpen) return;
    this.firstRunEditing = '';
    const restoreNavigation = this.settingsReturnToProjectNavigation;
    this.settingsReturnToProjectNavigation = false;
    if (restoreNavigation) this.ensureProjectNavigation();
  }

  private async refreshCredentials(): Promise<void> {
    try { this.credentials = await CredentialRuntime.vault().list(); }
    catch (_) { this.toast(this.localized($r('app.string.app_could_not_read_the_credential_vault_52'))); }
  }

  private credentialDeleted(id: string): void {
    if (this.hostEditor.credentialId === id) this.hostEditor.credentialId = '';
  }

  private returnFromSettingsPage(): void {
    if (this.hostEditor.deleteBusy) return;
    if (this.hostEditor.deleteConfirm) { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; return; }
    if (this.settingsEditors.ownsBack(this.activeSettingsPage())) { this.popSettingsPage(); return; }
    this.navigateSafely(() => this.popSettingsPage());
  }

  private popSettingsPage(): void {
    if (this.activeSettingsPage() === 'host') this.hostEditor.password = '';
    this.dismissKeyboard(); this.settingsPages = backSettingsPage(this.settingsPages, this.viewportWidth);
    if (this.settingsPages.length === 0) this.finishSettingsReturn();
    this.settingsScrollRequest += 1;
  }

  private clearCredentialReturn(): void {
    this.credentialReturnSettings = []; this.credentialReturnSession = ''; this.credentialReturnHost = ''; this.settingsEditors.credentialSelectionMode = false;
    this.settingsEditors.credentialSelectionKind = ''; this.settingsEditors.credentialDeviceOnlySelection = false;
    this.credentialReturnToConnection = false;
  }

  private finishCredentialReturn(): void {
    const reopenConnection = this.credentialReturnToConnection; const pages = this.credentialReturnSettings.slice();
    this.clearCredentialReturn();
    if (reopenConnection) { this.settingsPages = pages; this.connectionOpen = true; }
  }

  private openCredentialsForTerminal(sessionId: string, generation: number): void {
    if (!SshRuntime.manager().hasSession(sessionId)) return;
    const state = SshRuntime.manager().state(sessionId);
    if (state.generation !== generation || state.phase !== 'auth') { this.toast(this.localized($r('app.string.app_connection_state_changed_return_to_the_terminal_and_try_53'))); return; }
    this.credentialReturnSettings = this.settingsPages.slice();
    this.credentialReturnSession = sessionId; this.credentialReturnGeneration = generation;
    this.credentialReturnHost = state.hostId ?? ''; this.credentialReturnToConnection = this.connectionOpen;
    const host = this.connectionOpen ? this.connectionHost : this.hosts.find((item: HostProfile) => item.id === this.credentialReturnHost);
    this.settingsEditors.credentialSelectionMode = true;
    this.settingsEditors.credentialSelectionKind = host?.localEnvironment === 'hishell' ? 'privateKey' : '';
    this.settingsEditors.credentialDeviceOnlySelection = !!host?.localEnvironment; this.connectionOpen = false;
    this.settingsPages = ['credentials']; this.refreshCredentials();
  }

  private selectCredentialFromManager(credential: CredentialInfo): void {
    if (credential.deviceOnly && !this.settingsEditors.credentialDeviceOnlySelection) return;
    if (this.credentialReturnSession) {
      const manager = SshRuntime.manager();
      if (!manager.hasSession(this.credentialReturnSession)) { this.toast(this.localized($r('app.string.app_the_original_terminal_was_closed_select_a_connection_again_54'))); return; }
      const state = manager.state(this.credentialReturnSession);
      if (state.generation !== this.credentialReturnGeneration || state.hostId !== this.credentialReturnHost ||
        !manager.selectCredential(this.credentialReturnSession, credential.id, credential.kind)) {
        this.toast(this.localized($r('app.string.app_the_connection_changed_return_to_the_terminal_and_reconnect_55'))); return;
      }
      this.settingsPages = []; this.finishCredentialReturn(); this.toast(this.localized($r('app.string.app_credential_selected_confirm_its_use_in_the_terminal_56')));
    } else {
      this.hostEditor.credentialId = credential.id; this.hostEditor.keepDraft(); this.settingsEditors.credentialSelectionMode = false; this.popSettingsPage();
    }
  }

  private activeSettingsPage(): SettingsPageRoute | '' {
    return this.settingsPages[this.settingsPages.length - 1] ?? '';
  }

  private settingsBackLabel(): string {
    const parent = this.settingsPages[this.settingsPages.length - 2];
    if (parent === 'connections') return this.localized($r('app.string.app_back_to_ssh_connections_57'));
    if (parent === 'overview') return this.localized($r('app.string.app_back_to_settings_58'));
    return this.settingsReturnToProjectNavigation ? this.localized($r('app.string.app_back_to_sessions_59')) : this.localized($r('app.string.app_back_to_workbench_60'));
  }

  private configuredHosts(): HostProfile[] {
    return this.hosts.filter((host: HostProfile) => !host.removed);
  }


  private navigationSnapshot(): ProjectNavigationState {
    return { collapsedHostIds: this.collapsedHostIds.slice(), collapsedProjectIds: this.collapsedProjectIds.slice(),
      pinnedCollapsed: this.pinnedCollapsed, remoteCollapsed: this.remoteCollapsed, globalCollapsed: this.globalCollapsed,
      recentTaskIds: this.recentTaskIds.slice(), recentCollapsed: this.recentCollapsed };
  }

  private setProjectNavigation(value: ProjectNavigationState): void {
    this.collapsedHostIds = value.collapsedHostIds; this.collapsedProjectIds = value.collapsedProjectIds;
    this.recentTaskIds = value.recentTaskIds?.slice() ?? []; this.recentCollapsed = value.recentCollapsed === true;
    this.sessionActivities = this.sessionActivities.filter((entry: SessionActivityEntry) => this.tasks.some((task: TaskSession) => task.id === entry.taskId));
    this.pinnedCollapsed = value.pinnedCollapsed === true;
    this.remoteCollapsed = value.remoteCollapsed === true; this.globalCollapsed = value.globalCollapsed === true;
  }

  private navigationRows(): ProjectNavigationRow[] {
    this.sidebarRowsRevision;
    return sidebarNavigationRows(this.hosts, this.projects, this.tasks, this.navigationSnapshot());
  }

  private rememberRecentTask(task: TaskSession | undefined): void {
    if (!task) return;
    const next = rememberRecentSession(this.recentTaskIds, task.id, this.projects, this.tasks);
    if (next === this.recentTaskIds) return;
    this.recentTaskIds = next; this.saveSoon();
  }

  private togglePinnedSessions(): void {
    ChatTextSelection.dismiss(); this.navigationRevealId = '';
    try { this.projectNavigationScroller.closeAllSwipeActions(); }
    catch (_) { /* A fold transition can temporarily detach the list controller. */ }
    this.pinnedCollapsed = !this.pinnedCollapsed; this.saveSoon();
  }

  private toggleSidebarSection(section: 'remote' | 'global' | 'recent'): void {
    ChatTextSelection.dismiss(); this.navigationRevealId = '';
    try { this.projectNavigationScroller.closeAllSwipeActions(); }
    catch (_) { /* The list can detach during a fold transition. */ }
    if (section === 'recent') this.recentCollapsed = !this.recentCollapsed;
    else if (section === 'remote') this.remoteCollapsed = !this.remoteCollapsed;
    else this.globalCollapsed = !this.globalCollapsed;
    this.saveSoon();
  }

  private async changeSessionOrganization(id: string, action: string, pinned?: boolean): Promise<void> {
    if (this.sessionActionBusy || !this.store || (action === 'pin' && pinned === undefined)) return;
    const task = this.tasks.find((item: TaskSession) => item.id === id);
    if (!task) return;
    if (action === 'archive' && ((this.voiceInput.busy && this.voiceInput.taskId === id) || (this.selectedTaskId === id &&
      (this.attachmentsBusy() || this.forkBusy)))) {
      this.toast(this.localized($r('app.string.app_finish_uploading_forking_or_voice_input_in_this_session_34'))); return;
    }
    this.sessionActionBusy = true; this.archiveError = '';
    try {
      this.store.stage(this.snapshot());
      const result = action === 'pin' ?
        await ApplicationRuntime.service().execute('pin_session', { sessionId: id, pinned }, '') :
        await ApplicationRuntime.service().execute('archive_session', { sessionId: id, archived: action === 'archive' }, '');
      this.toast(result);
      // Pinning changes the top-level groups, not just this row's pin icon. Rebuild now and
      // reveal the pinned section so a new pin cannot appear to have vanished.
      if (action === 'pin' && pinned === true) {
        this.pinnedCollapsed = false;
        try { this.projectNavigationScroller.scrollToIndex(0, false, ScrollAlign.START); } catch (_) {}
      }
      this.sidebarRowsRevision += 1;
      this.saveSoon();
    } catch (error) {
      const message = (error as Error).message || this.localized($r('app.string.app_the_operation_failed_try_again_61'));
      if (action === 'restore') this.archiveError = message;
      else this.toast(message);
    } finally { this.sessionActionBusy = false; }
  }

  private async restoreArchivedSessions(ids: string[]): Promise<void> {
    if (this.sessionActionBusy || !this.store) return;
    this.sessionActionBusy = true; this.archiveError = '';
    try {
      this.store.stage(this.snapshot());
      await ApplicationRuntime.service().archiveSessions(ids, false);
      this.toast(this.localizedQuantity($r('app.plural.app_sessions_restored'), ids.length, ids.length));
    } catch (error) { this.archiveError = (error as Error).message || this.localized($r('app.string.app_could_not_restore_try_again_64')); }
    finally { this.sessionActionBusy = false; }
  }

  private revealProject(projectId: string, taskId: string = ''): void {
    const project = this.projects.find((item: ProjectProfile) => item.id === projectId);
    if (!project) {
      if (isGlobalTask(this.tasks.find((task: TaskSession) => task.id === taskId))) {
        this.globalCollapsed = false; this.navigationRevealId = 'task-' + taskId;
      }
      return;
    }
    this.setProjectNavigation(revealProjectNavigation(this.navigationSnapshot(), project));
    const task = this.tasks.find((item: TaskSession) => item.id === taskId);
    this.navigationRevealId = task && !isTaskDraft(task) ? 'task-' + taskId : 'project-' + projectId;
  }

  private toggleProject(id: string): void {
    ChatTextSelection.dismiss(); this.navigationRevealId = '';
    this.collapsedProjectIds = toggleNavigationId(this.collapsedProjectIds, id); this.saveSoon();
  }

  private toggleMachine(id: string): void {
    ChatTextSelection.dismiss(); this.navigationRevealId = '';
    this.collapsedHostIds = toggleNavigationId(this.collapsedHostIds, id); this.saveSoon();
  }

  private manageMachine(host: HostProfile): void {
    if (!host.removed) this.navigateSafely(() => this.openHost(host));
  }

  private openProject(project?: ProjectProfile, createTaskAfter: boolean = false, initialHostId: string = ''): void {
    const open = (): void => {
      this.projectReturnToProjects = this.pinnedProjectsVisible() || this.taskDrawerVisible();
      this.dismissKeyboard(); this.projectReturnManagement = this.managedKind === 'project' ? this.managedId : '';
      this.projectDirectoryOpen = false; this.projectDirectoryReady = false;
      this.projectReturnSession = this.newTaskPageOpen;
      this.projectInDialog = !project || project.locations.length === 0 || this.newTaskPageOpen || createTaskAfter || this.projectReturnManagement !== '';
      this.projectInitialHostId = initialHostId || this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)?.hostId || '';
      this.projectDraft = project ?? newProject(this.localized($r('app.string.app_new_project_31'))); this.projectError = '';
      this.projectSaveRequest = 0; this.projectExitPending = false;
      this.createAfterProject = createTaskAfter; this.projectPageOpen = true;
      this.newTaskPageOpen = false; this.managedKind = '';
      if (!this.projectInDialog) { this.dismissOverlays(); this.ensureProjectNavigation(); }
    };
    // This is a child step of creation, so keep the parent draft without a discard prompt.
    if (this.newTaskPageOpen && createTaskAfter) open();
    else this.navigateSafely(open);
  }

  private async saveProject(project: ProjectProfile): Promise<void> {
    if (this.projectSaving || !this.store) return;
    this.projectSaving = true; this.projectError = '';
    try { await ApplicationRuntime.management().saveProject(project); } catch (_) {
      this.projectSaving = false; this.projectError = this.localized($r('app.string.app_could_not_finish_saving_check_available_storage_and_try_65')); return;
    }
    this.syncApplicationState(this.store.snapshot()); this.projectSaving = false;
    this.revealProject(project.id);
    this.dismissKeyboard(); await this.finishProjectEditor(project);
    this.toast(this.localized($r('app.string.app_project_saved_66')));
  }

  private closeProjectPage(): void {
    this.navigateSafely(() => this.finishProjectEditor());
  }

  private async finishProjectEditor(saved?: ProjectProfile): Promise<void> {
    this.projectDirectoryOpen = false; this.projectDirectoryReady = false;
    const createSession = this.createAfterProject && saved !== undefined;
    const returnToPicker = this.projectReturnSession && !saved;
    if (this.projectReturnManagement) {
      this.managedKind = 'project'; this.managedId = this.projectReturnManagement;
      this.managedName = saved?.name ?? this.projects.find((item: ProjectProfile) => item.id === this.managedId)?.name ?? '';
    } else if (!this.projectInDialog) this.restoreProjectNavigation();
    this.projectPageOpen = false; this.projectInDialog = false; this.projectExitPending = false;
    this.newTaskPageOpen = returnToPicker;
    this.projectReturnSession = false; this.projectReturnManagement = ''; this.createAfterProject = false;
    if (createSession && saved) await this.createTask(saved.id);
  }

  private restoreProjectNavigation(): void {
    if (!this.projectReturnToProjects) return;
    this.projectReturnToProjects = false;
    this.ensureProjectNavigation();
  }

  private startVoice(): void {
    const task = this.task();
    if (!task || this.forkBusy || this.voiceInput.busy || !this.workbenchForeground) return;
    this.dismissKeyboard();
    if (!this.voiceController) this.voiceController = new VoiceInputController(
      this.getUIContext().getHostContext() as common.UIAbilityContext,
      (taskId: string): string | undefined => {
        const current = this.tasks.find((item: TaskSession) => item.id === taskId && !item.archived);
        return taskId === this.selectedTaskId ? current?.draft : undefined;
      },
      (taskId: string, text: string): void => this.setDraft(text, taskId),
      (state: VoiceInputState): void => { this.voiceInput = state; });
    this.voiceController.start(task.id, this.voiceInput.taskId === task.id && this.voiceInput.permissionRequired);
  }

  private task(): TaskSession {
    return this.tasks.find((item: TaskSession) => item.id === this.selectedTaskId) ?? this.tasks[0];
  }

  private workspaceHost(): HostProfile | undefined { return isGlobalTask(this.task()) ? undefined : this.host(); }

  private host(): HostProfile {
    return this.hosts.find((item: HostProfile) => item.id === this.task()?.hostId) ?? this.hosts[0];
  }

  /** Create once from navigation/load events; rendering only reads the stored workspace. */
  private ensureTaskWorkspace(): boolean {
    const task = this.task();
    if (!task || this.workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(task.hostId, task.directory))) return false;
    this.workspaces = this.workspaces.concat([newWorkspace(task.hostId, task.directory)]);
    return true;
  }

  private workspace(): ProjectWorkspace {
    const task = this.task();
    const workspace = this.workspaces.find((item: ProjectWorkspace) => item.id === workspaceKey(task.hostId, task.directory));
    if (!workspace) throw new Error(this.localized($r('app.string.app_the_task_workspace_is_not_initialized_67')));
    return workspace;
  }
  private updateTask(task: TaskSession): void {
    this.tasks = this.tasks.map((item: TaskSession) => item.id === task.id ? task : item);
    this.saveSoon();
  }

  private updateWorkspace(workspace: ProjectWorkspace): void {
    if (this.workspaces.some((item: ProjectWorkspace) => item.id === workspace.id)) {
      this.workspaces = this.workspaces.map((item: ProjectWorkspace) => item.id === workspace.id ? workspace : item);
    } else { this.workspaces = this.workspaces.concat([workspace]); }
    this.saveSoon();
  }

  private setDraft(value: string, taskId: string = this.selectedTaskId): void {
    this.terminalFocusTarget = '';
    const original = this.tasks.find((task: TaskSession) => task.id === taskId);
    if (!original || original.draft === value || (this.forkBusy && original.forkDraft !== undefined)) return;
    if (taskId === this.identitySendTask) this.cancelSendIdentity();
    const task = copyTaskSession(original); task.draft = value; this.updateTask(task);
  }


  private attachmentWorkbench(): AttachmentWorkbench {
    return { context: (): common.UIAbilityContext => this.getUIContext().getHostContext() as common.UIAbilityContext,
      tasks: (): TaskSession[] => this.tasks, hosts: (): HostProfile[] => this.hosts,
      updateTask: (task: TaskSession): void => this.updateTask(task), setTasks: (tasks: TaskSession[]): void => { this.tasks = tasks; },
      toast: (message: string): void => this.toast(message), credentialsNeeded: (): void => { this.refreshCredentials(); } };
  }
  private attachmentFiles(): AttachmentFiles { return this.uploads.files(this.attachmentWorkbench()); }
  private attachmentsBusy(): boolean { return this.uploads.busy || this.uploads.picking; }
  private async addAttachments(imagesOnly: boolean = false): Promise<void> {
    if (!this.forkBusy) await this.uploads.add(this.attachmentWorkbench(), this.task(), this.host(), imagesOnly);
  }

  private async loadResources(): Promise<AgentResource[]> {
    const task = this.task(); const host = this.host();
    if (!task || !host || host.removed) throw new Error(this.localized($r('app.string.app_select_an_available_project_first_69')));
    if (task.forkOrigin && !task.forkOrigin.contextReady) throw new Error(this.localized($r('app.string.app_restoring_branch_context_try_again_later_70')));
    await AgentRuntime.manager().connect(task, host);
    return AgentRuntime.manager().resources(task.id);
  }
  private imageAttachments(images: AgentImageInput[] | undefined, task: TaskSession): TaskAttachment[] {
    const host = this.hosts.find((item: HostProfile) => item.id === task.hostId);
    return attachmentsFromHistoryImages(images, host, task.directory, (): string => util.generateRandomUUID());
  }
  private restoreQueuedImages(entry: AgentQueuedMessage): void {
    const original = this.task(); if (!original || this.forkBusy) return;
    const restored = this.imageAttachments(entry.images, original).filter((file: TaskAttachment) =>
      !original.attachments?.some((current: TaskAttachment) => current.remotePath === file.remotePath));
    if ((original.attachments?.length ?? 0) + restored.length > MAX_ATTACHMENTS) { this.toast(this.localized($r('app.string.app_more_than_10_attachments_remove_some_before_continuing_71'))); return; }
    const next = copyTaskSession(original);
    const prompt = attachmentDraftFromPrompt(entry.prompt, entry.images);
    next.draft = next.draft.trim() ? next.draft + '\n\n' + prompt : prompt;
    next.attachments = (next.attachments ?? []).concat(restored); this.updateTask(next);
  }

  private retryAttachment(id: string): void { this.uploads.retry(this.attachmentWorkbench(), this.task(), this.host(), id); }

  private removeAttachment(id: string): void {
    const current = this.task(); if (!current || this.forkBusy) return;
    const next = copyTaskSession(current);
    next.attachments = (next.attachments ?? []).filter((file: TaskAttachment) => file.id !== id);
    this.updateTask(next); this.removeUnreferencedAttachment(id);
  }

  private removeUnreferencedAttachment(id: string): void { this.uploads.release(this.attachmentWorkbench(), id); }
  private cancelAttachmentUploads(): void { this.uploads.cancel(this.attachmentWorkbench()); }

  @Builder private attachmentAuthentication() {
    Column() {
      Text(this.localized($r('app.string.app_upload_files_for_host'), this.uploads.host.name)).fontSize(ComponentMetrics.typeLabel).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).padding(12)
      SshConnectionPane({ host: this.uploads.host, state: this.uploads.state, credentials: this.credentials,
        selectedCredentialId: this.uploads.state.credentialId ?? '', credentialBusy: this.uploads.state.credentialBusy ?? false,
        allowCredentialManagement: false, authActionLabel: this.localized($r('app.string.app_authenticate_and_upload_74')),
        onSelectCredential: (credential: CredentialInfo) => this.uploads.connection?.selectCredential(credential.id, credential.kind),
        onCancel: () => this.cancelAttachmentUploads(), onTrust: () => { this.uploads.connection?.trust(); },
        onAuthenticate: (kind: string, secret: string, passphrase: string) => this.uploads.connection?.authenticate(kind, secret, passphrase),
        onUseSaved: () => { this.uploads.connection?.useSaved(); } }).width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  private sideChatShown(): boolean {
    return !!this.sideChatOpenId && this.sideChatOpenId === this.selectedTaskId && this.conversationVisible();
  }

  private sideChatWide(): boolean { return windowSizeClass(this.chatWidth()) === 'expanded'; }

  private sideChatUnavailable(task: TaskSession): string {
    if (task.archived || task.deletion || sessionDeletionPending(task.id) || this.sessionContextChanging(task) ||
      this.agentView.taskId !== task.id || !this.agentView.connected || !this.agentView.accountId || !this.agentView.modelId) {
      return this.localized($r('app.string.side_chat_connect'));
    }
    if (!isGlobalTask(task) && !this.agentView.capabilities.includes('session.side')) {
      return this.localized($r('app.string.side_chat_runtime_required'));
    }
    return '';
  }

  private closeSideChat(): void {
    if (!this.sideChatOpenId) return;
    this.sideChatOpenId = ''; this.sideChatView = emptySideChat(); this.dismissKeyboard();
  }

  private openSideChat(fromComposer: boolean = false): void {
    const task = this.task();
    if (!task || !this.conversationVisible()) return;
    this.sideChats.retain(this.tasks.filter((item: TaskSession) => !item.archived && !item.deletion).map((item: TaskSession) => item.id));
    this.sideChatOpenId = task.id;
    this.sideChatView = this.sideChats.view(task.id);
    if (!fromComposer) return;
    const question = sideChatCommand(task.draft);
    if (question === undefined) return;
    if (task.attachments?.length) { this.sideChats.error(task.id, 'attachments'); return; }
    if (!question) { this.setDraft('', task.id); return; }
    if (this.sideChatView.requestId || this.sideChatView.draft.trim()) { this.sideChats.error(task.id, 'existing_draft'); return; }
    if (question.length > SIDE_QUESTION_MAX || question.includes('\u0000')) { this.sideChats.error(task.id, 'length'); return; }
    this.sideChats.draft(task.id, question);
    this.setDraft('', task.id);
    if (!this.sideChatUnavailable(task)) this.askSideChat();
  }

  private async askSideChat(): Promise<void> {
    const task = this.task();
    if (!task || !this.sideChatShown() || this.sideChatUnavailable(task)) return;
    const view = this.sideChats.view(task.id);
    const requestId = 'side-' + util.generateRandomUUID();
    const runtime = isGlobalTask(task) ? LocalAgentRuntime.manager() : AgentRuntime.manager();
    if (!this.sideChats.start(task.id, requestId, () => runtime.cancelSideChat(task.id, requestId))) return;
    const current = (): boolean => this.sideChats.current(task.id, requestId) && !sessionDeletionPending(task.id) &&
      this.tasks.some((item: TaskSession) => item.id === task.id && !item.archived && !item.deletion && item.hostId === task.hostId &&
        item.projectId === task.projectId && item.directory === task.directory);
    let answer: string | null = null;
    let error = 'failed';
    try {
      if (!AppIdentityRuntime.signedIn() && await AppIdentityRuntime.restoreForSend() !== 'ready') { error = 'identity'; return; }
      if (current()) answer = await runtime.askSideChat(task, requestId, view.draft, view.turns.slice(-4), current);
    } catch (_) {} finally { this.sideChats.finish(task.id, requestId, current() ? answer : null, error); }
  }

  private async enqueueAgent(mode: 'steer' | 'followUp'): Promise<void> {
    if (this.voiceInput.busy) return;
    const task = this.task(); const host = this.host(); if (!task || !host) return;
    if (sideChatCommand(task.draft) !== undefined) { this.openSideChat(true); return; }
    if (this.sessionContextChanging(task) || this.identitySendTask) return;
    if (!AppIdentityRuntime.signedIn() && !(await this.waitForSendIdentity(task))) return;
    const generation = this.restoreGeneration;
    try { this.rememberRecentTask(task); await ApplicationRuntime.sessions().enqueue(task, mode, '', () => this.restoreGeneration === generation); }
    catch (error) { this.toast((error as Error).message); }
  }
  private async cancelQueuedAgent(requestId: string): Promise<void> {
    try { await ApplicationRuntime.sessions().cancelQueued(this.selectedTaskId, requestId); }
    catch (error) { this.toast((error as Error).message); }
  }
  private async steerQueuedAgent(requestId: string): Promise<void> {
    if (!this.requireAppIdentity()) return;
    await ApplicationRuntime.sessions().steerQueued(this.selectedTaskId, requestId);
  }
  private async compactAgent(): Promise<void> {
    if (!this.requireAppIdentity()) return;
    try { await ApplicationRuntime.sessions().compact(this.selectedTaskId); }
    catch (error) { this.toast((error as Error).message); }
  }
  @State private forkBusy: boolean = false;
  private async forkAgent(messageId: string, editing: boolean = false): Promise<void> {
    const source = this.task(); if (!source || this.forkBusy || !this.store || (editing && this.attachmentsBusy())) return;
    if (editing) this.forkBusy = true;
    try {
      const targetId = await ApplicationRuntime.forks().preview(source.id, messageId, editing);
      if (targetId !== source.id && this.selectedTaskId === source.id) {
        const target = this.tasks.find((task: TaskSession) => task.id === targetId);
        if (target) this.selectTask(target, '', true);
      }
    } catch (error) { this.toast((error as Error).message); }
    finally { if (editing) this.forkBusy = false; }
  }
  private async sendEditedMessage(task: TaskSession): Promise<void> {
    if (!task.forkDraft?.entryId || this.forkBusy) return;
    this.forkBusy = true;
    try { await ApplicationRuntime.forks().sendEdited(task.id); }
    catch (error) { this.toast((error as Error).message); }
    finally { this.forkBusy = false; }
  }

  private async continueAgent(): Promise<void> {
    if (!this.requireAppIdentity()) return;
    const task = this.task(); if (!task || task.forkDraft || this.forkBusy || this.agentView.busy) return;
    this.forkBusy = true;
    const generation = this.restoreGeneration;
    try { this.rememberRecentTask(task); await ApplicationRuntime.sessions().continueSession(task.id, '', () => this.restoreGeneration === generation); }
    finally { this.forkBusy = false; }
  }

  private restoreForkSource(source: TaskSession): TaskSession { return ApplicationRuntime.forks().restoreSource(source); }
  private async cancelForkPreview(): Promise<void> {
    const source = this.task(); if (!source?.forkDraft || this.forkBusy) return;
    if (this.attachmentsBusy()) this.cancelAttachmentUploads();
    this.forkBusy = true;
    try { if (await ApplicationRuntime.forks().cancelPreview(source.id)) this.toast(this.localized($r('app.string.app_returned_to_the_original_session_the_pending_branch_draft_75'))); }
    catch (error) { this.toast((error as Error).message); }
    finally { this.forkBusy = false; }
  }
  private prepareForkTarget(target: TaskSession, _host: HostProfile): Promise<void> { return ApplicationRuntime.forks().prepareTarget(target.id); }
  /** Capture click order before awaiting SSH/model work; late acknowledgements cannot overtake newer sends. */
  private async sendAndRemember(task: TaskSession, browserContinuation?: LocalBrowserContinuation): Promise<void> {
    const generation = this.restoreGeneration;
    if (task.draft.trim() || task.attachments?.some((file: TaskAttachment) => file.status === 'ready')) this.rememberRecentTask(task);
    await ApplicationRuntime.sessions().submit(task, '', false, () => this.restoreGeneration === generation, browserContinuation);
  }

  private async send(continueBrowser: boolean = false): Promise<void> {
    const task = this.task(); if (!task || this.forkBusy || this.voiceInput.busy) return;
    if (sideChatCommand(task.draft) !== undefined) { this.openSideChat(true); return; }
    if (this.sessionContextChanging(task) || this.identitySendTask || ApplicationRuntime.forks().busy(task.id)) return;
    const browserContinuation = continueBrowser && !task.forkDraft ? LocalBrowserRuntime.continueAfterSwitch(task.hostId, task.id) : undefined;
    if (continueBrowser && !browserContinuation) return;
    if (!AppIdentityRuntime.signedIn() && !(await this.waitForSendIdentity(task))) return;
    if (task.forkDraft?.editing) { await this.sendEditedMessage(task); return; }
    if (isGlobalTask(task)) {
      try { await this.sendAndRemember(task, browserContinuation); } catch (error) { this.toast((error as Error).message); }
      return;
    }
    const host = this.host(); if (!host) return;
    if (task.forkDraft) { this.toast(this.localized($r('app.string.application_complete_or_cancel_the_fork_draft_first'))); return; }
    try {
      if (task.forkOrigin && !task.forkOrigin.contextReady) await this.prepareForkTarget(task, host);
      const current = this.tasks.find((item: TaskSession) => item.id === task.id);
      if (current) await this.sendAndRemember(current, browserContinuation);
    } catch (error) { this.toast((error as Error).message); }
  }

  private onSelectedTaskChanged(resume: boolean = false): void {
    if (this.browserScopeTaskId !== this.selectedTaskId) {
      this.browserScopeTaskId = this.selectedTaskId;
      this.browserSelectionEpoch++;
    }
    if (this.sideChatOpenId && this.sideChatOpenId !== this.selectedTaskId) this.closeSideChat();
    if (this.voiceInput.taskId && this.voiceInput.taskId !== this.selectedTaskId) this.voiceController?.cancel();
    if (this.splitDragTaskId && this.splitDragTaskId !== this.selectedTaskId) this.resetSplitResize();
    this.onFocusLayoutChanged();
    if (this.identitySendTask && this.identitySendTask !== this.selectedTaskId) this.cancelSendIdentity();
    if (!this.ready || !this.selectedTaskId) return;
    if (this.ensureTaskWorkspace()) this.saveSoon();
    const entered = this.lastAgentEntryTaskId !== this.selectedTaskId;
    if (entered) { this.identitySendFailure = ''; this.terminalFocusTarget = ''; this.rememberRecentTask(this.task()); }
    this.lastAgentEntryTaskId = this.selectedTaskId;
    if (isGlobalTask(this.task())) {
      this.restoreTaskTools();
      try { this.agentView = LocalAgentRuntime.manager().open(this.task()); }
      catch (error) { this.agentView = LocalAgentRuntime.manager().view(this.selectedTaskId); this.agentView.error = (error as Error).message; }
      this.observeSessionActivity(this.task(), this.agentView);
      this.refreshAgentAccounts(); return;
    }
    this.agentView = AgentRuntime.manager().view(this.selectedTaskId);
    this.observeSessionActivity(this.task(), this.agentView);
    this.refreshAgentAccounts();
    const task = this.task(); const host = this.host();
    if (task && host && !host.removed && !ApplicationRuntime.forks().busy(task.id) &&
      (!task.forkOrigin || task.forkOrigin.contextReady || AgentRuntime.manager().isEnabled(task.id)))
      AgentRuntime.manager().ensureConnected(task, host, resume === true || entered).catch(() => {});
  }

  private observeSessionActivity(task: TaskSession | undefined, view: AgentView): void {
    if (!task) return;
    const next = updateSessionActivity(this.sessionActivities, task, view);
    if (next !== this.sessionActivities) this.sessionActivities = next;
  }

  private onAgentView(view: AgentView): void {
    if (sessionDeletionPending(view.taskId, this.tasks.find((task: TaskSession) => task.id === view.taskId))) return;
    if (view.taskId === this.selectedTaskId) this.agentView = view;
    const original = this.tasks.find((item: TaskSession) => item.id === view.taskId);
    if (!original) return;
    if (!view.snapshot) { this.observeSessionActivity(original, view); return; }
    const source = original.forkDraft?.editing && original.forkDraft.entryId === view.acceptedEditEntryId ? this.restoreForkSource(original) : original;
    let task = projectAgentConversation(source, view.snapshot, view.acceptedEditEntryId ? '' : view.acceptedPrompt ?? '');
    this.observeSessionActivity(task, view);
    if (view.forkDraft !== undefined && task.forkOrigin && !task.forkOrigin.contextReady) {
      task = copyTaskSession(task); task.forkOrigin!.contextReady = true;
    }
    if (task !== original) {
      (original.attachments ?? []).forEach((file: TaskAttachment) => {
        if (!task.attachments?.some((item: TaskAttachment) => item.id === file.id)) {
          // Projection may drop sent files while another local draft still retains them.
          const retained = this.tasks.some((other: TaskSession) => (other.id !== task.id &&
            other.attachments?.some((item: TaskAttachment) => item.id === file.id)) ||
            other.forkDraft?.originalAttachments?.some((item: TaskAttachment) => item.id === file.id));
          if (!retained) this.attachmentFiles().remove(file.id);
        }
      });
      this.updateTask(task);
      if (task.id === this.selectedTaskId && this.ensureTaskWorkspace()) this.saveSoon();
      if (isTaskDraft(original) && !isTaskDraft(task)) {
        // A first accepted turn publishes this draft once, at the top of its project.
        this.tasks = [task].concat(this.tasks.filter((item: TaskSession) => item.id !== task.id));
        if (task.id === this.selectedTaskId) {
          this.rememberRecentTask(task); this.revealProject(task.projectId, task.id);
        }
      }
    }
    if (view.forkDraft !== undefined) this.acknowledgeRecoveredFork(view);
  }

  private canShowPromptSuggestion(taskId: string): boolean {
    const task = this.task();
    return this.ready && this.promptSuggestionsEnabled && task?.id === taskId && this.conversationVisible() && !task.draft &&
      !task.archived && !task.deletion && !task.forkDraft && !task.attachments?.length && !this.voiceInput.busy &&
      this.agentView.taskId === taskId && this.agentView.connected && !this.agentView.busy && !this.agentView.synchronizing &&
      !this.agentView.pendingOperation && this.agentView.snapshot?.status === 'idle' && !this.agentView.snapshot.lastError &&
      !this.agentView.snapshot.activeRunId && !this.agentView.queue.some((item) => ['queued', 'sending', 'unknown'].includes(item.status));
  }

  private visiblePromptSuggestion(id: string): string {
    this.promptSuggestionRevision;
    return this.canShowPromptSuggestion(id) ? ApplicationRuntime.promptSuggestion(id, this.agentView.snapshot) : '';
  }

  private acceptPromptSuggestion(id: string, text: string): void {
    if (text && text === this.visiblePromptSuggestion(id)) this.setDraft(text, id);
  }

  private forkDraftSaving: Set<string> = new Set<string>();
  private async acknowledgeRecoveredFork(view: AgentView): Promise<void> {
    if (view.forkDraft === undefined || this.forkDraftSaving.has(view.taskId) || !this.store) return;
    this.forkDraftSaving.add(view.taskId);
    try {
      // The source prompt was saved with the target before forking. Keep any subsequent edits intact.
      await this.store.save(this.snapshot());
      AgentRuntime.manager().acknowledgeForkDraft(view.taskId);
    } catch (_) {} finally { this.forkDraftSaving.delete(view.taskId); }
  }

  private agentNeedsInteraction(): boolean {
    return this.agentView.sshState.requiresInteraction === true;
  }

  private async refreshAgentAccounts(): Promise<void> {
    try { this.agentAccounts = (await AgentAccountRuntime.store().list()).filter((account: AgentAccountInfo) => validAgentProvider(account.provider)); }
    catch (error) { this.toast((error as Error).message); }
  }

  private connectAgent(): void {
    if (isGlobalTask(this.task())) {
      LocalAgentRuntime.manager().retryEngine();
      try { this.agentView = LocalAgentRuntime.manager().open(this.task()); } catch (error) { this.toast((error as Error).message); }
      return;
    }
    const task = this.task(); const host = this.host();
    if (!task || !host || ApplicationRuntime.forks().busy(task.id)) return;
    this.prepareForkTarget(task, host).then(() => AgentRuntime.manager().connect(task, host))
      .catch((error: Error) => {
        // Failures recorded on the session already appear in the connection banner.
        if (AgentRuntime.manager().view(task.id).connectionError) return;
        this.toast(error.message);
      });
  }

  @State private modelSelectionError: Error | undefined = undefined;
  private modelSelectionTaskId: string = '';
  private modelSelectionMessage(): string {
    if (this.modelSelectionTaskId !== this.agentView.taskId || !this.modelSelectionError) return '';
    const error = this.modelSelectionError as AgentRemoteError;
    return remoteErrorMessage(error.code ?? '', error.originalMessage ?? error.message);
  }
  private selectAgentModel(id: string, modelId: string, thinkingLevel?: string, fastMode?: boolean): void {
    if (!this.task()) return;
    this.modelSelectionError = undefined; this.modelSelectionTaskId = this.task().id;
    const taskId = this.task().id;
    ApplicationRuntime.service().selectSessionModel(taskId, id, modelId, thinkingLevel, fastMode)
      .catch((error: Error) => { if (this.task()?.id === taskId) this.modelSelectionError = error; });
  }
  private async stopAgent(): Promise<void> {
    try { await ApplicationRuntime.service().stopSession(this.task().id); }
    catch (error) { this.toast((error as Error).message); }
  }


  private async verifyAgentAccount(account: AgentAccountInfo): Promise<AgentAccountValidation> {
    return AgentRuntime.manager().verify(account, this.task());
  }

  private openAgentAccounts(): void {
    this.navigateSafely(() => this.openSettingsPage('accounts'));
  }

  private cancelAgentConnection(): void {
    this.dismissKeyboard();
    const id = this.selectedTaskId;
    if (id && this.agentView.taskId === id) AgentRuntime.manager().disconnect(id);
  }
  @Builder private agentAuthentication() {
    SshConnectionPane({ host: this.host(), state: this.agentView.sshState, credentials: this.credentials,
      selectedCredentialId: this.agentView.sshState.credentialId ?? '',
      credentialBusy: this.agentView.sshState.credentialBusy ?? false, authActionLabel: this.localized($r('app.string.app_authenticate_and_connect_agent_76')),
      onSelectCredential: (credential: CredentialInfo) => AgentRuntime.manager().connection(this.task().id)?.selectCredential(credential.id, credential.kind),
      allowCredentialManagement: false,
      onConnect: () => this.connectAgent(), onCancel: () => this.cancelAgentConnection(),
      onTrust: () => { AgentRuntime.manager().connection(this.task().id)?.trust(); },
      onAuthenticate: (kind: string, secret: string, passphrase: string) =>
        AgentRuntime.manager().authenticate(this.selectedTaskId, kind, secret, passphrase),
      onUseSaved: () => { AgentRuntime.manager().connection(this.task().id)?.useSaved(true); } }).width('100%').layoutWeight(1)
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) { WorkbenchIcon({ name: 'terminal', iconSize: 18 }); Text(this.toolsOpen ? this.localized($r('app.string.app_collapse_tools_77')) : this.localized($r('app.string.app_open_tools_78'))).fontSize(ComponentMetrics.typeCaption) }
      }.id('agent-auth-tools').constraintSize({ minHeight: ComponentMetrics.touchSize }).padding({ left: 8, right: 8 }).borderRadius(ComponentMetrics.controlRadius)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .onClick(() => this.toggleWorkspace())
    }.width('100%').padding({ left: 8, right: 8 })
  }

  private selectedBrowserTab(): SessionBrowserTab | undefined {
    const tab = sessionBrowserTab(this.browserTabs, this.selectedTaskId, this.task()?.hostId ?? '');
    return tab?.selected ? tab : undefined;
  }

  private activeToolKind(): ToolKind {
    if (this.selectedBrowserTab()) return 'browser';
    const kind = activeWorkspaceTool(this.workspace())?.kind;
    return kind === 'browser' ? 'tree' : kind ?? 'terminal';
  }

  private pruneBrowserTabs(): void {
    if (!this.browserTabs.length) return;
    const retained = this.browserTabs.filter((tab: SessionBrowserTab): boolean => {
      const task = this.tasks.find((item: TaskSession): boolean => item.id === tab.taskId && item.hostId === tab.hostId);
      return !!task && !task.archived && !task.deletion &&
        workspaceArkWebAvailable(isGlobalTask(task), this.hosts.find((host: HostProfile): boolean => host.id === tab.hostId));
    });
    if (retained.length !== this.browserTabs.length) this.browserTabs = retained;
  }

  private restoreTaskTools(): void {
    const tab = this.selectedBrowserTab();
    if (tab) {
      if (tab.expanded) this.browserTabs = showSessionBrowser(this.browserTabs, tab.taskId, tab.hostId);
      this.toolsOpen = tab.expanded;
    } else this.toolsOpen = this.selectedTaskId ? this.workspace().toolsVisible !== false : false;
  }

  private setToolsVisible(visible: boolean): void {
    this.resetSplitResize();
    const tab = this.selectedBrowserTab();
    if (tab) {
      if (!visible) this.browserSelectionEpoch++;
      this.browserTabs = visible ? showSessionBrowser(this.browserTabs, tab.taskId, tab.hostId) : hideSessionBrowser(this.browserTabs, tab, true);
      this.toolsOpen = visible;
      return;
    }
    this.toolsOpen = visible;
    if (!this.task()) return;
    const workspace = this.workspace(); workspace.toolsVisible = visible; this.updateWorkspace(workspace);
  }

  private leaveBrowserTool(): void {
    const tab = this.selectedBrowserTab();
    if (!tab) return;
    this.browserSelectionEpoch++;
    this.browserTabs = hideSessionBrowser(this.browserTabs, tab, false);
  }

  private browserPaneVisible(): boolean {
    const tab = this.selectedBrowserTab();
    return !!tab && this.toolsOpen && !this.localBrowserBlock(tab.hostId, tab.taskId);
  }

  private browserWorkbenchVisible(): boolean {
    return this.ready && this.workbenchForeground && this.workspaceVisible() && !this.creationDialogOpen() &&
      !this.quickSwitchOpen && !this.identityPageVisible() && !this.imagePreviewActive;
  }

  private canContinueBrowser(hostId: string, taskId: string): boolean {
    const background = !this.workbenchForeground && this.ready && LocalBrowserRuntime.backgroundAllowed();
    if (!background && !this.browserWorkbenchVisible()) return false;
    if (background && !sessionBrowserTab(this.browserTabs, taskId, hostId)?.resident) return false;
    const task = this.tasks.find((item: TaskSession): boolean => item.id === taskId && item.hostId === hostId);
    return !!task && !task.archived && !task.deletion &&
      workspaceArkWebAvailable(isGlobalTask(task), this.hosts.find((host: HostProfile): boolean => host.id === hostId));
  }

  private prepareHiddenBrowser(hostId: string, taskId: string): void {
    if (!this.workbenchForeground || !this.canContinueBrowser(hostId, taskId)) return;
    this.browserTabs = showSessionBrowser(this.browserTabs, taskId, hostId, this.selectedTaskId);
  }

  private localBrowserBlock(hostId: string, taskId: string): string {
    if (!this.ready) return 'The workbench is not ready.';
    if (!this.workbenchForeground) return 'AgentGo is in the background. Bring its window to the foreground.';
    if (this.selectedTaskId !== taskId) return 'The active chat changed. Return to the chat that requested the browser.';
    if (!this.workspaceVisible() || this.creationDialogOpen() || this.quickSwitchOpen || this.identityPageVisible() || this.imagePreviewActive) {
      return 'Another page is covering the chat. Return to the conversation before using the browser.';
    }
    const task = this.task();
    if (task?.id !== taskId || task.hostId !== hostId || task.archived || task.deletion) return 'The browser chat is no longer available.';
    if (!workspaceArkWebAvailable(isGlobalTask(task), this.hosts.find((host: HostProfile): boolean => host.id === hostId))) {
      return 'The built-in browser is not supported on this device or connection.';
    }
    return '';
  }

  private async showLocalBrowser(hostId: string, taskId: string, current: () => boolean): Promise<void> {
    const blocked = this.localBrowserBlock(hostId, taskId);
    if (blocked || !current()) throw new Error(blocked || 'The browser run is no longer active.');
    // The browser belongs to this chat, not the host/directory workspace shared by multiple chats.
    this.revealBrowserTab(hostId, taskId);
  }

  private revealBrowserTab(hostId: string, taskId: string): void {
    this.dismissKeyboard();
    this.resetSplitResize();
    this.terminalFocusTarget = '';
    this.browserTabs = showSessionBrowser(this.browserTabs, taskId, hostId);
    this.toolsOpen = true;
  }

  private async openTool(kind: ToolKind, createNew: boolean = false): Promise<void> {
    if (kind !== 'terminal') this.dismissKeyboard(); else ChatTextSelection.dismiss();
    const task = this.task();
    if (!task) return;
    if (kind === 'browser') {
      if (!this.localBrowserBlock(task.hostId, task.id)) this.revealBrowserTab(task.hostId, task.id);
      return;
    }
    try {
      if (kind === 'terminal') await ApplicationRuntime.workspace().openTerminal(task.id, createNew);
      else await ApplicationRuntime.workspace().openTool(task.id, kind, createNew);
      if (this.selectedTaskId !== task.id) return;
      this.leaveBrowserTool();
      this.setToolsVisible(true);
      if (kind === 'terminal') this.requestTerminalFocus();
    } catch (error) { this.toast((error as Error).message); }
  }
  private async openTurnDiff(taskId: string, turnId: string, path: string): Promise<void> {
    if (this.task()?.id !== taskId) return;
    try {
      const workspace = this.workspace();
      const handle = WorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext,
        this.workspaceHost(), workspace.id, workspace.directory);
      handle.controller.setTurnContext(taskId, (id?: string, file?: string): Promise<AgentTurnChanges> => ApplicationRuntime.sessions().changes(taskId, id, file));
      const loading = handle.controller.openTurn(turnId, path);
      await this.openTool('diff'); await loading;
    } catch (error) { this.toast((error as Error).message); }
  }

  private requestTerminalFocus(): void {
    const terminal = activeWorkspaceTool(this.workspace());
    if (terminal?.kind !== 'terminal' || this.workspaceHost()?.removed) { this.terminalFocusTarget = ''; return; }
    this.terminalFocusTarget = terminal.id; this.terminalFocusRequest++;
  }

  private selectTool(id: string): void {
    this.leaveBrowserTool();
    const next = activateTool(this.workspace(), id);
    if (activeWorkspaceTool(next)?.kind !== 'terminal') this.dismissKeyboard();
    else ChatTextSelection.dismiss();
    this.updateWorkspace(next);
    if (activeWorkspaceTool(next)?.kind === 'terminal') this.requestTerminalFocus();
  }

  private async closeTool(id: string): Promise<void> {
    this.dismissKeyboard();
    try { await ApplicationRuntime.workspace().closeTool(id); } catch (error) { this.toast((error as Error).message); }
  }

  private openSessionRequest(): void {
    if (!this.ready || !this.workbenchForeground || !this.applicationOpenSessionId) return;
    const id = this.applicationOpenSessionId;
    AppStorage.setOrCreate('applicationOpenSessionId', '');
    const task = this.tasks.find((item: TaskSession) => item.id === id && !item.archived);
    if (!task || (!isGlobalTask(task) && !this.projects.some((project: ProjectProfile) => project.id === task.projectId))) {
      this.toast(this.localized($r('app.string.app_this_task_was_archived_or_removed_79'))); return;
    }
    this.selectTask(task, '', true);
  }

  private openPluginTask(target: string, sessionId: string): void {
    const task = this.tasks.find((item: TaskSession): boolean => item.id === sessionId && (isGlobalTask(item) || item.hostId === target));
    if (!task || task.archived) { this.toast(this.localized($r('app.string.app_this_session_is_not_saved_on_this_device_or_80'))); return; }
    this.selectTask(task, '', true);
  }

  private selectTask(task: TaskSession, shortcut: ProjectSessionShortcut = '', closePages: boolean = false): void {
    this.navigateSafely(() => {
      const current = this.tasks.find((item: TaskSession) => item.id === task.id);
      if (!current || current.archived || (!isGlobalTask(current) &&
        !this.projects.some((project: ProjectProfile) => project.id === current.projectId))) return;
      this.selectedTaskId = current.id; this.ensureTaskWorkspace(); this.rememberRecentTask(current);
      if (shortcut === 'recent' && !this.recentCollapsed) this.navigationRevealId = 'recent-task-' + current.id;
      else if (shortcut === 'pinned' && current.pinned && !this.pinnedCollapsed) this.navigationRevealId = 'pinned-task-' + current.id;
      else this.revealProject(current.projectId, current.id);
      this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
      if (closePages) { this.settingsPages = []; this.archivesOpen = false; this.setupOpen = false; }
      this.dismissOverlays(); this.restoreTaskTools(); this.saveSoon();
    });
  }

  private toolFullscreen(): boolean {
    return this.wideToolsMaximized && this.toolsOpen && this.selectedTaskId !== '' && this.settingsPages.length === 0 &&
      !this.setupOpen && !this.connectionOpen && !this.creationDialogOpen();
  }

  private onFocusLayoutChanged(): void {
    if (this.voiceInput.taskId && (this.settingsPages.length > 0 || this.setupOpen || this.connectionOpen ||
      this.creationDialogOpen() || this.wideToolsMaximized)) this.voiceController?.cancel();
    if (this.splitDragTaskId && !this.splitResizeContextValid()) this.resetSplitResize();
    WorkbenchWindowController.setFullscreen(this.toolFullscreen());
    this.updateKeyboardAvoidMode();
  }

  private toggleToolFullscreen(): void {
    this.dismissKeyboard();
    this.wideToolsMaximized = !this.wideToolsMaximized;
  }

  private chatVisible(): boolean {
    return workbenchPaneMode(this.contentWidth(), this.toolsOpen, this.wideToolsMaximized) !== 'tools';
  }
  private chatWidth(): number {
    if (!this.toolsOpen) return this.contentWidth();
    return workbenchChatWidth(this.contentWidth(), this.splitRatio) + this.splitOverdrag;
  }

  private workspaceVisible(): boolean {
    if (this.toolFullscreen()) return this.workbenchForeground;
    return !this.archivesOpen && this.workbenchForeground && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen && !this.taskDrawerVisible() &&
      (this.activeOverlay === '' || (this.activeOverlay === 'tasks' && this.canPinProjects()));
  }
  private conversationVisible(): boolean {
    return !this.identityPageVisible() && this.workbenchForeground && this.workspaceVisible() && this.chatVisible() && !this.agentNeedsInteraction() &&
      !this.creationDialogOpen() && !this.projectPageOpen && !this.managedKind;
  }
  private acknowledgeReply(taskId: string, replyId: string): void {
    if (!this.ready || taskId !== this.selectedTaskId || !this.conversationVisible()) return;
    const current = this.tasks.find((task: TaskSession) => task.id === taskId);
    if (!current || current.archived || current.forkDraft || current.unreadReplyId !== replyId || !replyId) return;
    const next = copyTaskSession(current); next.unreadReplyId = undefined; this.updateTask(next);
  }
  private returnToChat(): void { this.dismissKeyboard(); this.setToolsVisible(false); }

  private restoreWorkspace(): void { this.dismissKeyboard(); this.setToolsVisible(true); }

  private sidebarHandleX(): number {
    // The expanded tab straddles the divider so it never covers sidebar rows or message text.
    if (this.pinnedProjectsVisible()) return Math.max(0, this.projectNavWidth() - 22);
    if (this.taskDrawerVisible()) return Math.max(0, this.projectDrawerWidth() - 44);
    return 0;
  }

  private changeLayout(action: WorkbenchLayoutAction): void {
    ChatTextSelection.dismiss();
    if (action === 'projects') {
      if (this.pinnedProjectsVisible() || this.taskDrawerVisible()) this.closeProjectNavigation();
      else this.openTaskDrawer();
    } else if (action === 'tools') this.toggleWorkspace();
    else if (action === 'rail') this.railHidden = !this.railHidden;
    else {
      this.wideToolsMaximized = action === 'maximize'; this.restoreWorkspace();
    }
  }

  private toggleWorkspace(): void {
    if (this.toolsOpen) this.returnToChat(); else this.restoreWorkspace();
  }

  private addConnectionFromWorkspace(): void {
    this.navigateSafely(() => {
      this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
      this.openHost();
    });
  }

  private openHost(host?: HostProfile, preset?: LocalHostEnvironment): void {
    const name = preset ? this.localized(preset === 'hishell' ? $r('app.string.settings_hishell') :
      $r('app.string.settings_linux_dev_engine')) : '';
    this.dismissKeyboard(); this.hostEditor.open(host, preset, name); this.refreshCredentials();
    this.openSettingsPage('host', host?.localEnvironment || preset ? 'local-environments' : undefined);
  }

  private openConnectionPage(): void {
    try {
      this.startDirectConnection(this.hostEditor.profile(), false, this.hostEditor.password);
      this.hostEditor.error = ''; this.dismissKeyboard();
    }
    catch (error) { this.hostEditor.error = (error as Error).message; }
  }

  private closeConnectionPage(): void {
    const phase = SshRuntime.manager().state(this.connectionSessionId).phase;
    if (!this.connectionCloseConfirm && phase === 'ready') {
      this.connectionCloseConfirm = true; return;
    }
    this.dismissKeyboard(); SshRuntime.manager().close(this.connectionSessionId); TerminalViewStateStore.remove(this.connectionSessionId);
    this.connectionSessionId = ''; this.connectionOpen = false; this.connectionReady = false; this.connectionCloseConfirm = false;
    if (this.connectionOriginSetup) this.setupOpen = true;
    this.connectionOriginSetup = false;
  }

  private async saveHost(): Promise<void> {
    if (this.hostEditor.saving || !this.store) return;
    this.hostEditor.saving = true; this.hostEditor.error = '';
    try {
      const editor = this.hostEditor;
      const result = await ApplicationRuntime.hosts().save({ name: editor.name, hostname: editor.address, username: editor.username,
        port: editor.port, authentication: editor.authentication, credentialId: editor.credentialId || undefined,
        localEnvironment: editor.localEnvironment },
        editor.id || undefined, editor.id ? editor.revision : undefined, editor.password);
      editor.clearDraft();
      // The connection is already durable; draft cleanup must not turn a successful save into a new-connection retry.
      editor.id = result.host.id; this.newHostId = result.host.id; editor.password = '';
      editor.credentialId = result.host.credentialId ?? ''; editor.revision = result.revision; editor.baseline = editor.signature();
      await SettingsDrafts.flush().catch(() => {});
      this.refreshCredentials();
      this.dismissKeyboard();
      if (this.firstRunStep === 1 && this.firstRunEditing === 'ssh') {
        this.returnFromFirstRunConfiguration(); await this.advanceFirstRun();
      }
      else this.popSettingsPage();
      if (this.selectedTaskId && this.task()?.hostId === result.host.id) this.onSelectedTaskChanged();
      this.toast(this.localized(result.host.localEnvironment ? $r('app.string.settings_local_connection_saved') :
        $r('app.string.app_connection_saved_connect_from_the_project_terminal_82')));
    } catch (error) { this.hostEditor.error = (error as Error).message || this.localized($r('app.string.app_could_not_save_the_connection_try_again_83')); }
    finally { this.hostEditor.saving = false; }
  }

  private requestHostRemoval(): void {
    this.dismissKeyboard(); this.hostEditor.error = ''; this.hostEditor.deleteConfirm = true; this.settingsScrollRequest += 1;
  }

  private hostRemovalDescription(): string {
    const impact = ApplicationRuntime.hosts().impact(this.hostEditor.id);
    return this.localized($r('app.string.app_remove_host_impact'), impact.taskCount, impact.locationCount) +
      (impact.projectNames.length > 0 ? this.localized($r('app.string.app_affected_projects'), impact.projectNames.join(', ')) : '');
  }

  private async removeHostFromPhone(hostId: string): Promise<void> {
    if (!this.store) throw new Error(this.localized($r('app.string.app_local_storage_is_not_ready_88')));
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    const result = await ApplicationRuntime.hosts().remove(hostId, hostId === this.hostEditor.id ? this.hostEditor.revision : undefined);
    this.syncApplicationState(this.store.snapshot()); this.ensureTaskWorkspace();
    if (this.newHostId === hostId) this.newHostId = '';
    if (!this.tasks.some((task: TaskSession) => task.id === this.previousRealTaskId)) this.previousRealTaskId = '';
    this.projectDraft = this.projects.find((project: ProjectProfile) => project.id === this.projectDraft.id) ?? newProject(this.localized($r('app.string.app_new_project_31')));
    this.toast(result.cleanupPending ? this.localized($r('app.string.app_connection_and_local_records_deleted_some_cached_attachments_could_89')) : this.localized($r('app.string.app_connection_and_local_records_deleted_remote_content_is_preserved_90')));
  }

  private async deleteSavedHost(): Promise<void> {
    if (!this.hostEditor.deleteConfirm || this.hostEditor.deleteBusy || !this.store) return;
    this.hostEditor.deleteBusy = true; this.hostEditor.error = '';
    try { await this.removeHostFromPhone(this.hostEditor.id); }
    catch (error) { this.hostEditor.deleteBusy = false; this.hostEditor.error = (error as Error).message; return; }
    this.hostEditor.clearDraft(); this.hostEditor.deleteBusy = false; this.hostEditor.deleteConfirm = false; this.hostEditor.id = '';
    this.hostEditor.baseline = this.hostEditor.signature(); this.popSettingsPage();
  }

  private sessionLocation(project: ProjectProfile): ProjectLocation | undefined {
    if (project.locations.length !== 1) return undefined;
    const location = activeProjectLocations(project)[0];
    return location && this.configuredHosts().some((host: HostProfile) => host.id === location.hostId) ? location : undefined;
  }
  private sessionProjects(): ProjectProfile[] { return this.projects.filter((project: ProjectProfile) => this.sessionLocation(project) !== undefined); }
  private openGlobalTask(keyboard: boolean = false): void {
    this.navigateSafely(() => {
      if (keyboard) { this.settingsPages = []; this.archivesOpen = false; this.setupOpen = false; }
      this.createGlobalTask().then((): void => { if (keyboard) this.restoreShortcutFocus(); });
    });
  }
  private async createGlobalTask(): Promise<void> {
    const request = ++this.creationNavigationRequest, generation = this.restoreGeneration, selectedId = this.selectedTaskId;
    try {
      const task = await ApplicationRuntime.management().createSession(undefined, undefined, true, selectedId);
      if (!this.creationNavigationCurrent(request, generation, selectedId)) return;
      this.wideToolsMaximized = false; this.selectedTaskId = task.id; this.ensureTaskWorkspace();
      this.toolsOpen = this.workspace().toolsVisible !== false;
      this.newTaskPageOpen = false; this.projectPageOpen = false; this.managedKind = '';
      this.dismissKeyboard(); this.dismissOverlays(); this.persist();
    } catch (error) { if (this.creationNavigationCurrent(request, generation, selectedId)) this.toast((error as Error).message); }
  }
  private conversationAccounts(): AgentAccountInfo[] {
    const accounts = selectableAccounts(this.agentAccounts);
    return isGlobalTask(this.task()) ? accounts.filter((account: AgentAccountInfo) => supportsLocalProvider(account.provider)) : accounts;
  }
  private openNewConversation(keyboard: boolean = false): void {
    const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
    if (current?.projectId) this.openNewTask(current.projectId, keyboard);
    else this.openGlobalTask(keyboard);
  }
  private canChooseSessionContext(): boolean {
    const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
    return current !== undefined && !current.archived && isTaskDraft(current) && !current.forkDraft && !this.agentView.busy &&
      !this.forkBusy && !this.attachmentsBusy() && !this.sessionContextChanging(current);
  }
  private sessionContextChanging(task: TaskSession): boolean {
    return this.contextSwitchWorkspaceIds.includes(workspaceKey(task.hostId, task.directory)) ||
      ApplicationRuntime.workspace().isContextChanging(task.hostId, task.directory);
  }
  private chooseSessionProject(taskId: string, projectId: string): void {
    if (taskId !== this.selectedTaskId || !this.canChooseSessionContext()) return;
    this.navigateSafely(() => {
      if (taskId === this.selectedTaskId && this.canChooseSessionContext()) this.createTask(projectId);
    });
  }
  private chooseGlobalContext(taskId: string): void {
    if (taskId === this.selectedTaskId && this.canChooseSessionContext()) this.openGlobalTask();
  }
  private createContextProject(taskId: string, hostId: string): void {
    if (taskId === this.selectedTaskId && this.canChooseSessionContext() && this.configuredHosts().some((host: HostProfile) => host.id === hostId))
      this.openProject(undefined, true, hostId);
  }
  private loadContextBranches(taskId: string): Promise<GitBranchChoices> { return ApplicationRuntime.workspace().branches(taskId); }
  private async switchContextBranch(taskId: string, ref: string, currentRef: string, head: string): Promise<void> {
    if (taskId !== this.selectedTaskId || !this.canChooseSessionContext()) throw new Error(this.localized($r('app.string.app_cannot_switch_branches_in_this_session_right_now_91')));
    const task = this.task();

    const key = workspaceKey(task.hostId, task.directory);
    this.contextSwitchWorkspaceIds = [...this.contextSwitchWorkspaceIds, key];
    try { await ApplicationRuntime.workspace().switchBranch(taskId, ref, currentRef, head); }
    finally { this.contextSwitchWorkspaceIds = this.contextSwitchWorkspaceIds.filter((id: string) => id !== key); }
  }
  private openNewTask(projectId: string = '', keyboard: boolean = false): void {
    this.navigateSafely(() => {
      if (keyboard) { this.settingsPages = []; this.archivesOpen = false; this.setupOpen = false; }
      const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
      const contextualId = projectId || current?.projectId || '';
      if (contextualId) {
        this.createTask(contextualId).then((): void => { if (keyboard) this.restoreShortcutFocus(); }); return;
      }
      const projects = this.sessionProjects();
      if (projects.length === 0) { this.openProject(undefined, true); return; }
      if (projects.length === 1) { this.createTask(projects[0].id); return; }
      this.projectPageOpen = false; this.managedKind = ''; this.newTaskPageOpen = true; this.dismissKeyboard();
    });
  }
  private async createTask(projectId: string): Promise<void> {
    const request = ++this.creationNavigationRequest, generation = this.restoreGeneration, selectedId = this.selectedTaskId;
    try {
      const task = await ApplicationRuntime.management().createSession(projectId, undefined, true, selectedId);
      if (!this.creationNavigationCurrent(request, generation, selectedId)) return;
      this.selectedTaskId = task.id; this.revealProject(task.projectId, task.id);
      this.ensureTaskWorkspace();
      this.dismissKeyboard(); this.newTaskPageOpen = false; this.projectPageOpen = false; this.managedKind = '';
      this.dismissOverlays(); this.wideToolsMaximized = false;
      this.toolsOpen = this.workspace().toolsVisible !== false;
      if (workbenchPaneMode(this.contentWidth(), this.toolsOpen, false) !== 'split') this.setToolsVisible(false);
      this.persist();
    } catch (error) { if (this.creationNavigationCurrent(request, generation, selectedId)) this.toast((error as Error).message); }
  }
  private creationNavigationCurrent(request: number, generation: number, selectedId: string): boolean {
    return this.ready && this.workbenchForeground && request === this.creationNavigationRequest &&
      generation === this.restoreGeneration && selectedId === this.selectedTaskId;
  }

  private applyState(next: PersistedWorkbench): void {
    const selectionChanged = this.selectedTaskId !== next.selectedTaskId;
    this.hosts = next.hosts; this.projects = next.projects; this.tasks = next.tasks; this.workspaces = next.workspaces;
    const sideIds = this.tasks.filter((item: TaskSession) => !item.archived && !item.deletion).map((item: TaskSession) => item.id);
    this.sideChats.retain(sideIds);
    if (this.sideChatOpenId && !sideIds.includes(this.sideChatOpenId)) this.closeSideChat();
    this.setProjectNavigation(cleanProjectNavigation(next.projectNavigation ?? this.navigationSnapshot(), this.hosts, this.projects));
    if (selectionChanged) {
      const task = next.tasks.find((item: TaskSession) => item.id === next.selectedTaskId);
      if (task) this.revealProject(task.projectId, task.id);
    }
    this.selectedTaskId = next.selectedTaskId; this.setupPending = next.setupDraft !== undefined; this.setupDraft = next.setupDraft ?? emptySetup();
    if (this.ensureTaskWorkspace()) this.saveSoon();
    this.restoreTaskTools();
  }

  @State private managedBaselineName: string = '';

  private openManagement(kind: string, id: string): void {
    this.navigateSafely(() => {
      this.managedKind = kind; this.managedId = id;
      this.managedName = kind === 'project' ? this.projects.find((item: ProjectProfile) => item.id === id)?.name ?? '' :
        this.tasks.find((item: TaskSession) => item.id === id)?.title ?? '';
      this.managedBaselineName = this.managedName;
      this.managementError = ''; this.historyDeleteConfirm = false;
      this.projectPageOpen = false; this.newTaskPageOpen = false; this.dismissKeyboard();
    });
  }

  private finishManagement(): void {
    this.managedKind = ''; this.historyDeleteConfirm = false;
  }

  private closeManagement(): void { this.navigateSafely(() => this.finishManagement()); }
  private managedTarget(): ManagedTarget { return { kind: this.managedKind, id: this.managedId }; }
  private managedTask(): TaskSession | undefined { return managedTask(this.snapshot(), this.managedTarget()); }
  private managedDirectory(): string { return managedDirectory(this.snapshot(), this.managedTarget()); }
  private managedHostLabel(): string {
    if (this.managedKind !== 'project' && isGlobalTask(this.managedTask())) return this.localized($r('app.string.app_global_session_on_device_92'));
    const host = managedHost(this.snapshot(), this.managedTarget());
    return host ? host.name + (host.removed ? this.localized($r('app.string.app_removed_93')) : '') : (this.managedKind === 'project' ? this.localized($r('app.string.app_no_connection_configured_94')) : this.localized($r('app.string.app_connection_unavailable_95')));
  }
  private insertManagedDirectory(): void {
    this.navigateSafely(() => {
      const task = this.managedTask(); if (!task) return;
      const next = copyTaskSession(task); const separator = next.draft.length > 0 && !next.draft.endsWith(' ') ? ' ' : '';
      next.draft += separator + next.directory + ' '; this.updateTask(next);
      this.selectedTaskId = task.id; this.revealProject(task.projectId, task.id); this.finishManagement(); this.returnToChat();
    });
  }

  private managedArchived(): boolean { return managedArchived(this.snapshot(), this.managedTarget()); }
  private managedArchiveTargets(archived: boolean): TaskSession[] { return managedArchiveTargets(this.snapshot(), this.managedTarget(), archived); }
  private managedLocalOnly(): boolean { return managedLocalOnly(this.snapshot(), this.managedTarget()); }
  private managedLastRecords(): boolean { return managedLastRecords(this.snapshot(), this.managedTarget()); }

  private async regenerateSessionTitle(): Promise<void> {
    if (!this.requireAppIdentity()) return;
    if (this.managementBusy || this.managedKind !== 'task') return;
    const id = this.managedId; this.managementBusy = true; this.managementError = '';
    try {
      const title = await ApplicationRuntime.sessionNaming().regenerate(id);
      if (this.managedId === id) { this.managedName = title; this.managedBaselineName = title; }
    } catch (error) { if (this.managedId === id) this.managementError = (error as Error).message; }
    finally { this.managementBusy = false; }
  }
  private async manageHistory(action: HistoryAction): Promise<void> {
    if (this.managementBusy || !this.store || (action === 'delete' && !this.historyDeleteConfirm)) return;
    this.managementBusy = true; this.managementError = '';
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    try {
      this.store.stage(this.snapshot());
      if (action === 'delete') {
        await ApplicationRuntime.management().deleteSessions(this.managedArchiveTargets(false).map((task: TaskSession) => task.id));
      } else if (action === 'archive' || action === 'restore') {
        const archived = this.managedKind === 'project' ? action === 'archive' : !this.managedArchived();
        await ApplicationRuntime.service().archiveSessions(this.managedArchiveTargets(archived).filter((task: TaskSession) => archived || !task.deletion).map((task: TaskSession) => task.id), archived);
      } else await ApplicationRuntime.management().rename(this.managedKind === 'project' ? 'project' : 'task', this.managedId, this.managedName, this.managedBaselineName);
      this.applyState(this.store.snapshot()); this.finishManagement(); this.toast(action === 'delete' ? this.localized($r('app.string.app_selected_archived_sessions_deleted_96')) : action === 'save' ? this.localized($r('app.string.app_saved_97')) : this.localized($r('app.string.app_session_list_updated_98')));
    } catch (error) { this.managementError = (error as Error).message || this.localized($r('app.string.app_could_not_save_try_again_44')); }
    this.managementBusy = false;
  }

  @Builder
  private workbench() {
    Column() {
      if (!isGlobalTask(this.task()) && this.host().removed && !this.toolFullscreen()) {
        Row({ space: 8 }) {
          Text(this.localized($r('app.string.app_connection_removed_history_kept_99'))).fontSize(ComponentMetrics.typeCaption).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: this.localized($r('app.string.app_new_project_100')), icon: 'plus', color: $r('app.color.text_primary'), textSize: 12 })
          }.accessibilityText(this.localized($r('app.string.app_new_project_on_another_machine_101'))).constraintSize({ minHeight: ComponentMetrics.touchSize }).fontSize(ComponentMetrics.typeCaption).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_primary')).onClick(() => this.openProject(undefined, true))
        }.width('100%').padding({ left: 12, right: 8 })
      }
      Row() {
        Flex({ direction: this.sideChatWide() ? FlexDirection.Row : FlexDirection.Column, alignItems: ItemAlign.Stretch }) {
          Column() {
            ConversationPane({ history: this.agentView.snapshot?.history,
            onHistory: (taskId: string, direction: 'before' | 'after' | 'latest' | 'around', entryId?: string) => ApplicationRuntime.sessions().loadHistory(taskId, direction, entryId),
            onNavigation: (taskId: string) => ApplicationRuntime.sessions().navigation(taskId),
            onReadDetail: (taskId: string, ref: string, field: string, offset: number) => ApplicationRuntime.sessions().detail(taskId, ref, field, offset),
            onOpenTurnDiff: (taskId: string, turnId: string, path: string) => this.openTurnDiff(taskId, turnId, path),
            onReadChanges: (taskId: string, turnId?: string, path?: string): Promise<AgentTurnChanges> => ApplicationRuntime.sessions().changes(taskId, turnId, path),
            agentStatus: this.agentView.status, agentError: this.agentView.connectionError ?? '',
            agentErrorKind: this.agentView.errorKind ?? 'connection',
            feedbackConnectionId: this.connectionFeedbackId(), feedbackSendingId: this.feedbackSendingId, feedbackSentIds: this.feedbackSentIds,
            onFeedback: (target: FeedbackTarget) => { this.reportAgentError(target); },
            agentConnected: this.agentView.connected, agentBusy: this.agentView.busy || this.forkBusy || this.agentView.synchronizing === true,
            agentStatePending: !this.agentView.connected || this.agentView.synchronizing === true,
            agentConnectionBusy: this.agentView.connectionBusy ?? (!this.agentView.connected && this.agentView.busy),
            agentRemoteSetup: this.agentView.remoteSetup === true,
            runtimeUpdate: this.agentView.runtimeUpdate,
            onRetryRuntimeUpdate: (): void => AgentRuntime.manager().retryRuntimeUpdate(this.selectedTaskId),
            agentNeedsInteraction: this.agentNeedsInteraction(),
            agentRunning: this.agentView.snapshot?.status === 'running' && !!this.agentView.snapshot?.activeRunId,
            capabilities: this.agentView.capabilities, queue: this.agentView.queue, usage: this.agentView.usage, activity: this.agentView.activity,
            onEnqueue: (mode: 'steer' | 'followUp') => { this.enqueueAgent(mode); },
            onCancelQueued: (requestId: string) => { this.cancelQueuedAgent(requestId); },
            onSteerQueued: (requestId: string) => this.steerQueuedAgent(requestId),
            onDismissQueued: async (requestId: string): Promise<void> => { await ApplicationRuntime.sessions().dismissQueued(this.selectedTaskId, requestId); },
            onCancelFork: () => this.cancelForkPreview(),
            interrupted: this.agentView.snapshot?.status === 'interrupted',
            failedRun: this.agentView.snapshot?.status === 'failed',
            recoveryBlocked: this.agentView.snapshot?.lastError?.code === 'RECOVERY_CONFLICT',
            onEdit: (messageId: string) => { this.forkAgent(messageId, true); }, onContinue: () => this.continueAgent(),
            onCompact: () => { this.compactAgent(); }, onFork: (messageId: string) => { this.forkAgent(messageId); },
            accounts: this.conversationAccounts(), selectedModel: this.agentView.model, modelSelectionError: this.modelSelectionMessage(), selectedAccountId: this.agentView.accountId, selectedModelId: this.agentView.modelId, selectedThinkingLevel: this.agentView.thinkingLevel, selectedFastMode: this.agentView.fastMode ?? false,
            executionHistory: this.agentView.tools, viewportWidth: this.viewportWidth, viewportHeight: this.viewportHeight,
            paneVisible: this.conversationVisible(),
            promptSuggestion: this.visiblePromptSuggestion(this.selectedTaskId),
            identitySendPending: !!this.identitySendTask && this.identitySendTask === this.selectedTaskId,
            identitySendError: this.identitySendError(),
            onDraftComposition: (id: string) => { if (id === this.identitySendTask) this.cancelSendIdentity(); },
            onAcceptPromptSuggestion: (id: string, text: string) => this.acceptPromptSuggestion(id, text),
            onReplySeen: (taskId: string, replyId: string) => this.acknowledgeReply(taskId, replyId),
            onConnectAgent: () => this.connectAgent(), onAccounts: () => this.openAgentAccounts(),
            onSelectModel: (id: string, modelId: string, thinkingLevel?: string, fastMode?: boolean) => this.selectAgentModel(id, modelId, thinkingLevel, fastMode), onStop: () => { this.stopAgent(); },
            task: this.task(), host: isGlobalTask(this.task()) ? undefined : this.host(),
            canChooseContext: this.canChooseSessionContext(), contextChanging: this.sessionContextChanging(this.task()),
            contextHosts: this.configuredHosts(), contextProjects: this.sessionProjects(),
            onContextProject: (taskId: string, projectId: string) => this.chooseSessionProject(taskId, projectId),
            onContextGlobal: (taskId: string) => this.chooseGlobalContext(taskId),
            onContextNewProject: (taskId: string, hostId: string) => this.createContextProject(taskId, hostId),
            onContextNewHost: () => this.addConnectionFromWorkspace(),
            onContextBranches: (taskId: string) => this.loadContextBranches(taskId),
            onContextBranch: (taskId: string, ref: string, currentRef: string, head: string) => this.switchContextBranch(taskId, ref, currentRef, head),
            projectsVisible: this.pinnedProjectsVisible() || this.taskDrawerVisible(), toolsVisible: this.toolsOpen,
            sidebarOpen: this.pinnedProjectsVisible() || this.taskDrawerVisible(), sidebarDockable: this.canPinProjects(),
            onOpenSidebar: () => this.changeLayout('projects'),
            toolKind: this.activeToolKind(),
            onToggleTools: () => this.toggleWorkspace(),
            onDraft: (value: string, taskId: string) => this.setDraft(value, taskId), onSend: (continueBrowser?: boolean) => this.send(continueBrowser),
            onSideChat: (fromComposer: boolean) => this.openSideChat(fromComposer),
            onOpenTool: (kind: ToolKind) => this.openTool(kind),
            attachmentsBusy: this.attachmentsBusy(),
            onAddAttachments: () => this.addAttachments(), onAddImages: () => this.addAttachments(true),
            onResources: () => this.loadResources(), onRestoreQueuedImages: (entry: AgentQueuedMessage) => this.restoreQueuedImages(entry),
            onRemoveAttachment: (id: string) => this.removeAttachment(id),
            onRetryAttachment: (id: string) => this.retryAttachment(id),
            voiceInput: this.voiceInput,
            onVoice: () => this.startVoice(), onVoiceFinish: () => { this.voiceController?.finish(); },
            onVoiceCancel: () => this.voiceController?.cancel(this.voiceInput.busy) }).layoutWeight(1).width('100%')
            .visibility(this.agentNeedsInteraction() ? Visibility.None : Visibility.Visible)
            .bindSheet(this.uploads.authOpen, this.attachmentAuthentication, { height: SheetSize.LARGE,
              onDisappear: () => { if (this.uploads.state.requiresInteraction) this.cancelAttachmentUploads(); } })
            if (this.agentNeedsInteraction()) this.agentAuthentication()
          }.layoutWeight(1)
          if (this.sideChatShown()) {
            Column() {
              SideChatPane({ view: this.sideChatView, unavailable: this.sideChatUnavailable(this.task()),
                available: !this.sideChatUnavailable(this.task()), onClose: () => this.closeSideChat(),
                onSend: () => { this.askSideChat(); },
                onStop: () => this.sideChats.stop(this.sideChatOpenId),
                onDraft: (text: string) => this.sideChats.draft(this.sideChatOpenId, text) })
            }.width(this.sideChatWide() ? 340 : '100%').height(this.sideChatWide() ? '100%' : '55%')
              .flexShrink(0).border({ width: this.sideChatWide() ? { left: 1 } : { top: 1 }, color: $r('app.color.divider_color') })
          }
        }.id('workbench-chat-pane').width(this.chatVisible() ? this.chatWidth() : 0).height('100%')
          .visibility(this.chatVisible() ? Visibility.Visible : Visibility.None)
          if (this.toolsOpen && this.chatVisible()) {
            WorkbenchSplitter({ collapseProgress: this.splitOverdrag / WORKBENCH_TOOL_MIN_WIDTH,
              resizeEnabled: !this.splitSettling,
              onResizeStart: () => this.beginSplitResize(),
              onResize: (offsetX: number) => this.updateSplitResize(offsetX),
              onResizeEnd: (offsetX: number) => this.endSplitResize(offsetX),
              onResizeCancel: () => this.cancelSplitResize()
            })
          }
          Column() {
            ToolWorkspacePane({ workspace: this.workspace(), task: this.task(), host: this.workspaceHost(), workspaceActions: ApplicationRuntime.workspace(),
              onReadChanges: (taskId: string, turnId?: string, path?: string): Promise<AgentTurnChanges> => ApplicationRuntime.sessions().changes(taskId, turnId, path),
              credentials: this.credentials, portForwardDrafts: this.portForwardDrafts,
              paneVisible: this.toolsOpen && this.workspaceVisible(), browserSelected: this.selectedBrowserTab() !== undefined,
               browserPaneVisible: this.browserPaneVisible(), browserTabs: this.browserTabs,
              terminalFocusTarget: this.terminalFocusTarget, terminalFocusRequest: this.terminalFocusRequest,
              onTerminalFocusHandled: (id: string, request: number) => {
                if (this.terminalFocusTarget === id && this.terminalFocusRequest === request) this.terminalFocusTarget = '';
              },
              railHidden: this.railHidden, fullscreen: this.toolFullscreen(),
              chatHidden: !this.chatVisible(),
              onLayoutAction: (action: WorkbenchLayoutAction) => this.changeLayout(action),
              onSelect: (id: string) => this.selectTool(id),
              onAdd: (kind: ToolKind) => this.openTool(kind, kind === 'terminal'), onClose: (id: string) => this.closeTool(id),
              onReturnChat: () => this.returnToChat(),
              onMaximize: () => this.toggleToolFullscreen(),
              onManageCredentials: (id: string, generation: number) => this.openCredentialsForTerminal(id, generation),
              onManageWorkspaceCredentials: () => this.navigateSafely(() => this.openSettingsPage('credentials')) })
              .width(this.toolContentWidth()).height('100%')
          }.id('workbench-tools-pane').width(this.toolVisibleWidth()).height('100%')
            .alignItems(HorizontalAlign.Start).clip(this.splitOverdrag > 0)
            .visibility(this.toolsOpen ? Visibility.Visible : Visibility.Hidden)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private projectList() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.sidebar_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.None)
      Column() {
        WindowHeader() {
          Row() {
            AppBrand({ iconSize: 28, textSize: 16 })
              .id('project-list-title').layoutWeight(1)
            Button({ type: ButtonType.Normal }) {
              Stack() { WorkbenchIcon({ name: 'plus', iconSize: 17, strokeWidth: 1.8, color: $r('app.color.text_secondary') }) }
                .width(32).height(32).borderRadius(ComponentMetrics.controlRadius)
                .backgroundColor($r('app.color.component_chip'))
            }.id('sidebar-primary-action').width(44).height(44).padding(0).borderRadius(ComponentMetrics.controlRadius)
              .backgroundColor(Color.Transparent).hoverEffect(HoverEffect.Highlight)
              .accessibilityText(this.localized($r('app.string.app_new_session_in_the_current_environment_110')))
              .onClick(() => this.openNewConversation())
          }.width('100%').height(56).padding({ left: 16, right: 8 }).alignItems(VerticalAlign.Center)
        }
        ProjectNavigation({ rows: this.navigationRows(), navigation: this.navigationSnapshot(), selectedTaskId: this.selectedTaskId,
          actionBusy: this.sessionActionBusy, scroller: this.projectNavigationScroller, activities: this.sessionActivities,
          revealId: this.navigationRevealId, onRevealHandled: (id: string) => { if (this.navigationRevealId === id) this.navigationRevealId = ''; },
          onTogglePinned: () => this.togglePinnedSessions(),
          onToggleSection: (section: 'remote' | 'global' | 'recent') => this.toggleSidebarSection(section),
          onToggleHost: (id: string) => this.toggleMachine(id), onManageHost: (host: HostProfile) => this.manageMachine(host),
          onToggleProject: (id: string) => this.toggleProject(id),
          onNewChatInProject: (project: ProjectProfile) => { this.createTask(project.id); },
          onManageProject: (project: ProjectProfile) => this.openManagement('project', project.id),
          onManageTask: (task: TaskSession) => this.openManagement('task', task.id),
          onSelectTask: (task: TaskSession, shortcut: ProjectSessionShortcut) => this.selectTask(task, shortcut),
          onArchiveTask: (task: TaskSession) => this.changeSessionOrganization(task.id, 'archive'),
          onSetPinned: (task: TaskSession, pinned: boolean) => this.changeSessionOrganization(task.id, 'pin', pinned)
        }).layoutWeight(1).width('100%')
        ProjectSidebarFooter({ onSettings: () => this.openSettings(), onArchives: () => this.openArchives() })
      }.width('100%').height('100%').backgroundColor($r('app.color.sidebar_background'))
    }.id('project-list').width('100%').height('100%')
  }

  @Builder
  private taskDrawer() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.sidebar_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).hitTestBehavior(HitTestMode.None)
      Column() {
        if (this.leaveConfirm && !this.creationDialogOpen()) NavigationGuardBar({ visible: this.leaveConfirm, onContinue: () => this.cancelPendingNavigation(), onDiscard: () => this.finishPendingNavigation() })
        Column() {
          if (this.projectPageOpen && !this.projectInDialog) this.projectPage()
          else this.projectList()
        }.width('100%').layoutWeight(1)
      }.width('100%').height('100%')
    }.id('task-drawer').width(this.projectDrawerWidth()).height('100%')
      .border({ width: { right: 0.5 }, color: $r('app.color.subtle_border') })
  }

  @Builder
  private projectPage() {
    Column() {
      PageHeader({ title: this.localized($r('app.string.app_project_settings_112')), level: 3, backVisible: true,
        backAccessibilityLabel: this.localized($r('app.string.app_back_to_project_management_111')), onBack: () => this.closeProjectPage() })
      if (this.projectError) Text(this.projectError).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.error_color')).padding(12)
      if (this.configuredHosts().length === 0) {
        FormAction({ label: this.localized($r('app.string.app_add_connection_113')), icon: 'plus', primary: true,
          accessibilityLabel: this.localized($r('app.string.app_add_an_ssh_connection_first_114')), onAction: (): void => this.openSettings() })
      }
      Scroll(this.projectScroller) {
        ProjectEditor({ project: this.projectDraft, initialHostId: this.projectInitialHostId, compact: true, hosts: this.configuredHosts(), saving: this.projectSaving,
          leaveRequest: this.projectLeaveRequest, onEditorState: (state: EditorStatus) => { this.projectEditorState = state; },
          onLeaveAllowed: (_id: number) => this.finishPendingNavigation(), onLeaveCancelled: (_id: number) => this.cancelPendingNavigation(),
          onSave: (project: ProjectProfile) => this.saveProject(project) }).width('100%')
      }.width('100%').layoutWeight(1).align(Alignment.TopStart).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  @Builder
  private creationBody() {
    if (this.projectPageOpen) {
      Scroll(this.projectScroller) {
        Column({ space: 0 }) {
          if (this.projectError && !this.projectDirectoryOpen) Text(this.projectError).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.error_color')).padding(16)
          if (this.configuredHosts().length === 0) {
            Button(this.localized($r('app.string.app_add_ssh_connection_106')), { type: ButtonType.Normal }).id('creation-add-connection')
              .constraintSize({ minHeight: ComponentMetrics.touchSize })
              .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
              .onClick(() => this.addConnectionFromWorkspace())
          }
          ProjectEditor({ project: this.projectDraft, initialHostId: this.projectInitialHostId, hosts: this.configuredHosts(),
            compact: creationDialogSize(this.viewportWidth, this.viewportHeight, true, this.projectDirectoryOpen).width < 360,
            directoryPickerHeight: creationDialogSize(this.viewportWidth, this.viewportHeight, true, this.projectDirectoryOpen).height - 120,
            directoryBackRequest: this.projectDirectoryBackRequest, directoryUseRequest: this.projectDirectoryUseRequest,
            onDirectoryState: (open: boolean, ready: boolean) => { this.projectDirectoryOpen = open; this.projectDirectoryReady = ready; },
            saving: this.projectSaving, showSaveButton: false, saveRequest: this.projectSaveRequest,
            leaveRequest: this.projectLeaveRequest, onEditorState: (state: EditorStatus) => { this.projectEditorState = state; },
            onLeaveAllowed: (_id: number) => this.finishPendingNavigation(), onLeaveCancelled: (_id: number) => this.cancelPendingNavigation(),
            onValidationError: () => { setTimeout((): void => this.projectScroller.scrollEdge(Edge.Bottom), 0); },
            onSave: (project: ProjectProfile) => this.saveProject(project) }).width('100%')
        }.width('100%')
      }.id('creation-project-content').width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(3)
    } else {
      ProjectSessionPicker({ projects: this.sessionProjects(), hosts: this.configuredHosts(),
        selectedProjectId: this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)?.projectId ?? '',
        globalSelected: isGlobalTask(this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)),
        onSelect: (id: string) => this.createTask(id), onGlobal: () => this.openGlobalTask(), onNewProject: () => this.openProject(undefined, true) })
    }
  }

  @Builder
  private creationFooter() {
    Row({ space: 10 }) {
      Button(this.projectDirectoryOpen || this.projectPageOpen && (this.projectReturnSession || this.projectReturnManagement !== '') ? this.localized($r('app.string.app_back_115')) : this.localized($r('app.string.app_cancel_116')), { type: ButtonType.Normal })
        .id('creation-dialog-cancel').constraintSize({ minHeight: ComponentMetrics.touchSize, minWidth: 88 }).borderRadius(ComponentMetrics.controlRadius)
        .fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.component_chip'))
        .enabled(!this.projectSaving && !this.projectExitPending).onClick(() => this.closeCreationDialog())
      if (this.projectDirectoryOpen) {
        Button(this.localized($r('app.string.app_use_this_directory_117')), { type: ButtonType.Normal }).id('creation-directory-use')
          .constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1).borderRadius(ComponentMetrics.controlRadius).fontSize(ComponentMetrics.typeBody)
          .backgroundColor(this.appAccent).fontColor(this.appAccentContent).enabled(this.projectDirectoryReady)
          .onClick(() => { this.projectDirectoryUseRequest++; })
      } else if (this.projectPageOpen) {
        Button(this.projectSaving ? this.localized($r('app.string.app_saving_118')) : this.localized($r('app.string.app_save_project_119')), { type: ButtonType.Normal })
          .id('creation-project-save').constraintSize({ minHeight: ComponentMetrics.touchSize }).layoutWeight(1)
          .borderRadius(ComponentMetrics.controlRadius).fontSize(ComponentMetrics.typeBody)
          .backgroundColor(this.appAccent).fontColor(this.appAccentContent)
          .enabled(!this.projectSaving && !this.projectExitPending).onClick(() => { this.projectSaveRequest += 1; })
      }
    }.width('100%').padding(12).border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private creationModal() {
    CreationDialog({ title: this.projectDirectoryOpen ? this.localized($r('app.string.app_choose_working_directory_120')) : this.projectPageOpen ? (this.projects.some((project: ProjectProfile) => project.id === this.projectDraft.id) ? this.localized($r('app.string.app_project_settings_112')) : this.localized($r('app.string.app_new_project_100'))) : this.localized($r('app.string.app_choose_session_environment_121')),
      dialogWidth: creationDialogSize(this.viewportWidth, this.viewportHeight, this.projectPageOpen, this.projectDirectoryOpen).width,
      dialogHeight: creationDialogSize(this.viewportWidth, this.viewportHeight, this.projectPageOpen, this.projectDirectoryOpen).height,
      back: this.projectDirectoryOpen || this.projectPageOpen && (this.projectReturnSession || this.projectReturnManagement !== ''), busy: this.projectSaving || this.projectExitPending,
      body: (): void => { this.creationBody(); }, footer: (): void => { this.creationFooter(); },
      onDismiss: () => this.closeCreationDialog() })
  }

  @Builder
  private managementBody() {
    SessionManagementPanel({ globalSession: isGlobalTask(this.managedTask()), kind: this.managedKind, name: this.managedName, savedName: this.managedBaselineName, archived: this.managedArchived(),
      archiveCount: this.managedArchiveTargets(true).length, restoreCount: this.managedArchiveTargets(false).filter((task: TaskSession) => !task.deletion).length,
      deleteCount: this.managedArchiveTargets(false).length, deletionProgress: !!this.managedTask()?.deletion,
      remoteDeleted: this.managedTask()?.deletion?.stage === 'local_pending' && !!this.managedTask()?.deletion?.hostname,
      removedHost: this.managedLocalOnly(), lastRecords: this.managedLastRecords(),
      projectName: this.managedTask()?.project ?? '', hostName: this.managedHostLabel(), directory: this.managedDirectory(),
      onInsertDirectory: () => this.insertManagedDirectory(),
      busy: this.managementBusy, error: this.managementError, deleteConfirm: this.historyDeleteConfirm,
      onName: (value: string) => { this.managedName = value; }, onSave: () => this.manageHistory('save'),
      onRegenerateTitle: () => { this.regenerateSessionTitle(); },
      onToggleArchive: () => this.navigateSafely(() => { this.manageHistory('archive'); }),
      onRestoreArchived: () => this.navigateSafely(() => { this.manageHistory('restore'); }),
      onEditProject: () => this.openProject(this.projects.find((item: ProjectProfile) => item.id === this.managedId)),
      onRequestDelete: () => { this.historyDeleteConfirm = true; }, onCancelDelete: () => { this.historyDeleteConfirm = false; },
      onDelete: () => this.navigateSafely(() => { this.manageHistory('delete'); }), leaveConfirm: this.leaveConfirm, maxHeight: managementDialogSize(this.viewportWidth, this.viewportHeight).height - 52,
      onKeepEditing: () => this.cancelPendingNavigation(), onDiscard: () => this.finishPendingNavigation() })
  }

  @Builder
  private managementModal() {
    CreationDialog({ title: this.managedKind === 'project' ? this.localized($r('app.string.chat_manage_project')) : this.localized($r('app.string.chat_manage_chat')),
      dialogWidth: managementDialogSize(this.viewportWidth, this.viewportHeight).width,
      dialogHeight: managementDialogSize(this.viewportWidth, this.viewportHeight).height, fitContent: true, busy: this.managementBusy,
      body: (): void => { this.managementBody(); }, footer: (): void => {}, onDismiss: () => this.closeCreationDialog() })
  }

  private firstRunGuideVisible(): boolean {
    // Desktop windows can remain visible while another application owns keyboard focus.
    return !this.identityPageVisible() && this.ready && this.firstRunStep > 0 && !!this.selectedTaskId && this.chatVisible() &&
      !this.archivesOpen && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen &&
      !this.toolFullscreen() && !this.taskDrawerVisible() && !this.creationDialogOpen() && !this.projectPageOpen &&
      !this.managedKind && !this.agentNeedsInteraction() &&
      (this.activeOverlay === '' || (this.activeOverlay === 'tasks' && this.canPinProjects())) &&
      !this.keyboardVisible && this.viewportHeight >= 520;
  }

  private firstRunGuideWidth(): number { return Math.max(0, Math.min(360, this.chatWidth() - ComponentMetrics.spaceLg * 2)); }
  private firstRunGuideX(): number {
    const inset = this.pinnedProjectsVisible() ? this.projectNavWidth() : 0;
    return inset + this.chatWidth() - this.firstRunGuideWidth() - ComponentMetrics.spaceLg;
  }

  private openFirstRunConfiguration(): void {
    if (this.firstRunBusy) return;
    this.navigateSafely(() => {
      if (this.firstRunStep === 1) { this.firstRunEditing = 'ssh'; this.openHost(); }
      else {
        this.firstRunEditing = 'model';
        this.firstRunAccountSnapshot = this.firstRunAccountsSignature();
        this.openSettingsPage('accounts');
      }
    });
  }

  private firstRunAccountsSignature(): string {
    return JSON.stringify(this.agentAccounts.map((account: AgentAccountInfo): string => account.id + ':' + account.updatedAt).sort());
  }

  private returnFromFirstRunConfiguration(): void {
    this.dismissKeyboard(); this.firstRunEditing = ''; this.settingsPages = [];
    this.settingsReturnToProjectNavigation = false;
  }

  private async firstRunAccountsChanged(): Promise<void> {
    await this.refreshAgentAccounts();
    if (this.firstRunStep === 2 && this.firstRunEditing === 'model' && this.activeSettingsPage() === 'accounts' &&
      this.agentAccounts.length > 0 &&
      this.firstRunAccountsSignature() !== this.firstRunAccountSnapshot) {
      this.returnFromFirstRunConfiguration();
      await this.finishFirstRun();
    }
  }

  @Builder
  private firstRunCard() {
    FirstRunGuide({ step: this.firstRunStep, busy: this.firstRunBusy, error: this.firstRunError,
      configured: this.firstRunStep === 1 ? this.configuredHosts().length > 0 : this.agentAccounts.length > 0,
      onConfigure: (): void => this.openFirstRunConfiguration(),
      onSkip: (): void => { if (this.firstRunStep === 1) this.advanceFirstRun(); else this.finishFirstRun(); },
      onClose: (): void => { this.finishFirstRun(); }, onBack: (): void => this.backFirstRun() })
      .width(this.firstRunGuideWidth()).position({ x: this.firstRunGuideX(), y: 88 })
  }

  @Builder
  private settingsPage() {
    SettingsPage({ settingsPages: this.settingsPages, viewportWidth: this.viewportWidth,
      configurationRequest: this.nativeConfigurationRequest,
      onConfigurationApplied: (request: string): void => { if (this.nativeConfigurationRequest === request) this.nativeConfigurationRequest = ''; },
      verificationHost: !isGlobalTask(this.task()) && this.agentView.connected ? (this.host()?.name ?? '') : '',
      hosts: this.configuredHosts(), projects: this.projects, tasks: this.tasks, credentials: this.credentials, agentAccounts: this.agentAccounts,
      terminalPreferences: this.terminalPreferences, hostEditor: this.hostEditor, editors: this.settingsEditors,
      scrollRequest: this.settingsScrollRequest, backLabel: this.settingsBackLabel(),
      removalDescription: this.hostEditor.deleteConfirm ? this.hostRemovalDescription() : '',
      onOpenPage: (page: SettingsPageRoute) => this.openSettingsPage(page),
      onOpenTask: (target: string, sessionId: string): void => this.openPluginTask(target, sessionId),
      onSelectCategory: (category: SettingsCategory) => this.selectSettingsCategory(category),
      onExit: () => this.exitSettings(), onBack: () => this.returnFromSettingsPage(),
      onOpenHost: (host?: HostProfile) => this.openHost(host), onAddLocalHost: (preset: LocalHostEnvironment) => this.openHost(undefined, preset),
       onRequestHostRemoval: () => this.requestHostRemoval(),
      onDeleteHost: () => this.deleteSavedHost(), onSaveHost: () => this.saveHost(), onTestHost: () => this.openConnectionPage(),
      onManageCredentials: (kind: string) => {
        this.clearCredentialReturn(); this.settingsEditors.credentialSelectionMode = true;
        this.settingsEditors.credentialSelectionKind = kind;
         this.settingsEditors.credentialDeviceOnlySelection = !!this.hostEditor.localEnvironment; this.openSettingsPage('credentials');
      },
      onSelectCredential: (credential: CredentialInfo) => this.selectCredentialFromManager(credential),
      onCredentialsChanged: () => this.refreshCredentials(), onCredentialDeleted: (id: string) => this.credentialDeleted(id),
      onAccountsChanged: () => { this.firstRunAccountsChanged(); }, onVerifyAccount: (account: AgentAccountInfo) => this.verifyAgentAccount(account),
      onLeaveAllowed: () => this.finishPendingNavigation(), onLeaveCancelled: () => this.cancelPendingNavigation() })
  }

  build() {
    Stack() {
      AppZoomSurface({ scalingEnabled: this.ready && !this.creationDialogOpen(),
        onViewportChanged: (width: number, height: number): void => {
          this.updateViewportWidth(width); this.viewportHeight = height;
        },
        content: () => { this.mainSurface(); } })
    }.width('100%').height('100%')
      .onKeyPreIme((event: KeyEvent): boolean => this.handleShortcut(event))
  }

  @Builder
  private mainSurface() {
    Stack() {
      if (this.ready) LocalAgentHost()
      Stack() { this.workbenchSurface() }.width('100%').height('100%')
        .visibility(this.identityPageVisible() ? Visibility.Hidden : Visibility.Visible)
        .enabled(!this.identityPageVisible())
        .accessibilityLevel(this.identityPageVisible() ? 'no-hide-descendants' : 'auto')
      if (this.identityPageVisible()) {
        HuaweiLoginPage({ availableWidth: this.viewportWidth, canGoBack: this.identityLoginOpen,
          noticeOpen: this.identityNoticeOpen, onNotice: (open: boolean) => { this.identityNoticeOpen = open; },
          onBack: () => { this.identityBack(); } })
      }
    }.width('100%').height('100%')
  }

  @Builder
  private workbenchSurface() {
    Stack({ alignContent: Alignment.Center }) {
      Column().width('100%').height('100%').backgroundColor($r('app.color.app_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).hitTestBehavior(HitTestMode.None)
      Row() {
        if (this.ready && this.pinnedProjectsVisible()) Column().width(this.projectNavWidth()).height('100%')
        Stack() {
          if (!this.ready) {
            Column({ space: 12 }) {
              if (this.loadError) {
                Text(this.loadError).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
                Button({ type: ButtonType.Normal }) {
                  ActionLabel({ label: this.localized($r('app.string.app_reload_128')), icon: 'refresh', color: this.appAccentContent, textSize: 13 })
                }.accessibilityText(this.localized($r('app.string.app_retry_loading_129'))).constraintSize({ minHeight: ComponentMetrics.touchSize }).onClick(() => this.restore())
              } else {
                LoadingProgress().width(32).height(32)
                Text(this.localized($r('app.string.app_opening_workbench_130'))).fontSize(ComponentMetrics.typeBody).fontColor($r('app.color.text_secondary'))
              }
            }.padding(24)
          } else if (this.selectedTaskId && this.tasks.length > 0) this.workbench()
          else EmptyWorkspace({ hasHosts: this.configuredHosts().length > 0, setupPending: this.setupPending,
            onNewSession: (): void => this.openNewConversation(), onAddConnection: (): void => this.addConnectionFromWorkspace(),
            onAddProject: (): void => this.openProject(), onResumeSetup: (): void => this.beginSetup() })
        }.layoutWeight(1).height('100%')
      }.id('workbench-surface').width('100%').height(this.workbenchHeight()).position({ x: 0, y: 0 })
        .enabled(!this.creationDialogOpen()).accessibilityLevel(this.creationDialogOpen() ? 'no-hide-descendants' : 'auto')
        .visibility(this.archivesOpen || this.settingsPages.length > 0 || this.setupOpen || this.connectionOpen ? Visibility.Hidden : Visibility.Visible)
      if (this.taskDrawerVisible()) {
        Column().id('drawer-dismiss').width('100%').height('100%').backgroundColor($r('app.color.scrim'))
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).onClick(() => this.closeProjectNavigation())
          .transition(scrimTransition())
      }
      if (this.ready) {
        // One sidebar instance moves between docked and overlay placement, retaining form state on folding.
        // Only the slide offset animates (attributes before .animation); size and placement follow resizes at once.
        Row() { this.taskDrawer() }
          .translate({ x: this.pinnedProjectsVisible() || this.taskDrawerVisible() ? 0 : -this.projectDrawerWidth() })
          .animation({ duration: 240, curve: Curve.FastOutSlowIn })
          .width(this.projectDrawerWidth()).height(this.workbenchHeight())
          .position({ x: 0, y: 0 }).alignItems(VerticalAlign.Top)
          // An overlay drawer needs its own edge; the docked sidebar sits beside the content instead.
          .shadow(this.taskDrawerVisible() ? ShadowStyle.OUTER_DEFAULT_LG : { radius: 0, color: Color.Transparent })
          .enabled(!this.creationDialogOpen()).accessibilityLevel(this.creationDialogOpen() ? 'no-hide-descendants' : 'auto')
          .visibility(this.pinnedProjectsVisible() || this.taskDrawerVisible() ? Visibility.Visible : Visibility.Hidden)
      }
      if (this.ready && this.canPinProjects() &&
        !this.archivesOpen && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen &&
        !this.toolFullscreen() && !this.creationDialogOpen()) {
        // Docked layouts toggle the sidebar from one stable edge handle; narrow layouts open the drawer
        // from the chat header and dismiss it with the scrim or back gesture.
        ProjectSidebarHandle({ expanded: this.pinnedProjectsVisible() || this.taskDrawerVisible(),
          onToggle: () => this.changeLayout('projects') })
          .position({ x: this.sidebarHandleX(), y: Math.max(0, (this.viewportHeight - 56) / 2) })
      }
      if (this.firstRunGuideVisible()) this.firstRunCard()
      if (this.settingsPages.length > 0) {
        Column() { this.settingsPage() }.width('100%').height('100%')
          .visibility(this.connectionOpen ? Visibility.Hidden : Visibility.Visible)
          .enabled(!this.connectionOpen)
          .accessibilityLevel(this.connectionOpen ? 'no-hide-descendants' : 'auto')
          .transition(pageTransition())
      }
      if (this.archivesOpen) {
        Column() {
        ArchivedSessionsPage({tasks: this.tasks, projects: this.projects, hosts: this.hosts, availableWidth: this.viewportWidth,
          backRequest: this.archiveBackRequest, busy: this.sessionActionBusy, error: this.archiveError,
          onRestore: (id: string) => this.changeSessionOrganization(id, 'restore'),
          onRestoreMany: (ids: string[]) => this.restoreArchivedSessions(ids), onDeleteMany: (ids: string[]) => this.deleteArchivedSessions(ids),
          onDelete: (id: string) => this.deleteArchivedSession(id), onCleanRemovedHost: (id: string) => this.cleanRemovedHost(id),
          onClose: () => this.closeArchives()})
        }.width('100%').height('100%').transition(pageTransition())
      }
      if (this.setupOpen) {
        Column() {
        SetupPane({ directoryBackRequest: this.setupDirectoryBackRequest, onDirectoryState: (open: boolean) => { this.setupDirectoryOpen = open; }, draft: this.setupDraft, hosts: this.configuredHosts(), viewportWidth: this.viewportWidth, error: this.setupError,
          credentials: this.setupCredentials(), selectedCredentialId: this.setupCredentialId,
           onCredential: (id: string) => { this.setupCredentialId = id; },
          onChange: (field: string, value: string) => this.updateSetup(field, value), onHost: (id: string) => this.selectSetupHost(id),
          onNext: () => this.nextSetup(), onBack: () => this.setupBack(), onLater: () => this.pauseSetup() }).enabled(!this.setupSaving)
        }.width('100%').height('100%').transition(pageTransition())
      }
      if (this.connectionOpen) {
        Column() {
          DirectConnectionPage({ host: this.connectionHost, sessionId: this.connectionSessionId, originSetup: this.connectionOriginSetup,
            ready: this.connectionReady, closeConfirm: this.connectionCloseConfirm,
            onClose: (): void => this.closeConnectionPage(), onStay: (): void => { this.connectionCloseConfirm = false; },
            onLinkProject: (): void => { this.connectionOpen = false; this.setupOpen = true; this.setupError = ''; },
            onStateChanged: (id: string, state: SshConnectionState) => { if (id === this.connectionSessionId) this.connectionReady = state.phase === 'ready'; },
            onManageCredentials: (id: string, generation: number) => this.openCredentialsForTerminal(id, generation) })
        }.width('100%').height('100%').transition(pageTransition())
      }
      Column() { if (!this.sidebarFormOpen() && !this.creationDialogOpen()) NavigationGuardBar({ visible: this.leaveConfirm, onContinue: () => this.cancelPendingNavigation(), onDiscard: () => this.finishPendingNavigation() }) }.width('100%').height('100%').justifyContent(FlexAlign.Start)
        .hitTestBehavior(this.leaveConfirm && !this.sidebarFormOpen() && !this.creationDialogOpen() ? HitTestMode.Default : HitTestMode.None)
      if (this.creationDialogOpen()) {
        Column().id('creation-dialog-scrim').width('100%').height('100%').backgroundColor($r('app.color.scrim'))
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .onClick(() => this.closeCreationDialog()).transition(scrimTransition())
        if (this.managedKind) this.managementModal()
        else this.creationModal()
      }
      if (this.quickSwitchOpen) {
        QuickSwitcher({ hosts: this.configuredHosts(), projects: this.sessionProjects(), tasks: this.tasks, recent: this.recentTaskIds,
          viewportWidth: this.viewportWidth, viewportHeight: this.viewportHeight,
          onChoose: (item: QuickSwitchItem): void => this.chooseQuickSwitch(item), onClose: (): void => this.closeQuickSwitcher() })
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
