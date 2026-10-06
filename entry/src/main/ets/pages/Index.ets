import { FeedbackRuntime } from '../features/settings/service/FeedbackRuntime';
import { FeedbackTarget } from '../features/settings/model/FeedbackTarget';
import { PortForwardPanelState } from '../features/workspace/model/PortForwardPanelState';
import { ArchivedSessionsPage } from '../features/archives/components/ArchivedSessionsPage';
import { sessionDeletionPending } from '../core/workspace/SessionDeletion';
import { LocalAgentHost } from '../features/chat/components/LocalAgentHost';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
import { HistoryAction, WorkbenchHistory } from '../app/WorkbenchHistory';
import { ApplicationRuntime } from '../app/ApplicationRuntime';
import { TaskSurfaceRuntime } from '../app/TaskSurfaceRuntime';
import { ApplicationWorkbench, ApplicationChangeSource } from '../core/application/ApplicationWorkbench';
import { supportsLocalProvider } from '../core/agent/local/LocalModelPolicy';
import { isGlobalTask, newGlobalTask, reusableGlobalDraft } from '../core/workspace/WorkbenchModels';
import { AppBrand } from '../shared/components/AppBrand';
import { AttachmentFiles } from '../features/chat/service/AttachmentFiles';
import { TaskAttachment, copyAttachment, MAX_ATTACHMENTS, MAX_IMAGE_TOTAL_SIZE, attachmentTarget, attachmentDraftFromPrompt } from '../core/workspace/TaskAttachment';
import { SshCommandSession } from '../core/ssh/SshCommandSession';
import { LocalWorkspaceRuntime } from '../features/workspace/service/LocalWorkspaceRuntime';
import { LocalWorkspacePane } from '../features/workspace/components/LocalWorkspacePane';
import { RemoteWorkspaceRuntime, RemoteWorkspaceHandle } from '../features/workspace/service/RemoteWorkspaceRuntime';
import { GitBranchChoices } from '../features/workspace/service/RemoteWorkspaceService';
import { ProjectSessionPicker } from '../features/projects/components/ProjectSessionPicker';
import { NavigationGuardBar } from '../shared/components/NavigationGuardBar';
import { SettingsPage } from '../features/settings/components/SettingsPage';
import { HostEditorState } from '../features/settings/model/HostEditorState';
import { SettingsEditorState } from '../features/settings/model/SettingsEditorState';
import { TerminalPreferences, defaultTerminalPreferences } from '../core/settings/TerminalPreferences';
import { AgentRuntime, AgentView } from '../core/agent/AgentRuntime';
import { AgentAccountRuntime } from '../core/agent/AgentAccountRuntime';
import { AgentAccountInfo, AgentAccountValidation, validAgentProvider } from '../core/agent/AgentAccount';
import { AgentImageInput, AgentQueuedMessage, AgentResource } from '../core/agent/AgentProtocol';
import { util } from '@kit.ArkTS';
import { SshConnectionPane } from '../features/connections/components/SshConnectionPane';
import { ChatMessage, activeWorkspaceTool } from '../core/workspace/WorkbenchModels';
import { common } from '@kit.AbilityKit';
import { inputMethod } from '@kit.IMEKit';
import { KeyboardAvoidMode as PageKeyboardAvoidMode } from '@kit.ArkUI';
import { HostProfile } from '../core/ssh/HostProfile';
import { hostRemovalImpact, removeSavedHost } from '../core/ssh/HostRemoval';
import {
  TaskSession, ProjectNavigationState, ProjectWorkspace, ProjectProfile, ProjectLocation, ToolKind, ToolSession, PersistedWorkbench,
  newProject, newProjectTask, newWorkspace, workspaceKey, addTool, activateTool, removeTool, TERMINAL_GROUP_ID,
  CURRENT_WORKBENCH_VERSION, activeProjectLocations, isTaskDraft, reusableProjectDraft
} from '../core/workspace/WorkbenchModels';
import { copyTaskSession, saveProjectProfile, projectArchiveTargets } from '../core/workspace/WorkbenchManagement';
import { attachSetupTerminal } from '../features/terminal/model/TerminalHandoff';
import { SessionManagementPage } from '../features/projects/components/SessionManagementPage';
import { SshConnectionState } from '../core/ssh/SshConnectionState';
import { EditorStatus } from '../shared/model/EditorStatus';
import { TerminalViewStateStore } from '../features/terminal/service/TerminalViewStateStore';
import { WorkbenchWindowController } from '../app/WorkbenchWindowController';
import { VoiceInputController, VoiceInputState, emptyVoiceInputState } from '../features/chat/service/VoiceInputController';
import { ProjectSidebarHandle } from '../features/projects/components/ProjectSidebarHandle';
import { ConversationPane } from '../features/chat/components/ConversationPane';
import { projectAgentConversation } from '../core/workspace/AgentConversationProjection';
import { SessionActivityEntry, updateSessionActivity } from '../core/workspace/SessionActivity';
import { ChatTextSelection } from '../features/chat/service/ChatTextSelection';
import { CreationDialog } from '../shared/components/CreationDialog';
import { creationDialogSize } from '../shared/model/CreationDialogLayout';
import { TerminalPane } from '../features/terminal/components/TerminalPane';
import { ToolWorkspacePane } from '../features/workbench/components/ToolWorkspacePane';
import { AppZoomSurface } from '../features/workbench/components/AppZoomSurface';
import { WorkbenchSplitter } from '../features/workbench/components/WorkbenchSplitter';
import { WorkbenchIcon } from '../shared/components/WorkbenchIcon';
import { ActionLabel } from '../shared/components/ActionLabel';
import { ProjectEditor } from '../features/projects/components/ProjectEditor';
import { ProjectNavigation } from '../features/projects/components/ProjectNavigation';
import { ProjectSidebarFooter } from '../features/projects/components/ProjectSidebarFooter';
import { ProjectNavigationRow, ProjectSessionShortcut, sidebarNavigationRows, cleanProjectNavigation,
  restoreProjectNavigation, revealProjectNavigation, toggleNavigationId, rememberRecentSession } from '../features/projects/model/ProjectNavigation';
import { SshRuntime } from '../core/ssh/SshRuntime';
import { CredentialRuntime } from '../core/credentials/CredentialRuntime';
import { CredentialInfo } from '../core/credentials/Credential';
import { SetupPane } from '../features/settings/components/SetupPane';
import { SetupDraft, emptySetup, cleanSetup, finishSetup, prepareSetupHost } from '../core/workspace/Onboarding';

import { workbenchPaneMode, WorkbenchLayoutAction,
  canDockWorkbenchProjects, workbenchContentWidth, workbenchChatWidth, workbenchBottomExtension, workbenchSplitPreview,
  WORKBENCH_PROJECT_WIDTH, WORKBENCH_DIVIDER_WIDTH, WORKBENCH_TOOL_MIN_WIDTH } from '../app/navigation/WorkbenchLayout';
import { Overlay, openOverlayRoute, closeOverlayRoute } from '../app/navigation/OverlayNavigation';
import {
  SettingsPageRoute, SettingsCategory, openSettingsPage, backSettingsPage, selectSettingsCategory, adaptSettingsPages
} from '../features/settings/model/SettingsNavigation';

@Entry
@Component
struct Index {
  @StorageProp('appAccentColor') private appAccent: string = '#355ADB';
  @StorageProp('appAccentContent') private appAccentContent: string = '#FFFFFF';
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged')
  private workbenchForeground: boolean = true;
  @StorageProp('taskSurfaceOpenTaskId') @Watch('openTaskSurfaceRequest')
  private taskSurfaceOpenTaskId: string = '';
  @StorageProp('taskSurfaceOpenList') @Watch('openTaskSurfaceList')
  private taskSurfaceOpenList: string = '';
  @StorageProp('taskSurfaceOpenEditorId') @Watch('openTaskSurfaceEditor')
  private taskSurfaceOpenEditorId: string = '';
  @StorageProp('feedbackOpenRequest') @Watch('openFeedbackRequest')
  private feedbackOpenRequest: number = 0;
  @State private hosts: HostProfile[] = [];
  @State private tasks: TaskSession[] = [];
  @State private projects: ProjectProfile[] = [];
  @State private collapsedProjectIds: string[] = [];
  @State private collapsedHostIds: string[] = [];
  @State private recentTaskIds: string[] = [];
  @State private recentCollapsed: boolean = false;
  @State private sessionActivities: SessionActivityEntry[] = [];
  @State private pinnedCollapsed: boolean = false;
  @State private remoteCollapsed: boolean = false;
  @State private globalCollapsed: boolean = false;
  @State private navigationRevealId: string = '';
  @State private contextSwitchHostId: string = '';
  @State private projectInitialHostId: string = '';
  private projectNavigationScroller: ListScroller = new ListScroller();
  @State private projectDraft: ProjectProfile = newProject('新项目');
  private createAfterProject: boolean = false;
  @State private workspaces: ProjectWorkspace[] = [];
  @State @Watch('onSelectedTaskChanged') private selectedTaskId: string = '';
  @State private ready: boolean = false;
  @State private loadError: string = '';
  @State private viewportWidth: number = 700;
  @State private viewportHeight: number = 800;
  @StorageProp('workbenchNavigationBottom') private navigationBottom: number = 0;
  @StorageProp('workbenchKeyboardVisible') private keyboardVisible: boolean = false;
  @State @Watch('onFocusLayoutChanged') private toolsOpen: boolean = false;
  private localFilesOpen: boolean = false;
  @State private terminalFocusRequest: number = 0;
  @State private terminalFocusTarget: string = '';
  // Explicit focus is independent of width; compact single-pane layout never enables it.
  @State @Watch('onFocusLayoutChanged') private wideToolsMaximized: boolean = false;
  @State private projectNavExpanded: boolean = false;
  @State private sidebarHidden: boolean = false;
  @State private sessionActionBusy: boolean = false;
  @State private archiveError: string = '';
  @State private archivesOpen: boolean = false;
  @State private archiveBackRequest: number = 0;
  private archivesReturnToNavigation: boolean = false;
  private settingsReturnToProjectNavigation: boolean = false;
  private managementReturnToProjects: boolean = false;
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
  @State private managedKind: string = '';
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
  @State private agentAccounts: AgentAccountInfo[] = [];
  @State private agentView: AgentView = { taskId: '', connected: false, busy: false, status: '尚未连接 Agent', error: '', accountId: '', modelId: '', thinkingLevel: '', tools: [], capabilities: [], queue: [],
    sshState: { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
  private unsubscribeApplication?: () => void;
  private agentListener: (view: AgentView) => void = (view: AgentView): void => this.onAgentView(view);
  private previousRealTaskId: string = '';
  private lastAgentEntryTaskId: string = '';
  private restoreGeneration: number = 0;
  private lastSendOrder: number = 0;
  private attachmentService?: AttachmentFiles;
  private attachmentConnection?: SshCommandSession;
  private attachmentEpoch: number = 0;
  @State private attachmentPicking: boolean = false;
  @State private attachmentBusy: boolean = false;
  @State private attachmentAuthOpen: boolean = false;
  @State private attachmentHost: HostProfile = { id: '', name: '', hostname: '', port: 22, username: '', authentication: 'password' };
  @State private attachmentState: SshConnectionState = { phase: 'idle', message: '', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 };

  aboutToAppear(): void {
    this.restore();
  }

  aboutToDisappear(): void {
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
    RemoteWorkspaceRuntime.dispose();
    SshRuntime.manager().dispose();
    TerminalViewStateStore.clear();
  }

  private onForegroundChanged(): void {
    // Execution lifecycle is owned by ApplicationRuntime, independent of this page.
    if (!this.workbenchForeground) {
      if (this.attachmentBusy) this.cancelAttachmentUploads();
      this.resetSplitResize();
      ChatTextSelection.dismiss();
      this.voiceController?.cancel();
      this.persist();
    } else if (this.ready) {
      this.openTaskSurfaceRequest();
      this.openTaskSurfaceEditor();
      this.openTaskSurfaceList();
      this.onSelectedTaskChanged(true);
    }
  }

  onBackPress(): boolean {
    if (this.voiceInput.busy) { this.voiceController?.cancel(); return true; }
    if (this.archivesOpen) { this.archiveBackRequest++; return true; }
    if (this.creationDialogOpen()) {
      if (this.leaveConfirm) this.cancelPendingNavigation();
      else this.closeCreationDialog();
      return true;
    }
    if (this.toolFullscreen()) { this.toggleToolFullscreen(); return true; }
    if (this.hostEditor.deleteBusy || this.managementBusy || this.projectSaving || this.setupSaving) return true;
    if (this.leaveConfirm) { this.cancelPendingNavigation(); return true; }
    if (this.historyDeleteConfirm) { this.historyDeleteConfirm = false; return true; }
    if (this.hostEditor.deleteConfirm) { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; return true; }
    if (this.connectionOpen) { this.closeConnectionPage(); return true; }
    if (this.activeSettingsPage() === 'credentials') { this.settingsEditors.credentialsBack += 1; return true; }
    if (this.activeSettingsPage() === 'accounts') { this.settingsEditors.accountsBack += 1; return true; }
    if (this.activeSettingsPage() === 'agents') { this.settingsEditors.instructionsBack += 1; return true; }
    if (this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy' || this.activeSettingsPage() === 'plugin-cloudflare') { this.settingsEditors.pluginsBack += 1; return true; }
    if (this.setupOpen) { this.setupBack(); return true; }
    if (this.settingsPages.length > 0) { this.returnFromSettingsPage(); return true; }
    if (this.projectPageOpen) { this.closeProjectPage(); return true; }
    if (this.managedKind) { this.closeManagement(); return true; }
    if (this.activeOverlay !== '' && this.activeOverlay !== 'tasks') { this.closeOverlay(); return true; }
    if (this.backFromProjectList()) return true;
    if (this.activeOverlay !== '') { this.closeOverlay(); return true; }
    if (this.toolsOpen && isGlobalTask(this.task()) && LocalWorkspaceRuntime.controller().back()) { this.dismissKeyboard(); return true; }
    if (this.toolsOpen && !isGlobalTask(this.task()) && activeWorkspaceTool(this.workspace())?.kind === 'ports') { this.portForwardDrafts.backRequest++; return true; }
    if (this.toolsOpen && !isGlobalTask(this.task()) && RemoteWorkspaceRuntime.back(this.host(), this.workspace().id, this.workspace().directory,
      activeWorkspaceTool(this.workspace())?.kind ?? 'terminal')) { this.dismissKeyboard(); return true; }
    // System edge-back dismisses the workspace after its current detail and transient surfaces.
    if (this.toolsOpen) {
      this.returnToChat(); return true;
    }
    return false;
  }

  private async restore(): Promise<void> {
    const generation = ++this.restoreGeneration;
    this.ready = false; this.loadError = ''; this.sessionActivities = [];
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
        (this.attachmentBusy || this.attachmentPicking || this.forkBusy)))
        throw new Error('请先完成当前会话的上传、分叉或语音输入');
    });
    this.feedbackSentIds = FeedbackRuntime.sentKeys();
    this.store = ApplicationRuntime.workbench();
    this.unsubscribeApplication?.();
    this.unsubscribeApplication = this.store.subscribe((state: PersistedWorkbench, source: ApplicationChangeSource): void => {
      if (this.ready && source !== 'ui') this.syncApplicationState(state);
    });
    this.restoreTerminalPreferences();
    this.refreshAgentAccounts();
    try {
      const data = await this.store.load();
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
      this.toolsOpen = this.selectedTaskId ? (isGlobalTask(this.task()) ? this.localFilesOpen : this.workspace().toolsVisible !== false) : false;
      const savedSetup = cleanSetup(data.setupDraft);
      if (savedSetup) { this.setupDraft = savedSetup; this.setupPending = true; }
    } catch (error) {
      if (generation !== this.restoreGeneration) return;
      const reason = (error as Error).message || '本地数据暂时无法读取';
      this.loadError = reason + '。原记录没有被覆盖，请检查后重试。'; return;
    }
    this.projectNavExpanded = true;
    this.ready = true;
    if (workspaceAdded) this.saveSoon();
    this.tasks.filter((task: TaskSession) => isGlobalTask(task)).forEach((task: TaskSession) => {
      try { this.onAgentView(LocalAgentRuntime.manager().open(task)); } catch (error) { this.toast((error as Error).message); }
    });
    this.onSelectedTaskChanged();
    this.openTaskSurfaceRequest();
    this.openTaskSurfaceEditor();
    this.openTaskSurfaceList();
    if (!this.recentCollapsed && this.recentTaskIds.includes(this.selectedTaskId))
      this.navigationRevealId = 'recent-task-' + this.selectedTaskId;
  }

  private restoreTerminalPreferences(): void {
    try { ApplicationRuntime.settings().previewTerminal(ApplicationRuntime.settings().terminal()); }
    catch (_) { this.toast('终端外观暂时无法读取，已使用默认字体'); }
  }

  private previewTerminalPreferences(value: TerminalPreferences): void {
    ApplicationRuntime.settings().previewTerminal(value);
  }

  private saveTerminalPreferences(value: TerminalPreferences): void {
    try { ApplicationRuntime.settings().saveTerminal(value); }
    catch (_) {
      this.restoreTerminalPreferences(); this.toast('未能保存终端外观，请检查可用存储空间后重试');
      throw new Error('未能保存终端外观');
    }
  }

  private syncApplicationState(next: PersistedWorkbench): void {
    const changedSelection = this.selectedTaskId !== next.selectedTaskId;
    this.hosts = next.hosts; this.projects = next.projects; this.tasks = next.tasks; this.workspaces = next.workspaces;
    this.setProjectNavigation(cleanProjectNavigation(next.projectNavigation ?? this.navigationSnapshot(), this.hosts, this.projects));
    this.selectedTaskId = next.selectedTaskId;
    this.setupPending = next.setupDraft !== undefined; this.setupDraft = next.setupDraft ?? emptySetup();
    if (changedSelection) this.toolsOpen = this.selectedTaskId ? (isGlobalTask(this.task()) ? this.localFilesOpen : this.workspace().toolsVisible !== false) : false;
  }

  private snapshot(): PersistedWorkbench {
    return { version: CURRENT_WORKBENCH_VERSION, hosts: this.hosts, projects: this.projects, tasks: this.tasks, workspaces: this.workspaces,
      selectedTaskId: this.selectedTaskId, setupDraft: this.setupPending ? this.setupDraft : undefined, projectNavigation: this.navigationSnapshot() };
  }

  private persist(): void {
    // Backgrounding during restore must never overwrite an existing snapshot with the initial empty arrays.
    if (!this.ready) return;
    this.store?.save(this.snapshot()).catch(() => {
      if (!this.saveErrorShown) { this.saveErrorShown = true; this.toast('未能保存到本机，请检查可用存储空间'); }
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
    return !this.archivesOpen && !this.toolFullscreen() && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen && !this.canPinProjects() &&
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
    return (this.projectPageOpen && !this.projectInDialog) || this.managedKind !== '';
  }

  private creationDialogOpen(): boolean {
    return this.newTaskPageOpen || (this.projectPageOpen && this.projectInDialog);
  }

  private onCreationDialogChanged(): void {
    if (this.creationDialogOpen()) {
      ChatTextSelection.dismiss();
      try {
        if (this.previousKeyboardAvoidMode === undefined) {
          this.previousKeyboardAvoidMode = this.getUIContext().getKeyboardAvoidMode();
          this.getUIContext().setKeyboardAvoidMode(PageKeyboardAvoidMode.RESIZE);
        }
      } catch (_) {}
    } else this.restoreKeyboardAvoidMode();
    this.onFocusLayoutChanged();
  }

  private restoreKeyboardAvoidMode(): void {
    const mode = this.previousKeyboardAvoidMode;
    this.previousKeyboardAvoidMode = undefined;
    if (mode !== undefined) {
      try { this.getUIContext().setKeyboardAvoidMode(mode); } catch (_) {}
    }
  }

  private closeCreationDialog(): void {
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
    if (this.hostEditor.deleteBusy || this.managementBusy || this.projectSaving || this.setupSaving || this.settingsEditors.credentialsEditorState.busy || this.settingsEditors.accountsEditorState.busy || this.settingsEditors.pluginsEditorState.busy || this.settingsEditors.mcpEditorState.busy) {
      this.toast('正在保存，请稍候'); return;
    }
    this.dismissKeyboard();
    if (this.activeSettingsPage() === 'credentials') {
      this.pendingNavigation = action; this.settingsEditors.credentialsLeaveRequest += 1; return;
    }
    if (this.activeSettingsPage() === 'accounts') {
      this.pendingNavigation = action; this.settingsEditors.accountsLeaveRequest += 1; return;
    }
    if (this.activeSettingsPage() === 'mcp') {
      this.pendingNavigation = action; this.settingsEditors.mcpLeaveRequest += 1; return;
    }
    if (this.activeSettingsPage() === 'agents') {
      this.pendingNavigation = action; this.settingsEditors.instructionsLeaveRequest += 1; return;
    }
    if (this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy' || this.activeSettingsPage() === 'plugin-cloudflare') {
      this.pendingNavigation = action; this.settingsEditors.pluginsLeaveRequest += 1; return;
    }
    if (this.projectPageOpen) {
      if (!this.projectInDialog) this.ensureProjectNavigation();
      this.pendingNavigation = action; this.projectExitPending = true; this.projectLeaveRequest += 1;
      this.projectScroller.scrollEdge(Edge.Top); return;
    }
    const originalName = this.managedKind === 'task' ? this.tasks.find((task: TaskSession) => task.id === this.managedId)?.title :
      this.projects.find((project: ProjectProfile) => project.id === this.managedId)?.name;
    if ((this.activeSettingsPage() === 'host' && !this.hostEditor.deleteConfirm && this.hostEditor.dirty()) ||
      (this.managedKind !== '' && this.managedName !== originalName)) {
      if (this.sidebarFormOpen()) this.ensureProjectNavigation();
      this.pendingNavigation = action; this.leaveConfirm = true;
      return;
    }
    this.voiceController?.cancel(); action();
  }
  private openFeedbackRequest(): void {
    if (this.feedbackOpenRequest > 0) this.navigateSafely(() => this.openSettingsPage('feedback'));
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
  private cancelPendingNavigation(): void { this.pendingNavigation = undefined; this.leaveConfirm = false; this.projectExitPending = false; }
  private canPinProjects(): boolean { return canDockWorkbenchProjects(this.viewportWidth); }
  private pinnedProjectsVisible(): boolean {
    return !this.archivesOpen && !this.toolFullscreen() && !this.sidebarHidden && this.canPinProjects() && (this.projectNavExpanded || this.activeOverlay === 'tasks' || this.overlayParents.includes('tasks') || this.sidebarFormOpen());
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
        const next = prepareSetupHost(this.snapshot(), draft, this.setupCredentialId, credential?.kind === 'password' || credential?.kind === 'privateKey' ? credential.kind : undefined);
        await this.store.commit(this.snapshot(), next); this.applyState(this.store.snapshot());
        const host = this.hosts.find((item: HostProfile) => item.id === next.setupDraft?.hostId)!;
        this.startDirectConnection(host, true);
      } else {
        if (!this.connectionReady || SshRuntime.manager().state(this.connectionSessionId).phase !== 'ready')
          throw new Error('终端已断开，请返回终端重新连接后再绑定项目');
        const next = attachSetupTerminal(finishSetup(this.snapshot(), draft), this.connectionSessionId);
        await this.store.commit(this.snapshot(), next);
        this.applyState(this.store.snapshot()); this.connectionSessionId = ''; this.connectionReady = false; this.connectionOriginSetup = false;
        this.connectionOpen = false; this.setupOpen = false;
        this.toolsOpen = true; this.dismissOverlays();
        this.toast('项目已绑定，当前终端保持原位置');
      }
      this.dismissKeyboard();
    } catch (error) { this.setupError = (error as Error).message || '保存失败，请重试'; }
    this.setupSaving = false;
  }

  private startDirectConnection(host: HostProfile, fromSetup: boolean): void {
    if (host.removed) return;
    this.connectionHost = host; this.connectionOriginSetup = fromSetup; this.connectionReady = false;
    this.connectionCloseConfirm = false; this.connectionSessionId = 'direct-' + Date.now();
    this.setupOpen = false; this.connectionOpen = true;
    SshRuntime.manager().connect(this.connectionSessionId, host, '~/');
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
      if (ids.length === 1) await WorkbenchHistory.deleteSession(this.store, ids[0], (fileId: string) => this.attachmentFiles().remove(fileId));
      else await WorkbenchHistory.deleteSessions(this.store, ids, (fileId: string) => this.attachmentFiles().remove(fileId));
      this.toast(localOnly ? '本机归档已清理，远程内容保留' : '所选会话已彻底删除');
    } catch (error) { this.archiveError = (error as Error).message || '删除未完成，请继续清理'; }
    finally { this.sessionActionBusy = false; }
  }
  private async cleanRemovedHost(id: string): Promise<void> {
    if (this.sessionActionBusy || !this.store || this.hosts.some((host: HostProfile) => host.id === id && !host.removed)) return;
    this.sessionActionBusy = true; this.archiveError = ''; this.dismissKeyboard();
    try { await this.removeHostFromPhone(id); }
    catch (error) { this.archiveError = (error as Error).message || '本机记录清理未完成，请重试'; }
    finally { this.sessionActionBusy = false; }
  }
  private openSettings(): void {
    this.navigateSafely(() => { this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = ''; this.openSettingsPage('overview'); });
  }

  private openSettingsPage(page: SettingsPageRoute): void {
    if (this.settingsPages.length === 0) {
      this.settingsReturnToProjectNavigation = this.pinnedProjectsVisible() || this.taskDrawerVisible();
    }
    // Callers resolve dirty editors first; settings must not retain an invisible sidebar guard.
    this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
    this.hostEditor.deleteConfirm = false;
    this.dismissKeyboard(); this.dismissOverlays();
    this.settingsPages = adaptSettingsPages(openSettingsPage(this.settingsPages, page), this.viewportWidth);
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
    const restoreNavigation = this.settingsReturnToProjectNavigation;
    this.settingsReturnToProjectNavigation = false;
    if (restoreNavigation) this.ensureProjectNavigation();
  }

  private async refreshCredentials(): Promise<void> {
    try { this.credentials = await CredentialRuntime.vault().list(); }
    catch (_) { this.toast('凭据库暂时无法读取'); }
  }

  private credentialDeleted(id: string): void {
    this.hosts = this.hosts.map((host: HostProfile): HostProfile => {
      return { id: host.id, name: host.name, hostname: host.hostname, port: host.port, username: host.username,
        authentication: host.authentication, removed: host.removed,
        credentialId: host.credentialId === id ? undefined : host.credentialId };
    });
    if (this.hostEditor.credentialId === id) this.hostEditor.credentialId = '';
    this.persist();
  }

  private returnFromSettingsPage(): void {
    if (this.hostEditor.deleteBusy) return;
    if (this.hostEditor.deleteConfirm) { this.hostEditor.deleteConfirm = false; this.hostEditor.error = ''; return; }
    if (this.activeSettingsPage() === 'credentials' || this.activeSettingsPage() === 'accounts' || this.activeSettingsPage() === 'agents' || this.activeSettingsPage() === 'plugins' || this.activeSettingsPage() === 'plugin-proxy' || this.activeSettingsPage() === 'plugin-cloudflare') { this.popSettingsPage(); return; }
    this.navigateSafely(() => this.popSettingsPage());
  }

  private popSettingsPage(): void {
    this.dismissKeyboard(); this.settingsPages = backSettingsPage(this.settingsPages, this.viewportWidth);
    if (this.settingsPages.length === 0) this.finishSettingsReturn();
    this.settingsScrollRequest += 1;
  }

  private clearCredentialReturn(): void {
    this.credentialReturnSettings = []; this.credentialReturnSession = ''; this.credentialReturnHost = ''; this.settingsEditors.credentialSelectionMode = false;
    this.settingsEditors.credentialSelectionKind = ''; this.credentialReturnToConnection = false;
  }

  private finishCredentialReturn(): void {
    const reopenConnection = this.credentialReturnToConnection; const pages = this.credentialReturnSettings.slice();
    this.clearCredentialReturn();
    if (reopenConnection) { this.settingsPages = pages; this.connectionOpen = true; }
  }

  private openCredentialsForTerminal(sessionId: string, generation: number): void {
    if (!SshRuntime.manager().hasSession(sessionId)) return;
    const state = SshRuntime.manager().state(sessionId);
    if (state.generation !== generation || state.phase !== 'auth') { this.toast('连接状态已变化，请返回终端重试'); return; }
    this.credentialReturnSettings = this.settingsPages.slice();
    this.credentialReturnSession = sessionId; this.credentialReturnGeneration = generation;
    this.credentialReturnHost = state.hostId ?? ''; this.credentialReturnToConnection = this.connectionOpen;
    this.settingsEditors.credentialSelectionMode = true; this.settingsEditors.credentialSelectionKind = ''; this.connectionOpen = false;
    this.settingsPages = ['credentials']; this.refreshCredentials();
  }

  private selectCredentialFromManager(credential: CredentialInfo): void {
    if (this.credentialReturnSession) {
      const manager = SshRuntime.manager();
      if (!manager.hasSession(this.credentialReturnSession)) { this.toast('原终端已关闭，请重新选择连接'); return; }
      const state = manager.state(this.credentialReturnSession);
      if (state.generation !== this.credentialReturnGeneration || state.hostId !== this.credentialReturnHost ||
        !manager.selectCredential(this.credentialReturnSession, credential.id, credential.kind)) {
        this.toast('原连接已变化，请返回终端重新连接'); return;
      }
      this.settingsPages = []; this.finishCredentialReturn(); this.toast('已选择凭据，请在终端确认使用');
    } else {
      this.hostEditor.credentialId = credential.id; this.settingsEditors.credentialSelectionMode = false; this.popSettingsPage();
    }
  }

  private activeSettingsPage(): SettingsPageRoute | '' {
    return this.settingsPages[this.settingsPages.length - 1] ?? '';
  }

  private settingsBackLabel(): string {
    const parent = this.settingsPages[this.settingsPages.length - 2];
    if (parent === 'connections') return '返回 SSH 连接';
    if (parent === 'overview') return '返回设置';
    return this.settingsReturnToProjectNavigation ? '返回会话' : '返回工作台';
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
      (this.attachmentBusy || this.attachmentPicking || this.forkBusy)))) {
      this.toast('请先完成当前会话的上传、分叉或语音输入'); return;
    }
    this.sessionActionBusy = true; this.archiveError = '';
    try {
      this.store.stage(this.snapshot());
      const result = action === 'pin' ?
        await ApplicationRuntime.service().execute('pin_session', { sessionId: id, pinned }, '') :
        await ApplicationRuntime.service().execute('archive_session', { sessionId: id, archived: action === 'archive' }, '');
      this.toast(result);
    } catch (error) {
      const message = (error as Error).message || '操作失败，请重试';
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
      this.toast('已恢复 ' + ids.length + ' 个会话');
    } catch (error) { this.archiveError = (error as Error).message || '恢复失败，请重试'; }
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
      this.projectInDialog = !project || project.locations.length === 0 || this.newTaskPageOpen || createTaskAfter;
      this.projectInitialHostId = initialHostId || this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)?.hostId || '';
      this.projectDraft = project ?? newProject('新项目'); this.projectError = '';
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
    const next = saveProjectProfile(this.snapshot(), project);
    next.projectNavigation = revealProjectNavigation(this.navigationSnapshot(), project);
    this.projectSaving = true; this.projectError = '';
    try { await this.store.commit(this.snapshot(), next); } catch (_) {
      this.projectSaving = false; this.projectError = '保存未完成，请检查存储空间后重试'; return;
    }
    this.syncApplicationState(this.store.snapshot()); this.projectSaving = false;
    this.revealProject(project.id);
    this.dismissKeyboard(); this.finishProjectEditor(project);
    this.toast('项目已保存');
  }

  private closeProjectPage(): void {
    this.navigateSafely(() => this.finishProjectEditor());
  }

  private finishProjectEditor(saved?: ProjectProfile): void {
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
    if (createSession && saved) this.createTask(saved.id);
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

  private host(): HostProfile {
    return this.hosts.find((item: HostProfile) => item.id === this.task()?.hostId) ?? this.hosts[0];
  }

  /** Create once from navigation/load events; rendering only reads the stored workspace. */
  private ensureTaskWorkspace(): boolean {
    const task = this.task();
    if (!task || isGlobalTask(task) || this.workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(task.hostId, task.directory))) return false;
    this.workspaces = this.workspaces.concat([newWorkspace(task.hostId, task.directory)]);
    return true;
  }

  private workspace(): ProjectWorkspace {
    const task = this.task();
    const workspace = this.workspaces.find((item: ProjectWorkspace) => item.id === workspaceKey(task.hostId, task.directory));
    if (!workspace) throw new Error('当前任务的工作区尚未初始化');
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
    const task = copyTaskSession(original); task.draft = value; this.updateTask(task);
  }


  private attachmentFiles(): AttachmentFiles {
    if (!this.attachmentService) this.attachmentService = new AttachmentFiles(this.getUIContext().getHostContext() as common.UIAbilityContext);
    return this.attachmentService;
  }

  private async addAttachments(imagesOnly: boolean = false): Promise<void> {
    if (this.forkBusy || this.attachmentBusy || this.attachmentPicking) return;
    const original = this.task(); const host = this.host();
    if (!original || !host || host.removed) return;
    const files = this.attachmentFiles(); const epoch = this.attachmentEpoch;
    this.attachmentPicking = true;
    const prepared: TaskAttachment[] = [];
    try {
      const remaining = MAX_ATTACHMENTS - (original.attachments?.length ?? 0);
      const uris = imagesOnly ? await files.selectImages(remaining) : await files.select(remaining);
      for (const uri of uris) {
        if (epoch !== this.attachmentEpoch) break;
        try {
          const file = await files.prepare(uri, attachmentTarget(host, original.directory), imagesOnly);
          const current = this.tasks.find((task: TaskSession) => task.id === original.id);
          if (epoch !== this.attachmentEpoch || !current || current.hostId !== original.hostId || current.directory !== original.directory) {
            await files.remove(file.id); continue;
          }
          if (file.mimeType && (current.attachments ?? []).filter((item: TaskAttachment) => !!item.mimeType)
            .reduce((sum: number, item: TaskAttachment) => sum + item.size, file.size) > MAX_IMAGE_TOTAL_SIZE) {
            await files.remove(file.id); throw new Error('每条消息的图片合计不能超过 32 MB');
          }
          const next = copyTaskSession(current); next.attachments = (next.attachments ?? []).concat([file]);
          this.updateTask(next); prepared.push(file);
        } catch (error) { this.toast((error as Error).message); }
      }
    } catch (error) { this.toast((error as Error).message); }
    finally { this.attachmentPicking = false; }
    if (prepared.length && epoch === this.attachmentEpoch) await this.uploadAttachments(original, host, prepared);
  }

  private async loadResources(): Promise<AgentResource[]> {
    const task = this.task(); const host = this.host();
    if (!task || !host || host.removed) throw new Error('请先选择可用项目');
    if (task.forkOrigin && !task.forkOrigin.contextReady) throw new Error('分支上下文正在恢复，请稍后重试');
    await AgentRuntime.manager().connect(task, host);
    return AgentRuntime.manager().resources(task.id);
  }
  private imageAttachments(images: AgentImageInput[] | undefined, task: TaskSession): TaskAttachment[] {
    const host = this.hosts.find((item: HostProfile) => item.id === task.hostId);
    if (!host || !images?.length) return [];
    return images.map((image: AgentImageInput): TaskAttachment => ({ id: util.generateRandomUUID(),
      name: image.path.slice(image.path.lastIndexOf('/') + 1).slice(0, 255) || '图片', size: 0, transferred: 0,
      remotePath: image.path, mimeType: image.mimeType, target: attachmentTarget(host, task.directory), status: 'ready', error: '' }));
  }
  private restoreQueuedImages(entry: AgentQueuedMessage): void {
    const original = this.task(); if (!original || this.forkBusy) return;
    const restored = this.imageAttachments(entry.images, original).filter((file: TaskAttachment) =>
      !original.attachments?.some((current: TaskAttachment) => current.remotePath === file.remotePath));
    if ((original.attachments?.length ?? 0) + restored.length > MAX_ATTACHMENTS) { this.toast('附件超过 10 个，请先移除部分附件'); return; }
    const next = copyTaskSession(original);
    const prompt = attachmentDraftFromPrompt(entry.prompt, entry.images);
    next.draft = next.draft.trim() ? next.draft + '\n\n' + prompt : prompt;
    next.attachments = (next.attachments ?? []).concat(restored); this.updateTask(next);
  }

  private updateAttachment(taskId: string, file: TaskAttachment): void {
    const current = this.tasks.find((task: TaskSession) => task.id === taskId);
    if (!current?.attachments?.some((item: TaskAttachment) => item.id === file.id)) return;
    const next = copyTaskSession(current);
    next.attachments = current.attachments.map((item: TaskAttachment) => item.id === file.id ? copyAttachment(file) : item);
    this.updateTask(next);
  }

  private async uploadAttachments(original: TaskSession, host: HostProfile, attachments: TaskAttachment[]): Promise<void> {
    const epoch = this.attachmentEpoch; const files = this.attachmentFiles();
    const hostKey = RemoteWorkspaceRuntime.hostKey(host);
    this.attachmentBusy = true; this.attachmentHost = host;
    const connection = files.connection(host); this.attachmentConnection = connection;
    const detach = connection.subscribe((state: SshConnectionState) => {
      if (this.attachmentConnection !== connection) return;
      this.attachmentState = state; this.attachmentAuthOpen = state.requiresInteraction === true;
      if (this.attachmentAuthOpen) this.refreshCredentials();
    });
    try {
      for (const attachment of attachments) {
        const cancelled = (): boolean => {
          const current = this.tasks.find((task: TaskSession) => task.id === original.id);
          const currentHost = this.hosts.find((item: HostProfile) => item.id === original.hostId);
          return epoch !== this.attachmentEpoch || !current || current.directory !== original.directory ||
            !currentHost || RemoteWorkspaceRuntime.hostKey(currentHost) !== hostKey ||
            !current.attachments?.some((item: TaskAttachment) => item.id === attachment.id);
        };
        if (cancelled()) {
          const interrupted = copyAttachment(attachment, true); this.updateAttachment(original.id, interrupted); continue;
        }
        const file = copyAttachment(attachment); file.status = 'uploading'; file.error = ''; file.transferred = 0; file.target = attachmentTarget(host, original.directory);
        this.updateAttachment(original.id, file);
        try {
          file.remotePath = await files.upload(connection, file, (bytes: number) => {
            if (!cancelled()) { file.transferred = bytes; this.updateAttachment(original.id, file); }
          }, cancelled);
          if (cancelled()) continue;
          file.status = 'ready'; this.updateAttachment(original.id, file);
        } catch (error) {
          file.status = 'error'; file.error = (error as Error).message || '上传失败，点击重试';
          if (!cancelled()) this.toast(file.name + '：' + file.error);
          this.updateAttachment(original.id, file);
        }
      }
    } finally {
      detach(); connection.close();
      if (this.attachmentConnection === connection) {
        this.attachmentConnection = undefined; this.attachmentBusy = false; this.attachmentAuthOpen = false;
      }
    }
  }

  private retryAttachment(id: string): void {
    if (this.attachmentBusy || this.attachmentPicking) return;
    const task = this.task(); const host = this.host();
    const file = task?.attachments?.find((item: TaskAttachment) => item.id === id && (item.status === 'error' || item.target !== attachmentTarget(host, task.directory)));
    if (task && host && !host.removed && file) this.uploadAttachments(task, host, [file]);
  }

  private removeAttachment(id: string): void {
    const current = this.task(); if (!current || this.forkBusy) return;
    const next = copyTaskSession(current);
    next.attachments = (next.attachments ?? []).filter((file: TaskAttachment) => file.id !== id);
    this.updateTask(next); this.removeUnreferencedAttachment(id);
  }

  private removeUnreferencedAttachment(id: string): void {
    if (this.tasks.some((task: TaskSession) => task.attachments?.some((file: TaskAttachment) => file.id === id) ||
      task.forkDraft?.originalAttachments?.some((file: TaskAttachment) => file.id === id))) return;
    this.attachmentFiles().remove(id);
  }

  private cancelAttachmentUploads(): void {
    this.attachmentEpoch++; this.attachmentConnection?.close(); this.attachmentAuthOpen = false;
    this.tasks = this.tasks.map((task: TaskSession): TaskSession => {
      if (!task.attachments?.some((file: TaskAttachment) => file.status === 'uploading')) return task;
      const next = copyTaskSession(task);
      next.attachments = task.attachments.map((file: TaskAttachment) => copyAttachment(file, true));
      return next;
    });
  }

  @Builder private attachmentAuthentication() {
    Column() {
      Text('上传文件 · ' + this.attachmentHost.name).fontSize(16).fontColor($r('app.color.text_primary')).padding(12)
      SshConnectionPane({ host: this.attachmentHost, state: this.attachmentState, credentials: this.credentials,
        selectedCredentialId: this.attachmentState.credentialId ?? '', credentialBusy: this.attachmentState.credentialBusy ?? false,
        allowCredentialManagement: false, authActionLabel: '认证并上传文件',
        onSelectCredential: (credential: CredentialInfo) => this.attachmentConnection?.selectCredential(credential.id, credential.kind),
        onCancel: () => this.cancelAttachmentUploads(), onTrust: () => { this.attachmentConnection?.trust(); },
        onAuthenticate: (kind: string, secret: string, passphrase: string) => this.attachmentConnection?.authenticate(kind, secret, passphrase),
        onUseSaved: () => { this.attachmentConnection?.useSaved(); } }).width('100%').layoutWeight(1)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  private async enqueueAgent(mode: 'steer' | 'followUp'): Promise<void> {
    if (this.voiceInput.busy) return;
    const task = this.task(); const host = this.host(); if (!task || !host) return;
    if (this.contextSwitchHostId && task.hostId === this.contextSwitchHostId) return;
    try { await this.sendAndRemember(task, (): Promise<void> => AgentRuntime.manager().enqueue(task, host, mode)); }
    catch (error) { this.toast((error as Error).message); }
  }
  private async cancelQueuedAgent(requestId: string): Promise<void> {
    try { await AgentRuntime.manager().cancelQueued(this.selectedTaskId, requestId); }
    catch (error) { this.toast((error as Error).message); }
  }
  private async compactAgent(): Promise<void> {
    try { await AgentRuntime.manager().compact(this.selectedTaskId); }
    catch (error) { this.toast((error as Error).message); }
  }
  @State private forkBusy: boolean = false;
  private async forkAgent(messageId: string, editing: boolean = false): Promise<void> {
    if (this.forkBusy || !this.store || this.attachmentBusy || this.attachmentPicking) return;
    const source = this.task();
    const message = source?.messages.find((item: ChatMessage) => item.id === messageId && item.role === 'user');
    if (!source || !message || source.forkDraft || source.status === 'running') return;
    if (editing && (!message.piEntryId || source.messages.filter((item: ChatMessage) => item.role === 'user').pop()?.id !== messageId ||
      this.agentView.snapshot?.history?.after || this.agentView.busy || this.agentView.pendingOperation || !this.agentView.capabilities.includes('session.edit'))) return;
    const preview = copyTaskSession(source);
    preview.forkDraft = { editing: editing || undefined, entryId: editing ? message.piEntryId : undefined, messageId, sourceLabel: source.title, originalDraft: source.draft,
      originalAttachments: source.attachments?.map((file: TaskAttachment) => copyAttachment(file)) };
    preview.draft = attachmentDraftFromPrompt(message.text, message.images); preview.attachments = this.imageAttachments(message.images, source);
    this.forkBusy = true;
    try {
      // Opening a preview is entirely local: no target identity or remote session exists yet.
      this.updateTask(preview);
      await this.store.save(this.snapshot());
    } catch (error) { this.toast((error as Error).message); }
    finally { this.forkBusy = false; }
  }

  private async sendEditedMessage(task: TaskSession): Promise<void> {
    const entryId = task.forkDraft?.entryId; if (!entryId || this.forkBusy) return;
    this.forkBusy = true;
    try {
      await this.sendAndRemember(task, async (): Promise<void> => {
        if (isGlobalTask(task)) await LocalAgentRuntime.manager().send(task, false, entryId);
        else { const host = this.hosts.find((item: HostProfile) => item.id === task.hostId);
          if (!host) throw new Error('会话连接已不存在');
          await AgentRuntime.manager().send(task, host, false, undefined, undefined, entryId); }
      });
    } catch (error) { this.toast((error as Error).message); }
    finally { this.forkBusy = false; }
  }

  private async retryLastMessage(): Promise<void> {
    const task = this.task(); const message = task?.messages.filter((item: ChatMessage) => item.role === 'user').pop();
    if (!task || !message || task.forkDraft || this.forkBusy) return;
    await this.forkAgent(message.id, true);
    const current = this.tasks.find((item: TaskSession) => item.id === task.id);
    if (current?.forkDraft?.editing) await this.sendEditedMessage(current);
  }

  private async continueAgent(): Promise<void> {
    const task = this.task(); if (!task || task.forkDraft || this.forkBusy || this.agentView.busy) return;
    const request = copyTaskSession(task); request.attachments = [];
    request.draft = '请继续上一次未完成的任务。保留已经完成的工作；先核对尚未确认的工具或远程任务结果，再继续剩余步骤，不要重复已完成的操作。';
    this.forkBusy = true;
    try {
      await this.sendAndRemember(request, async (): Promise<void> => {
        if (isGlobalTask(request)) await LocalAgentRuntime.manager().continueTask(request);
        else { const host = this.hosts.find((item: HostProfile) => item.id === request.hostId);
          if (!host) throw new Error('会话连接已不存在');
          await AgentRuntime.manager().continueTask(request, host); }
      });
    } catch (error) { this.toast((error as Error).message); }
    finally { this.forkBusy = false; }
  }

  private restoreForkSource(source: TaskSession): TaskSession {
    const restored = copyTaskSession(source); const preview = source.forkDraft;
    if (!preview) return restored;
    restored.draft = preview.originalDraft;
    restored.attachments = preview.originalAttachments?.map((file: TaskAttachment) => copyAttachment(file, true));
    restored.forkDraft = undefined;
    return restored;
  }

  private cancelForkPreview(): void {
    const source = this.task(); if (this.forkBusy || !source?.forkDraft) return;
    if (this.attachmentBusy || this.attachmentPicking) this.cancelAttachmentUploads();
    const targetId = source.forkDraft.targetTaskId;
    const target = targetId ? this.tasks.find((item: TaskSession) => item.id === targetId) : undefined;
    const keepTarget = !!target && AgentRuntime.manager().isEnabled(target.id);
    const restored = this.restoreForkSource(source);
    this.tasks = this.tasks.filter((item: TaskSession) => keepTarget || item.id !== targetId).map((item: TaskSession): TaskSession => {
      if (item.id === source.id) return restored;
      if (keepTarget && item.id === targetId) { const pending = copyTaskSession(item); pending.status = 'waiting'; return pending; }
      return item;
    });
    this.saveSoon();
    (source.attachments ?? []).forEach((file: TaskAttachment) => this.removeUnreferencedAttachment(file.id));
    if (keepTarget) this.toast('已返回原会话，待确认的分支草稿已保留');
  }

  private async markForkContextReady(taskId: string): Promise<void> {
    const task = this.tasks.find((item: TaskSession) => item.id === taskId);
    if (!task?.forkOrigin || task.forkOrigin.contextReady || !this.store) return;
    const ready = copyTaskSession(task); ready.forkOrigin!.contextReady = true;
    this.updateTask(ready); await this.store.save(this.snapshot());
  }

  private async prepareForkTarget(target: TaskSession, host: HostProfile): Promise<void> {
    const origin = target.forkOrigin; if (!origin || origin.contextReady) return;
    const manager = AgentRuntime.manager();
    if (!manager.isEnabled(target.id)) {
      // A crash between saving the target and routing the RPC must not create an empty ordinary session.
      const source = this.tasks.find((item: TaskSession) => item.id === origin.sourceTaskId);
      if (!source) throw new Error('原会话已不存在，无法恢复分支上下文');
      await manager.connect(source, host);
      await manager.fork(source, host, origin.messageId.startsWith('agent-') ? origin.messageId.slice(6) : origin.messageId, target);
    } else {
      // The existing durable fork route recovers a lost reply using the same target ID.
      await manager.connect(target, host);
    }
    await this.markForkContextReady(target.id);
  }

  private async publishForkTarget(sourceId: string, targetId: string): Promise<void> {
    if (!this.store) throw new Error('会话存储尚未就绪');
    const source = this.tasks.find((item: TaskSession) => item.id === sourceId);
    const target = this.tasks.find((item: TaskSession) => item.id === targetId);
    if (!source?.forkDraft || !target) throw new Error('分支草稿已变化，请重新打开后重试');
    const restored = this.restoreForkSource(source); const branch = copyTaskSession(target);
    if (branch.forkOrigin?.contextReady !== true) branch.status = 'waiting';
    this.tasks = [branch].concat(this.tasks.filter((item: TaskSession) => item.id !== targetId)
      .map((item: TaskSession) => item.id === sourceId ? restored : item));
    this.selectedTaskId = targetId; this.revealProject(branch.projectId, targetId);
    await this.store.save(this.snapshot());
    if (branch.forkOrigin?.contextReady === true) AgentRuntime.manager().acknowledgeForkDraft(targetId);
  }

  private async sendForkDraft(source: TaskSession, host: HostProfile): Promise<void> {
    const preview = source.forkDraft; if (!preview || !this.store || this.forkBusy) return;
    const project = this.projects.find((item: ProjectProfile) => item.id === source.projectId);
    const location = project ? this.sessionLocation(project) : undefined;
    if (!project || !location) return;
    const existing = preview.targetTaskId ? this.tasks.find((item: TaskSession) => item.id === preview.targetTaskId) : undefined;
    const target = existing ? copyTaskSession(existing) : newProjectTask(project, location, host, source.title + ' · 分叉');
    target.draft = source.draft; target.attachments = source.attachments?.map((file: TaskAttachment) => copyAttachment(file));
    target.forkOrigin = target.forkOrigin ?? { sourceTaskId: source.id, messageId: preview.messageId, contextReady: false };
    let published = false;
    this.forkBusy = true;
    try {
      // Publish the routing identity to local state atomically before any await, so a queued
      // saveSoon or background snapshot cannot overwrite it with a source-only snapshot.
      this.tasks = [target].concat(this.tasks.filter((item: TaskSession) => item.id !== target.id)
        .map((item: TaskSession): TaskSession => {
          if (item.id !== source.id || !item.forkDraft) return item;
          const retained = copyTaskSession(item); retained.forkDraft!.targetTaskId = target.id; return retained;
        }));
      // No RPC starts until the target and its source link have been made durable.
      await this.store.save(this.snapshot());
      await this.prepareForkTarget(target, host);
      await this.publishForkTarget(source.id, target.id); published = true;
      // Selection may already be connecting the target; wait for that same connection before sending.
      await AgentRuntime.manager().connect(target, host);
      const current = this.tasks.find((item: TaskSession) => item.id === target.id);
      if (current) await this.sendAndRemember(current, (): Promise<void> => AgentRuntime.manager().send(current, host));
    } catch (error) {
      if (!published && this.tasks.some((item: TaskSession) => item.id === target.id)) {
        if (AgentRuntime.manager().isEnabled(target.id)) {
          // An uncertain reply keeps the same branch and editable prompt; it never auto-replays the send.
          try { await this.publishForkTarget(source.id, target.id); } catch (_) {}
        } else {
          this.tasks = this.tasks.filter((item: TaskSession) => item.id !== target.id).map((item: TaskSession): TaskSession => {
            if (item.id !== source.id || !item.forkDraft) return item;
            const retained = copyTaskSession(item); retained.forkDraft!.targetTaskId = undefined; return retained;
          });
          this.saveSoon();
        }
      }
      this.toast((error as Error).message);
    } finally { this.forkBusy = false; }
  }

  /** Capture click order before awaiting SSH/model work; late acknowledgements cannot overtake newer sends. */
  private async sendAndRemember(task: TaskSession, operation: () => Promise<void>): Promise<void> {
    const hasContent = !!task.draft.trim() || !!task.attachments?.some((file: TaskAttachment) => file.status === 'ready');
    const maximum = this.tasks.reduce((value: number, item: TaskSession) => Math.max(value, item.lastSentOrder ?? 0), this.lastSendOrder || 0);
    const order = hasContent && maximum < Number.MAX_SAFE_INTEGER ? maximum + 1 : 0;
    if (order) { this.lastSendOrder = order; this.rememberRecentTask(task); }
    const generation = this.restoreGeneration;
    await operation();
    if (!order || generation !== this.restoreGeneration) return;
    const current = this.tasks.find((item: TaskSession) => item.id === task.id);
    if (!current || current.archived || current.hostId !== task.hostId || current.directory !== task.directory ||
      (current.lastSentOrder ?? 0) >= order) return;
    const next = copyTaskSession(current); next.lastSentOrder = order; this.updateTask(next);
  }

  private async send(): Promise<void> {
    const task = this.task(); if (!task || this.forkBusy || this.voiceInput.busy) return;
    if (this.contextSwitchHostId && task.hostId === this.contextSwitchHostId) return;
    if (task.forkDraft?.editing) { await this.sendEditedMessage(task); return; }
    if (isGlobalTask(task)) {
      try { await this.sendAndRemember(task, (): Promise<void> => LocalAgentRuntime.manager().send(task)); } catch (error) { this.toast((error as Error).message); }
      return;
    }
    const host = this.host(); if (!host) return;
    if (task.forkDraft) { await this.sendForkDraft(task, host); return; }
    try {
      if (task.forkOrigin && !task.forkOrigin.contextReady) await this.prepareForkTarget(task, host);
      const current = this.tasks.find((item: TaskSession) => item.id === task.id);
      if (current) await this.sendAndRemember(current, (): Promise<void> => AgentRuntime.manager().send(current, host));
    } catch (error) { this.toast((error as Error).message); }
  }

  private onSelectedTaskChanged(resume: boolean = false): void {
    if (this.voiceInput.taskId && this.voiceInput.taskId !== this.selectedTaskId) this.voiceController?.cancel();
    if (this.splitDragTaskId && this.splitDragTaskId !== this.selectedTaskId) this.resetSplitResize();
    this.onFocusLayoutChanged();
    if (!this.ready || !this.selectedTaskId) return;
    if (this.ensureTaskWorkspace()) this.saveSoon();
    const entered = this.lastAgentEntryTaskId !== this.selectedTaskId;
    if (entered) { this.terminalFocusTarget = ''; this.rememberRecentTask(this.task()); }
    this.lastAgentEntryTaskId = this.selectedTaskId;
    if (isGlobalTask(this.task())) {
      this.toolsOpen = false;
      try { this.agentView = LocalAgentRuntime.manager().open(this.task()); }
      catch (error) { this.agentView = LocalAgentRuntime.manager().view(this.selectedTaskId); this.agentView.error = (error as Error).message; }
      this.observeSessionActivity(this.task(), this.agentView);
      this.refreshAgentAccounts(); return;
    }
    this.agentView = AgentRuntime.manager().view(this.selectedTaskId);
    this.observeSessionActivity(this.task(), this.agentView);
    this.refreshAgentAccounts();
    const task = this.task(); const host = this.host();
    if (task && host && !host.removed &&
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
    if (!this.task() || !this.host()) return;
    const task = this.task(); const host = this.host();
    this.prepareForkTarget(task, host).then(() => AgentRuntime.manager().connect(task, host))
      .catch((error: Error) => this.toast(error.message));
  }

  private selectAgentModel(id: string, modelId: string, thinkingLevel?: string): void {
    if (!this.task()) return;
    (isGlobalTask(this.task()) ? LocalAgentRuntime.manager().selectModel(this.task().id, id, modelId, thinkingLevel) :
      AgentRuntime.manager().selectModel(this.task().id, id, modelId, thinkingLevel)).catch((error: Error) => this.toast(error.message));
  }

  private async stopAgent(): Promise<void> {
    try { if (isGlobalTask(this.task())) LocalAgentRuntime.manager().stop(this.task().id); else await AgentRuntime.manager().stop(this.task().id); }
    catch (error) { this.toast((error as Error).message); }
  }


  private async verifyAgentAccount(account: AgentAccountInfo): Promise<AgentAccountValidation> {
    return AgentRuntime.manager().verify(account, this.task());
  }

  private openAgentAccounts(): void {
    this.navigateSafely(() => this.openSettingsPage('accounts'));
  }

  @Builder private agentAuthentication() {
    SshConnectionPane({ host: this.host(), state: this.agentView.sshState, credentials: this.credentials,
      selectedCredentialId: this.agentView.sshState.credentialId ?? '',
      credentialBusy: this.agentView.sshState.credentialBusy ?? false, authActionLabel: '认证并连接 Agent',
      onSelectCredential: (credential: CredentialInfo) => AgentRuntime.manager().connection(this.task().id)?.selectCredential(credential.id, credential.kind),
      onManageCredentials: () => this.navigateSafely(() => this.openSettingsPage('credentials')),
      onConnect: () => this.connectAgent(), onCancel: () => AgentRuntime.manager().disconnect(this.task().id),
      onTrust: () => { AgentRuntime.manager().connection(this.task().id)?.trust(); },
      onAuthenticate: (kind: string, secret: string, passphrase: string) =>
        AgentRuntime.manager().connection(this.task().id)?.authenticate(kind, secret, passphrase),
      onUseSaved: () => { AgentRuntime.manager().connection(this.task().id)?.useSaved(true); } }).width('100%').layoutWeight(1)
    Row({ space: 8 }) {
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) { WorkbenchIcon({ name: 'terminal', iconSize: 18 }); Text(this.toolsOpen ? '收起工具' : '打开工具').fontSize(12) }
      }.id('agent-auth-tools').height(44).padding({ left: 8, right: 8 }).borderRadius(6)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .onClick(() => this.toggleWorkspace())
    }.width('100%').padding({ left: 8, right: 8 })
  }

  private setToolsVisible(visible: boolean): void {
    this.resetSplitResize();
    this.toolsOpen = visible;
    if (!this.task()) return;
    if (isGlobalTask(this.task())) { this.localFilesOpen = visible; return; }
    const workspace = this.workspace(); workspace.toolsVisible = visible; this.updateWorkspace(workspace);
  }

  private openTool(kind: ToolKind, createNew: boolean = false): void {
    if (kind !== 'terminal') this.dismissKeyboard();
    else ChatTextSelection.dismiss();
    if (this.task() && isGlobalTask(this.task())) { this.setToolsVisible(true); return; }
    if (!this.task() || (kind === 'terminal' && createNew && this.host().removed)) return;
    const workspace = this.workspace();
    if (kind === 'terminal' && !createNew) this.updateWorkspace(activateTool(workspace, TERMINAL_GROUP_ID));
    else {
      const existing = workspace.tabs.find((tab: ToolSession) => tab.kind === kind);
      if (existing && !createNew) this.selectTool(existing.id);
      else this.updateWorkspace(addTool(workspace, kind));
    }
    this.setToolsVisible(true);
    if (kind === 'terminal') { this.connectActiveTerminal(); this.requestTerminalFocus(); }
  }

  private connectActiveTerminal(): void {
    if (this.host().removed) return;
    const workspace = this.workspace();
    const terminal = workspace.tabs.find((tab: ToolSession) => tab.id === workspace.activeTabId && tab.kind === 'terminal');
    if (terminal && SshRuntime.manager().state(terminal.id).phase === 'idle')
      SshRuntime.manager().connect(terminal.id, this.host(), workspace.directory);
  }

  private requestTerminalFocus(): void {
    const terminal = activeWorkspaceTool(this.workspace());
    if (terminal?.kind !== 'terminal' || this.host().removed) { this.terminalFocusTarget = ''; return; }
    this.terminalFocusTarget = terminal.id; this.terminalFocusRequest++;
  }

  private selectTool(id: string): void {
    const next = activateTool(this.workspace(), id);
    if (activeWorkspaceTool(next)?.kind !== 'terminal') this.dismissKeyboard();
    else ChatTextSelection.dismiss();
    this.updateWorkspace(next);
    if (activeWorkspaceTool(next)?.kind === 'terminal') this.requestTerminalFocus();
  }

  private closeTool(id: string): void {
    const workspace = this.workspaces.find((item: ProjectWorkspace) => item.tabs.some((tab: ToolSession) => tab.id === id));
    if (!workspace) return;
    this.dismissKeyboard(); SshRuntime.manager().close(id); TerminalViewStateStore.remove(id);
    this.updateWorkspace(removeTool(workspace, id));
  }

  private openTaskSurfaceRequest(): void {
    if (!this.ready || !this.workbenchForeground || !this.taskSurfaceOpenTaskId) return;
    const id = this.taskSurfaceOpenTaskId;
    AppStorage.setOrCreate('taskSurfaceOpenTaskId', '');
    const task = this.tasks.find((item: TaskSession) => item.id === id && !item.archived);
    if (!task || (!isGlobalTask(task) && !this.projects.some((project: ProjectProfile) => project.id === task.projectId))) {
      this.toast('该任务已归档或移除'); return;
    }
    this.selectTask(task, '', true);
  }

  private openPluginTask(target: string, sessionId: string): void {
    const task = this.tasks.find((item: TaskSession): boolean => item.id === sessionId && (isGlobalTask(item) || item.hostId === target));
    if (!task || task.archived) { this.toast('该会话未保存在此设备，或已归档，请在原设备查看'); return; }
    this.selectTask(task, '', true);
  }

  private openTaskSurfaceList(): void {
    if (!this.ready || !this.workbenchForeground || !this.taskSurfaceOpenList) return;
    const list = this.taskSurfaceOpenList; AppStorage.setOrCreate('taskSurfaceOpenList', '');
    if (list !== 'pinned' && list !== 'recent') return;
    this.navigateSafely(() => {
      this.settingsPages = []; this.archivesOpen = false; this.projectPageOpen = false;
      this.newTaskPageOpen = false; this.managedKind = ''; this.railHidden = false;
      if (list === 'pinned') this.pinnedCollapsed = false; else this.recentCollapsed = false;
      this.navigationRevealId = list === 'pinned' ? 'pinned-sessions' : 'recent-sessions';
      this.dismissKeyboard(); this.dismissOverlays(); this.ensureProjectNavigation(); this.saveSoon();
    });
  }

  private openTaskSurfaceEditor(): void {
    if (!this.ready || !this.workbenchForeground || !this.taskSurfaceOpenEditorId) return;
    const id = this.taskSurfaceOpenEditorId;
    AppStorage.setOrCreate('taskSurfaceOpenEditorId', '');
    if (!TaskSurfaceRuntime.cards().some(card => card.formId === id)) { this.toast('此卡片已移除'); return; }
    this.navigateSafely(() => {
      AppStorage.setOrCreate('taskSurfaceEditingFormId', id);
      this.openSettingsPage('task-status');
    });
  }

  private selectTask(task: TaskSession, shortcut: ProjectSessionShortcut = '', fromTaskSurface: boolean = false): void {
    this.navigateSafely(() => {
      const current = this.tasks.find((item: TaskSession) => item.id === task.id);
      if (!current || current.archived || (!isGlobalTask(current) &&
        !this.projects.some((project: ProjectProfile) => project.id === current.projectId))) return;
      this.selectedTaskId = current.id; this.ensureTaskWorkspace(); this.rememberRecentTask(current);
      if (shortcut === 'recent' && !this.recentCollapsed) this.navigationRevealId = 'recent-task-' + current.id;
      else if (shortcut === 'pinned' && current.pinned && !this.pinnedCollapsed) this.navigationRevealId = 'pinned-task-' + current.id;
      else this.revealProject(current.projectId, current.id);
      this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
      if (fromTaskSurface) { this.settingsPages = []; this.archivesOpen = false; }
      this.dismissOverlays(); this.toolsOpen = isGlobalTask(current) ? this.localFilesOpen : this.workspace().toolsVisible !== false; this.saveSoon();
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
    return this.workbenchForeground && this.workspaceVisible() && this.chatVisible() && !this.agentNeedsInteraction() &&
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

  private openHost(host?: HostProfile): void {
    this.dismissKeyboard(); this.hostEditor.open(host); this.refreshCredentials(); this.openSettingsPage('host');
  }

  private openConnectionPage(): void {
    try { this.startDirectConnection(this.hostEditor.profile(), false); this.hostEditor.error = ''; this.dismissKeyboard(); }
    catch (error) { this.hostEditor.error = (error as Error).message; }
  }

  private closeConnectionPage(): void {
    const phase = SshRuntime.manager().state(this.connectionSessionId).phase;
    if (!this.connectionCloseConfirm && !['idle', 'closed', 'error', 'removed'].includes(phase)) {
      this.connectionCloseConfirm = true; return;
    }
    this.dismissKeyboard(); SshRuntime.manager().close(this.connectionSessionId); TerminalViewStateStore.remove(this.connectionSessionId);
    this.connectionSessionId = ''; this.connectionOpen = false; this.connectionReady = false; this.connectionCloseConfirm = false;
    this.connectionOriginSetup = false;
  }

  private saveHost(): void {
    let host: HostProfile;
    try { host = this.hostEditor.profile(); } catch (error) { this.hostEditor.error = (error as Error).message; return; }
    const previous = this.hosts.find((item: HostProfile) => item.id === host.id);
    if (previous && RemoteWorkspaceRuntime.hostKey(previous) !== RemoteWorkspaceRuntime.hostKey(host) && RemoteWorkspaceRuntime.hasFileEdits(host.id)) {
      this.hostEditor.error = '此机器仍有未保存文件或保存操作，请先回到文件编辑页保存或放弃'; return;
    }
    if (previous && (previous.hostname !== host.hostname || previous.port !== host.port || previous.username !== host.username)) {
      this.tasks.filter((task: TaskSession) => task.hostId === host.id).forEach((task: TaskSession) => AgentRuntime.manager().disconnect(task.id));
      this.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId === host.id).forEach((workspace: ProjectWorkspace) => {
        workspace.tabs.forEach((tab: ToolSession) => { if (tab.kind === 'terminal') SshRuntime.manager().disconnect(tab.id); });
      });
    }
    if (previous && RemoteWorkspaceRuntime.hostKey(previous) !== RemoteWorkspaceRuntime.hostKey(host)) RemoteWorkspaceRuntime.detachHost(host.id);
    this.hosts = this.hostEditor.id ? this.hosts.map((item: HostProfile) => item.id === host.id ? host : item) :
      this.hosts.concat([host]);
    this.dismissKeyboard();
    this.newHostId = host.id; this.hostEditor.baseline = this.hostEditor.signature(); this.popSettingsPage(); this.persist();
    SshRuntime.manager().savedHostUpdated(host); AgentRuntime.manager().savedHostUpdated(host);
    if (this.selectedTaskId && this.task()?.hostId === host.id) this.onSelectedTaskChanged();
    this.toast('连接配置已保存，可在项目终端中连接');
  }

  private requestHostRemoval(): void {
    this.dismissKeyboard(); this.hostEditor.error = ''; this.hostEditor.deleteConfirm = true; this.settingsScrollRequest += 1;
  }

  private hostRemovalDescription(): string {
    const impact = hostRemovalImpact(this.snapshot(), this.hostEditor.id);
    return '将删除此 SSH 连接，以及关联的 ' + impact.taskCount + ' 个本机会话（含归档）、草稿、缓存和终端标签，清理 ' +
      impact.locationCount + ' 个项目绑定。' +
      (impact.projectNames.length > 0 ? '\n涉及项目：' + impact.projectNames.join('、') : '');
  }

  private async removeHostFromPhone(hostId: string): Promise<void> {
    if (!this.store) throw new Error('本机存储尚未就绪');
    if (RemoteWorkspaceRuntime.hasFileEdits(hostId))
      throw new Error('此机器仍有未保存文件或保存操作，请先回到文件编辑页保存或放弃');
    const before = this.snapshot();
    const next = removeSavedHost(before, hostId);
    if (next === before) return;
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    try {
      // Persist the complete replacement before closing terminals or updating the UI.
      await this.store.commit(before, next);
    } catch (_) {
      throw new Error('删除未完成，连接和本机记录仍保留。请检查存储空间后重试。');
    }
    RemoteWorkspaceRuntime.detachHost(hostId);
    let cleanupError = false;
    try { await WorkbenchHistory.releaseRemovedHost(before, this.store.snapshot(), hostId, (fileId: string) => this.attachmentFiles().remove(fileId)); }
    catch (_) { cleanupError = true; }
    this.syncApplicationState(this.store.snapshot()); this.ensureTaskWorkspace();
    if (this.newHostId === hostId) this.newHostId = '';
    if (!this.tasks.some((task: TaskSession) => task.id === this.previousRealTaskId)) this.previousRealTaskId = '';
    this.projectDraft = this.projects.find((project: ProjectProfile) => project.id === this.projectDraft.id) ?? newProject('新项目');
    this.toast(cleanupError ? '连接及本机记录已删除，部分附件缓存清理失败' : '连接及关联本机记录已删除，远程内容保留');
  }

  private async deleteSavedHost(): Promise<void> {
    if (!this.hostEditor.deleteConfirm || this.hostEditor.deleteBusy || !this.store) return;
    this.hostEditor.deleteBusy = true; this.hostEditor.error = '';
    try { await this.removeHostFromPhone(this.hostEditor.id); }
    catch (error) { this.hostEditor.deleteBusy = false; this.hostEditor.error = (error as Error).message; return; }
    this.hostEditor.deleteBusy = false; this.hostEditor.deleteConfirm = false; this.hostEditor.id = '';
    this.hostEditor.baseline = this.hostEditor.signature(); this.popSettingsPage();
  }

  private sessionLocation(project: ProjectProfile): ProjectLocation | undefined {
    if (project.locations.length !== 1) return undefined;
    const location = activeProjectLocations(project)[0];
    return location && this.configuredHosts().some((host: HostProfile) => host.id === location.hostId) ? location : undefined;
  }
  private sessionProjects(): ProjectProfile[] { return this.projects.filter((project: ProjectProfile) => this.sessionLocation(project) !== undefined); }
  private openGlobalTask(): void {
    this.navigateSafely(() => {
      const task = reusableGlobalDraft(this.tasks, this.selectedTaskId) ?? newGlobalTask();
      if (!this.tasks.some((item: TaskSession) => item.id === task.id)) this.tasks = [task].concat(this.tasks);
      this.toolsOpen = false; this.wideToolsMaximized = false; this.selectedTaskId = task.id;
      this.newTaskPageOpen = false; this.projectPageOpen = false; this.managedKind = '';
      this.dismissKeyboard(); this.dismissOverlays(); this.persist();
    });
  }
  private conversationAccounts(): AgentAccountInfo[] {
    return isGlobalTask(this.task()) ? this.agentAccounts.filter((account: AgentAccountInfo) => supportsLocalProvider(account.provider)) : this.agentAccounts;
  }
  private openNewConversation(): void {
    const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
    if (current?.projectId) this.openNewTask(current.projectId);
    else this.openGlobalTask();
  }
  private canChooseSessionContext(): boolean {
    const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
    return current !== undefined && !current.archived && isTaskDraft(current) && !current.forkDraft && !this.agentView.busy &&
      !this.forkBusy && !this.attachmentBusy && !this.attachmentPicking && !this.contextSwitchHostId;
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
  private contextWorkspace(taskId: string): RemoteWorkspaceHandle {
    const task = this.tasks.find((item: TaskSession) => item.id === taskId);
    const host = this.configuredHosts().find((item: HostProfile) => item.id === task?.hostId);
    if (!task || !host || task.id !== this.selectedTaskId || isGlobalTask(task)) throw new Error('会话环境已变化，请重新打开分支菜单');
    const handle = RemoteWorkspaceRuntime.open(this.getUIContext().getHostContext() as common.UIAbilityContext,
      host, workspaceKey(host.id, task.directory), task.directory);
    if (handle.connection.state.phase !== 'ready' && (!this.agentView.connected || !host.credentialId || handle.connection.state.requiresInteraction))
      throw new Error('请先连接当前机器，再读取分支');
    return handle;
  }
  private loadContextBranches(taskId: string): Promise<GitBranchChoices> { return this.contextWorkspace(taskId).controller.branches(); }
  private async switchContextBranch(taskId: string, ref: string, currentRef: string, head: string): Promise<void> {
    if (taskId !== this.selectedTaskId || !this.canChooseSessionContext()) throw new Error('当前会话暂时不能切换分支');
    const task = this.task();
    // A project may be a subdirectory or an alias of another session's checkout.
    if (this.tasks.some((item: TaskSession) => item.hostId === task.hostId &&
      (item.status === 'running' || AgentRuntime.manager().view(item.id).busy)))
      throw new Error('此机器有会话正在执行，请结束后再切换分支');
    const handle = this.contextWorkspace(taskId);
    this.contextSwitchHostId = task.hostId;
    try { await handle.controller.switchBranch(ref, currentRef, head); }
    finally { this.contextSwitchHostId = ''; }
  }
  private openNewTask(projectId: string = ''): void {
    this.navigateSafely(() => {
      const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
      const contextualId = projectId || current?.projectId || '';
      if (contextualId) { this.createTask(contextualId); return; }
      const projects = this.sessionProjects();
      if (projects.length === 0) { this.openProject(undefined, true); return; }
      if (projects.length === 1) { this.createTask(projects[0].id); return; }
      this.projectPageOpen = false; this.managedKind = ''; this.newTaskPageOpen = true; this.dismissKeyboard();
    });
  }
  private createTask(projectId: string): void {
    const project = this.projects.find((item: ProjectProfile) => item.id === projectId);
    const location = project ? this.sessionLocation(project) : undefined;
    const host = this.configuredHosts().find((item: HostProfile) => item.id === location?.hostId);
    if (!project || !location || !host) { this.toast('项目连接不可用，请检查该项目的 SSH 连接'); return; }
    const task = reusableProjectDraft(this.tasks, project, location, this.selectedTaskId) ??
      newProjectTask(project, location, host, '新会话');
    if (!this.tasks.some((item: TaskSession) => item.id === task.id)) this.tasks = [task].concat(this.tasks);
    this.selectedTaskId = task.id;
    this.revealProject(project.id, task.id);
    if (!this.workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(host.id, location.directory)))
      this.workspaces = this.workspaces.concat([newWorkspace(host.id, location.directory)]);
    this.dismissKeyboard(); this.newTaskPageOpen = false; this.projectPageOpen = false; this.managedKind = '';
    this.dismissOverlays(); this.wideToolsMaximized = false;
    this.toolsOpen = this.workspace().toolsVisible !== false;
    if (workbenchPaneMode(this.contentWidth(), this.toolsOpen, false) !== 'split') this.setToolsVisible(false);
    this.persist();
  }

  private applyState(next: PersistedWorkbench): void {
    const selectionChanged = this.selectedTaskId !== next.selectedTaskId;
    this.hosts = next.hosts; this.projects = next.projects; this.tasks = next.tasks; this.workspaces = next.workspaces;
    this.setProjectNavigation(cleanProjectNavigation(next.projectNavigation ?? this.navigationSnapshot(), this.hosts, this.projects));
    if (selectionChanged) {
      const task = next.tasks.find((item: TaskSession) => item.id === next.selectedTaskId);
      if (task) this.revealProject(task.projectId, task.id);
    }
    this.selectedTaskId = next.selectedTaskId; this.setupPending = next.setupDraft !== undefined; this.setupDraft = next.setupDraft ?? emptySetup();
    if (this.ensureTaskWorkspace()) this.saveSoon();
    this.toolsOpen = this.selectedTaskId ? (isGlobalTask(this.task()) ? this.localFilesOpen : this.workspace().toolsVisible !== false) : false;
  }

  private managedBaselineName: string = '';

  private openManagement(kind: string, id: string): void {
    this.navigateSafely(() => {
      this.managementReturnToProjects = true;
      this.managedKind = kind; this.managedId = id;
      this.managedName = kind === 'project' ? this.projects.find((item: ProjectProfile) => item.id === id)?.name ?? '' :
        this.tasks.find((item: TaskSession) => item.id === id)?.title ?? '';
      this.managedBaselineName = this.managedName;
      this.managementError = ''; this.historyDeleteConfirm = false;
      this.projectPageOpen = false; this.newTaskPageOpen = false; this.dismissOverlays(); this.ensureProjectNavigation();
    });
  }

  private finishManagement(): void {
    this.managedKind = ''; this.historyDeleteConfirm = false;
    if (this.managementReturnToProjects) {
      this.managementReturnToProjects = false;
      this.ensureProjectNavigation();
    }
  }

  private closeManagement(): void { this.navigateSafely(() => this.finishManagement()); }
  private managedTask(): TaskSession | undefined { return this.tasks.find((task: TaskSession) => task.id === this.managedId); }
  private managedProject(): ProjectProfile | undefined { return this.projects.find((project: ProjectProfile) => project.id === this.managedId); }
  private managedDirectory(): string {
    return this.managedKind === 'project' ? this.managedProject()?.locations[0]?.directory ?? '' : this.managedTask()?.directory ?? '';
  }
  private managedHostLabel(): string {
    if (this.managedKind !== 'project' && isGlobalTask(this.managedTask())) return '全局会话 · 手机执行';
    const hostId = this.managedKind === 'project' ? this.managedProject()?.locations[0]?.hostId : this.managedTask()?.hostId;
    const host = this.hosts.find((item: HostProfile) => item.id === hostId);
    return host ? host.name + (host.removed ? ' · 已移除' : '') : (this.managedKind === 'project' ? '未配置连接' : '连接不可用');
  }
  private insertManagedDirectory(): void {
    this.navigateSafely(() => {
      const task = this.managedTask(); if (!task) return;
      const next = copyTaskSession(task); const separator = next.draft.length > 0 && !next.draft.endsWith(' ') ? ' ' : '';
      next.draft += separator + next.directory + ' '; this.updateTask(next);
      this.selectedTaskId = task.id; this.revealProject(task.projectId, task.id); this.managementReturnToProjects = false; this.finishManagement(); this.returnToChat();
    });
  }

  private managedArchived(): boolean {
    if (this.managedKind === 'project') return false;
    return this.tasks.find((item: TaskSession) => item.id === this.managedId)?.archived === true;
  }
  private managedArchiveTargets(archived: boolean): TaskSession[] {
    return this.managedKind === 'project' ? projectArchiveTargets(this.snapshot(), this.managedId, archived) :
      this.tasks.filter((task: TaskSession) => task.id === this.managedId && (archived ? !task.archived : task.archived === true));
  }
  private managedLocalOnly(): boolean {
    const hostId = this.managedKind === 'project' ? this.managedProject()?.locations[0]?.hostId : this.managedTask()?.hostId;
    return !isGlobalTask(this.managedTask()) && !this.hosts.some((host: HostProfile) => host.id === hostId && !host.removed);
  }
  private managedLastRecords(): boolean {
    const projectId = this.managedKind === 'project' ? this.managedId : this.managedTask()?.projectId;
    const ids = this.managedArchiveTargets(false).map((task: TaskSession) => task.id);
    return !!projectId && ids.length > 0 && !this.tasks.some((task: TaskSession) => task.projectId === projectId && !ids.includes(task.id));
  }

  private async regenerateSessionTitle(): Promise<void> {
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
        await WorkbenchHistory.deleteSessions(this.store, this.managedArchiveTargets(false).map((task: TaskSession) => task.id),
          (fileId: string) => this.attachmentFiles().remove(fileId));
      } else if (action === 'archive' || action === 'restore') {
        const archived = this.managedKind === 'project' ? action === 'archive' : !this.managedArchived();
        await ApplicationRuntime.service().archiveSessions(this.managedArchiveTargets(archived).filter((task: TaskSession) => archived || !task.deletion).map((task: TaskSession) => task.id), archived);
      } else await WorkbenchHistory.edit(this.store, this.snapshot(), { kind: this.managedKind === 'project' ? 'project' : 'task',
        id: this.managedId, action, name: this.managedName, baselineName: this.managedBaselineName });
      this.applyState(this.store.snapshot()); this.finishManagement(); this.toast(action === 'delete' ? '所选归档会话已删除' : action === 'save' ? '已保存' : '会话列表已更新');
    } catch (error) { this.managementError = (error as Error).message || '保存失败，请重试'; }
    this.managementBusy = false;
  }

  @Builder
  private iconButton(name: string, label: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name }) }
      .width(44).height(44).padding(0).borderRadius(6)
      .backgroundColor(Color.Transparent).accessibilityText(label).onClick(action)
  }

  @Builder
  private workbench() {
    Column() {
      if (!isGlobalTask(this.task()) && this.host().removed && !this.toolFullscreen()) {
        Row({ space: 8 }) {
          Text('连接已移除 · 历史保留').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: '新建项目', icon: 'plus', color: $r('app.color.text_primary'), textSize: 12 })
          }.accessibilityText('在其他机器上新建项目').height(44).fontSize(12).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_primary')).onClick(() => this.openProject(undefined, true))
        }.width('100%').padding({ left: 12, right: 8 })
      }
      Row() {
        Column() {
          ConversationPane({ history: this.agentView.snapshot?.history,
            onHistory: (taskId: string, direction: 'before' | 'after' | 'latest' | 'around', entryId?: string) => isGlobalTask(this.tasks.find((task: TaskSession) => task.id === taskId)) ?
              LocalAgentRuntime.manager().loadHistory(taskId, direction, entryId) : AgentRuntime.manager().loadHistory(taskId, direction, entryId),
            onNavigation: (taskId: string) => isGlobalTask(this.tasks.find((task: TaskSession) => task.id === taskId)) ?
              LocalAgentRuntime.manager().readNavigation(taskId) : AgentRuntime.manager().readNavigation(taskId),
            onReadDetail: (taskId: string, ref: string, field: string, offset: number) => isGlobalTask(this.tasks.find((task: TaskSession) => task.id === taskId)) ?
              LocalAgentRuntime.manager().readDetail(taskId, ref, field, offset) : AgentRuntime.manager().readDetail(taskId, ref, field, offset),
            agentStatus: this.agentView.status, agentError: this.agentView.connectionError ?? '',
            feedbackConnectionId: this.connectionFeedbackId(), feedbackSendingId: this.feedbackSendingId, feedbackSentIds: this.feedbackSentIds,
            onFeedback: (target: FeedbackTarget) => { this.reportAgentError(target); },
            agentConnected: this.agentView.connected, agentBusy: this.agentView.busy || this.forkBusy,
            capabilities: this.agentView.capabilities, queue: this.agentView.queue, usage: this.agentView.usage, activity: this.agentView.activity,
            onEnqueue: (mode: 'steer' | 'followUp') => { this.enqueueAgent(mode); },
            onCancelQueued: (requestId: string) => { this.cancelQueuedAgent(requestId); },
            onCancelFork: () => this.cancelForkPreview(),
            interrupted: this.agentView.snapshot?.status === 'failed' || this.agentView.snapshot?.status === 'interrupted',
            onEdit: (messageId: string) => { this.forkAgent(messageId, true); }, onContinue: () => { this.continueAgent(); }, onRetry: () => { this.retryLastMessage(); },
            onCompact: () => { this.compactAgent(); }, onFork: (messageId: string) => { this.forkAgent(messageId); },
            accounts: this.conversationAccounts(), selectedAccountId: this.agentView.accountId, selectedModelId: this.agentView.modelId, selectedThinkingLevel: this.agentView.thinkingLevel,
            executionHistory: this.agentView.tools, viewportWidth: this.viewportWidth, viewportHeight: this.viewportHeight,
            paneVisible: this.conversationVisible(),
            onReplySeen: (taskId: string, replyId: string) => this.acknowledgeReply(taskId, replyId),
            onConnectAgent: () => this.connectAgent(), onAccounts: () => this.openAgentAccounts(),
            onSelectModel: (id: string, modelId: string, thinkingLevel?: string) => this.selectAgentModel(id, modelId, thinkingLevel), onStop: () => { this.stopAgent(); },
            task: this.task(), host: isGlobalTask(this.task()) ? undefined : this.host(),
            canChooseContext: this.canChooseSessionContext(), contextChanging: !!this.contextSwitchHostId && this.task().hostId === this.contextSwitchHostId,
            contextHosts: this.configuredHosts(), contextProjects: this.sessionProjects(),
            onContextProject: (taskId: string, projectId: string) => this.chooseSessionProject(taskId, projectId),
            onContextGlobal: (taskId: string) => this.chooseGlobalContext(taskId),
            onContextNewProject: (taskId: string, hostId: string) => this.createContextProject(taskId, hostId),
            onContextNewHost: () => this.addConnectionFromWorkspace(),
            onContextBranches: (taskId: string) => this.loadContextBranches(taskId),
            onContextBranch: (taskId: string, ref: string, currentRef: string, head: string) => this.switchContextBranch(taskId, ref, currentRef, head),
            projectsVisible: this.pinnedProjectsVisible() || this.taskDrawerVisible(), toolsVisible: this.toolsOpen,
            toolKind: isGlobalTask(this.task()) ? 'tree' : activeWorkspaceTool(this.workspace())?.kind ?? 'terminal',
            onToggleTools: () => this.toggleWorkspace(),
            onDraft: (value: string, taskId: string) => this.setDraft(value, taskId), onSend: () => this.send(),
            onOpenTool: (kind: ToolKind) => this.openTool(kind),
            attachmentsBusy: this.attachmentBusy || this.attachmentPicking,
            onAddAttachments: () => this.addAttachments(), onAddImages: () => this.addAttachments(true),
            onResources: () => this.loadResources(), onRestoreQueuedImages: (entry: AgentQueuedMessage) => this.restoreQueuedImages(entry),
            onRemoveAttachment: (id: string) => this.removeAttachment(id),
            onRetryAttachment: (id: string) => this.retryAttachment(id),
            voiceInput: this.voiceInput,
            onVoice: () => this.startVoice(), onVoiceFinish: () => { this.voiceController?.finish(); },
            onVoiceCancel: () => this.voiceController?.cancel(this.voiceInput.busy) }).layoutWeight(1).width('100%')
            .visibility(this.agentNeedsInteraction() ? Visibility.None : Visibility.Visible)
            .bindSheet(this.attachmentAuthOpen, this.attachmentAuthentication, { height: SheetSize.LARGE,
              onDisappear: () => { if (this.attachmentState.requiresInteraction) this.cancelAttachmentUploads(); } })
          if (this.agentNeedsInteraction()) this.agentAuthentication()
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
            if (isGlobalTask(this.task())) LocalWorkspacePane({ fullscreen: this.toolFullscreen(),
              onReturnChat: () => this.returnToChat(), onMaximize: () => this.toggleToolFullscreen() })
              .width(this.toolContentWidth()).height('100%')
            else ToolWorkspacePane({ workspace: this.workspace(), task: this.task(), host: this.host(),
              credentials: this.credentials, portForwardDrafts: this.portForwardDrafts,
              paneVisible: this.toolsOpen && this.workspaceVisible(),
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
            .visibility(this.toolsOpen ? Visibility.Visible : Visibility.None)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private emptyWorkspace() {
    Column({ space: 8 }) {
      AppBrand({ iconSize: 48, textSize: 21, subtitle: '全局助手与项目 Agent' })
        .id('empty-workspace-brand').padding({ bottom: 12 })
      Text(this.configuredHosts().length === 0 ? '直接开始全局会话，或连接机器处理项目。' : '开始全局会话，或打开项目继续工作。')
        .fontSize(13).fontColor($r('app.color.text_secondary'))
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: '新会话', icon: 'compose', color: $r('app.color.text_primary'), textSize: 13 })
      }.accessibilityText('新会话')
        .id('empty-workspace-action').height(44).fontSize(13).padding({ left: 14, right: 14 }).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .onClick(() => this.openNewConversation())
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: this.configuredHosts().length === 0 ? '添加 SSH 连接' : '添加项目', icon: 'folder-plus', textSize: 13 })
      }.id('empty-workspace-project').height(44).padding({ left: 14, right: 14 }).borderRadius(8)
        .backgroundColor(Color.Transparent)
        .onClick(() => { if (this.configuredHosts().length === 0) this.addConnectionFromWorkspace(); else this.openProject(); })
      if (this.setupPending) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '继续配置', icon: 'edit', color: $r('app.color.text_secondary'), textSize: 12 })
        }.accessibilityText('继续未完成的连接配置').id('empty-workspace-resume').height(44).fontSize(12)
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).onClick(() => this.beginSetup())
      }
    }.id('empty-workspace').width('100%').height('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private projectList() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.sidebar_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.None)
      Column() {
        Row() {
          AppBrand({ iconSize: 26, textSize: 16 })
            .id('project-list-title').layoutWeight(1)
        }.width('100%').height(48).padding({ left: 18, right: 8 })
        Button({ type: ButtonType.Normal, stateEffect: false }) {
          Row({ space: 8 }) {
            WorkbenchIcon({ name: 'compose', iconSize: 14, strokeWidth: 1.4 })
            Text('新会话').fontSize(13).fontColor($r('app.color.text_secondary'))
          }.width('100%')
        }.id('sidebar-primary-action').height(44).width('100%').padding({ left: 18, right: 18 })
          .backgroundColor(Color.Transparent).accessibilityText('新会话，沿用当前环境').onClick(() => this.openNewConversation())
        ProjectNavigation({ rows: this.navigationRows(), navigation: this.navigationSnapshot(), selectedTaskId: this.selectedTaskId,
          actionBusy: this.sessionActionBusy, scroller: this.projectNavigationScroller, activities: this.sessionActivities,
          revealId: this.navigationRevealId, onRevealHandled: (id: string) => { if (this.navigationRevealId === id) this.navigationRevealId = ''; },
          onTogglePinned: () => this.togglePinnedSessions(),
          onToggleSection: (section: 'remote' | 'global' | 'recent') => this.toggleSidebarSection(section),
          onToggleHost: (id: string) => this.toggleMachine(id), onManageHost: (host: HostProfile) => this.manageMachine(host),
          onToggleProject: (id: string) => this.toggleProject(id),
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
          else if (this.managedKind) this.historyPage()
          else this.projectList()
        }.width('100%').layoutWeight(1)
      }.width('100%').height('100%')
    }.id('task-drawer').width(this.projectDrawerWidth()).height('100%')
      .border({ width: { right: 0.5 }, color: $r('app.color.subtle_border') })
  }

  @Builder
  private projectPage() {
    Column() {
      Row() {
        this.iconButton('chevron-left', '返回项目管理', () => this.closeProjectPage())
        Text('项目设置').fontSize(16).fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%').height(44)
      if (this.projectError) Text(this.projectError).fontSize(13).fontColor($r('app.color.error_color')).padding(12)
      if (this.configuredHosts().length === 0) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '添加连接', icon: 'plus', color: this.appAccentContent, textSize: 13 })
        }.accessibilityText('先添加 SSH 连接').height(44).onClick(() => this.openSettings())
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
          if (this.projectError && !this.projectDirectoryOpen) Text(this.projectError).fontSize(13).fontColor($r('app.color.error_color')).padding(16)
          if (this.configuredHosts().length === 0) {
            Button('添加 SSH 连接', { type: ButtonType.Normal }).id('creation-add-connection').height(44)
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
      Button(this.projectDirectoryOpen || this.projectPageOpen && this.projectReturnSession ? '返回' : '取消', { type: ButtonType.Normal })
        .id('creation-dialog-cancel').height(44).width(88).borderRadius(8).fontSize(14)
        .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
        .enabled(!this.projectSaving && !this.projectExitPending).onClick(() => this.closeCreationDialog())
      if (this.projectDirectoryOpen) {
        Button('使用此目录', { type: ButtonType.Normal }).id('creation-directory-use').height(44).layoutWeight(1).borderRadius(8).fontSize(14)
          .backgroundColor(this.appAccent).fontColor(this.appAccentContent).enabled(this.projectDirectoryReady)
          .onClick(() => { this.projectDirectoryUseRequest++; })
      } else if (this.projectPageOpen) {
        Button(this.projectSaving ? '正在保存…' : '保存项目', { type: ButtonType.Normal })
          .id('creation-project-save').height(44).layoutWeight(1).borderRadius(8).fontSize(14)
          .backgroundColor(this.appAccent).fontColor(this.appAccentContent)
          .enabled(!this.projectSaving && !this.projectExitPending).onClick(() => { this.projectSaveRequest += 1; })
      }
    }.width('100%').padding(12).border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private creationModal() {
    CreationDialog({ title: this.projectDirectoryOpen ? '选择工作目录' : this.projectPageOpen ? (this.projects.some((project: ProjectProfile) => project.id === this.projectDraft.id) ? '项目设置' : '新建项目') : '选择会话环境',
      dialogWidth: creationDialogSize(this.viewportWidth, this.viewportHeight, this.projectPageOpen, this.projectDirectoryOpen).width,
      dialogHeight: creationDialogSize(this.viewportWidth, this.viewportHeight, this.projectPageOpen, this.projectDirectoryOpen).height,
      back: this.projectDirectoryOpen || this.projectPageOpen && this.projectReturnSession, busy: this.projectSaving || this.projectExitPending,
      body: (): void => { this.creationBody(); }, footer: (): void => { this.creationFooter(); },
      onDismiss: () => this.closeCreationDialog() })
  }

  @Builder
  private historyPage() {
    SessionManagementPage({ globalSession: isGlobalTask(this.managedTask()), kind: this.managedKind, name: this.managedName, archived: this.managedArchived(),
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
      onDelete: () => this.navigateSafely(() => { this.manageHistory('delete'); }), onBack: () => this.closeManagement() })
  }

  @Builder
  private directConnectionPage() {
    Column() {
      Row() {
        this.iconButton('chevron-left', '断开并返回', () => this.closeConnectionPage())
        Text((this.connectionOriginSetup ? '临时终端 · ' : '连接测试 · ') + this.connectionHost.name)
          .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1).maxLines(1)
        if (this.connectionOriginSetup && this.connectionReady) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: '绑定项目', icon: 'link', color: $r('app.color.text_primary'), textSize: 13 })
          }.accessibilityText('绑定项目').height(44).fontSize(13).backgroundColor(Color.Transparent)
            .fontColor($r('app.color.text_primary')).onClick(() => {
              this.connectionOpen = false; this.setupOpen = true; this.setupError = '';
            })
        }
      }.width('100%').height(44)
      if (this.connectionCloseConfirm) {
        Column({ space: 4 }) {
          Text('离开将断开此临时终端。远程程序是否继续运行取决于程序本身。').fontSize(13).fontColor($r('app.color.text_secondary'))
          Row({ space: 8 }) {
            Button('留在终端', { type: ButtonType.Normal }).height(44).onClick(() => { this.connectionCloseConfirm = false; })
            Button('断开并返回', { type: ButtonType.Normal }).height(44).onClick(() => this.closeConnectionPage())
          }
        }.width('100%').padding(12)
      }
      TerminalPane({ host: this.connectionHost, sessionId: this.connectionSessionId, directory: '~/',
        onStateChanged: (id: string, state: SshConnectionState) => { if (id === this.connectionSessionId) this.connectionReady = state.phase === 'ready'; },
        onManageCredentials: (id: string, generation: number) => this.openCredentialsForTerminal(id, generation) })
        .width('100%').layoutWeight(1)
    }.id('connection-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  @Builder
  private settingsPage() {
    SettingsPage({ settingsPages: this.settingsPages, viewportWidth: this.viewportWidth,
      verificationHost: !isGlobalTask(this.task()) && this.agentView.connected ? (this.host()?.name ?? '') : '',
      hosts: this.configuredHosts(), projects: this.projects, tasks: this.tasks, credentials: this.credentials, agentAccounts: this.agentAccounts,
      terminalPreferences: this.terminalPreferences, hostEditor: this.hostEditor, editors: this.settingsEditors,
      scrollRequest: this.settingsScrollRequest, backLabel: this.settingsBackLabel(),
      removalDescription: this.hostEditor.deleteConfirm ? this.hostRemovalDescription() : '',
      onOpenPage: (page: SettingsPageRoute) => this.openSettingsPage(page),
      onOpenTask: (target: string, sessionId: string): void => this.openPluginTask(target, sessionId),
      onSelectCategory: (category: SettingsCategory) => this.selectSettingsCategory(category),
      onExit: () => this.exitSettings(), onBack: () => this.returnFromSettingsPage(),
      onOpenHost: (host?: HostProfile) => this.openHost(host), onRequestHostRemoval: () => this.requestHostRemoval(),
      onDeleteHost: () => this.deleteSavedHost(), onSaveHost: () => this.saveHost(), onTestHost: () => this.openConnectionPage(),
      onManageCredentials: (kind: string) => {
        this.clearCredentialReturn(); this.settingsEditors.credentialSelectionMode = true;
        this.settingsEditors.credentialSelectionKind = kind; this.openSettingsPage('credentials');
      },
      onSelectCredential: (credential: CredentialInfo) => this.selectCredentialFromManager(credential),
      onCredentialsChanged: () => this.refreshCredentials(), onCredentialDeleted: (id: string) => this.credentialDeleted(id),
      onAccountsChanged: () => this.refreshAgentAccounts(), onVerifyAccount: (account: AgentAccountInfo) => this.verifyAgentAccount(account),
      onTerminalPreview: (preferences: TerminalPreferences) => this.previewTerminalPreferences(preferences),
      onTerminalChange: (preferences: TerminalPreferences) => this.saveTerminalPreferences(preferences),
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
  }

  @Builder
  private mainSurface() {
    Stack({ alignContent: Alignment.Center }) {
      if (this.ready) LocalAgentHost()
      Column().width('100%').height('100%').backgroundColor($r('app.color.app_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).hitTestBehavior(HitTestMode.None)
      Row() {
        if (this.ready && this.pinnedProjectsVisible()) Column().width(this.projectNavWidth()).height('100%')
        Stack() {
          if (!this.ready) {
            Column({ space: 12 }) {
              if (this.loadError) {
                Text(this.loadError).fontSize(14).fontColor($r('app.color.text_secondary'))
                Button({ type: ButtonType.Normal }) {
                  ActionLabel({ label: '重新读取', icon: 'refresh', color: this.appAccentContent, textSize: 13 })
                }.accessibilityText('重试读取').height(44).onClick(() => this.restore())
              } else {
                LoadingProgress().width(32).height(32)
                Text('正在打开工作台').fontSize(13).fontColor($r('app.color.text_secondary'))
              }
            }.padding(24)
          } else if (this.selectedTaskId && this.tasks.length > 0) this.workbench()
          else this.emptyWorkspace()
        }.layoutWeight(1).height('100%')
      }.id('workbench-surface').width('100%').height(this.workbenchHeight()).position({ x: 0, y: 0 })
        .enabled(!this.creationDialogOpen()).accessibilityLevel(this.creationDialogOpen() ? 'no-hide-descendants' : 'auto')
        .visibility(this.archivesOpen || this.settingsPages.length > 0 || this.setupOpen || this.connectionOpen ? Visibility.Hidden : Visibility.Visible)
      if (this.taskDrawerVisible()) {
        Column().id('drawer-dismiss').width('100%').height('100%').backgroundColor('#66000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).onClick(() => this.closeProjectNavigation())
      }
      if (this.ready) {
        // One sidebar instance moves between docked and overlay placement, retaining form state on folding.
        Row() { this.taskDrawer() }.width(this.projectDrawerWidth()).height(this.workbenchHeight())
          .position({ x: 0, y: 0 }).alignItems(VerticalAlign.Top)
          .enabled(!this.creationDialogOpen()).accessibilityLevel(this.creationDialogOpen() ? 'no-hide-descendants' : 'auto')
          .visibility(this.pinnedProjectsVisible() || this.taskDrawerVisible() ? Visibility.Visible : Visibility.Hidden)
      }
      if (this.ready && !this.archivesOpen && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen &&
        !this.toolFullscreen() && !this.creationDialogOpen()) {
        ProjectSidebarHandle({ expanded: this.pinnedProjectsVisible() || this.taskDrawerVisible(),
          onToggle: () => this.changeLayout('projects') })
          .position({ x: this.pinnedProjectsVisible() || this.taskDrawerVisible() ? this.projectDrawerWidth() - 22 : 0,
            y: Math.max(0, (this.viewportHeight - 56) / 2) })
      }
      if (this.settingsPages.length > 0) {
        Column() { this.settingsPage() }.width('100%').height('100%')
          .visibility(this.connectionOpen ? Visibility.Hidden : Visibility.Visible)
          .enabled(!this.connectionOpen)
          .accessibilityLevel(this.connectionOpen ? 'no-hide-descendants' : 'auto')
      }
      if (this.archivesOpen) {
        ArchivedSessionsPage({tasks: this.tasks, projects: this.projects, hosts: this.hosts, availableWidth: this.viewportWidth,
          backRequest: this.archiveBackRequest, busy: this.sessionActionBusy, error: this.archiveError,
          onRestore: (id: string) => this.changeSessionOrganization(id, 'restore'),
          onRestoreMany: (ids: string[]) => this.restoreArchivedSessions(ids), onDeleteMany: (ids: string[]) => this.deleteArchivedSessions(ids),
          onDelete: (id: string) => this.deleteArchivedSession(id), onCleanRemovedHost: (id: string) => this.cleanRemovedHost(id),
          onClose: () => this.closeArchives()})
      }
      if (this.setupOpen) {
        SetupPane({ directoryBackRequest: this.setupDirectoryBackRequest, onDirectoryState: (open: boolean) => { this.setupDirectoryOpen = open; }, draft: this.setupDraft, hosts: this.configuredHosts(), viewportWidth: this.viewportWidth, error: this.setupError,
          credentials: this.credentials, selectedCredentialId: this.setupCredentialId, onCredential: (id: string) => { this.setupCredentialId = id; },
          onChange: (field: string, value: string) => this.updateSetup(field, value), onHost: (id: string) => this.selectSetupHost(id),
          onNext: () => this.nextSetup(), onBack: () => this.setupBack(), onLater: () => this.pauseSetup() }).enabled(!this.setupSaving)
      }
      if (this.connectionOpen) this.directConnectionPage()
      Column() { if (!this.sidebarFormOpen() && !this.creationDialogOpen()) NavigationGuardBar({ visible: this.leaveConfirm, onContinue: () => this.cancelPendingNavigation(), onDiscard: () => this.finishPendingNavigation() }) }.width('100%').height('100%').justifyContent(FlexAlign.Start)
        .hitTestBehavior(this.leaveConfirm && !this.sidebarFormOpen() && !this.creationDialogOpen() ? HitTestMode.Default : HitTestMode.None)
      if (this.creationDialogOpen()) {
        Column().id('creation-dialog-scrim').width('100%').height('100%').backgroundColor('#80000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .onClick(() => this.closeCreationDialog())
        this.creationModal()
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }
}
