import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { inputMethod } from '@kit.IMEKit';
import { HostProfile, parseHostProfile } from '../model/HostProfile';
import { hostRemovalImpact, removeSavedHost } from '../model/HostRemoval';
import {
  TaskSession, ProjectWorkspace, ProjectProfile, ProjectLocation, ToolKind, ToolSession, PersistedWorkbench,
  newProject, newProjectTask, newWorkspace, workspaceKey, addTool, activateTool, removeTool, TERMINAL_GROUP_ID, rememberedTerminalId
} from '../model/WorkbenchModels';
import { WorkbenchStore } from '../service/WorkbenchStore';
import { VoiceInputService } from '../service/VoiceInputService';
import { ConversationPane } from '../components/ConversationPane';
import { TerminalPane } from '../components/TerminalPane';
import { ToolWorkspacePane } from '../components/ToolWorkspacePane';
import { WorkbenchIcon } from '../components/WorkbenchIcon';
import { ProjectEditor } from '../components/ProjectEditor';
import { SshRuntime } from '../service/ssh/SshRuntime';
import { CredentialRuntime } from '../service/credentials/CredentialRuntime';
import { CredentialInfo } from '../model/Credential';
import { CredentialsPage } from '../components/CredentialsPage';
import { SettingsSidebar } from '../components/SettingsSidebar';
import { WelcomePane } from '../components/WelcomePane';
import { SetupPane } from '../components/SetupPane';
import { SetupDraft, emptySetup, cleanSetup, setupHostError, setupDirectoryError, finishSetup } from '../model/Onboarding';

import { canSplitWorkbench, workbenchPaneMode } from '../model/WorkbenchLayout';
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
  @State private projectDraft: ProjectProfile = newProject('新项目', false);
  @State private newProjectId: string = '';
  @State private newLocationId: string = '';
  private createAfterProject: boolean = false;
  @State private workspaces: ProjectWorkspace[] = [];
  @State private selectedTaskId: string = '';
  @State private ready: boolean = false;
  @State private viewportWidth: number = 700;
  @State private toolsOpen: boolean = false;
  @State private wideToolsMaximized: boolean = false;
  @State private headerHidden: boolean = false;
  @State private railCollapsed: boolean = true;
  @State private railHidden: boolean = false;
  @State private splitRatio: number = 0.52;
  @State private activeOverlay: Overlay = '';
  @State private overlayParents: Overlay[] = [];
  @State private settingsPages: SettingsPageRoute[] = [];
  @State private connectionOpen: boolean = false;
  @State private connectionHost: HostProfile = { id: '', name: '', hostname: '', port: 22, username: '', authentication: 'password' };
  private connectionSessionId: string = '';
  @State private startPageOpen: boolean = false;
  @State private setupOpen: boolean = false;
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
  private store?: WorkbenchStore;
  private voice?: VoiceInputService;
  private voiceTimer: number = -1;
  private voiceTaskId: string = '';
  private saveTimer: number = -1;
  private dragStart: number = 0;
  private dialogScroller: Scroller = new Scroller();
  private settingsScroller: Scroller = new Scroller();
  private saveErrorShown: boolean = false;
  private previousRealTaskId: string = '';

  aboutToAppear(): void {
    this.restore();
  }

  aboutToDisappear(): void {
    this.cancelVoice();
    if (this.saveTimer !== -1) clearTimeout(this.saveTimer);
    this.persist();
    SshRuntime.manager().dispose();
  }

  private onForegroundChanged(): void {
    if (!this.workbenchForeground) {
      if (this.activeOverlay === 'voice') this.closeOverlay();
      this.persist();
    }
  }

  onBackPress(): boolean {
    if (this.hostDeleteBusy) return true;
    if (this.hostDeleteConfirm) { this.hostDeleteConfirm = false; this.formError = ''; return true; }
    if (this.connectionOpen) { this.closeConnectionPage(); return true; }
    if (this.activeSettingsPage() === 'credentials') { this.credentialsBack += 1; return true; }
    if (this.setupOpen) { this.setupBack(); return true; }
    if (this.settingsPages.length > 0) { this.returnFromSettingsPage(); return true; }
    if (this.activeOverlay !== '') { this.closeOverlay(); return true; }
    if (this.startPageOpen) { this.startPageOpen = false; return true; }
    // System edge-back dismisses the workspace at every width, after transient surfaces.
    if (this.toolsOpen) {
      this.returnToChat(); return true;
    }
    return false;
  }

  private async restore(): Promise<void> {
    SshRuntime.configure(this.getUIContext().getHostContext() as common.UIAbilityContext);
    this.refreshCredentials();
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
      this.toolsOpen = true;
      const savedSetup = cleanSetup(data.setupDraft);
      if (savedSetup) { this.setupDraft = savedSetup; this.setupPending = true; }
    } catch {
      this.toast('本地数据暂时无法读取，请稍后重试');
    }
    this.ready = true;
  }

  private snapshot(): PersistedWorkbench {
    return { version: 2, hosts: this.hosts, projects: this.projects, tasks: this.tasks, workspaces: this.workspaces,
      selectedTaskId: this.selectedTaskId, setupDraft: this.setupPending ? this.setupDraft : undefined };
  }

  private persist(): void {
    // Backgrounding during restore must never overwrite an existing snapshot with the initial empty arrays.
    if (!this.ready || this.hostDeleteBusy) return;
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
    return this.activeOverlay === 'tasks' || this.overlayParents.includes('tasks');
  }

  private dismissKeyboard(): void {
    try {
      this.getUIContext().getFocusController().clearFocus();
      inputMethod.getController().stopInputSession().catch(() => {});
    } catch (_) {}
  }

  private openTaskDrawer(): void {
    this.dismissKeyboard();
    this.dismissOverlays();
    this.startPageOpen = false;
    this.openOverlay('tasks');
  }

  private showStartPage(): void {
    this.hostDeleteConfirm = false;
    this.dismissKeyboard(); this.settingsPages = []; this.dismissOverlays();
    this.startPageOpen = this.selectedTaskId !== '';
  }

  private setupProgressLabel(): string {
    const step = this.setupDraft.step;
    return step === 1 ? '继续填写机器信息 · 输入已保存在本机' :
      (this.configuredHosts().find((host: HostProfile) => host.id === this.setupDraft.hostId)?.name ?? '机器') +
      ' · 待填写项目目录';
  }

  private beginSetup(): void {
    this.dismissKeyboard(); this.settingsPages = []; this.setupError = '';
    if (!this.setupPending) {
      this.setupDraft = emptySetup();
      if (this.configuredHosts().length === 1) {
        this.selectSetupHost(this.configuredHosts()[0].id);
        const next = cleanSetup(this.setupDraft)!; next.step = 2; this.setupDraft = next;
      }
    }
    if (this.setupDraft.hostId && !this.configuredHosts().some((host: HostProfile) => host.id === this.setupDraft.hostId)) {
      const next = cleanSetup(this.setupDraft)!; next.hostId = ''; next.step = 1; this.setupDraft = next;
    }
    if (this.setupDraft.step === 3) { const draft = cleanSetup(this.setupDraft)!; draft.step = 2; this.setupDraft = draft; }
    this.setupPending = true; this.setupOpen = true; this.persist();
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
    this.setupDraft = next; this.setupError = ''; this.saveSoon();
  }

  private pauseSetup(): void {
    this.dismissKeyboard(); this.setupOpen = false; this.setupError = '';
    const draft = this.setupDraft;
    if (draft.step === 1 && !draft.hostId && !draft.hostname.trim() && !draft.username.trim() &&
      draft.port === '22' && !draft.directory.trim() && !draft.prompt.trim()) this.setupPending = false;
    this.persist();
  }

  private setupBack(): void {
    this.dismissKeyboard();
    if (this.setupDraft.step === 1) { this.pauseSetup(); return; }
    const next = cleanSetup(this.setupDraft)!; next.step -= 1;
    this.setupDraft = next; this.setupError = ''; this.persist();
  }

  private nextSetup(): void {
    const next = cleanSetup(this.setupDraft)!;
    if (next.step === 1) {
      this.setupError = setupHostError(next); if (this.setupError) return;
      if (!next.hostId) {
        const existing = this.configuredHosts().find((host: HostProfile) => host.hostname === next.hostname.trim() &&
          host.username === next.username.trim() && host.port === Number(next.port));
        const host: HostProfile = existing ?? { id: 'host-' + Date.now().toString(), name: next.hostname.trim(),
          hostname: next.hostname.trim(), username: next.username.trim(), port: Number(next.port), authentication: 'privateKey', isDemo: false };
        if (!existing) this.hosts = this.hosts.concat([host]);
        next.hostId = host.id;
      }
      next.step = 2;
    } else {
      this.setupError = setupDirectoryError(next.directory); if (this.setupError) return;
      try {
        const existingPrompt = next.prompt;
        next.prompt = existingPrompt.trim() || 'SSH 终端';
        const result = finishSetup(this.snapshot(), next);
        result.tasks[0].draft = existingPrompt;
        this.hosts = result.hosts; this.projects = result.projects; this.tasks = result.tasks;
        this.workspaces = result.workspaces; this.selectedTaskId = result.selectedTaskId;
        this.setupPending = false; this.setupDraft = emptySetup(); this.setupOpen = false; this.startPageOpen = false;
        this.dismissKeyboard(); this.dismissOverlays(); this.toolsOpen = true; this.headerHidden = false; this.persist();
        this.openTool('terminal');
      } catch (error) { this.setupError = (error as Error).message; }
      return;
    }
    this.dismissKeyboard(); this.setupDraft = next; this.setupError = ''; this.persist();
  }

  private openSettings(): void {
    this.openSettingsPage('overview');
  }

  private openSettingsPage(page: SettingsPageRoute): void {
    this.hostDeleteConfirm = false;
    this.dismissKeyboard();
    this.settingsPages = adaptSettingsPages(openSettingsPage(this.settingsPages, page), this.viewportWidth);
    this.resetSettingsScroll();
  }

  private selectSettingsCategory(category: SettingsCategory): void {
    if (this.hostDeleteBusy) return;
    const next = selectSettingsCategory(this.settingsPages, category);
    if (next === this.settingsPages) return;
    this.hostDeleteConfirm = false;
    this.dismissKeyboard(); this.settingsPages = next; this.resetSettingsScroll();
  }

  private exitSettings(): void {
    if (this.hostDeleteBusy) return;
    this.hostDeleteConfirm = false; this.dismissKeyboard(); this.settingsPages = [];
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
        authentication: host.authentication, isDemo: host.isDemo, credentialId: host.credentialId === id ? undefined : host.credentialId };
    });
    if (this.formCredentialId === id) this.formCredentialId = '';
    this.persist();
  }

  private returnFromSettingsPage(): void {
    if (this.hostDeleteBusy) return;
    if (this.hostDeleteConfirm) { this.hostDeleteConfirm = false; this.formError = ''; return; }
    this.dismissKeyboard();
    this.settingsPages = backSettingsPage(this.settingsPages, this.viewportWidth);
    this.resetSettingsScroll();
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
    if (this.activeSettingsPage() === 'connections') return 'SSH 连接';
    if (this.activeSettingsPage() === 'host') return this.editingHostId ? '编辑连接' : '添加连接';
    return '设置';
  }

  private settingsBackLabel(): string {
    const parent = this.settingsPages[this.settingsPages.length - 2];
    if (parent === 'connections') return '返回 SSH 连接';
    if (parent === 'overview') return '返回设置';
    return this.taskDrawerVisible() ? '返回项目列表' : '返回工作台';
  }

  private configuredHosts(): HostProfile[] {
    return this.hosts.filter((host: HostProfile) => host.isDemo !== true);
  }

  private visibleHosts(): HostProfile[] {
    return this.configuredHosts();
  }

  private visibleTasks(): TaskSession[] {
    const hosts = this.visibleHosts();
    return this.tasks.filter((task: TaskSession) => hosts.some((host: HostProfile) => host.id === task.hostId));
  }

  private visibleProjects(): ProjectProfile[] {
    return this.projects.filter((project: ProjectProfile) => !project.isDemo);
  }

  private projectTasks(projectId: string): TaskSession[] {
    return this.visibleTasks().filter((task: TaskSession) => task.projectId === projectId);
  }

  private taskLocationLabel(task: TaskSession): string {
    const project = this.projects.find((item: ProjectProfile) => item.id === task.projectId);
    const location = project?.locations.find((item: ProjectLocation) => item.id === task.locationId);
    const host = this.hosts.find((item: HostProfile) => item.id === task.hostId);
    return (host?.name ?? '') + ' · ' + (location?.label ?? task.directory);
  }

  private toggleProject(id: string): void {
    this.collapsedProjectIds = this.collapsedProjectIds.includes(id) ?
      this.collapsedProjectIds.filter((item: string) => item !== id) : this.collapsedProjectIds.concat([id]);
  }

  private resetDialogScroll(): void {
    setTimeout(() => {
      if (this.activeOverlay !== '' && this.activeOverlay !== 'tasks' && this.activeOverlay !== 'voice') {
        this.dialogScroller.scrollTo({ xOffset: 0, yOffset: 0 });
      }
    }, 40);
  }

  private openProject(project?: ProjectProfile, createTaskAfter: boolean = false): void {
    this.dismissKeyboard();
    if (this.visibleHosts().length === 0) { this.beginSetup(); return; }
    this.projectDraft = project ?? newProject('新项目', false);
    this.createAfterProject = createTaskAfter; this.openOverlay('project'); this.resetDialogScroll();
  }

  private saveProject(project: ProjectProfile): void {
    this.projects = this.projects.some((item: ProjectProfile) => item.id === project.id) ?
      this.projects.map((item: ProjectProfile) => item.id === project.id ? project : item) : this.projects.concat([project]);
    this.tasks = this.tasks.map((item: TaskSession): TaskSession => {
      const task = this.copyTask(item);
      if (task.projectId === project.id) task.project = project.name;
      return task;
    });
    this.collapsedProjectIds = this.collapsedProjectIds.filter((id: string) => id !== project.id);
    this.dismissKeyboard(); this.persist();
    if (this.createAfterProject) {
      this.selectNewProject(project.id); this.formError = ''; this.openOverlay('new-task', true); this.resetDialogScroll();
    } else this.openOverlay('tasks');
  }

  private selectedProject(): ProjectProfile | undefined {
    return this.projects.find((project: ProjectProfile) => project.id === this.newProjectId);
  }

  private selectNewProject(id: string): void {
    this.newProjectId = id;
    const project = this.selectedProject();
    this.newLocationId = project?.defaultLocationId ?? '';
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
      directory: task.directory, agent: task.agent, status: task.status, draft: task.draft,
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

  private send(): void {
    this.toast('Agent 功能尚未接入，任务草稿已保存在本机。请先使用 SSH 终端。');
  }


  private openTool(kind: ToolKind, createNew: boolean = false): void {
    this.dismissKeyboard();
    const workspace = this.workspace();
    if (kind === 'terminal' && !createNew) {
      this.updateWorkspace(activateTool(workspace, TERMINAL_GROUP_ID)); this.toolsOpen = true;
      this.connectActiveTerminal(); return;
    }
    const existing = workspace.tabs.find((tab: ToolSession) => tab.kind === kind);
    if (existing && !createNew) this.selectTool(existing.id);
    else this.updateWorkspace(addTool(workspace, kind));
    this.toolsOpen = true;
    if (kind === 'terminal') this.connectActiveTerminal();
  }

  private connectActiveTerminal(): void {
    const workspace = this.workspace();
    const terminal = workspace.tabs.find((tab: ToolSession) => tab.id === workspace.activeTabId && tab.kind === 'terminal');
    if (terminal && SshRuntime.manager().state(terminal.id).phase === 'idle')
      SshRuntime.manager().connect(terminal.id, this.host(), workspace.directory);
  }

  private selectTool(id: string): void {
    this.dismissKeyboard(); this.updateWorkspace(activateTool(this.workspace(), id));
  }

  private closeTool(id: string): void {
    this.dismissKeyboard();
    SshRuntime.manager().close(id);
    this.updateWorkspace(removeTool(this.workspace(), id));
  }

  private commandInput(value: string): void {
    const workspace = this.workspace();
    const tabs = workspace.tabs.map((tab: ToolSession): ToolSession => ({ id: tab.id, kind: tab.kind,
      label: tab.label, input: tab.id === workspace.activeTabId ? value : tab.input,
      output: tab.output, filePath: tab.filePath }));
    this.updateWorkspace({ id: workspace.id, hostId: workspace.hostId, directory: workspace.directory,
      tabs, activeTabId: workspace.activeTabId, activeTerminalId: rememberedTerminalId(workspace) });
  }

  private isNarrow(): boolean { return !canSplitWorkbench(this.viewportWidth); }
  private chatVisible(): boolean {
    return workbenchPaneMode(this.viewportWidth, this.toolsOpen, this.wideToolsMaximized) !== 'tools';
  }
  private chatWidth(): number {
    if (!this.toolsOpen) return this.viewportWidth;
    return Math.max(260, Math.min(this.viewportWidth - 272, (this.viewportWidth - 12) * this.splitRatio));
  }
  private returnToChat(): void { this.dismissKeyboard(); this.toolsOpen = false; }

  private restoreWorkspace(): void { this.dismissKeyboard(); this.toolsOpen = true; }

  private toggleWorkspace(): void {
    if (this.toolsOpen) this.returnToChat(); else this.restoreWorkspace();
  }

  private openHost(host?: HostProfile): void {
    this.dismissKeyboard();
    this.editingHostId = host?.id ?? ''; this.formName = host?.name ?? '';
    this.formAddress = host?.hostname ?? ''; this.formUser = host?.username ?? '';
    this.formPort = host ? host.port.toString() : '22'; this.formAuth = host?.authentication ?? 'privateKey';
    this.formCredentialId = host?.credentialId ?? ''; this.refreshCredentials();
    this.formError = ''; this.openSettingsPage('host');
  }

  private hostFromForm(): HostProfile {
    return parseHostProfile({ name: this.formName, hostname: this.formAddress, username: this.formUser,
      port: this.formPort, authentication: this.formAuth, credentialId: this.formCredentialId }, this.editingHostId || 'host-' + Date.now());
  }

  private openConnectionPage(): void {
    try {
      this.connectionHost = this.hostFromForm(); this.formError = ''; this.dismissKeyboard();
      this.connectionSessionId = 'direct-' + Date.now(); this.connectionOpen = true;
      SshRuntime.manager().connect(this.connectionSessionId, this.connectionHost, '~/');
    } catch (error) { this.formError = (error as Error).message; }
  }

  private closeConnectionPage(): void {
    this.dismissKeyboard(); SshRuntime.manager().close(this.connectionSessionId); this.connectionOpen = false;
  }

  private saveHost(): void {
    let host: HostProfile;
    try { host = this.hostFromForm(); } catch (error) { this.formError = (error as Error).message; return; }
    const previous = this.hosts.find((item: HostProfile) => item.id === host.id);
    if (previous && (previous.hostname !== host.hostname || previous.port !== host.port || previous.username !== host.username)) {
      this.workspaces.filter((workspace: ProjectWorkspace) => workspace.hostId === host.id).forEach((workspace: ProjectWorkspace) => {
        workspace.tabs.forEach((tab: ToolSession) => { if (tab.kind === 'terminal') SshRuntime.manager().disconnect(tab.id); });
      });
    }
    this.hosts = this.editingHostId ? this.hosts.map((item: HostProfile) => item.id === host.id ? host : item) :
      this.hosts.concat([host]);
    this.dismissKeyboard();
    this.newHostId = host.id; this.returnFromSettingsPage(); this.persist();
    this.toast('连接配置已保存，可在项目终端中连接');
  }

  private requestHostRemoval(): void {
    this.dismissKeyboard(); this.formError = ''; this.hostDeleteConfirm = true; this.resetSettingsScroll();
  }

  private hostRemovalDescription(): string {
    const impact = hostRemovalImpact(this.snapshot(), this.editingHostId);
    if (impact.locationCount === 0 && impact.taskCount === 0 && impact.terminalIds.length === 0) {
      return '这份连接配置尚未关联项目或会话。';
    }
    return '将移除 ' + impact.locationCount + ' 个项目运行位置、' + impact.taskCount +
      ' 个本地会话及其记录，并关闭 ' + impact.terminalIds.length + ' 个终端标签。' +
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
    impact.terminalIds.forEach((id: string) => SshRuntime.manager().close(id));
    this.hosts = next.hosts; this.projects = next.projects; this.tasks = next.tasks; this.workspaces = next.workspaces;
    this.selectedTaskId = next.selectedTaskId;
    this.setupPending = next.setupDraft !== undefined; this.setupDraft = next.setupDraft ?? emptySetup();
    if (this.newHostId === this.editingHostId) this.newHostId = '';
    if (!this.tasks.some((task: TaskSession) => task.id === this.previousRealTaskId)) this.previousRealTaskId = '';
    this.projectDraft = this.projects.find((project: ProjectProfile) => project.id === this.projectDraft.id) ?? newProject('新项目', false);
    if (!this.projects.some((project: ProjectProfile) => project.locations.some((location: ProjectLocation) => location.id === this.newLocationId))) this.newLocationId = '';
    this.hostDeleteBusy = false; this.hostDeleteConfirm = false; this.editingHostId = '';
    this.returnFromSettingsPage(); this.toast('连接已删除');
  }

  private openNewTask(projectId: string = ''): void {
    this.dismissKeyboard();
    const projects = this.visibleProjects();
    this.newPrompt = '';
    if (projects.length === 0) { this.openProject(undefined, true); return; }
    const current = this.tasks.find((task: TaskSession) => task.id === this.selectedTaskId);
    const project = projects.find((item: ProjectProfile) => item.id === (projectId || current?.projectId)) ?? projects[0];
    this.selectNewProject(project.id); this.newPrompt = '';
    this.formError = ''; this.openOverlay('new-task'); this.resetDialogScroll();
  }

  private createTask(): void {
    const project = this.selectedProject();
    const location = project?.locations.find((item: ProjectLocation) => item.id === this.newLocationId);
    const host = this.hosts.find((item: HostProfile) => item.id === location?.hostId);
    if (!project || !location || !host) {
      this.formError = '请选择项目和运行位置'; return;
    }
    const task = newProjectTask(project, location, host, this.newPrompt.trim().slice(0, 28) || 'SSH 终端');
    task.draft = '';
    this.tasks = [task].concat(this.tasks); this.selectedTaskId = task.id;
    this.collapsedProjectIds = this.collapsedProjectIds.filter((id: string) => id !== project.id);
    if (!this.workspaces.some((item: ProjectWorkspace) => item.id === workspaceKey(host.id, location.directory))) {
      this.workspaces = this.workspaces.concat([newWorkspace(host.id, location.directory)]);
    }
    this.dismissKeyboard();
    this.dismissOverlays(); this.returnToChat(); this.headerHidden = false; this.persist();
    this.openTool('terminal');
  }

  @Builder
  private iconButton(name: string, label: string, action: () => void) {
    Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name }) }
      .width(44).height(44).padding(0).borderRadius(6)
      .backgroundColor(Color.Transparent).accessibilityText(label).onClick(action)
  }

  @Builder
  private topBar() {
    Row({ space: 2 }) {
      this.iconButton('panel-left', '切换任务', () => { this.openTaskDrawer(); })
      Column({ space: 1 }) {
        Text(this.task().title).fontSize(14).fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(`${this.task().project} · ${this.host().name}`)
          .fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
      }.layoutWeight(1).alignItems(HorizontalAlign.Start)
      if (this.toolsOpen && (this.isNarrow() || this.wideToolsMaximized)) {
        Button(this.isNarrow() ? '任务草稿' : '恢复分栏', { type: ButtonType.Normal }).id('workbench-restore-split')
          .height(44).fontSize(12).padding({ left: 6, right: 6 })
          .fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
          .onClick(() => {
            if (this.isNarrow()) this.returnToChat();
            else this.wideToolsMaximized = false;
          })
      } else {
        this.iconButton('panel-right', this.toolsOpen ? '收起工具' : '打开工具', () => { this.toolsOpen = !this.toolsOpen; })
      }
      this.iconButton('chevron-up', '隐藏顶部任务栏', () => { this.headerHidden = true; })
    }.width('100%').height(44).padding({ left: 2, right: 2 })
      .backgroundColor($r('app.color.header_background'))
      .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
  }

  @Builder
  private workbench() {
    Column() {
      if (!this.headerHidden) this.topBar()
      Row() {
        if (this.chatVisible()) {
          ConversationPane({ task: this.task(), host: this.host(), headerHidden: this.headerHidden, toolsOpen: this.toolsOpen,
            onDraft: (value: string) => this.setDraft(value), onSend: () => this.send(),
            onOpenTool: (kind: ToolKind) => this.openTool(kind),
            onRestoreHeader: () => { this.headerHidden = false; }, onToggleWorkspace: () => this.toggleWorkspace(), onOpenTasks: () => this.openTaskDrawer(),
            onVoice: () => { this.startVoice(); } })
            .id('workbench-chat-pane').width(this.chatWidth()).height('100%')
        }
        if (this.toolsOpen) {
          if (this.chatVisible()) {
            Column() { Column().width(3).height(36).borderRadius(2).backgroundColor($r('app.color.text_muted')) }
              .id('workbench-splitter').width(12).height('100%').justifyContent(FlexAlign.Center)
              .backgroundColor($r('app.color.panel_background')).accessibilityText('拖动调整对话与工具宽度')
              .gesture(PanGesture({ direction: PanDirection.Horizontal, distance: 1 })
                .onActionStart(() => { this.dragStart = this.chatWidth(); })
                .onActionUpdate((event: GestureEvent) => {
                  this.splitRatio = Math.max(260, Math.min(this.viewportWidth - 272, this.dragStart + event.offsetX)) / (this.viewportWidth - 12);
                }))
          }
          ToolWorkspacePane({ workspace: this.workspace(), task: this.task(), host: this.host(),
            railCollapsed: this.railCollapsed, railHidden: this.railHidden, headerHidden: this.headerHidden,
            chatVisible: this.chatVisible(), canSplit: !this.isNarrow(), onSelect: (id: string) => this.selectTool(id),
            onAdd: (kind: ToolKind) => this.openTool(kind, true), onClose: (id: string) => this.closeTool(id),
            onRailToggle: () => { this.railCollapsed = !this.railCollapsed; },
            onRailHidden: (hidden: boolean) => { this.railHidden = hidden; },
            onRestoreHeader: () => { this.headerHidden = false; }, onReturnChat: () => this.returnToChat(),
            onMaximize: () => { this.wideToolsMaximized = !this.wideToolsMaximized; },
            onCommandInput: (value: string) => this.commandInput(value) })
            .id('workbench-tools-pane').layoutWeight(1).height('100%')
        }
      }.width('100%').layoutWeight(1)
    }.width('100%').height('100%')
  }

  @Builder
  private welcome() {
    WelcomePane({ viewportWidth: this.viewportWidth, hasProgress: this.setupPending,
      hosts: this.configuredHosts(), progressLabel: this.setupProgressLabel(), canReturn: this.startPageOpen,
      onConnect: () => this.beginSetup(), onHost: (id: string) => {
        this.beginSetup(); this.selectSetupHost(id);
        const draft = cleanSetup(this.setupDraft)!; draft.step = 2; if (!draft.directory) draft.directory = '~/';
        this.setupDraft = draft; this.persist();
      }, onTasks: () => this.openTaskDrawer(), onReturn: () => { this.startPageOpen = false; } })
  }

  @Builder
  private projectGroup(project: ProjectProfile) {
    Column({ space: 2 }) {
      Row({ space: 0 }) {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 5 }) {
            WorkbenchIcon({ name: this.collapsedProjectIds.includes(project.id) ? 'chevron-right' : 'chevron-down', iconSize: 13 })
            Text(project.name).fontSize(13).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
              .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
            Text(this.projectTasks(project.id).length.toString()).fontSize(11).fontColor($r('app.color.text_muted'))
          }.width('100%')
        }.id('project-group-' + project.id).height(44).layoutWeight(1).padding({ left: 6, right: 4 })
          .backgroundColor(Color.Transparent).borderRadius(6).onClick(() => this.toggleProject(project.id))
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'plus', iconSize: 17 }) }
          .id('project-new-task-' + project.id).width(44).height(44).padding(0).borderRadius(6)
          .backgroundColor(Color.Transparent).accessibilityText('在 ' + project.name + ' 新建会话')
          .onClick(() => this.openNewTask(project.id))
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'more', iconSize: 17 }) }
          .id('project-options-' + project.id).width(44).height(44).padding(0).borderRadius(6)
          .backgroundColor(Color.Transparent).accessibilityText(project.name + ' 项目设置')
          .onClick(() => this.openProject(project))
      }.width('100%')
      if (!this.collapsedProjectIds.includes(project.id)) {
        if (this.projectTasks(project.id).length === 0) {
          Button('新建第一个会话', { type: ButtonType.Normal }).height(44).width('100%').fontSize(12)
            .fontColor($r('app.color.text_secondary')).backgroundColor(Color.Transparent)
            .onClick(() => this.openNewTask(project.id))
        }
        ForEach(this.projectTasks(project.id), (task: TaskSession) => {
              Button({ type: ButtonType.Normal }) {
                Column({ space: 5 }) {
                  Text(task.title).fontSize(14).fontColor($r('app.color.text_primary')).maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis }).width('100%')
                  Row({ space: 8 }) {
                    Text(this.taskLocationLabel(task)).fontSize(11).fontColor($r('app.color.text_secondary'))
                      .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
                  }.width('100%')
                }.alignItems(HorizontalAlign.Start).padding({ left: 12, right: 12, top: 10, bottom: 10 })
              }.id('task-session-' + task.id).width('100%').padding(0).borderRadius(8)
                .backgroundColor(task.id === this.selectedTaskId ? $r('app.color.raised_background') : Color.Transparent)
                .onClick(() => { this.selectedTaskId = task.id; this.dismissOverlays(); this.openTool('terminal'); this.saveSoon(); })

        }, (task: TaskSession) => task.id)
      }
    }.width('100%')
  }

  @Builder
  private taskDrawer() {
    Stack() {
      Column().width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.None)
      Column() {
        Row() {
          Text('项目').fontSize(16).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
          Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'plus' }) }
            .id('drawer-add').width(44).height(44).padding(0).borderRadius(6)
            .backgroundColor(Color.Transparent).accessibilityText('新建 Project').onClick(() => this.openProject())
          this.iconButton('close', '关闭任务列表', () => { this.dismissOverlays(); })
        }.width('100%').height(44).padding({ left: 18, right: 4 })
        Scroll() {
          Column({ space: 4 }) {
            if (this.visibleProjects().length === 0) {
              Button('创建第一个 Project', { type: ButtonType.Normal }).height(44).width('100%').fontSize(13)
                .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary')).onClick(() => this.openProject())
            }
            ForEach(this.visibleProjects(), (project: ProjectProfile) => { this.projectGroup(project) },
              (project: ProjectProfile) => project.id)

          }.width('100%').padding({ left: 8, right: 8, top: 4, bottom: 12 })
        }.layoutWeight(1).width('100%').align(Alignment.TopStart).scrollBar(BarState.Auto)
        Column() {
          Button({ type: ButtonType.Normal }) {
            Row({ space: 10 }) {
              WorkbenchIcon({ name: 'settings', iconSize: 18 })
              Text('设置').fontSize(13).fontColor($r('app.color.text_secondary')).layoutWeight(1)
            }.width('100%').padding({ left: 12, right: 12 })
          }.id('drawer-settings').height(44).width('100%').padding(0).borderRadius(8)
            .backgroundColor(Color.Transparent).accessibilityText('设置与 SSH 连接管理')
            .onClick(() => this.openSettings())
        }.width('100%').padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .border({ width: { top: 0.5 }, color: $r('app.color.divider_color') })
      }.width('100%').height('100%').backgroundColor($r('app.color.panel_background'))
    }.id('task-drawer').width(Math.min(296, this.viewportWidth - 32)).height('100%')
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
      this.settingsRow('settings-start-page', 'agent', '开始页', '查看起步引导，保留当前任务', '', () => this.showStartPage())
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
            Text('未连接').fontSize(10).fontColor($r('app.color.text_muted'))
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
          credentialCount: this.credentials.length, onSelect: (category: SettingsCategory) => this.selectSettingsCategory(category),
          onExit: () => this.exitSettings(), onStart: () => this.showStartPage() })
          .width(settingsSidebarWidth(this.viewportWidth)).height('100%').enabled(!this.hostDeleteBusy)
      }
      // Keep a single detail subtree: changing width must not remount editors or discard drafts.
      Column() {
        if (this.activeSettingsPage() === 'credentials') {
          CredentialsPage({ hosts: this.configuredHosts(), viewportWidth: this.settingsDetailWidth(), backRequest: this.credentialsBack,
            rootBackVisible: this.settingsDetailBackVisible(),
            onClose: () => this.returnFromSettingsPage(), onChanged: () => { this.refreshCredentials(); },
            onDeleted: (id: string) => this.credentialDeleted(id) })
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
          Button('删除', { type: ButtonType.Normal }).id('host-delete').height(44).fontSize(13)
            .padding({ left: 16, right: 16 }).backgroundColor(Color.Transparent).fontColor($r('app.color.error_color'))
            .accessibilityText('删除已保存的连接').onClick(() => this.requestHostRemoval())
        }
      }.height(44).width('100%').padding({ right: 4 })
        .border({ width: { bottom: 1 }, color: $r('app.color.divider_color') })
      Scroll(this.settingsScroller) {
        Column() {
          if (this.activeSettingsPage() === 'overview') this.settingsOverview()
          else if (this.activeSettingsPage() === 'connections') this.connectionSettings()
          else if (this.hostDeleteConfirm) this.hostRemovalConfirmation()
          else this.hostForm()
        }.width(Math.min(680, this.settingsDetailWidth()))
      }.width('100%').layoutWeight(1).align(Alignment.Top).scrollBar(BarState.Auto)
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
  }

  @Builder
  private credentialMenu() {
    Menu() {
      MenuItem({ content: '每次连接时输入' }).onClick(() => { this.formCredentialId = ''; })
      ForEach(this.credentials.filter((item: CredentialInfo) => item.kind === this.formAuth), (item: CredentialInfo) => {
        MenuItem({ content: item.name }).onClick(() => { this.formCredentialId = item.id; })
      }, (item: CredentialInfo) => item.id)
      MenuItem({ content: '管理密钥与密码…' }).onClick(() => this.openSettingsPage('credentials'))
    }
  }

  @Builder
  private hostRemovalConfirmation() {
    Column({ space: 16 }) {
      Text('删除「' + (this.hosts.find((host: HostProfile) => host.id === this.editingHostId)?.name ?? '') + '」？')
        .fontSize(18).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary'))
      Text(this.hostRemovalDescription()).id('host-delete-impact').fontSize(14).lineHeight(22).fontColor($r('app.color.text_primary'))
      Text('项目本身、其他连接的会话、密钥与密码会保留。不会删除远程机器上的文件。此操作无法撤销。')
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
      Button('连接测试 · 打开终端', { type: ButtonType.Normal }).id('host-test').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).fontColor($r('app.color.text_primary')).onClick(() => this.openConnectionPage())
      Button('保存连接', { type: ButtonType.Normal }).id('host-save').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content')).onClick(() => this.saveHost())
    }.padding(16).width('100%').alignItems(HorizontalAlign.Start)
  }

  @Builder
  private newTaskProjectsMenu() {
    Menu() {
      ForEach(this.visibleProjects(), (project: ProjectProfile) => {
        MenuItem({ content: project.name }).onClick(() => this.selectNewProject(project.id))
      }, (project: ProjectProfile) => project.id)
      MenuItem({ content: '新建 Project' }).onClick(() => this.openProject(undefined, true))
    }
  }

  @Builder
  private newTaskForm() {
    Column({ space: 8 }) {
      Text('Project').fontSize(12).fontColor($r('app.color.text_secondary')).width('100%')
      Button({ type: ButtonType.Normal }) {
        Row({ space: 8 }) {
          Text(this.selectedProject()?.name ?? '选择项目').fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          WorkbenchIcon({ name: 'chevron-down', iconSize: 14 })
        }.width('100%').padding(10)
      }.id('new-task-project').width('100%').height(44).padding(0).borderRadius(8)
        .backgroundColor($r('app.color.raised_background')).bindMenu(this.newTaskProjectsMenu)
      Row() {
        Text('运行位置').fontSize(12).fontColor($r('app.color.text_secondary')).layoutWeight(1)
        Button('管理位置', { type: ButtonType.Normal }).height(44).fontSize(12).padding({ left: 8, right: 8 })
          .backgroundColor(Color.Transparent).fontColor($r('app.color.text_secondary'))
          .onClick(() => this.openProject(this.selectedProject(), true))
      }.width('100%')
      ForEach(this.selectedProject()?.locations ?? [], (location: ProjectLocation) => {
        Button({ type: ButtonType.Normal }) {
          Row({ space: 8 }) {
            WorkbenchIcon({ name: 'server', iconSize: 17 })
            Column({ space: 3 }) {
              Text((this.hosts.find((host: HostProfile) => host.id === location.hostId)?.name ?? '') + ' · ' + location.label)
                .fontSize(13).fontColor($r('app.color.text_primary')).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(location.directory).fontSize(11).fontColor($r('app.color.text_secondary')).maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }.layoutWeight(1).alignItems(HorizontalAlign.Start)
            if (location.id === this.selectedProject()?.defaultLocationId) Text('默认').fontSize(10).fontColor($r('app.color.text_muted'))
            if (location.id === this.newLocationId) WorkbenchIcon({ name: 'check', iconSize: 15 })
          }.width('100%').padding(10)
        }.id('new-task-location-' + location.id).width('100%').constraintSize({ minHeight: 48 }).padding(0).borderRadius(8)
          .backgroundColor(location.id === this.newLocationId ? $r('app.color.selected_background') : $r('app.color.raised_background'))
          .onClick(() => { this.newLocationId = location.id; })
      }, (location: ProjectLocation) => location.id)
      TextInput({ text: this.newPrompt, placeholder: '会话名称（可选）' }).id('new-task-prompt').height(44).fontSize(14)
        .fontColor($r('app.color.text_primary')).backgroundColor($r('app.color.raised_background'))
        .onChange((value: string) => { this.newPrompt = value; })
      if (this.formError) Text(this.formError).fontSize(12).fontColor($r('app.color.error_color'))
      Button('打开 SSH 终端', { type: ButtonType.Normal }).id('new-task-create').width('100%').height(44).borderRadius(8)
        .backgroundColor($r('app.color.accent_color')).fontColor($r('app.color.accent_content')).onClick(() => this.createTask())
    }.width('100%').padding(16).alignItems(HorizontalAlign.Start)
  }

  private dialogTitle(): string {
    if (this.activeOverlay === 'voice') return '语音输入';
    if (this.activeOverlay === 'project') {
      return this.projects.some((item: ProjectProfile) => item.id === this.projectDraft.id) ? '项目设置' : '新建项目';
    }
    return '新建会话';
  }

  @Builder
  private dialog() {
    Column() {
      Row() {
        Text(this.dialogTitle())
          .fontSize(17).fontWeight(FontWeight.Medium).fontColor($r('app.color.text_primary')).layoutWeight(1)
        Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'close' }) }
          .id('dialog-close').width(44).height(44).padding(0).borderRadius(6).backgroundColor(Color.Transparent)
          .accessibilityText('关闭并返回上一层').onClick(() => this.closeOverlay())
      }.height(48).width('100%').padding({ left: 16, right: 4 })
      Scroll(this.dialogScroller) {
        if (this.activeOverlay === 'new-task') this.newTaskForm()
        else if (this.activeOverlay === 'project') {
          ProjectEditor({ project: this.projectDraft, hosts: this.visibleHosts(), onSave: (project: ProjectProfile) => this.saveProject(project) })
        }
        else {
          Column({ space: 16 }) {
            WorkbenchIcon({ name: 'mic', iconSize: 32 })
            Text(this.voiceStatus).fontSize(14).fontColor($r('app.color.text_primary')).textAlign(TextAlign.Center)
            if (this.voiceBusy) Text(`${this.voiceSeconds} 秒`).fontSize(13).fontColor($r('app.color.text_secondary'))
            Text('普通话 · 系统识别，文字回填后由你确认发送').fontSize(12)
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
                Button('重试', { type: ButtonType.Normal }).height(44).layoutWeight(1)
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

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // Extend only paint layers; controls keep the system status/gesture insets.
      Column().width('100%').height('100%').backgroundColor($r('app.color.app_background'))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.None)
      // Keep the workbench mounted while navigating settings so its local view state survives.
      Stack({ alignContent: Alignment.Center }) {
        if (!this.ready) {
          Column({ space: 12 }) {
            LoadingProgress().width(32).height(32)
            Text('正在打开工作台').fontSize(13).fontColor($r('app.color.text_secondary'))
          }
        } else if (this.selectedTaskId !== '' && this.tasks.length > 0 && this.hosts.length > 0) { this.workbench() }
        else { this.welcome() }
        if (this.taskDrawerVisible()) {
          Column().id('drawer-dismiss').width('100%').height('100%').backgroundColor('#66000000')
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
            .onClick(() => this.closeOverlay())
          Row() { this.taskDrawer() }.width('100%').height('100%').alignItems(VerticalAlign.Top)
            .hitTestBehavior(this.activeOverlay === 'tasks' ? HitTestMode.Transparent : HitTestMode.None)
        }
        if (this.activeOverlay !== '' && this.activeOverlay !== 'tasks') {
          Column().id('dialog-dismiss').width('100%').height('100%').backgroundColor('#66000000')
            .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
            .onClick(() => this.closeOverlay())
          this.dialog()
        }
      }.id('workbench-surface').width('100%').height('100%')
        .visibility(this.settingsPages.length > 0 || this.startPageOpen || this.setupOpen || this.connectionOpen ? Visibility.Hidden : Visibility.Visible)
      if (this.startPageOpen && !this.setupOpen) this.welcome()
      if (this.settingsPages.length > 0 && !this.connectionOpen) this.settingsPage()
      if (this.setupOpen) {
        SetupPane({ draft: this.setupDraft, hosts: this.configuredHosts(), viewportWidth: this.viewportWidth, error: this.setupError,
          onChange: (field: string, value: string) => this.updateSetup(field, value), onHost: (id: string) => this.selectSetupHost(id),
          onNext: () => this.nextSetup(), onBack: () => this.setupBack(), onLater: () => this.pauseSetup() })
      }
      if (this.connectionOpen) {
        Column() {
          Row() {
            Button({ type: ButtonType.Normal }) { WorkbenchIcon({ name: 'chevron-left', iconSize: 20 }) }
              .id('connection-back').width(44).height(44).padding(0).backgroundColor(Color.Transparent).onClick(() => this.closeConnectionPage())
            Text('连接测试 · ' + this.connectionHost.name).fontSize(14).fontColor($r('app.color.text_primary')).layoutWeight(1)
          }.width('100%').height(44)
          TerminalPane({ host: this.connectionHost, sessionId: this.connectionSessionId, directory: '~/' }).width('100%').layoutWeight(1)
        }.id('connection-page').width('100%').height('100%').backgroundColor($r('app.color.app_background'))
      }
    }.width('100%').height('100%').backgroundColor($r('app.color.app_background'))
      .onAreaChange((_old: Area, area: Area) => {
        const width = Number(area.width);
        if (Number.isFinite(width) && width > 0) {
          this.viewportWidth = width;
          const pages = adaptSettingsPages(this.settingsPages, width);
          if (pages !== this.settingsPages) this.settingsPages = pages;
        }
      })
  }
}
