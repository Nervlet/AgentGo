import { util } from '@kit.ArkTS';
import { ApplicationForks } from '../core/application/ApplicationForks';
import { ApplicationHosts } from '../core/application/ApplicationHosts';
import { ApplicationManagement } from '../core/application/ApplicationManagement';
import { ApplicationSessions } from '../core/application/ApplicationSessions';
import { ApplicationWorkspace, ApplicationWorkspaceFilesPort } from '../core/application/ApplicationWorkspace';
import { ApplicationConfiguration } from '../core/application/ApplicationConfiguration';
import { findCapabilityDefinition } from '../core/application/CapabilityDefinitions';
import { SshKeyService } from '../core/credentials/SshKeyService';
import { AgentAccountRuntime } from '../core/agent/AgentAccountRuntime';
import { AppZoomRuntime } from './AppZoomRuntime';
import { WorkbenchHistory } from './WorkbenchHistory';
import { AttachmentFiles } from '../features/chat/service/AttachmentFiles';
import { TerminalViewStateStore } from '../features/terminal/service/TerminalViewStateStore';
import { LocalFilesRuntime } from '../core/files/LocalFilesRuntime';
import { FeedbackRuntime } from '../features/settings/service/FeedbackRuntime';
import { DeviceMcpRuntime } from '../core/mcp/DeviceMcpRuntime';
import { McpService } from '../core/mcp/McpService';
import { PortForwardRuntime } from '../core/forwarding/PortForwardRuntime';
import { MembershipRuntime } from './MembershipRuntime';
import { SshRuntime } from '../core/ssh/SshRuntime';
import { WorkspaceRuntime, WorkspaceHandle } from '../features/workspace/service/WorkspaceRuntime';
import { WorkspaceService } from '../features/workspace/service/WorkspaceService';
import { GitChange, GitCommit, ChangeScope } from '../features/workspace/model/WorkspaceModels';
import { WorkspaceContext } from '../core/workspace/WorkspaceBranches';
import { SshConnectionState } from '../core/ssh/SshConnectionState';
import { AppAppearanceRuntime } from './AppAppearanceRuntime';
import { HostProfile } from '../core/ssh/HostProfile';
import { AgentParams, AgentResult } from '../core/agent/AgentProtocol';
import { workspaceKey, isGlobalTask, TaskSession } from '../core/workspace/WorkbenchModels';
import { CredentialRuntime } from '../core/credentials/CredentialRuntime';
import { BackgroundExecution } from '../core/application/BackgroundExecution';
import { DeviceBackgroundDriver } from '../core/application/DeviceBackgroundDriver';
import { ApplicationJobService, JobRemote, JobAgent } from '../core/application/ApplicationJobService';
import { DeviceApplicationJobStore } from '../core/application/ApplicationJobStore';
import { NetworkProxyRemote } from '../core/network/NetworkProxyRemote';
import { AgentView, AgentViewListener } from '../core/agent/AgentRuntime';
import { common } from '@kit.AbilityKit';
import { SettingsDrafts } from '../core/storage/SettingsDrafts';
import { WorkbenchStore } from '../core/storage/WorkbenchStore';
import { PersistedWorkbench } from '../core/workspace/WorkbenchModels';
import { AgentRuntime } from '../core/agent/AgentRuntime';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
import { LinuxSandboxRuntime } from '../core/linux/LinuxSandboxRuntime';
import { MachineInstructionsRuntime } from '../core/instructions/MachineInstructionsRuntime';
import { TerminalPreferences } from '../core/settings/TerminalPreferences';
import { ApplicationWorkbench, WorkbenchPersistence } from '../core/application/ApplicationWorkbench';
import { ApplicationService } from '../core/application/ApplicationService';
import { ApplicationSettings } from '../core/application/ApplicationSettings';
import { PluginService } from '../core/application/PluginService';
import { SessionNamingCoordinator } from '../core/application/SessionNamingCoordinator';
import { TaskSurfaceRuntime } from './TaskSurfaceRuntime';
import { TaskPetRuntime } from './TaskPetRuntime';

class WorkbenchStorageAdapter implements WorkbenchPersistence {
  private storage: WorkbenchStore;
  constructor(context: common.UIAbilityContext) { this.storage = new WorkbenchStore(context); }
  load(): Promise<PersistedWorkbench> { return this.storage.load(); }
  save(state: PersistedWorkbench): Promise<void> { return this.storage.save(state); }
}

class JobRemoteAdapter implements JobRemote {
  private remote: NetworkProxyRemote;
  constructor(remote: NetworkProxyRemote) { this.remote=remote; }
  request(host: HostProfile, method: string, params: AgentParams): Promise<AgentResult> { return this.remote.request(host,method,params); }
}
class JobAgentAdapter implements JobAgent {
  sync(task: TaskSession, host: HostProfile): Promise<void> { return AgentRuntime.manager().ensureConnected(task,host); }
  delegate(task: TaskSession, host: HostProfile, requestId: string, onSubmit: () => void): Promise<string> {
    return AgentRuntime.manager().delegate(task,host,requestId,onSubmit);
  }
}

/** Projects the existing native workspace services without owning the visible editor or file selection. */
class WorkspaceFilesAdapter implements ApplicationWorkspaceFilesPort {
  private handle: WorkspaceHandle;
  private service: WorkspaceService;
  private hostId: string;
  constructor(handle: WorkspaceHandle, hostId: string) {
    this.handle = handle; this.service = handle.service; this.hostId = hostId;
  }
  context(): Promise<WorkspaceContext> { return this.service.context(); }
  async list(path: string, limit: number): Promise<string> { return JSON.stringify(await this.service.list(path, limit)); }
  async read(path: string, editable: boolean): Promise<string> {
    return JSON.stringify(editable ? await this.handle.editor.read(path) : await this.service.file(path));
  }
  async write(path: string, revision: string, text: string): Promise<string> {
    const value = await this.handle.editor.save(path, revision, text);
    WorkspaceRuntime.refreshHost(this.hostId); return JSON.stringify(value);
  }
  async status(): Promise<string> { return JSON.stringify(await this.service.status()); }
  async history(limit: number, ref: string, offset: number): Promise<string> { return JSON.stringify(await this.service.history(limit, ref, offset)); }
  private commit(hash: string, parent: string): GitCommit {
    return { hash, parents: parent ? [parent] : [], author: '', timestamp: 0, refs: '', subject: '' };
  }
  async diff(path: string, scope: string, previousPath: string, commitHash: string, parentHash: string): Promise<string> {
    const change: GitChange = { id: scope + ':' + path, path, previousPath, status: '', scope: scope as ChangeScope };
    return JSON.stringify({ text: await this.service.diff(change, commitHash ? this.commit(commitHash, parentHash) : undefined) });
  }
  async commitFiles(commitHash: string, parentHash: string): Promise<string> {
    return JSON.stringify(await this.service.commitFiles(this.commit(commitHash, parentHash)));
  }
  hasFileEdits(): boolean { return this.handle.controller.hasFileEdits(); }
  connectionState(editable: boolean): SshConnectionState { return editable ? this.handle.editor.state : this.handle.connection.state; }
  subscribe(editable: boolean, listener: (state: SshConnectionState) => void): () => void {
    return editable ? this.handle.editor.subscribe(listener) : this.handle.connection.subscribe(listener);
  }
  cancelEdit(): void { this.handle.editor.cancel(); }
}

/** Composition root. Pages subscribe to this state; they never supply the Agent's state. */
export class ApplicationRuntime {
  private static execution?: BackgroundExecution;
  private static foregroundActive: boolean = true;
  private static wasReady: boolean = false;
  static foreground(active: boolean): void {
    if (!active) SettingsDrafts.flush();
    ApplicationRuntime.foregroundActive=active;
    TaskPetRuntime.foreground(active);
    TaskSurfaceRuntime.foreground(active);
    ApplicationRuntime.execution?.foreground(active);
    PortForwardRuntime.foreground(active);
    if(ApplicationRuntime.state)LocalAgentRuntime.manager().setForeground(active);
    ApplicationRuntime.applyExecution();
  }
  private static applyExecution(): void {
    const allowed=ApplicationRuntime.execution?.allowed()??ApplicationRuntime.foregroundActive;
    CredentialRuntime.backgroundExecution(!ApplicationRuntime.foregroundActive&&allowed);
    AgentRuntime.foreground(allowed);
    LinuxSandboxRuntime.setAllowed(allowed);
    if(ApplicationRuntime.state){LocalAgentRuntime.manager().executionChanged(allowed);ApplicationRuntime.jobs?.setActive(allowed&&ApplicationRuntime.state.isReady());}
  }
  private static jobs?: ApplicationJobService;
  private static jobRemote?: NetworkProxyRemote;
  private static jobListener?: AgentViewListener;
  private static naming?: SessionNamingCoordinator;
  private static state?: ApplicationWorkbench;
  private static operations?: ApplicationService;
  private static forkOperations?: ApplicationForks;
  private static hostOperations?: ApplicationHosts;
  private static managementOperations?: ApplicationManagement;
  private static sessionOperations?: ApplicationSessions;
  private static workspaceOperations?: ApplicationWorkspace;
  private static preferences?: ApplicationSettings;
  private static unsubscribeTargets?: () => void;
  static configure(context: common.UIAbilityContext): void {
    SettingsDrafts.configure(context);
    if (ApplicationRuntime.state) return;
    MembershipRuntime.configure(context);
    SshRuntime.configure(context);
    PortForwardRuntime.configure(context, (): void => MembershipRuntime.assertAccess());
    SshRuntime.manager().setMembershipPolicy((): void => MembershipRuntime.assertAccess());
    AgentRuntime.configure(context); LocalAgentRuntime.configure(context);
    FeedbackRuntime.configure(context);
    AgentRuntime.manager().setMembershipPolicy((): void => MembershipRuntime.assertAccess());
    LocalAgentRuntime.manager().setMembershipPolicy((): void => MembershipRuntime.assertAccess());
    const state = new ApplicationWorkbench(new WorkbenchStorageAdapter(context));
    const settings = new ApplicationSettings(context);
    LocalFilesRuntime.configure(context);
    McpService.configure(context); DeviceMcpRuntime.configure(context); PluginService.initialize(context); MachineInstructionsRuntime.configure(context);
    ApplicationRuntime.unsubscribeTargets = state.subscribe((value: PersistedWorkbench): void => {
      PluginService.setHosts(value.hosts); DeviceMcpRuntime.setHosts(value.hosts);
      PortForwardRuntime.manager().setHosts(value.hosts);
      if(state.isReady()&&!ApplicationRuntime.wasReady){ApplicationRuntime.wasReady=true;ApplicationRuntime.applyExecution();}
      if(state.isReady())LocalAgentRuntime.manager().restoreTasks(value.tasks);
    });
    const jobRemote=new NetworkProxyRemote(context,()=>{},'jobs.command','application-jobs');
    const gateway=new JobRemoteAdapter(jobRemote);
    const agent=new JobAgentAdapter();
    const jobs=new ApplicationJobService({requireMembership: (): void => MembershipRuntime.assertAccess(), completed:(hostId:string):void=>WorkspaceRuntime.refreshHost(hostId),snapshot:()=>state.snapshot(),commit:(base,next)=>state.commit(base,next),
      saveProject: (project) => management.saveProject(project), createSession: (projectId, title, sessionId) => management.createSession(projectId, title, false, '', sessionId)},new DeviceApplicationJobStore(context),gateway,agent);
    ApplicationRuntime.jobs=jobs;ApplicationRuntime.jobRemote=jobRemote;
    const listener: AgentViewListener=(view: AgentView):void=>jobs.observe(view);
    ApplicationRuntime.jobListener=listener;AgentRuntime.manager().subscribe(listener);
    const attachments = new AttachmentFiles(context);
    const hosts = new ApplicationHosts({ snapshot: () => state.snapshot(), commit: (base, next) => state.commit(base, next),
      ready: () => ApplicationRuntime.state === state && state.isReady(), newId: () => 'host-' + util.generateRandomUUID(), credentials: () => CredentialRuntime.vault().list(),
      hasFileEdits: (id) => WorkspaceRuntime.hasFileEdits(id),
      updated: (before, previous, host): void => {
        if (previous && WorkspaceRuntime.hostKey(previous) !== WorkspaceRuntime.hostKey(host)) {
          before.tasks.filter((task) => task.hostId === host.id).forEach((task) => AgentRuntime.manager().disconnect(task.id));
          before.workspaces.filter((workspace) => workspace.hostId === host.id).forEach((workspace) => workspace.tabs.forEach((tab): void => {
            if (tab.kind === 'terminal') SshRuntime.manager().disconnect(tab.id);
          }));
          WorkspaceRuntime.detachHost(host.id);
        }
        SshRuntime.manager().savedHostUpdated(host); AgentRuntime.manager().savedHostUpdated(host);
      },
      removed: async (before, next, id): Promise<void> => {
        WorkspaceRuntime.detachHost(id);
        await WorkbenchHistory.releaseRemovedHost(before, next, id, (fileId) => attachments.remove(fileId));
      } });
    const management = new ApplicationManagement({ snapshot: () => state.snapshot(), commit: (base, next) => state.commit(base, next), ready: () => ApplicationRuntime.state === state && state.isReady(),
      deleteSessions: (ids, single) => single ? WorkbenchHistory.deleteSession(state, ids[0], (id) => attachments.remove(id)) :
        WorkbenchHistory.deleteSessions(state, ids, (id) => attachments.remove(id)) });
    const sessions = new ApplicationSessions({ snapshot: () => state.snapshot(), ready: () => ApplicationRuntime.state === state && state.isReady(),
      beforeInput: (id): void | Promise<void> => { if (forks.busy(id)) throw new Error('分支正在处理，请稍后重试'); const task = state.snapshot().tasks.find((task) => task.id === id); if (task) return workspace.assertInputAvailable(task); },
      send: (task, operation, guard) => management.sendAndRemember(task, operation, true, guard) });
    const workspace = new ApplicationWorkspace({ snapshot: () => state.snapshot(), commit: (base, next) => state.commit(base, next), ready: () => ApplicationRuntime.state === state && state.isReady(),
      files: (task, host) => new WorkspaceFilesAdapter(WorkspaceRuntime.open(context, host, workspaceKey(task.hostId, task.directory), host ? task.directory : '/workspace'), task.hostId),
      workspace: (task, host) => {
        const handle = WorkspaceRuntime.open(context, host, workspaceKey(task.hostId, task.directory), host ? task.directory : '/workspace');
        if (host && handle.connection.state.phase !== 'ready' && (!AgentRuntime.manager().view(task.id).connected || !host.credentialId || handle.connection.state.requiresInteraction))
          throw new Error('请先连接当前机器，再读取分支');
        return handle;
      },
      releaseTerminal: (id): void => TerminalViewStateStore.remove(id),
      beforeInput: (id): void => { if (forks.busy(id)) throw new Error('分支正在处理，请稍后重试'); } });
    ApplicationConfiguration.configure({ vault: CredentialRuntime.vault(), accounts: AgentAccountRuntime.store(), hosts: () => state.snapshot().hosts,
      detachCredential: (id) => hosts.detachCredential(id), newCredentialId: () => CredentialRuntime.newId(),
      logoutAccount: (id, revision) => AgentAccountRuntime.logout(id, revision),
      keys: { generate: () => SshKeyService.generate(), inspect: (key, phrase) => SshKeyService.inspect(key, phrase) },
      appearance: () => AppAppearanceRuntime.preferences(), previewAppearance: (value) => AppAppearanceRuntime.preview(value),
      saveAppearance: (value) => AppAppearanceRuntime.save(value), commitAppearancePreview: () => AppAppearanceRuntime.commitPreview(),
      terminal: () => settings.terminal(), previewTerminal: (value) => settings.previewTerminal(value), saveTerminal: (value) => settings.saveTerminal(value),
      zoom: () => AppZoomRuntime.percent(), saveZoom: (percent) => AppZoomRuntime.save(percent),
      requestInteraction: (request) => {
        AppStorage.setOrCreate('applicationConfigurationRequest', JSON.stringify(request));
        return { status: 'needs_user_interaction', page: request.kind.startsWith('credential') ? 'credentials' : 'accounts',
          message: '已请求打开原生配置页；请在手机完成配置，然后继续任务。未保存凭据或完成登录。' };
      },
      verifyAccount: async (account, hostId) => {
        const task = state.snapshot().tasks.find((task) => !isGlobalTask(task) && !task.archived && task.hostId === hostId && AgentRuntime.manager().view(task.id).connected);
        if (!task) throw new Error('请先连接指定机器的项目会话，再验证模型服务');
        return AgentRuntime.manager().verify(account, task);
      } });
    const forks = new ApplicationForks({ snapshot: () => state.snapshot(), commit: (base, next) => state.commit(base, next), ready: () => ApplicationRuntime.state === state && state.isReady(),
      send: (task, operation) => management.sendAndRemember(task, operation),
      removeAttachment: (id) => attachments.remove(id), selectSession: (id): void => { AppStorage.setOrCreate('taskSurfaceOpenTaskId', id); },
      beforeInput: (id): void | Promise<void> => { const task = state.snapshot().tasks.find((task) => task.id === id); if (task) return workspace.assertInputAvailable(task); } });
    ApplicationRuntime.forkOperations = forks;
    ApplicationRuntime.hostOperations = hosts; ApplicationRuntime.managementOperations = management;
    ApplicationRuntime.sessionOperations = sessions; ApplicationRuntime.workspaceOperations = workspace;
    const operations = new ApplicationService({jobs, hosts, management,
      extension: async (name, args, sourceId): Promise<string | undefined> => {
        const handler = findCapabilityDefinition(name)?.handler;
        if (handler === 'configuration') return ApplicationConfiguration.manager().execute(name, args);
        if (handler === 'sessions') return sessions.execute(name, args, sourceId);
        if (handler === 'workspace') return workspace.execute(name, args);
        if (handler === 'forks') return forks.execute(name, args, sourceId);
        return undefined;
      },
      prepareFeedback: (message, taskId): string => {
        const draft = FeedbackRuntime.prepare(message, taskId, true);
        return JSON.stringify({ saved: true, sent: false, hasDiagnostics: !!draft.diagnostics,
          message: '反馈草稿已保存，已请求打开反馈页；也可在设置 → 反馈与投诉中查看，核对后使用邮件发送。' });
      },
      localFiles: (name, args) => LocalFilesRuntime.store().execute(name, args), snapshot: () => state.snapshot(),
      commit: (base: PersistedWorkbench, next: PersistedWorkbench) => state.commit(base, next), ready: () => ApplicationRuntime.state === state && state.isReady(),
      regenerateTitle: (id: string) => ApplicationRuntime.sessionNaming().regenerate(id) });
    ApplicationRuntime.state = state; ApplicationRuntime.preferences = settings; ApplicationRuntime.operations = operations;
    TaskSurfaceRuntime.configure(context, state); TaskPetRuntime.configure(context);
    ApplicationRuntime.naming = new SessionNamingCoordinator(state, (): void => MembershipRuntime.assertAccess());
    ApplicationRuntime.execution=new BackgroundExecution(new DeviceBackgroundDriver(),()=>ApplicationRuntime.applyExecution());
    LinuxSandboxRuntime.setActivity((active: boolean): void => {
      ApplicationRuntime.execution?.activity('local-linux', active);
    });
    LocalAgentRuntime.manager().setExecutionPolicy(()=>ApplicationRuntime.execution?.allowed()??false,
      (id:string,active:boolean):void=>ApplicationRuntime.execution?.activity('local-'+id,active));
    LocalAgentRuntime.manager().setTools((name, args, sourceId, operationId) => ApplicationRuntime.service().execute(name, args, sourceId, operationId));
    ApplicationRuntime.foreground(ApplicationRuntime.foregroundActive);
  }
  static forks(): ApplicationForks { if (!ApplicationRuntime.forkOperations) throw new Error('分叉服务尚未就绪'); return ApplicationRuntime.forkOperations; }
  static hosts(): ApplicationHosts { if (!ApplicationRuntime.hostOperations) throw new Error('连接服务尚未就绪'); return ApplicationRuntime.hostOperations; }
  static management(): ApplicationManagement { if (!ApplicationRuntime.managementOperations) throw new Error('记录服务尚未就绪'); return ApplicationRuntime.managementOperations; }
  static sessions(): ApplicationSessions { if (!ApplicationRuntime.sessionOperations) throw new Error('会话服务尚未就绪'); return ApplicationRuntime.sessionOperations; }
  static workspace(): ApplicationWorkspace { if (!ApplicationRuntime.workspaceOperations) throw new Error('工作区服务尚未就绪'); return ApplicationRuntime.workspaceOperations; }
  static sessionNaming(): SessionNamingCoordinator {
    if (!ApplicationRuntime.naming) throw new Error('自动命名尚未就绪'); return ApplicationRuntime.naming;
  }
  static dispose(): void {
    SettingsDrafts.flush();
    LinuxSandboxRuntime.setAllowed(false);
    ApplicationConfiguration.dispose();
    FeedbackRuntime.dispose();
    TaskPetRuntime.dispose(); TaskSurfaceRuntime.dispose();
    PortForwardRuntime.dispose();
    ApplicationRuntime.wasReady=false;
    ApplicationRuntime.execution?.dispose();ApplicationRuntime.execution=undefined;CredentialRuntime.backgroundExecution(false);
    if(ApplicationRuntime.jobListener)AgentRuntime.manager().unsubscribe(ApplicationRuntime.jobListener);ApplicationRuntime.jobListener=undefined;
    ApplicationRuntime.jobs?.dispose();ApplicationRuntime.jobs=undefined;ApplicationRuntime.jobRemote?.dispose();ApplicationRuntime.jobRemote=undefined;
    ApplicationRuntime.naming?.dispose(); ApplicationRuntime.naming = undefined;
    ApplicationRuntime.unsubscribeTargets?.(); ApplicationRuntime.unsubscribeTargets = undefined;
    DeviceMcpRuntime.dispose(); MachineInstructionsRuntime.dispose(); LocalFilesRuntime.dispose();
    ApplicationRuntime.state = undefined; ApplicationRuntime.operations = undefined; ApplicationRuntime.preferences = undefined;
    ApplicationRuntime.forkOperations = undefined; ApplicationRuntime.hostOperations = undefined;
    ApplicationRuntime.managementOperations = undefined; ApplicationRuntime.sessionOperations = undefined; ApplicationRuntime.workspaceOperations = undefined;
  }
  static workbench(): ApplicationWorkbench {
    if (!ApplicationRuntime.state) throw new Error('应用尚未初始化');
    return ApplicationRuntime.state;
  }
  static service(): ApplicationService {
    if (!ApplicationRuntime.operations) throw new Error('应用尚未初始化');
    return ApplicationRuntime.operations;
  }
  static settings(): ApplicationSettings {
    if (!ApplicationRuntime.preferences) throw new Error('应用尚未初始化');
    return ApplicationRuntime.preferences;
  }
}
