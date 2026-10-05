import { LocalWorkspaceRuntime } from '../features/workspace/service/LocalWorkspaceRuntime';
import { FeedbackRuntime } from '../features/settings/service/FeedbackRuntime';
import { McpService } from '../core/mcp/McpService';
import { PortForwardRuntime } from '../core/forwarding/PortForwardRuntime';
import { MembershipRuntime } from './MembershipRuntime';
import { SshRuntime } from '../core/ssh/SshRuntime';
import { RemoteWorkspaceRuntime } from '../features/workspace/service/RemoteWorkspaceRuntime';
import { AppAppearanceRuntime } from './AppAppearanceRuntime';
import { HostProfile } from '../core/ssh/HostProfile';
import { AgentParams, AgentResult } from '../core/agent/AgentProtocol';
import { TaskSession } from '../core/workspace/WorkbenchModels';
import { CredentialRuntime } from '../core/credentials/CredentialRuntime';
import { BackgroundExecution } from '../core/application/BackgroundExecution';
import { DeviceBackgroundDriver } from '../core/application/DeviceBackgroundDriver';
import { ApplicationJobService, JobRemote, JobAgent } from '../core/application/ApplicationJobService';
import { DeviceApplicationJobStore } from '../core/application/ApplicationJobStore';
import { NetworkProxyRemote } from '../core/network/NetworkProxyRemote';
import { AgentView, AgentViewListener } from '../core/agent/AgentRuntime';
import { common } from '@kit.AbilityKit';
import { WorkbenchStore } from '../core/storage/WorkbenchStore';
import { PersistedWorkbench } from '../core/workspace/WorkbenchModels';
import { AgentRuntime } from '../core/agent/AgentRuntime';
import { LocalAgentRuntime } from '../core/agent/local/LocalAgentRuntime';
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

/** Composition root. Pages subscribe to this state; they never supply the Agent's state. */
export class ApplicationRuntime {
  private static execution?: BackgroundExecution;
  private static foregroundActive: boolean = true;
  private static wasReady: boolean = false;
  static foreground(active: boolean): void {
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
    if(ApplicationRuntime.state){LocalAgentRuntime.manager().executionChanged(allowed);ApplicationRuntime.jobs?.setActive(allowed&&ApplicationRuntime.state.isReady());}
  }
  private static jobs?: ApplicationJobService;
  private static jobRemote?: NetworkProxyRemote;
  private static jobListener?: AgentViewListener;
  private static naming?: SessionNamingCoordinator;
  private static state?: ApplicationWorkbench;
  private static operations?: ApplicationService;
  private static preferences?: ApplicationSettings;
  private static unsubscribeTargets?: () => void;
  static configure(context: common.UIAbilityContext): void {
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
    LocalWorkspaceRuntime.configure(context);
    McpService.configure(context); PluginService.initialize(context); MachineInstructionsRuntime.configure(context);
    ApplicationRuntime.unsubscribeTargets = state.subscribe((value: PersistedWorkbench): void => {
      PluginService.setHosts(value.hosts);
      PortForwardRuntime.manager().setHosts(value.hosts);
      if(state.isReady()&&!ApplicationRuntime.wasReady){ApplicationRuntime.wasReady=true;ApplicationRuntime.applyExecution();}
      if(state.isReady())LocalAgentRuntime.manager().restoreTasks(value.tasks);
    });
    const jobRemote=new NetworkProxyRemote(context,()=>{},'jobs.command','application-jobs');
    const gateway=new JobRemoteAdapter(jobRemote);
    const agent=new JobAgentAdapter();
    const jobs=new ApplicationJobService({requireMembership: (): void => MembershipRuntime.assertAccess(), completed:(hostId:string):void=>RemoteWorkspaceRuntime.refreshHost(hostId),snapshot:()=>state.snapshot(),commit:(base,next)=>state.commit(base,next)},new DeviceApplicationJobStore(context),gateway,agent);
    ApplicationRuntime.jobs=jobs;ApplicationRuntime.jobRemote=jobRemote;
    const listener: AgentViewListener=(view: AgentView):void=>jobs.observe(view);
    ApplicationRuntime.jobListener=listener;AgentRuntime.manager().subscribe(listener);
    const operations = new ApplicationService({jobs,
      prepareFeedback: (message, taskId): string => {
        const draft = FeedbackRuntime.prepare(message, taskId, true);
        return JSON.stringify({ saved: true, sent: false, hasDiagnostics: !!draft.diagnostics,
          message: '反馈草稿已保存，已请求打开反馈页；也可在设置 → 反馈与投诉中查看，核对后使用邮件发送。' });
      },
      localFiles: (name, args) => LocalWorkspaceRuntime.store().execute(name, args), snapshot: () => state.snapshot(),
      commit: (base: PersistedWorkbench, next: PersistedWorkbench) => state.commit(base, next), ready: () => state.isReady(),
      regenerateTitle: (id: string) => ApplicationRuntime.sessionNaming().regenerate(id),
      appearance: () => AppAppearanceRuntime.preferences(), saveAppearance: (value) => AppAppearanceRuntime.save(value),
      terminal: () => settings.terminal(), saveTerminal: (value: TerminalPreferences) => settings.saveTerminal(value) });
    ApplicationRuntime.state = state; ApplicationRuntime.preferences = settings; ApplicationRuntime.operations = operations;
    TaskSurfaceRuntime.configure(context, state); TaskPetRuntime.configure(context);
    ApplicationRuntime.naming = new SessionNamingCoordinator(state, (): void => MembershipRuntime.assertAccess());
    ApplicationRuntime.execution=new BackgroundExecution(new DeviceBackgroundDriver(),()=>ApplicationRuntime.applyExecution());
    LocalAgentRuntime.manager().setExecutionPolicy(()=>ApplicationRuntime.execution?.allowed()??false,
      (id:string,active:boolean):void=>ApplicationRuntime.execution?.activity('local-'+id,active));
    LocalAgentRuntime.manager().setTools((name, args, sourceId, operationId) => ApplicationRuntime.service().execute(name, args, sourceId, operationId));
    ApplicationRuntime.foreground(ApplicationRuntime.foregroundActive);
  }
  static sessionNaming(): SessionNamingCoordinator {
    if (!ApplicationRuntime.naming) throw new Error('自动命名尚未就绪'); return ApplicationRuntime.naming;
  }
  static dispose(): void {
    FeedbackRuntime.dispose();
    TaskPetRuntime.dispose(); TaskSurfaceRuntime.dispose();
    PortForwardRuntime.dispose();
    ApplicationRuntime.wasReady=false;
    ApplicationRuntime.execution?.dispose();ApplicationRuntime.execution=undefined;CredentialRuntime.backgroundExecution(false);
    if(ApplicationRuntime.jobListener)AgentRuntime.manager().unsubscribe(ApplicationRuntime.jobListener);ApplicationRuntime.jobListener=undefined;
    ApplicationRuntime.jobs?.dispose();ApplicationRuntime.jobs=undefined;ApplicationRuntime.jobRemote?.dispose();ApplicationRuntime.jobRemote=undefined;
    ApplicationRuntime.naming?.dispose(); ApplicationRuntime.naming = undefined;
    ApplicationRuntime.unsubscribeTargets?.(); ApplicationRuntime.unsubscribeTargets = undefined;
    MachineInstructionsRuntime.dispose(); LocalWorkspaceRuntime.dispose();
    ApplicationRuntime.state = undefined; ApplicationRuntime.operations = undefined; ApplicationRuntime.preferences = undefined;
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
