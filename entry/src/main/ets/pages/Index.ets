import { TerminalPreferences, defaultTerminalPreferences, copyTerminalPreferences } from '../model/TerminalPreferences';
import { TerminalPreferencesStore } from '../service/TerminalPreferencesStore';
import { TerminalAppearancePage } from '../components/TerminalAppearancePage';
import { AgentRuntime, AgentView } from '../service/agent/AgentRuntime';
import { AgentAccountRuntime } from '../service/agent/AgentAccountRuntime';
import { AgentAccountInfo, AgentAccountValidation, validAgentProvider } from '../model/AgentAccount';
import { AgentMessage } from '../model/AgentProtocol';
import { AgentAccountsPage } from '../components/AgentAccountsPage';
import { SshConnectionPane } from '../components/SshConnectionPane';
import { ChatMessage } from '../model/WorkbenchModels';
import { SafeAreaPaint } from '../components/SafeAreaPaint';
import { common } from '@kit.AbilityKit';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import { KeyboardAvoidMode as PageKeyboardAvoidMode } from '@kit.ArkUI';
import { HostProfile, parseHostProfile } from '../model/HostProfile';
import { hostRemovalImpact, removeSavedHost } from '../model/HostRemoval';
import {
  TaskSession, ProjectNavigationState, ProjectWorkspace, ProjectProfile, ProjectLocation, ToolKind, ToolSession, PersistedWorkbench,
  newProject, newProjectTask, newWorkspace, workspaceKey, addTool, activateTool, removeTool, TERMINAL_GROUP_ID, rememberedTerminalId,
  CURRENT_WORKBENCH_VERSION, activeProjectLocations
} from '../model/WorkbenchModels';
import { renameTask, renameProject, setTaskArchived, setProjectArchived,
  deleteArchivedTask, deleteArchivedProject } from '../model/WorkbenchManagement';
import { attachSetupTerminal } from '../model/TerminalHandoff';
import { SessionManagementPage } from '../components/SessionManagementPage';
import { TerminalState } from '../service/ssh/SshSessionManager';
import { EditorStatus } from '../model/EditorStatus';
import { TerminalViewStateStore } from '../service/TerminalViewStateStore';
import { WorkbenchStore } from '../service/WorkbenchStore';
import { WorkbenchWindowController } from '../service/WorkbenchWindowController';
import { VoiceInputService } from '../service/VoiceInputService';
import { ConversationPane } from '../components/ConversationPane';
import { projectAgentConversation } from '../model/AgentConversationProjection';
import { ChatTextSelection } from '../service/ChatTextSelection';
import { CreationDialog } from '../components/CreationDialog';
import { creationDialogSize, NewSessionDraft } from '../model/CreationDialogLayout';
import { TerminalPane } from '../components/TerminalPane';
import { ToolWorkspacePane } from '../components/ToolWorkspacePane';
import { WorkbenchIcon } from '../components/WorkbenchIcon';
import { ActionLabel } from '../components/ActionLabel';
import { ProjectEditor } from '../components/ProjectEditor';
import { ProjectNavigation } from '../components/ProjectNavigation';
import { ProjectSidebarFooter } from '../components/ProjectSidebarFooter';
import { ProjectListMode, ProjectNavigationRow, projectHostGroups, projectNavigationRows, cleanProjectNavigation,
  restoreProjectNavigation, revealProjectNavigation, toggleNavigationId } from '../model/ProjectNavigation';
import { SshRuntime } from '../service/ssh/SshRuntime';
import { CredentialRuntime } from '../service/credentials/CredentialRuntime';
import { CredentialInfo } from '../model/Credential';
import { CredentialsPage } from '../components/CredentialsPage';
import { SettingsSidebar } from '../components/SettingsSidebar';
import { SetupPane } from '../components/SetupPane';
import { SetupDraft, emptySetup, cleanSetup, setupHostError, setupDirectoryError, finishSetup, prepareSetupHost } from '../model/Onboarding';

import { workbenchPaneMode, WorkbenchLayoutAction,
  canDockWorkbenchProjects, workbenchContentWidth, workbenchChatWidth,
  WORKBENCH_PROJECT_WIDTH, WORKBENCH_DIVIDER_WIDTH } from '../model/WorkbenchLayout';
import { Overlay, openOverlayRoute, closeOverlayRoute } from '../model/OverlayNavigation';
import {
  SettingsPageRoute, SettingsCategory, openSettingsPage, backSettingsPage, settingsUseSplit, settingsSidebarWidth,
  settingsCategory, selectSettingsCategory, settingsRootDetail, adaptSettingsPages
} from '../model/SettingsNavigation';

@Entry
@Component
struct Index {
  @StorageProp('workbenchForeground') @Watch('onForegroundChanged')
  private workbenchForeground: boolean = true;
  @State private hosts: HostProfile[] = [];
  @State private tasks: TaskSession[] = [];
  @State private projects: ProjectProfile[] = [];
  @State private collapsedProjectIds: string[] = [];
  @State private collapsedHostIds: string[] = [];
  @State private navigationRevealId: string = '';
  @State private projectInitialHostId: string = '';
  private projectNavigationScroller: Scroller = new Scroller();
  @State private projectDraft: ProjectProfile = newProject('新项目', false);
  @State private newProjectId: string = '';
  private createAfterProject: boolean = false;
  @State private workspaces: ProjectWorkspace[] = [];
  @State @Watch('onSelectedTaskChanged') private selectedTaskId: string = '';
  @State private ready: boolean = false;
  @State private loadError: string = '';
  @State private viewportWidth: number = 700;
  @State private viewportHeight: number = 800;
  @State @Watch('onFocusLayoutChanged') private toolsOpen: boolean = false;
  // Explicit focus is independent of width; compact single-pane layout never enables it.
  @State @Watch('onFocusLayoutChanged') private wideToolsMaximized: boolean = false;
  @State private projectNavExpanded: boolean = false;
  @State private sidebarHidden: boolean = false;
  @State private projectListMode: ProjectListMode = 'projects';
  private settingsReturnToProjectNavigation: boolean = false;
  private managementReturnToProjects: boolean = false;
  @State @Watch('onCreationDialogChanged') private projectPageOpen: boolean = false;
  @State @Watch('onCreationDialogChanged') private newTaskPageOpen: boolean = false;
  @State @Watch('onCreationDialogChanged') private projectInDialog: boolean = false;
  @State private projectSaveRequest: number = 0;
  @State private projectExitPending: boolean = false;
  private projectReturnSession?: NewSessionDraft;
  private newSessionBaseline: string = '';
  private previousKeyboardAvoidMode?: PageKeyboardAvoidMode;
  private newSessionScroller: Scroller = new Scroller();
  @State private projectSaving: boolean = false;
  @State private projectEditorState: EditorStatus = { dirty: false, busy: false };
  @State private projectLeaveRequest: number = 0;
  @State private credentialsEditorState: EditorStatus = { dirty: false, busy: false };
  @State private credentialsLeaveRequest: number = 0;
  @State private leaveConfirm: boolean = false;
  @State private managedKind: string = '';
  @State private managedId: string = '';
  @State private managedName: string = '';
  @State private historyDeleteConfirm: boolean = false;
  @State private managementBusy: boolean = false;
  @State private managementError: string = '';
  private pendingNavigation?: () => void;
  private hostFormBaseline: string = '';
  private credentialReturnSession: string = '';
  private credentialReturnSettings: SettingsPageRoute[] = [];
  private projectReturnManagement: string = '';
  private projectReturnToProjects: boolean = false;
  private projectScroller: Scroller = new Scroller();
  private credentialReturnGeneration: number = 0;
  private credentialReturnHost: string = '';
  private credentialReturnToConnection: boolean = false;
  @State private credentialSelectionMode: boolean = false;
  @State private credentialSelectionKind: string = '';
  @State private railHidden: boolean = false;
  @State private splitRatio: number = 0.52;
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
  @State private formName: string = '';
  @State private formAddress: string = '';
  @State private formUser: string = '';
  @State private formPort: string = '22';
  @State private formAuth: 'privateKey' | 'password' = 'privateKey';
  @State private formCredentialId: string = '';
  @State private credentials: CredentialInfo[] = [];
  @State private credentialsBack: number = 0;
  @State private editingHostId: string = '';
  @State private hostDeleteConfirm: boolean = false;
  @State private hostDeleteBusy: boolean = false;
  @State private formError: string = '';
  @State private newHostId: string = '';
  @State private newPrompt: string = '';
  @State private voiceStatus: string = '';
  @State private voiceBusy: boolean = false;
  @State private voiceSeconds: number = 0;
  @State private terminalPreferences: TerminalPreferences = defaultTerminalPreferences();
  private terminalPreferencesStore?: TerminalPreferencesStore;
  private store?: WorkbenchStore;
  private voice?: VoiceInputService;
  private voiceTimer: number = -1;
  private voiceTaskId: string = '';
  private saveTimer: number = -1;
  private dragStart: number = 0;
  private dialogScroller: Scroller = new Scroller();
  private settingsScroller: Scroller = new Scroller();
  private saveErrorShown: boolean = false;
  @State private agentAccounts: AgentAccountInfo[] = [];
  @State private agentView: AgentView = { taskId: '', connected: false, busy: false, status: '尚未连接 Agent', error: '', accountId: '', tools: [],
    sshState: { phase: 'idle', message: '尚未连接', fingerprint: '', previousFingerprint: '', keyType: '', generation: 0 } };
  @State private accountsEditorState: EditorStatus = { dirty: false, busy: false };
  @State private accountsLeaveRequest: number = 0;
  @State private accountsBack: number = 0;
  private agentListener: (view: AgentView) => void = (view: AgentView): void => this.onAgentView(view);
  private previousRealTaskId: string = '';
  private lastAgentEntryTaskId: string = '';

  aboutToAppear(): void {
    this.restore();
  }

  aboutToDisappear(): void {
    ChatTextSelection.dismiss();
    this.restoreKeyboardAvoidMode();
    WorkbenchWindowController.setFullscreen(false);
    this.cancelVoice();
    if (this.saveTimer !== -1) clearTimeout(this.saveTimer);
    this.persist();
    AgentRuntime.manager().unsubscribe(this.agentListener);
    AgentRuntime.manager().detachAll();
    SshRuntime.manager().dispose();
    TerminalViewStateStore.clear();
  }

  private onForegroundChanged(): void {
    if (!this.workbenchForeground) {
      ChatTextSelection.dismiss();
      if (this.activeOverlay === 'voice') this.closeOverlay();
      this.persist();
    } else if (this.ready) {
      this.onSelectedTaskChanged(true);
    }
  }

  onBackPress(): boolean {
    if (this.creationDialogOpen()) {
      if (this.leaveConfirm) this.cancelPendingNavigation();
      else this.closeCreationDialog();
      return true;
    }
    if (this.toolFullscreen()) { this.toggleToolFullscreen(); return true; }
    if (this.hostDeleteBusy || this.managementBusy || this.projectSaving || this.setupSaving) return true;
    if (this.leaveConfirm) { this.cancelPendingNavigation(); return true; }
    if (this.historyDeleteConfirm) { this.historyDeleteConfirm = false; return true; }
    if (this.hostDeleteConfirm) { this.hostDeleteConfirm = false; this.formError = ''; return true; }
    if (this.connectionOpen) { this.closeConnectionPage(); return true; }
    if (this.activeSettingsPage() === 'credentials') { this.credentialsBack += 1; return true; }
    if (this.activeSettingsPage() === 'accounts') { this.accountsBack += 1; return true; }
    if (this.setupOpen) { this.setupBack(); return true; }
    if (this.settingsPages.length > 0) { this.returnFromSettingsPage(); return true; }
    if (this.projectPageOpen) { this.closeProjectPage(); return true; }
    if (this.managedKind) { this.closeManagement(); return true; }
    if (this.activeOverlay !== '' && this.activeOverlay !== 'tasks') { this.closeOverlay(); return true; }
    if (this.backFromProjectList()) return true;
    if (this.activeOverlay !== '') { this.closeOverlay(); return true; }
    // System edge-back dismisses the workspace at every width, after transient surfaces.
    if (this.toolsOpen) {
      this.returnToChat(); return true;
    }
    return false;
  }

  private async restore(): Promise<void> {
    this.loadError = '';
    this.restoreTerminalPreferences();
    SshRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.refreshCredentials();
    AgentRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    AgentRuntime.manager().subscribe(this.agentListener);
    this.refreshAgentAccounts();
    this.store = new WorkbenchStore(this.getUIContext().getHostContext() as common.UIAbilityContext);
    try {
      const data = await this.store.load();
      this.hosts = data.hosts;
      this.tasks = data.tasks;
      this.projects = data.projects;
      this.workspaces = data.workspaces;
      this.selectedTaskId = data.selectedTaskId;
      if (data.hosts.some((host: HostProfile) => host.isDemo === true && host.id === data.tasks.find((task: TaskSession) => task.id === data.selectedTaskId)?.hostId)) {
        this.selectedTaskId = data.tasks.find((task: TaskSession) => data.hosts.some((host: HostProfile) => host.id === task.hostId && !host.isDemo))?.id ?? '';
      }
      this.setProjectNavigation(restoreProjectNavigation(data.projectNavigation, this.hosts, this.projects,
        this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)));
      this.navigationRevealId = this.selectedTaskId ? 'task-' + this.selectedTaskId : '';
      this.toolsOpen = this.selectedTaskId ? this.workspace().toolsVisible !== false : false;
      const savedSetup = cleanSetup(data.setupDraft);
      if (savedSetup) { this.setupDraft = savedSetup; this.setupPending = true; }
    } catch {
      this.loadError = '本地数据暂时无法读取，原记录没有被覆盖。请重试。'; return;
    }
    this.projectNavExpanded = true;
    this.ready = true;
    this.onSelectedTaskChanged();
  }

  private restoreTerminalPreferences(): void {
    this.terminalPreferencesStore = new TerminalPreferencesStore(this.getUIContext().getHostContext() as common.UIAbilityContext);
    try { this.terminalPreferences = this.terminalPreferencesStore.load(); }
    catch (_) { this.toast('终端外观暂时无法读取，已使用默认字体'); }
    AppStorage.setOrCreate<TerminalPreferences>('terminalPreferences', copyTerminalPreferences(this.terminalPreferences));
  }

  private saveTerminalPreferences(value: TerminalPreferences): void {
    try {
      if (!this.terminalPreferencesStore) throw new Error('终端外观尚未就绪');
      this.terminalPreferencesStore.save(value);
      this.terminalPreferences = { fontId: value.fontId, fontSize: value.fontSize };
      AppStorage.setOrCreate<TerminalPreferences>('terminalPreferences', copyTerminalPreferences(this.terminalPreferences));
    } catch (_) { this.toast('未能保存终端外观，请检查可用存储空间后重试'); }
  }

  private snapshot(): PersistedWorkbench {
    return { version: CURRENT_WORKBENCH_VERSION, hosts: this.hosts, projects: this.projects, tasks: this.tasks, workspaces: this.workspaces,
      selectedTaskId: this.selectedTaskId, setupDraft: this.setupPending ? this.setupDraft : undefined, projectNavigation: this.navigationSnapshot() };
  }

  private persist(): void {
    // Backgrounding during restore must never overwrite an existing snapshot with the initial empty arrays.
    if (!this.ready || this.hostDeleteBusy || this.managementBusy || this.projectSaving || this.setupSaving) return;
    this.store?.save(this.snapshot()).catch(() => {
      if (!this.saveErrorShown) { this.saveErrorShown = true; this.toast('未能保存到本机，请检查可用存储空间'); }
    });
  }

  private saveSoon(): void {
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
    if (this.activeOverlay === 'voice') this.cancelVoice();
    const next = closeOverlayRoute({ active: this.activeOverlay, parents: this.overlayParents });
    this.overlayParents = next.parents;
    this.activeOverlay = next.active;
  }

  private taskDrawerVisible(): boolean {
    return !this.toolFullscreen() && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen && !this.canPinProjects() &&
      !this.sidebarHidden && (this.activeOverlay === 'tasks' || this.overlayParents.includes('tasks') || this.sidebarFormOpen());
  }

  private dismissKeyboard(): void {
    ChatTextSelection.dismiss();
    try {
      this.getUIContext().getFocusController().clearFocus();
      inputMethod.getController().stopInputSession().catch(() => {});
    } catch (_) {}
  }

  private ensureProjectNavigation(): void {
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

  private newSessionSignature(): string { return JSON.stringify([this.newProjectId, this.newPrompt]); }
  private newSessionDirty(): boolean {
    return this.newPrompt.trim().length > 0 || (this.newSessionBaseline !== '' && this.newSessionSignature() !== this.newSessionBaseline);
  }
  private closeCreationDialog(): void {
    if (this.projectSaving || this.projectEditorState.busy || this.projectExitPending) return;
    if (this.projectPageOpen) this.closeProjectPage();
    else this.navigateSafely(() => { this.newTaskPageOpen = false; this.newPrompt = ''; this.formError = ''; });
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

  private hostFormSignature(): string {
    return JSON.stringify([this.formName, this.formAddress, this.formUser, this.formPort, this.formAuth, this.formCredentialId]);
  }

  private navigateSafely(action: () => void): void {
    if (this.hostDeleteBusy || this.managementBusy || this.projectSaving || this.setupSaving || this.credentialsEditorState.busy || this.accountsEditorState.busy) {
      this.toast('正在保存，请稍候'); return;
    }
    this.dismissKeyboard();
    if (this.activeSettingsPage() === 'credentials') {
      this.pendingNavigation = action; this.credentialsLeaveRequest += 1; return;
    }
    if (this.activeSettingsPage() === 'accounts') {
      this.pendingNavigation = action; this.accountsLeaveRequest += 1; return;
    }
    if (this.projectPageOpen) {
      if (!this.projectInDialog) this.ensureProjectNavigation();
      this.pendingNavigation = action; this.projectExitPending = true; this.projectLeaveRequest += 1;
      this.projectScroller.scrollEdge(Edge.Top); return;
    }
    const originalName = this.managedKind === 'task' ? this.tasks.find((task: TaskSession) => task.id === this.managedId)?.title :
      this.projects.find((project: ProjectProfile) => project.id === this.managedId)?.name;
    if ((this.activeSettingsPage() === 'host' && !this.hostDeleteConfirm && this.hostFormSignature() !== this.hostFormBaseline) ||
      (this.managedKind !== '' && this.managedName !== originalName) || (this.newTaskPageOpen && this.newSessionDirty())) {
      if (this.sidebarFormOpen()) this.ensureProjectNavigation();
      this.pendingNavigation = action; this.leaveConfirm = true;
      if (this.newTaskPageOpen) this.newSessionScroller.scrollEdge(Edge.Top);
      return;
    }
    action();
  }

  private finishPendingNavigation(): void {
    const action = this.pendingNavigation; this.pendingNavigation = undefined; this.leaveConfirm = false; this.projectExitPending = false;
    action?.();
  }
  private cancelPendingNavigation(): void { this.pendingNavigation = undefined; this.leaveConfirm = false; this.projectExitPending = false; }
  private canPinProjects(): boolean { return canDockWorkbenchProjects(this.viewportWidth); }
  private pinnedProjectsVisible(): boolean {
    return !this.toolFullscreen() && !this.sidebarHidden && this.canPinProjects() && (this.projectNavExpanded || this.activeOverlay === 'tasks' || this.overlayParents.includes('tasks') || this.sidebarFormOpen());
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
    if (width !== this.viewportWidth) ChatTextSelection.dismiss();
    this.viewportWidth = width;
    const pages = adaptSettingsPages(this.settingsPages, width);
    if (pages !== this.settingsPages) this.settingsPages = pages;
  }
  private beginSplitResize(): void {
    ChatTextSelection.dismiss();
    this.dragStart = this.chatWidth();
  }
  private projectListTitle(): string {
    return this.projectListMode === 'archives' ? '归档' : this.projectListMode === 'manage' ? '管理项目' : '项目';
  }

  private changeProjectListMode(mode: ProjectListMode): void {
    if (mode === this.projectListMode) return;
    this.navigateSafely(() => { this.navigationRevealId = ''; this.projectListMode = mode; });
  }

  private backFromProjectList(): boolean {
    if (!this.pinnedProjectsVisible() && !this.taskDrawerVisible()) return false;
    if (this.projectListMode !== 'projects') { this.changeProjectListMode('projects'); return true; }
    if (!this.canPinProjects()) { this.closeProjectNavigation(); return true; }
    return false;
  }

  private closeProjectNavigation(): void {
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
      if (!draft.directory) draft.directory = '~/';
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

  private setupBack(): void { this.pauseSetup(); }

  private async nextSetup(): Promise<void> {
    if (this.setupSaving || !this.store) return;
    this.setupSaving = true; this.setupError = '';
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    try {
      const draft = cleanSetup(this.setupDraft)!;
      if (draft.step === 1) {
        const credential = this.credentials.find((item: CredentialInfo) => item.id === this.setupCredentialId);
        const next = prepareSetupHost(this.snapshot(), draft, this.setupCredentialId, credential?.kind === 'password' || credential?.kind === 'privateKey' ? credential.kind : undefined);
        await this.store.save(next); this.applyState(next);
        const host = this.hosts.find((item: HostProfile) => item.id === next.setupDraft?.hostId)!;
        this.startDirectConnection(host, true);
      } else {
        if (!this.connectionReady || SshRuntime.manager().state(this.connectionSessionId).phase !== 'ready')
          throw new Error('终端已断开，请返回终端重新连接后再绑定项目');
        const next = attachSetupTerminal(finishSetup(this.snapshot(), draft), this.connectionSessionId,
          this.workspaces.map((item: ProjectWorkspace) => item.id));
        await this.store.save(next);
        this.applyState(next); this.connectionSessionId = ''; this.connectionReady = false; this.connectionOriginSetup = false;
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

  private openSettings(): void {
    this.navigateSafely(() => { this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = ''; this.openSettingsPage('overview'); });
  }

  private openSettingsPage(page: SettingsPageRoute): void {
    if (this.settingsPages.length === 0) {
      this.settingsReturnToProjectNavigation = this.pinnedProjectsVisible() || this.taskDrawerVisible();
    }
    // Callers resolve dirty editors first; settings must not retain an invisible sidebar guard.
    this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
    this.hostDeleteConfirm = false;
    this.dismissKeyboard(); this.dismissOverlays();
    this.settingsPages = adaptSettingsPages(openSettingsPage(this.settingsPages, page), this.viewportWidth);
    this.resetSettingsScroll();
  }

  private selectSettingsCategory(category: SettingsCategory): void {
    if (this.hostDeleteBusy) return;
    const next = selectSettingsCategory(this.settingsPages, category);
    if (next === this.settingsPages) return;
    this.navigateSafely(() => {
      this.hostDeleteConfirm = false; this.credentialSelectionMode = false; this.credentialSelectionKind = '';
      this.dismissKeyboard(); this.settingsPages = next; this.resetSettingsScroll();
    });
  }

  private exitSettings(): void {
    if (this.hostDeleteBusy) return;
    this.navigateSafely(() => {
      this.hostDeleteConfirm = false; this.dismissKeyboard(); this.settingsPages = [];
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

  private settingsDetailWidth(): number { return this.viewportWidth - settingsSidebarWidth(this.viewportWidth); }

  private settingsDetailBackVisible(): boolean {
    return !settingsUseSplit(this.viewportWidth) || !settingsRootDetail(this.settingsPages);
  }

  private async refreshCredentials(): Promise<void> {
    try { this.credentials = await CredentialRuntime.vault().list(); }
    catch (_) { this.toast('凭据库暂时无法读取'); }
  }

  private credentialDeleted(id: string): void {
    this.hosts = this.hosts.map((host: HostProfile): HostProfile => {
      return { id: host.id, name: host.name, hostname: host.hostname, port: host.port, username: host.username,
        authentication: host.authentication, isDemo: host.isDemo, removed: host.removed,
        credentialId: host.credentialId === id ? undefined : host.credentialId };
    });
    if (this.formCredentialId === id) this.formCredentialId = '';
    this.persist();
  }

  private returnFromSettingsPage(): void {
    if (this.hostDeleteBusy) return;
    if (this.hostDeleteConfirm) { this.hostDeleteConfirm = false; this.formError = ''; return; }
    if (this.activeSettingsPage() === 'credentials' || this.activeSettingsPage() === 'accounts') { this.popSettingsPage(); return; }
    this.navigateSafely(() => this.popSettingsPage());
  }

  private popSettingsPage(): void {
    this.dismissKeyboard(); this.settingsPages = backSettingsPage(this.settingsPages, this.viewportWidth);
    if (this.settingsPages.length === 0) this.finishSettingsReturn();
    this.resetSettingsScroll();
  }

  private clearCredentialReturn(): void {
    this.credentialReturnSettings = []; this.credentialReturnSession = ''; this.credentialReturnHost = ''; this.credentialSelectionMode = false;
    this.credentialSelectionKind = ''; this.credentialReturnToConnection = false;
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
    this.credentialSelectionMode = true; this.credentialSelectionKind = ''; this.connectionOpen = false;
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
      this.formCredentialId = credential.id; this.credentialSelectionMode = false; this.popSettingsPage();
    }
  }

  private activeSettingsPage(): SettingsPageRoute | '' {
    return this.settingsPages[this.settingsPages.length - 1] ?? '';
  }

  private resetSettingsScroll(): void {
    setTimeout((): void => {
      if (this.settingsPages.length > 0) this.settingsScroller.scrollTo({ xOffset: 0, yOffset: 0 });
    }, 40);
  }

  private settingsPageTitle(): string {
    if (this.activeSettingsPage() === 'accounts') return '模型与账号';
    if (this.activeSettingsPage() === 'plugins') return '内置插件';
    if (this.activeSettingsPage() === 'terminal') return '终端外观';
    if (this.activeSettingsPage() === 'connections') return 'SSH 连接';
    if (this.activeSettingsPage() === 'host') return this.editingHostId ? '编辑连接' : '添加连接';
    return '设置';
  }

  private settingsBackLabel(): string {
    const parent = this.settingsPages[this.settingsPages.length - 2];
    if (parent === 'connections') return '返回 SSH 连接';
    if (parent === 'overview') return '返回设置';
    return this.settingsReturnToProjectNavigation ? '返回' + this.projectListTitle() : '返回工作台';
  }

  private configuredHosts(): HostProfile[] {
    return this.hosts.filter((host: HostProfile) => host.isDemo !== true && !host.removed);
  }

  private visibleHosts(): HostProfile[] {
    return this.configuredHosts();
  }

  private navigationSnapshot(): ProjectNavigationState {
    return { collapsedHostIds: this.collapsedHostIds.slice(), collapsedProjectIds: this.collapsedProjectIds.slice() };
  }

  private setProjectNavigation(value: ProjectNavigationState): void {
    this.collapsedHostIds = value.collapsedHostIds; this.collapsedProjectIds = value.collapsedProjectIds;
  }

  private navigationRows(): ProjectNavigationRow[] {
    return projectNavigationRows(projectHostGroups(this.hosts, this.projects, this.tasks, (this.projectListMode === 'archives')),
      this.tasks, this.navigationSnapshot(), (this.projectListMode === 'archives'), (this.projectListMode === 'manage'));
  }

  private revealProject(projectId: string, taskId: string = ''): void {
    const project = this.projects.find((item: ProjectProfile) => item.id === projectId);
    if (!project) return;
    this.setProjectNavigation(revealProjectNavigation(this.navigationSnapshot(), project));
    this.navigationRevealId = taskId ? 'task-' + taskId : 'project-' + projectId;
  }

  private toggleMachine(id: string): void {
    ChatTextSelection.dismiss(); this.navigationRevealId = '';
    this.collapsedHostIds = toggleNavigationId(this.collapsedHostIds, id); this.saveSoon();
  }

  private toggleProject(id: string): void {
    ChatTextSelection.dismiss(); this.navigationRevealId = '';
    this.collapsedProjectIds = toggleNavigationId(this.collapsedProjectIds, id); this.saveSoon();
  }

  private openProjectOnHost(id: string): void {
    const host = this.configuredHosts().find((item: HostProfile) => item.id === id);
    if (!host) { this.toast('连接已不可用，请在设置中检查'); return; }
    this.openProject(undefined, false, host.id);
  }

  private manageMachine(host: HostProfile): void {
    if (host.removed) return;
    this.navigateSafely(() => this.openHost(host));
  }

  private resetDialogScroll(): void {
    setTimeout(() => {
      if (this.activeOverlay !== '' && this.activeOverlay !== 'tasks' && this.activeOverlay !== 'voice') {
        this.dialogScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      }
    }, 40);
  }

  private openProject(project?: ProjectProfile, createTaskAfter: boolean = false, initialHostId: string = ''): void {
    const open = (): void => {
      this.projectReturnToProjects = this.pinnedProjectsVisible() || this.taskDrawerVisible();
      this.dismissKeyboard(); this.projectReturnManagement = this.managedKind === 'project' ? this.managedId : '';
      this.projectReturnSession = this.newTaskPageOpen ?
        { projectId: this.newProjectId, name: this.newPrompt } : undefined;
      this.projectInDialog = !project || this.newTaskPageOpen || createTaskAfter;
      this.projectInitialHostId = initialHostId || this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId)?.hostId || '';
      this.projectDraft = project ?? newProject('新项目', false); this.formError = '';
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
    const next = this.snapshot();
    next.projects = this.projects.some((item: ProjectProfile) => item.id === project.id) ?
      this.projects.map((item: ProjectProfile) => item.id === project.id ? project : item) : this.projects.concat([project]);
    next.projectNavigation = revealProjectNavigation(this.navigationSnapshot(), project);
    next.tasks = this.tasks.map((item: TaskSession): TaskSession => {
      const task = this.copyTask(item);
      if (task.projectId === project.id) task.project = project.name;
      return task;
    });
    this.projectSaving = true; this.formError = '';
    try { await this.store.save(next); } catch (_) {
      this.projectSaving = false; this.formError = '保存未完成，请检查存储空间后重试'; return;
    }
    this.projects = next.projects; this.tasks = next.tasks; this.projectSaving = false;
    this.revealProject(project.id);
    this.dismissKeyboard(); this.finishProjectEditor(project);
    this.toast('项目已保存');
  }

  private closeProjectPage(): void {
    this.navigateSafely(() => this.finishProjectEditor());
  }

  private finishProjectEditor(saved?: ProjectProfile): void {
    const parent = this.projectReturnSession;
    const returnToSession = this.createAfterProject && (parent !== undefined || saved !== undefined);
    if (returnToSession) {
      if (saved) {
        this.selectNewProject(saved.id);
      } else if (parent) {
        this.newProjectId = parent.projectId;
      }
      if (parent) this.newPrompt = parent.name;
      this.formError = ''; this.newTaskPageOpen = true;
      if (!parent) this.newSessionBaseline = this.newSessionSignature();
    } else if (this.projectReturnManagement) {
      this.managedKind = 'project'; this.managedId = this.projectReturnManagement;
      this.managedName = saved?.name ?? this.projects.find((item: ProjectProfile) => item.id === this.managedId)?.name ?? '';
    } else if (!this.projectInDialog) this.restoreProjectNavigation();
    this.projectPageOpen = false; this.projectInDialog = false; this.projectExitPending = false;
    this.projectReturnSession = undefined; this.projectReturnManagement = ''; this.createAfterProject = false;
  }

  private restoreProjectNavigation(): void {
    if (!this.projectReturnToProjects) return;
    this.projectReturnToProjects = false;
    this.ensureProjectNavigation();
  }

  private selectedProject(): ProjectProfile | undefined {
    return this.projects.find((project: ProjectProfile) => project.id === this.newProjectId);
  }

  private selectNewProject(id: string): void {
    this.newProjectId = id;
  }

  private async startVoice(): Promise<void> {
    this.openOverlay('voice'); this.voiceStatus = '正在准备'; this.voiceBusy = true;
    this.voiceSeconds = 0; this.voiceTaskId = this.task().id;
    if (!this.voice) this.voice = new VoiceInputService(this.getUIContext().getHostContext() as common.UIAbilityContext);
    try {
      await this.voice.start((text: string) => {
        const target = this.tasks.find((task: TaskSession) => task.id === this.voiceTaskId);
        if (!target || this.activeOverlay !== 'voice') return;
        const task = this.copyTask(target);
        task.draft = task.draft ? task.draft + '\n' + text : text;
        this.updateTask(task);
      }, (status: string) => {
        this.voiceStatus = status;
        if (status === '正在聆听' && this.voiceTimer === -1) {
          this.voiceTimer = setInterval(() => { this.voiceSeconds += 1; }, 1000);
        }
        if (status === '结束' || status === '已取消' || status.startsWith('识别失败：')) {
          this.voiceBusy = false; this.clearVoiceTimer();
          if (status === '结束') { this.dismissOverlays(); this.toast('语音识别已结束，请检查输入框中的文字'); }
        }
      });
    } catch (error) {
      this.voiceBusy = false; this.clearVoiceTimer();
      this.voiceStatus = (error as BusinessError).message || '当前设备暂时无法使用语音输入';
    }
  }

  private clearVoiceTimer(): void {
    if (this.voiceTimer !== -1) clearInterval(this.voiceTimer);
    this.voiceTimer = -1;
  }

  private cancelVoice(): void {
    this.voiceTaskId = ''; this.voiceBusy = false; this.clearVoiceTimer();
    this.voice?.cancel().catch(() => {});
  }

  private async finishVoice(): Promise<void> {
    try { await this.voice?.finish(); } catch (error) {
      this.voiceStatus = (error as BusinessError).message || '识别失败，请重试';
    }
  }

  private task(): TaskSession {
    return this.tasks.find((item: TaskSession) => item.id === this.selectedTaskId) ?? this.tasks[0];
  }

  private host(): HostProfile {
    return this.hosts.find((item: HostProfile) => item.id === this.task()?.hostId) ?? this.hosts[0];
  }

  private workspace(): ProjectWorkspace {
    const task = this.task();
    return this.workspaces.find((item: ProjectWorkspace) => item.id === workspaceKey(task.hostId, task.directory)) ??
      newWorkspace(task.hostId, task.directory);
  }

  private copyTask(task: TaskSession): TaskSession {
    return { id: task.id, title: task.title, hostId: task.hostId, project: task.project,
      projectId: task.projectId, locationId: task.locationId,
       directory: task.directory, agent: task.agent, status: task.status, draft: task.draft, archived: task.archived,
      messages: task.messages.slice(), approval: task.approval, reviewed: task.reviewed };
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

  private setDraft(value: string): void {
    const task = this.copyTask(this.task()); task.draft = value; this.updateTask(task);
  }

  private async send(): Promise<void> {
    const task = this.task(); const host = this.host(); if (!task || !host) return;
    try { await AgentRuntime.manager().send(task, host); }
    catch (error) { this.toast((error as Error).message); }
  }

  private onSelectedTaskChanged(resume: boolean = false): void {
    this.onFocusLayoutChanged();
    if (!this.ready || !this.selectedTaskId) return;
    const entered = this.lastAgentEntryTaskId !== this.selectedTaskId;
    this.lastAgentEntryTaskId = this.selectedTaskId;
    this.agentView = AgentRuntime.manager().view(this.selectedTaskId);
    this.refreshAgentAccounts();
    const task = this.task(); const host = this.host();
    if (task && host && !host.removed)
      AgentRuntime.manager().ensureConnected(task, host, resume === true || entered).catch(() => {});
  }

  private onAgentView(view: AgentView): void {
    if (view.taskId === this.selectedTaskId) this.agentView = view;
    if (!view.snapshot) return;
    const original = this.tasks.find((item: TaskSession) => item.id === view.taskId);
    if (!original) return;
    const task = projectAgentConversation(original, view.snapshot, view.acceptedPrompt ?? '');
    if (task !== original) this.updateTask(task);
  }

  private agentNeedsInteraction(): boolean {
    const state = this.agentView.sshState;
    if (state.requiresInteraction !== undefined) return state.requiresInteraction;
    return (state.phase === 'verify' || state.phase === 'auth') && !state.credentialBusy;
  }

  private async refreshAgentAccounts(): Promise<void> {
    try { this.agentAccounts = (await AgentAccountRuntime.store().list()).filter((account: AgentAccountInfo) => validAgentProvider(account.provider)); }
    catch (error) { this.toast((error as Error).message); }
  }

  private connectAgent(): void {
    if (!this.task() || !this.host()) return;
    AgentRuntime.manager().connect(this.task(), this.host()).catch((error: Error) => this.toast(error.message));
  }

  private selectAgentAccount(id: string): void {
    if (!this.task()) return;
    AgentRuntime.manager().selectAccount(this.task().id, id).catch((error: Error) => this.toast(error.message));
  }

  private agentAccountName(): string {
    const id = this.agentView.accountId;
    const account = this.agentAccounts.find((item: AgentAccountInfo) => item.id === id) ?? this.agentAccounts[0];
    return account?.name ?? '';
  }

  private async stopAgent(): Promise<void> {
    try { await AgentRuntime.manager().stop(this.task().id); }
    catch (error) { this.toast((error as Error).message); }
  }

  private async approveAgent(approvalId: string, decision: string): Promise<void> {
    try { await AgentRuntime.manager().approve(this.task().id, approvalId, decision); }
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
        Row({ space: 6 }) { WorkbenchIcon({ name: 'panel-left', iconSize: 18 }); Text('项目').fontSize(12) }
      }.id('agent-auth-projects').height(44).padding({ left: 8, right: 8 }).borderRadius(6)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).accessibilityText('打开项目列表')
        .onClick(() => this.changeLayout('projects'))
      Button({ type: ButtonType.Normal }) {
        Row({ space: 6 }) { WorkbenchIcon({ name: 'terminal', iconSize: 18 }); Text(this.toolsOpen ? '收起工具' : '打开工具').fontSize(12) }
      }.id('agent-auth-tools').height(44).padding({ left: 8, right: 8 }).borderRadius(6)
        .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
        .onClick(() => this.toggleWorkspace())
    }.width('100%').padding({ left: 8, right: 8 })
  }

  @Builder private builtinPlugins() {
    Column({ space: 12 }) {
      Text('内置插件').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text('由 Nervlet 维护，随远端组件一起安装和更新。').fontSize(13).fontColor($r('app.color.text_secondary'))
      Text('执行确认').fontSize(14).fontColor($r('app.color.text_primary'))
      Text('命令执行和文件写入前，在会话中确认本次操作。').fontSize(12).fontColor($r('app.color.text_secondary'))
      Divider().color($r('app.color.divider_color'))
      Text('项目上下文').fontSize(14).fontColor($r('app.color.text_primary'))
      Text('读取当前项目的 AGENTS.md，使用固定的内置扩展。').fontSize(12).fontColor($r('app.color.text_secondary'))
    }.width('100%').alignItems(HorizontalAlign.Start).padding(16)
  }



  private setToolsVisible(visible: boolean): void {
    this.toolsOpen = visible;
    if (!this.task()) return;
    const workspace = this.workspace(); workspace.toolsVisible = visible; this.updateWorkspace(workspace);
  }

  private openTool(kind: ToolKind, createNew: boolean = false): void {
    this.dismissKeyboard();
    if (!this.task() || (kind === 'terminal' && createNew && this.host().removed)) return;
    const workspace = this.workspace();
    if (kind === 'terminal' && !createNew) this.updateWorkspace(activateTool(workspace, TERMINAL_GROUP_ID));
    else {
      const existing = workspace.tabs.find((tab: ToolSession) => tab.kind === kind);
      if (existing && !createNew) this.selectTool(existing.id);
      else this.updateWorkspace(addTool(workspace, kind));
    }
    this.setToolsVisible(true);
    if (kind === 'terminal') this.connectActiveTerminal();
  }

  private connectActiveTerminal(): void {
    if (this.host().removed) return;
    const workspace = this.workspace();
    const terminal = workspace.tabs.find((tab: ToolSession) => tab.id === workspace.activeTabId && tab.kind === 'terminal');
    if (terminal && SshRuntime.manager().state(terminal.id).phase === 'idle')
      SshRuntime.manager().connect(terminal.id, this.host(), workspace.directory);
  }

  private selectTool(id: string): void { this.dismissKeyboard(); this.updateWorkspace(activateTool(this.workspace(), id)); }

  private closeTool(id: string): void {
    const workspace = this.workspaces.find((item: ProjectWorkspace) => item.tabs.some((tab: ToolSession) => tab.id === id));
    if (!workspace) return;
    this.dismissKeyboard(); SshRuntime.manager().close(id); TerminalViewStateStore.remove(id);
    this.updateWorkspace(removeTool(workspace, id));
  }

  private async suggestedCommand(command: string): Promise<void> {
    const taskId = this.selectedTaskId;
    try { await pasteboard.getSystemPasteboard().setData(pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, command)); }
    catch (_) { this.toast('复制失败，请重试'); return; }
    if (this.selectedTaskId !== taskId) return;
    const workspace = this.workspace();
    this.updateWorkspace(workspace.tabs.some((tab: ToolSession) => tab.kind === 'terminal') ? activateTool(workspace, TERMINAL_GROUP_ID) : addTool(workspace, 'terminal'));
    this.setToolsVisible(true); this.toast('命令已复制，在终端粘贴后按回车运行');
  }

  private selectTask(task: TaskSession): void {
    this.navigateSafely(() => {
      this.selectedTaskId = task.id; this.revealProject(task.projectId, task.id);
      this.projectPageOpen = false; this.newTaskPageOpen = false; this.managedKind = '';
      this.dismissOverlays(); this.toolsOpen = this.workspace().toolsVisible !== false; this.saveSoon();
    });
  }

  private toolFullscreen(): boolean {
    return this.wideToolsMaximized && this.toolsOpen && this.selectedTaskId !== '' && this.settingsPages.length === 0 &&
      !this.setupOpen && !this.connectionOpen && this.activeOverlay !== 'voice' && !this.creationDialogOpen();
  }

  private onFocusLayoutChanged(): void {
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
    return workbenchChatWidth(this.contentWidth(), this.splitRatio);
  }

  private workspaceVisible(): boolean {
    if (this.toolFullscreen()) return this.workbenchForeground;
    return this.workbenchForeground && this.settingsPages.length === 0 && !this.setupOpen && !this.connectionOpen && !this.taskDrawerVisible() &&
      (this.activeOverlay === '' || (this.activeOverlay === 'tasks' && this.canPinProjects()));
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
    this.dismissKeyboard();
    this.editingHostId = host?.id ?? ''; this.formName = host?.name ?? '';
    this.formAddress = host?.hostname ?? ''; this.formUser = host?.username ?? '';
    this.formPort = host ? host.port.toString() : '22'; this.formAuth = host?.authentication ?? 'privateKey';
    this.formCredentialId = host?.credentialId ?? ''; this.refreshCredentials();
    this.formError = ''; this.hostFormBaseline = this.hostFormSignature(); this.openSettingsPage('host');
  }

  private hostFromForm(): HostProfile {
    return parseHostProfile({ name: this.formName, hostname: this.formAddress, username: this.formUser,
      port: this.formPort, authentication: this.formAuth, credentialId: this.formCredentialId }, this.editingHostId || 'host-' + Date.now());
  }

  private openConnectionPage(): void {
    try { this.startDirectConnection(this.hostFromForm(), false); this.formError = ''; this.dismissKeyboard(); }
    catch (error) { this.formError = (error as Error).message; }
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
    try { host = this.hostFromForm(); } catch (error) { this.formError = (error as Error).message; return; }
    const previous = this.hosts.find((item: HostProfile) => item.id === host.id);
    if (previous && (previous.hostname !== host.hostname || previous.port !== host.port || previous.username !== host.username)) {
      this.tasks.filter((task: TaskSession) => task.hostId === host.id).forEach((task: TaskSession) => AgentRuntime.manager().disconnect(task.id));
      this.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId === host.id).forEach((workspace: ProjectWorkspace) => {
        workspace.tabs.forEach((tab: ToolSession) => { if (tab.kind === 'terminal') SshRuntime.manager().disconnect(tab.id); });
      });
    }
    this.hosts = this.editingHostId ? this.hosts.map((item: HostProfile) => item.id === host.id ? host : item) :
      this.hosts.concat([host]);
    this.dismissKeyboard();
    this.newHostId = host.id; this.hostFormBaseline = this.hostFormSignature(); this.popSettingsPage(); this.persist();
    SshRuntime.manager().savedHostUpdated(host); AgentRuntime.manager().savedHostUpdated(host);
    if (this.selectedTaskId && this.task()?.hostId === host.id) this.onSelectedTaskChanged();
    this.toast('连接配置已保存，可在项目终端中连接');
  }

  private requestHostRemoval(): void {
    this.dismissKeyboard(); this.formError = ''; this.hostDeleteConfirm = true; this.resetSettingsScroll();
  }

  private hostRemovalDescription(): string {
    const impact = hostRemovalImpact(this.snapshot(), this.editingHostId);
    return '将停用 ' + impact.locationCount + ' 个项目的连接，并断开终端与 Agent 的手机连接（远端任务继续执行）。' +
      impact.taskCount + ' 个会话及草稿、项目和终端标签会保留，标记为“连接已移除”。' +
      (impact.projectNames.length > 0 ? '\n涉及项目：' + impact.projectNames.join('、') : '');
  }

  private async deleteSavedHost(): Promise<void> {
    if (!this.hostDeleteConfirm || this.hostDeleteBusy || !this.store) return;
    const before = this.snapshot();
    const impact = hostRemovalImpact(before, this.editingHostId);
    const next = removeSavedHost(before, this.editingHostId);
    if (next === before) { this.formError = '连接已不存在，请返回列表'; return; }
    this.hostDeleteBusy = true; this.formError = '';
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    try {
      // Persist the complete replacement before closing terminals or updating the UI.
      await this.store.save(next);
    } catch (_) {
      this.hostDeleteBusy = false; this.formError = '删除未完成，连接仍保留。请检查存储空间后重试。'; return;
    }
    before.tasks.filter((task: TaskSession) => task.hostId === this.editingHostId).forEach((task: TaskSession) => AgentRuntime.manager().disconnect(task.id));
    impact.terminalIds.forEach((id: string) => SshRuntime.manager().disconnect(id));
    this.hosts = next.hosts; this.projects = next.projects; this.tasks = next.tasks; this.workspaces = next.workspaces;
    this.selectedTaskId = next.selectedTaskId;
    this.setupPending = next.setupDraft !== undefined; this.setupDraft = next.setupDraft ?? emptySetup();
    if (this.newHostId === this.editingHostId) this.newHostId = '';
    if (!this.tasks.some((task: TaskSession) => task.id === this.previousRealTaskId)) this.previousRealTaskId = '';
    this.projectDraft = this.projects.find((project: ProjectProfile) => project.id === this.projectDraft.id) ?? newProject('新项目', false);
    this.hostDeleteBusy = false; this.hostDeleteConfirm = false; this.editingHostId = '';
    this.hostFormBaseline = this.hostFormSignature(); this.popSettingsPage(); this.toast('连接已移除，历史记录已保留');
  }

  private openNewTask(projectId: string = ''): void {
    this.navigateSafely(() => {
      const projects = this.projects.filter((project: ProjectProfile) => !project.isDemo && !project.archived);
      this.newPrompt = ''; this.formError = '';
      if (projects.length === 0) { this.openProject(undefined, true); return; }
      const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
      const project = projects.find((item: ProjectProfile) => item.id === (projectId || current?.projectId)) ?? projects[0];
      this.selectNewProject(project.id); this.projectPageOpen = false; this.managedKind = ''; this.newTaskPageOpen = true;
      this.newSessionBaseline = this.newSessionSignature(); this.dismissKeyboard();
    });
  }

  private newTaskLocation(): ProjectLocation | undefined {
    const project = this.selectedProject();
    return project && project.locations.length === 1 && !project.archived ? activeProjectLocations(project)[0] : undefined;
  }

  private projectHostLabel(project?: ProjectProfile): string {
    const host = this.hosts.find((item: HostProfile) => item.id === project?.locations[0]?.hostId);
    return host ? host.name + (host.removed ? ' · 已移除' : '') : '未配置连接';
  }

  private createTask(): void {
    const project = this.selectedProject();
    const location = this.newTaskLocation();
    const host = this.configuredHosts().find((item: HostProfile) => item.id === location?.hostId);
    if (!project || project.archived || !location || !host) { this.formError = '项目连接不可用，请检查项目的 SSH 连接'; return; }
    const task = newProjectTask(project, location, host, this.newPrompt.trim().slice(0, 28) || 'SSH 终端');
    this.tasks = [task].concat(this.tasks); this.selectedTaskId = task.id;
    this.collapsedProjectIds = this.collapsedProjectIds.filter((id: string) => id !== project.id);
    if (!this.workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(host.id, location.directory)))
      this.workspaces = this.workspaces.concat([newWorkspace(host.id, location.directory)]);
    this.dismissKeyboard(); this.newTaskPageOpen = false; this.projectListMode = 'projects';
    this.dismissOverlays(); this.openTool('terminal'); this.persist();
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
    this.toolsOpen = this.selectedTaskId ? this.workspace().toolsVisible !== false : false;
  }

  private openManagement(kind: string, id: string): void {
    this.navigateSafely(() => {
      this.managementReturnToProjects = true;
      this.managedKind = kind; this.managedId = id;
      this.managedName = kind === 'project' ? this.projects.find((item: ProjectProfile) => item.id === id)?.name ?? '' :
        this.tasks.find((item: TaskSession) => item.id === id)?.title ?? '';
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
    if (this.managedKind === 'project') return this.projectHostLabel(this.managedProject());
    const host = this.hosts.find((item: HostProfile) => item.id === this.managedTask()?.hostId);
    return host ? host.name + (host.removed ? ' · 已移除' : '') : '连接不可用';
  }
  private insertManagedDirectory(): void {
    this.navigateSafely(() => {
      const task = this.managedTask(); if (!task) return;
      const next = this.copyTask(task); const separator = next.draft.length > 0 && !next.draft.endsWith(' ') ? ' ' : '';
      next.draft += separator + next.directory + ' '; this.updateTask(next);
      this.selectedTaskId = task.id; this.revealProject(task.projectId, task.id); this.managementReturnToProjects = false; this.finishManagement(); this.returnToChat();
    });
  }

  private managedArchived(): boolean {
    if (this.managedKind === 'project') return this.projects.find((item: ProjectProfile) => item.id === this.managedId)?.archived === true;
    return this.tasks.find((item: TaskSession) => item.id === this.managedId)?.archived === true;
  }

  private async manageHistory(action: string): Promise<void> {
    if (this.managementBusy || !this.store || (action === 'delete' && !this.historyDeleteConfirm)) return;
    this.managementBusy = true; this.managementError = '';
    if (this.saveTimer !== -1) { clearTimeout(this.saveTimer); this.saveTimer = -1; }
    try {
      const before = this.snapshot(); let next: PersistedWorkbench;
      if (action === 'save') next = this.managedKind === 'project' ? renameProject(before, this.managedId, this.managedName) : renameTask(before, this.managedId, this.managedName);
      else if (action === 'archive') next = this.managedKind === 'project' ? setProjectArchived(before, this.managedId, !this.managedArchived()) : setTaskArchived(before, this.managedId, !this.managedArchived());
      else next = this.managedKind === 'project' ? deleteArchivedProject(before, this.managedId) : deleteArchivedTask(before, this.managedId);
      const removedTasks = before.tasks.filter((task: TaskSession) => !next.tasks.some((item: TaskSession) => item.id === task.id));
      removedTasks.forEach((task: TaskSession) => AgentRuntime.manager().assertCanForget(task.id));
      await this.store.save(next);
      removedTasks.forEach((task: TaskSession) => AgentRuntime.manager().forget(task.id));
      before.workspaces.filter((workspace: ProjectWorkspace) => !next.workspaces.some((item: ProjectWorkspace) => item.id === workspace.id))
        .forEach((workspace: ProjectWorkspace) => workspace.tabs.forEach((tab: ToolSession) => {
          if (tab.kind === 'terminal') { SshRuntime.manager().close(tab.id); TerminalViewStateStore.remove(tab.id); }
        }));
      this.applyState(next); this.finishManagement(); this.toast(action === 'delete' ? '本地历史已清理' : '已保存');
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
      if (this.host().removed && !this.toolFullscreen()) {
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
          ConversationPane({ agentStatus: this.agentView.status, agentError: this.agentView.error,
            agentConnected: this.agentView.connected, agentBusy: this.agentView.busy, accountName: this.agentAccountName(),
            accounts: this.agentAccounts, selectedAccountId: this.agentView.accountId,
            approvals: this.agentView.snapshot?.approvals ?? [], executionHistory: this.agentView.tools,
            onConnectAgent: () => this.connectAgent(), onAccounts: () => this.openAgentAccounts(),
            onSelectAccount: (id: string) => this.selectAgentAccount(id), onStop: () => { this.stopAgent(); },
            onApprove: (id: string, decision: string) => { this.approveAgent(id, decision); }, task: this.task(), host: this.host(),
            projectsVisible: this.pinnedProjectsVisible() || this.taskDrawerVisible(), toolsVisible: this.toolsOpen,
            onProjects: () => this.changeLayout('projects'), onToggleTools: () => this.toggleWorkspace(),
            onDraft: (value: string) => this.setDraft(value), onSend: () => this.send(),
            onOpenTool: (kind: ToolKind) => this.openTool(kind),
            onVoice: () => { this.startVoice(); } }).layoutWeight(1).width('100%')
            .visibility(this.agentNeedsInteraction() ? Visibility.None : Visibility.Visible)
          if (this.agentNeedsInteraction()) this.agentAuthentication()
        }.id('workbench-chat-pane').width(this.chatVisible() ? this.chatWidth() : 0).height('100%')
          .visibility(this.chatVisible() ? Visibility.Visible : Visibility.None)
          if (this.toolsOpen && this.chatVisible()) {
            Stack() {
              SafeAreaPaint({ coverTop: true })
              Column() { Column().width(3).height(36).borderRadius(2).backgroundColor($r('app.color.text_muted')) }
                .width('100%').height('100%').justifyContent(FlexAlign.Center)
            }
              .id('workbench-splitter').width(WORKBENCH_DIVIDER_WIDTH).height('100%')
              .backgroundColor($r('app.color.panel_background')).accessibilityText('拖动调整对话与工具宽度')
              .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
                .onActionStart(() => this.beginSplitResize())
                .onActionUpdate((event: GestureEvent) => {
                  this.splitRatio = workbenchChatWidth(this.contentWidth(), (this.dragStart + event.offsetX) / (this.contentWidth() - WORKBENCH_DIVIDER_WIDTH)) / (this.contentWidth() - WORKBENCH_DIVIDER_WIDTH);
                }))
          }
          ToolWorkspacePane({ workspace: this.workspace(), task: this.task(), host: this.host(),
            paneVisible: this.toolsOpen && this.workspaceVisible(),
            railHidden: this.railHidden, fullscreen: this.toolFullscreen(),
            showProjectNavigation: !this.chatVisible(), onProjects: () => this.changeLayout('projects'),
            onLayoutAction: (action: WorkbenchLayoutAction) => this.changeLayout(action),
            onSelect: (id: string) => this.selectTool(id),
            onAdd: (kind: ToolKind) => this.openTool(kind, kind === 'terminal'), onClose: (id: string) => this.closeTool(id),
            onReturnChat: () => this.returnToChat(),
            onMaximize: () => this.toggleToolFullscreen(),
            onManageCredentials: (id: string, generation: number) => this.openCredentialsForTerminal(id, generation),
            onSuggestedCommand: (command: string) => this.suggestedCommand(command) })
            .id('workbench-tools-pane').layoutWeight(this.toolsOpen ? 1 : 0).height('100%')
            .visibility(this.toolsOpen ? Visibility.Visible : Visibility.None)
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private emptyWorkspace() {
    Column({ space: 8 }) {
      Row({ space: 4 }) {
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'panel-left', iconSize: 18 }) }
          .id('empty-workspace-projects').width(44).height(44).padding(0).borderRadius(6)
          .backgroundColor(Color.Transparent).accessibilityText('打开项目列表')
          .onClick(() => this.changeLayout('projects'))
        Text('工作区').fontSize(14).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      }.width('100%')
      Text(this.configuredHosts().length === 0 ? '添加 SSH 连接后即可开始。' : '打开项目列表，选择或新建会话。')
        .fontSize(13).fontColor($r('app.color.text_secondary'))
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: this.configuredHosts().length === 0 ? '添加连接' : '新建会话', icon: 'plus', color: $r('app.color.text_primary'), textSize: 13 })
      }.accessibilityText(this.configuredHosts().length === 0 ? '添加 SSH 连接' : '新建会话')
        .id('empty-workspace-action').height(44).fontSize(13).padding({ left: 14, right: 14 }).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .onClick(() => { if (this.configuredHosts().length === 0) this.addConnectionFromWorkspace(); else this.openNewTask(); })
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
      Column().width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.None)
      Column() {
        Row() {
          Text(this.projectListTitle()).id('project-list-title').fontSize(16).fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.text_primary')).layoutWeight(1)
          if (this.projectListMode === 'projects') {
            Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'plus' }) }
              .id('drawer-add').width(44).height(44).padding(0).borderRadius(6)
              .backgroundColor(Color.Transparent).accessibilityText('新建项目').onClick(() => this.openProject())
          }
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'panel-left' }) }
            .id('project-navigation-collapse').width(44).height(44).padding(0).borderRadius(6)
            .backgroundColor(Color.Transparent).accessibilityText('收起项目列表').onClick(() => this.closeProjectNavigation())
        }.width('100%').height(44).padding({ left: 18, right: 4 })
        if ((this.projectListMode === 'manage')) Text('点选项目或会话进行管理').fontSize(11).fontColor($r('app.color.text_muted'))
          .width('100%').padding({ left: 12, top: 4, bottom: 4 })
        if (this.navigationRows().length === 0) {
          Column({ space: 8 }) {
            Text((this.projectListMode === 'archives') ? '暂无归档项目或会话' : '添加 SSH 连接，开始创建项目').fontSize(12)
              .fontColor($r('app.color.text_secondary')).width('100%')
            if (this.projectListMode === 'projects') {
              Button({ type: ButtonType.Normal }) { ActionLabel({ label: '添加连接', icon: 'plus', textSize: 13 }) }
                .id('navigation-add-first-host').width('100%').height(44).backgroundColor(Color.Transparent)
                .onClick(() => this.addConnectionFromWorkspace())
            }
          }.layoutWeight(1).width('100%').padding(12).alignItems(HorizontalAlign.Start)
        } else {
          ProjectNavigation({ rows: this.navigationRows(), navigation: this.navigationSnapshot(), selectedTaskId: this.selectedTaskId,
            manageMode: (this.projectListMode === 'manage'), archivedView: (this.projectListMode === 'archives'), scroller: this.projectNavigationScroller,
            revealId: this.navigationRevealId, onRevealHandled: (id: string) => { if (this.navigationRevealId === id) this.navigationRevealId = ''; },
            onToggleHost: (id: string) => this.toggleMachine(id), onToggleProject: (id: string) => this.toggleProject(id),
            onNewProject: (id: string) => this.openProjectOnHost(id), onNewTask: (id: string) => this.openNewTask(id),
            onManageHost: (host: HostProfile) => this.manageMachine(host),
            onManageProject: (project: ProjectProfile) => this.openManagement('project', project.id),
            onManageTask: (task: TaskSession) => this.openManagement('task', task.id), onSelectTask: (task: TaskSession) => this.selectTask(task)
          }).layoutWeight(1).width('100%')
        }
        ProjectSidebarFooter({ mode: this.projectListMode,
          onManage: () => this.changeProjectListMode('manage'), onArchives: () => this.changeProjectListMode('archives'),
          onReturn: () => this.changeProjectListMode('projects'), onSettings: () => this.openSettings() })
      }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
    }.id('project-list').width('100%').height('100%')
  }

  @Builder
  private taskDrawer() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).hitTestBehavior(HitTestMode.None)
      Column() {
        if (this.leaveConfirm && !this.creationDialogOpen()) this.navigationGuardBar()
        Column() {
          if (this.projectPageOpen && !this.projectInDialog) this.projectPage()
          else if (this.managedKind) this.historyPage()
          else this.projectList()
        }.width('100%').layoutWeight(1)
      }.width('100%').height('100%')
    }.id('task-drawer').width(this.projectDrawerWidth()).height('100%')
      .border({ width: { right: 0.5 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private field(label: string, value: string, placeholder: string, changed: (value: string) => void) {
    Column({ space: 5 }) {
      Text(label).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      TextInput({ text: value, placeholder }).height(44).fontSize(16).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
        .placeholderColor($r('app.color.text_muted')).onChange(changed)
    }.width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private settingsRow(id: string, icon: string, title: string, description: string, detail: string, action: () => void) {
    Button({ type: ButtonType.Normal }) {
      Row({ space: 12 }) {
        WorkbenchIcon({ name: icon, iconSize: 20 })
        Column({ space: 4 }) {
          Text(title).fontSize(15).fontColor($r('app.color.text_primary')).width('100%')
          Text(description).fontSize(12).lineHeight(18).fontColor($r('app.color.text_secondary')).width('100%')
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
        if (detail.length > 0) Text(detail).fontSize(12).fontColor($r('app.color.text_muted'))
        WorkbenchIcon({ name: 'chevron-right', iconSize: 16 })
      }.width('100%').padding({ left: 14, right: 12, top: 14, bottom: 14 })
    }.id(id).width('100%').constraintSize({ minHeight: 64 }).padding(0).borderRadius(10)
      .backgroundColor($r('app.color.raised_background')).accessibilityText(title).onClick(action)
  }

  @Builder
  private settingsOverview() {
    Column({ space: 10 }) {
      Text('工作区').fontSize(12).fontColor($r('app.color.text_muted')).width('100%')
      this.settingsRow('settings-connections', 'server', 'SSH 连接', '管理远程机器与连接配置',
        this.configuredHosts().length + ' 台', (): void => this.openSettingsPage('connections'))
      this.settingsRow('settings-credentials', 'shield', '密钥与密码', '生成、导入与管理登录凭据',
        this.credentials.length + ' 项', (): void => this.openSettingsPage('credentials'))
      this.settingsRow('settings-accounts', 'agent', '模型与账号', '统一管理模型服务和 API Key',
        this.agentAccounts.length + ' 项', (): void => this.openSettingsPage('accounts'))
      this.settingsRow('settings-terminal', 'terminal', '终端外观', '字体、图标与字号', '', (): void => this.openSettingsPage('terminal'))
      this.settingsRow('settings-plugins', 'settings', '内置插件', '查看随远端组件提供的能力', '', (): void => this.openSettingsPage('plugins'))
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private connectionSettings() {
    Column({ space: 10 }) {
      if (this.configuredHosts().length === 0) {
        Column({ space: 6 }) {
          Text('还没有 SSH 连接').fontSize(13).fontColor($r('app.color.text_primary'))
          Text('添加机器后，可在项目中绑定它的远程目录。').fontSize(12).lineHeight(18)
            .fontColor($r('app.color.text_secondary'))
        }.id('settings-hosts-empty').width('100%').padding(14).alignItems(HorizontalAlign.Start)
          .borderRadius(8).backgroundColor($r('app.color.raised_background'))
      }
      ForEach(this.configuredHosts(), (host: HostProfile) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 10 }) {
            WorkbenchIcon({ name: 'server', iconSize: 19 })
            Column({ space: 4 }) {
              Text(host.name).fontSize(14).fontColor($r('app.color.text_primary')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
              Text(host.username + '@' + host.hostname + ':' + host.port.toString())
                .fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            Text('已保存').fontSize(10).fontColor($r('app.color.text_muted'))
            WorkbenchIcon({ name: 'chevron-right', iconSize: 14 })
          }.width('100%').padding(12)
        }.id('settings-host-' + host.id).width('100%').constraintSize({ minHeight: 60 }).padding(0).borderRadius(8)
          .backgroundColor($r('app.color.raised_background')).accessibilityText('编辑连接 ' + host.name)
          .onClick(() => this.openHost(host))
      }, (host: HostProfile) => host.id)
      Text('连接配置在这里管理。进入项目终端后进行指纹确认和身份认证。').fontSize(11).lineHeight(17)
        .fontColor($r('app.color.text_muted')).width('100%')
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private settingsPage() {
    Row() {
      if (settingsUseSplit(this.viewportWidth)) {
        SettingsSidebar({ selected: settingsCategory(this.settingsPages), hostCount: this.configuredHosts().length,
          credentialCount: this.credentials.length, accountCount: this.agentAccounts.length, onSelect: (category: SettingsCategory) => this.selectSettingsCategory(category),
          onExit: () => this.exitSettings() })
          .width(settingsSidebarWidth(this.viewportWidth)).height('100%').enabled(!this.hostDeleteBusy)
      }
      // Keep a single detail subtree: changing width must not remount editors or discard drafts.
      Column() {
        if (this.activeSettingsPage() === 'credentials') {
          CredentialsPage({ hosts: this.configuredHosts(), viewportWidth: this.settingsDetailWidth(), backRequest: this.credentialsBack,
            rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.credentialsLeaveRequest,
            selectionMode: this.credentialSelectionMode, selectionKind: this.credentialSelectionKind,
            onEditorState: (state: EditorStatus) => { this.credentialsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.finishPendingNavigation(), onLeaveCancelled: (_id: number) => this.cancelPendingNavigation(),
            onSelected: (credential: CredentialInfo) => this.selectCredentialFromManager(credential),
            onClose: () => this.returnFromSettingsPage(), onChanged: () => { this.refreshCredentials(); },
            onDeleted: (id: string) => this.credentialDeleted(id) })
        } else if (this.activeSettingsPage() === 'accounts') {
          AgentAccountsPage({ viewportWidth: this.settingsDetailWidth(), backRequest: this.accountsBack,
            rootBackVisible: this.settingsDetailBackVisible(), leaveRequest: this.accountsLeaveRequest,
            onEditorState: (state: EditorStatus) => { this.accountsEditorState = state; },
            onLeaveAllowed: (_id: number) => this.finishPendingNavigation(), onLeaveCancelled: (_id: number) => this.cancelPendingNavigation(),
            onClose: () => this.returnFromSettingsPage(), onChanged: () => { this.refreshAgentAccounts(); },
            onVerify: (account: AgentAccountInfo) => this.verifyAgentAccount(account) })
        } else if (this.activeSettingsPage() === 'terminal') {
          TerminalAppearancePage({ preferences: this.terminalPreferences, viewportWidth: this.settingsDetailWidth(),
            rootBackVisible: this.settingsDetailBackVisible(), onChange: (value: TerminalPreferences) => this.saveTerminalPreferences(value),
            onClose: () => this.returnFromSettingsPage() })
        } else this.settingsDetailPage()
      }.id('settings-detail').layoutWeight(1).height('100%')
    }.id('settings-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  @Builder
  private settingsDetailPage() {
    Column() {
      Row({ space: 4 }) {
        if (this.settingsDetailBackVisible()) {
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
            .id('settings-page-back').width(44).height(44).padding(0).borderRadius(0)
            .backgroundColor(Color.Transparent).accessibilityText(this.settingsBackLabel())
            .enabled(!this.hostDeleteBusy)
            .onClick(() => this.returnFromSettingsPage())
        }
        Text(this.settingsPageTitle()).fontSize(17).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).layoutWeight(1)
          .padding({ left: this.settingsDetailBackVisible() ? 0 : 16 })
        if (this.activeSettingsPage() === 'connections') {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 4 }) {
              WorkbenchIcon({ name: 'plus', iconSize: 17 })
              Text('添加').fontSize(13).fontColor($r('app.color.text_primary'))
            }
          }.id('settings-add-host').height(44).padding({ left: 12, right: 12 }).borderRadius(0)
            .backgroundColor(Color.Transparent).accessibilityText('添加 SSH 连接').onClick(() => this.openHost())
        }
        if (this.activeSettingsPage() === 'host' && this.editingHostId && !this.hostDeleteConfirm) {
          Button({ type: ButtonType.Normal }) {
            ActionLabel({ label: '删除', icon: 'trash', color: $r('app.color.error_color'), textSize: 13 })
          }.accessibilityText('删除').id('host-delete').height(44).fontSize(13)
            .padding({ left: 16, right: 16 }).backgroundColor(Color.Transparent).fontColor($r('app.color.error_color'))
            .accessibilityText('删除已保存的连接').onClick(() => this.requestHostRemoval())
        }
      }.height(44).width('100%').padding({ right: 4 })
        .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else if (this.activeSettingsPage() === 'plugins') this.builtinPlugins()
          else if (this.hostDeleteConfirm) this.hostRemovalConfirmation()
          else this.hostForm()
        }.width(Math.min(680, this.settingsDetailWidth()))
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  @Builder
  private manageCredentialsMenuLabel() {
    ActionLabel({ label: '管理凭据', icon: 'key', textSize: 16, iconSize: 18 }).height(44)
  }

  @Builder
  private credentialMenu() {
    Menu() {
      MenuItem({ content: '每次连接时输入' }).onClick(() => { this.formCredentialId = ''; })
      ForEach(this.credentials.filter((item: CredentialInfo) => item.kind === this.formAuth), (item: CredentialInfo) => {
        MenuItem({ content: item.name }).onClick(() => { this.formCredentialId = item.id; })
      }, (item: CredentialInfo) => item.id)
      MenuItem(this.manageCredentialsMenuLabel).accessibilityText('管理密钥与密码').onClick(() => {
        this.clearCredentialReturn(); this.credentialSelectionMode = true; this.credentialSelectionKind = this.formAuth; this.openSettingsPage('credentials');
      })
    }
  }

  @Builder
  private hostRemovalConfirmation() {
    Column({ space: 16 }) {
      Text('删除「' + (this.hosts.find((host: HostProfile) => host.id === this.editingHostId)?.name ?? '') + '」？')
        .fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text(this.hostRemovalDescription()).id('host-delete-impact').fontSize(14).lineHeight(22).fontColor($r('app.color.text_primary'))
      Text('密钥、密码和远程文件会保留。使用其他机器请新建项目，原会话仍保留历史记录。')
        .fontSize(13).lineHeight(21).fontColor($r('app.color.text_secondary'))
      if (this.formError) Text(this.formError).fontSize(13).fontColor($r('app.color.error_color'))
      Row({ space: 12 }) {
        Button('取消', { type: ButtonType.Normal }).id('host-delete-cancel').height(44).layoutWeight(1).borderRadius(8)
          .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background')).enabled(!this.hostDeleteBusy)
          .onClick(() => { this.hostDeleteConfirm = false; this.formError = ''; })
        Button(this.hostDeleteBusy ? '正在删除…' : '确认删除', { type: ButtonType.Normal }).id('host-delete-confirm')
          .height(44).layoutWeight(1).borderRadius(8).fontColor($r('app.color.error_color'))
          .backgroundColor($r('app.color.raised_background')).enabled(!this.hostDeleteBusy).onClick(() => this.deleteSavedHost())
      }.width('100%')
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private hostForm() {
    Column({ space: 12 }) {
      this.field('名称', this.formName, '例如 Mac mini', (value: string) => { this.formName = value; })
      this.field('主机地址', this.formAddress, 'IP 地址或域名', (value: string) => { this.formAddress = value; })
      this.field('用户名', this.formUser, '例如 dev', (value: string) => { this.formUser = value; })
      this.field('端口', this.formPort, '22', (value: string) => { this.formPort = value; })
      Text('认证方式').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Row({ space: 8 }) {
        Button('SSH 密钥', { type: ButtonType.Normal }).height(44).fontSize(13).layoutWeight(1)
          .fontColor($r('app.color.text_primary')).backgroundColor(this.formAuth === 'privateKey' ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { if (this.formAuth !== 'privateKey') this.formCredentialId = ''; this.formAuth = 'privateKey'; })
        Button('密码', { type: ButtonType.Normal }).height(44).fontSize(13).layoutWeight(1)
          .fontColor($r('app.color.text_primary')).backgroundColor(this.formAuth === 'password' ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { if (this.formAuth !== 'password') this.formCredentialId = ''; this.formAuth = 'password'; })
      }
      Text('登录凭据').fontSize(12).fontColor($r('app.color.text_secondary'))
      Button({ type: ButtonType.Normal }) {
        Row() {
          Text(this.formCredentialId ? (this.credentials.find((item: CredentialInfo) => item.id === this.formCredentialId)?.name ?? '凭据不可用，请重新选择') : '每次连接时输入')
            .fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          WorkbenchIcon({ name: 'chevron-down', iconSize: 16 })
        }.width('100%')
      }.id('host-credential-select').height(44).width('100%').padding({ left: 12, right: 12 }).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).bindMenu(this.credentialMenu)
      Text('连接验证主机指纹后使用所选凭据。凭据加密保存在本机，连接配置只记录绑定关系。')
        .fontSize(12).lineHeight(19).fontColor($r('app.color.text_secondary'))
      if (this.formError) Text(this.formError).fontSize(12).fontColor($r('app.color.error_color'))
      Button({ type: ButtonType.Normal }) {
        ActionLabel({ label: '测试连接', icon: 'terminal', color: $r('app.color.text_primary'), textSize: 13 })
      }.accessibilityText('连接测试 · 打开终端').id('host-test').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.openConnectionPage())
      Button('保存连接', { type: ButtonType.Normal }).id('host-save').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content')).onClick(() => this.saveHost())
    }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private newProjectMenuLabel() { ActionLabel({ label: '新建项目', icon: 'plus', textSize: 16, iconSize: 18 }) }

  @Builder
  private newTaskProjectsMenu() {
    Menu() {
      ForEach(this.projects.filter((project: ProjectProfile) => !project.isDemo && !project.archived), (project: ProjectProfile) => {
        MenuItem({ content: project.name }).onClick(() => this.selectNewProject(project.id))
      }, (project: ProjectProfile) => project.id)
      MenuItem(this.newProjectMenuLabel).accessibilityText('新建项目').onClick(() => this.openProject(undefined, true))
    }
  }

  @Builder
  private newTaskForm() {
    Column({ space: 8 }) {
      Text('项目').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text(this.selectedProject()?.name ?? '选择项目').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          WorkbenchIcon({ name: 'chevron-down', iconSize: 14 })
        }.width('100%').padding(10)
      }.id('new-task-project').width('100%').height(44).padding(0).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).bindMenu(this.newTaskProjectsMenu)
      Row({ space: 8 }) {
        WorkbenchIcon({ name: 'server', iconSize: 16 })
        Column({ space: 3 }) {
          Text(this.projectHostLabel(this.selectedProject())).fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
            .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.selectedProject()?.locations[0]?.directory ?? '尚未配置工作目录').fontSize(12)
            .fontColor($r('app.color.text_muted')).width('100%').maxLines(2).wordBreak(WordBreak.BREAK_ALL)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      }.id('new-task-project-address').width('100%').padding({ top: 4, bottom: 4 })
      if (this.selectedProject()?.locations.length === 0) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '配置项目', icon: 'edit', color: $r('app.color.text_primary'), textSize: 13 })
        }.id('new-task-configure-project').height(44).onClick(() => this.openProject(this.selectedProject(), true))
      } else if (!this.newTaskLocation()) {
        Text('项目连接已移除，历史会话仍保留。可从项目菜单新建项目。').fontSize(12)
          .fontColor($r('app.color.text_secondary')).width('100%')
      }
      TextInput({ text: this.newPrompt, placeholder: '会话名称（可选）' }).id('new-task-prompt').width('100%').height(44).fontSize(14)
        .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
        .onChange((value: string) => { this.newPrompt = value; })
      if (this.formError) Text(this.formError).fontSize(12).fontColor($r('app.color.error_color'))
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  @Builder
  private dialog() {
    Column() {
      Row() {
        Text('语音输入')
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close' }) }
          .id('dialog-close').width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
          .accessibilityText('关闭并返回上一层').onClick(() => this.closeOverlay())
      }.height(48).width('100%').padding({ left: 16, right: 4 })
      Scroll(this.dialogScroller) {
        Column() {
          Column({ space: 16 }) {
            WorkbenchIcon({ name: 'mic', iconSize: 32 })
            Text(this.voiceStatus).fontSize(14).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
            if (this.voiceBusy) Text(`${this.voiceSeconds} 秒`).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text('普通话 · 系统识别，转成文字并保存为本机草稿').fontSize(12)
              .fontColor($r('app.color.text_secondary')).textAlign(TextAlign.Center)
            Row({ space: 12 }) {
              Button('取消', { type: ButtonType.Normal }).height(44).layoutWeight(1)
                .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary'))
                .onClick(() => this.closeOverlay())
              if (this.voiceBusy) {
                Button('完成转写', { type: ButtonType.Normal }).height(44).layoutWeight(1)
                  .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content'))
                  .enabled(this.voiceStatus === '正在聆听').onClick(() => { this.finishVoice(); })
              } else {
                Button({ type: ButtonType.Normal }) {
                  ActionLabel({ label: '重试', icon: 'refresh', color: $r('app.color.accent_content'), textSize: 13 })
                }.accessibilityText('重试').height(44).layoutWeight(1)
                  .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content'))
                  .onClick(() => { this.startVoice(); })
              }
            }.width('100%')
          }.width('100%').padding(24)
        }
      }.width('100%').constraintSize({ maxHeight: '80%' }).scrollBar(BarState.Auto)
    }.id('workbench-dialog').width(Math.min(440, this.viewportWidth - 24)).constraintSize({ maxHeight: '94%' })
      .borderRadius(14).backgroundColor($r('app.color.panel_background')).clip(true)
  }

  @Builder
  private navigationGuardBar() {
    if (this.leaveConfirm) {
      Column({ space: 4 }) {
        Text('还有未保存的修改，是否放弃后离开？').fontSize(13).fontColor($r('app.color.text_primary'))
        Column({ space: 4 }) {
          Button('继续编辑', { type: ButtonType.Normal }).height(44).width('100%').fontSize(13).onClick(() => this.cancelPendingNavigation())
          Button('放弃修改', { type: ButtonType.Normal }).height(44).width('100%').fontSize(13).onClick(() => this.finishPendingNavigation())
        }.width('100%')
      }.width('100%').padding(12).backgroundColor($r('app.color.raised_background'))
    }
  }

  @Builder
  private projectPage() {
    Column() {
      Row() {
        this.iconButton('chevron-left', '返回项目管理', () => this.closeProjectPage())
        Text('项目设置').fontSize(16).fontColor($r('app.color.text_primary')).layoutWeight(1)
      }.width('100%').height(44)
      if (this.formError) Text(this.formError).fontSize(13).fontColor($r('app.color.error_color')).padding(12)
      if (this.configuredHosts().length === 0) {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '添加连接', icon: 'plus', color: $r('app.color.accent_content'), textSize: 13 })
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
          if (this.formError) Text(this.formError).fontSize(13).fontColor($r('app.color.error_color')).padding(16)
          if (this.configuredHosts().length === 0) {
            Button('添加 SSH 连接', { type: ButtonType.Normal }).id('creation-add-connection').height(44)
              .fontColor($r('app.color.text_primary')).backgroundColor(Color.Transparent)
              .onClick(() => this.addConnectionFromWorkspace())
          }
          ProjectEditor({ project: this.projectDraft, initialHostId: this.projectInitialHostId, hosts: this.configuredHosts(),
            compact: creationDialogSize(this.viewportWidth, this.viewportHeight, true).width < 360,
            saving: this.projectSaving, showSaveButton: false, saveRequest: this.projectSaveRequest,
            leaveRequest: this.projectLeaveRequest, onEditorState: (state: EditorStatus) => { this.projectEditorState = state; },
            onLeaveAllowed: (_id: number) => this.finishPendingNavigation(), onLeaveCancelled: (_id: number) => this.cancelPendingNavigation(),
            onValidationError: () => { setTimeout((): void => this.projectScroller.scrollEdge(Edge.Bottom), 0); },
            onSave: (project: ProjectProfile) => this.saveProject(project) }).width('100%')
        }.width('100%')
      }.id('creation-project-content').width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(3)
    } else {
      Scroll(this.newSessionScroller) {
        Column({ space: 0 }) {
          this.navigationGuardBar()
          Column() { this.newTaskForm() }.width('100%').enabled(!this.leaveConfirm)
        }.width('100%')
      }.id('creation-session-content').width('100%').height('100%').align(Alignment.TopStart).scrollBar(BarState.Auto).scrollBarWidth(3)
    }
  }

  @Builder
  private creationFooter() {
    Row({ space: 10 }) {
      Button(this.projectPageOpen && this.projectReturnSession !== undefined ? '返回' : '取消', { type: ButtonType.Normal })
        .id('creation-dialog-cancel').height(44).width(88).borderRadius(8).fontSize(14)
        .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
        .enabled(!this.projectSaving && !this.projectExitPending).onClick(() => this.closeCreationDialog())
      if (this.projectPageOpen) {
        Button(this.projectSaving ? '正在保存…' : '保存项目', { type: ButtonType.Normal })
          .id('creation-project-save').height(44).layoutWeight(1).borderRadius(8).fontSize(14)
          .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content'))
          .enabled(!this.projectSaving && !this.projectExitPending).onClick(() => { this.projectSaveRequest += 1; })
      } else {
        Button({ type: ButtonType.Normal }) {
          ActionLabel({ label: '创建会话', icon: 'plus', color: $r('app.color.accent_content'), textSize: 14 })
        }.id('new-task-create').height(44).layoutWeight(1).borderRadius(8)
          .backgroundColor($r('app.color.accent_color')).enabled(!this.leaveConfirm && this.newTaskLocation() !== undefined)
          .accessibilityText('创建会话并打开 SSH 终端').onClick(() => this.createTask())
      }
    }.width('100%').padding(12).border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private creationModal() {
    CreationDialog({ title: this.projectPageOpen ? (this.projects.some((project: ProjectProfile) => project.id === this.projectDraft.id) ? '项目设置' : '新建项目') : '新建会话',
      dialogWidth: creationDialogSize(this.viewportWidth, this.viewportHeight, this.projectPageOpen).width,
      dialogHeight: creationDialogSize(this.viewportWidth, this.viewportHeight, this.projectPageOpen).height,
      back: this.projectPageOpen && this.projectReturnSession !== undefined, busy: this.projectSaving || this.projectExitPending,
      body: (): void => { this.creationBody(); }, footer: (): void => { this.creationFooter(); },
      onDismiss: () => this.closeCreationDialog() })
  }

  @Builder
  private historyPage() {
    SessionManagementPage({ kind: this.managedKind, name: this.managedName, archived: this.managedArchived(),
      projectName: this.managedTask()?.project ?? '', hostName: this.managedHostLabel(), directory: this.managedDirectory(),
      onInsertDirectory: () => this.insertManagedDirectory(),
      busy: this.managementBusy, error: this.managementError, deleteConfirm: this.historyDeleteConfirm,
      onName: (value: string) => { this.managedName = value; }, onSave: () => this.manageHistory('save'),
      onToggleArchive: () => this.navigateSafely(() => { this.manageHistory('archive'); }),
      onEditProject: () => this.openProject(this.projects.find((item: ProjectProfile) => item.id === this.managedId)),
      onRequestDelete: () => { this.historyDeleteConfirm = true; }, onCancelDelete: () => { this.historyDeleteConfirm = false; },
      onDelete: () => this.manageHistory('delete'), onBack: () => this.closeManagement() })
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
        onStateChanged: (id: string, state: TerminalState) => { if (id === this.connectionSessionId) this.connectionReady = state.phase === 'ready'; },
        onManageCredentials: (id: string, generation: number) => this.openCredentialsForTerminal(id, generation) })
        .width('100%').layoutWeight(1)
    }.id('connection-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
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
                  ActionLabel({ label: '重新读取', icon: 'refresh', color: $r('app.color.accent_content'), textSize: 13 })
                }.accessibilityText('重试读取').height(44).onClick(() => this.restore())
              } else {
                LoadingProgress().width(32).height(32)
                Text('正在打开工作台').fontSize(13).fontColor($r('app.color.text_secondary'))
              }
            }.padding(24)
          } else if (this.selectedTaskId && this.tasks.length > 0 && this.hosts.length > 0) this.workbench()
          else this.emptyWorkspace()
        }.layoutWeight(1).height('100%')
      }.id('workbench-surface').width('100%').height('100%')
        .enabled(!this.creationDialogOpen()).accessibilityLevel(this.creationDialogOpen() ? 'no-hide-descendants' : 'auto')
        .visibility(this.settingsPages.length > 0 || this.setupOpen || this.connectionOpen ? Visibility.Hidden : Visibility.Visible)
      if (this.taskDrawerVisible()) {
        Column().id('drawer-dismiss').width('100%').height('100%').backgroundColor('#66000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).onClick(() => this.closeProjectNavigation())
      }
      if (this.ready) {
        // One sidebar instance moves between docked and overlay placement, retaining form state on folding.
        Row() { this.taskDrawer() }.width(this.projectDrawerWidth()).height('100%')
          .position({ x: 0, y: 0 }).alignItems(VerticalAlign.Top)
          .enabled(!this.creationDialogOpen()).accessibilityLevel(this.creationDialogOpen() ? 'no-hide-descendants' : 'auto')
          .visibility(this.pinnedProjectsVisible() || this.taskDrawerVisible() ? Visibility.Visible : Visibility.Hidden)
      }
      if (this.settingsPages.length > 0 && !this.connectionOpen) this.settingsPage()
      if (this.setupOpen) {
        SetupPane({ draft: this.setupDraft, hosts: this.configuredHosts(), viewportWidth: this.viewportWidth, error: this.setupError,
          credentials: this.credentials, selectedCredentialId: this.setupCredentialId, onCredential: (id: string) => { this.setupCredentialId = id; },
          onChange: (field: string, value: string) => this.updateSetup(field, value), onHost: (id: string) => this.selectSetupHost(id),
          onNext: () => this.nextSetup(), onBack: () => this.setupBack(), onLater: () => this.pauseSetup() }).enabled(!this.setupSaving)
      }
      if (this.connectionOpen) this.directConnectionPage()
      if (this.activeOverlay === 'voice') {
        Column().id('dialog-dismiss').width('100%').height('100%').backgroundColor('#66000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM]).onClick(() => this.closeOverlay())
        this.dialog()
      }
      Column() { if (!this.sidebarFormOpen() && !this.creationDialogOpen()) this.navigationGuardBar() }.width('100%').height('100%').justifyContent(FlexAlign.Start)
        .hitTestBehavior(this.leaveConfirm && !this.sidebarFormOpen() && !this.creationDialogOpen() ? HitTestMode.Default : HitTestMode.None)
      if (this.creationDialogOpen()) {
        Column().id('creation-dialog-scrim').width('100%').height('100%').backgroundColor('#80000000')
          .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
          .onClick(() => this.closeCreationDialog())
        this.creationModal()
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
      .onAreaChange((_old: Area, area: Area) => {
        this.updateViewportWidth(Number(area.width));
        const height = Number(area.height);
        if (Number.isFinite(height) && height > 0) this.viewportHeight = height;
      })
  }
}
