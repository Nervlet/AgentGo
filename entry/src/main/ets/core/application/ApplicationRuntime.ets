import { RemoteWorkspaceRuntime } from '../../features/workspace/service/RemoteWorkspaceRuntime';
import { HostProfile } from '../ssh/HostProfile';
import { AgentParams, AgentResult } from '../agent/AgentProtocol';
import { TaskSession } from '../workspace/WorkbenchModels';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { BackgroundExecution } from './BackgroundExecution';
import { DeviceBackgroundDriver } from './DeviceBackgroundDriver';
import { ApplicationJobService, JobRemote, JobAgent } from './ApplicationJobService';
import { DeviceApplicationJobStore } from './ApplicationJobStore';
import { NetworkProxyRemote } from '../network/NetworkProxyRemote';
import { AgentView, AgentViewListener } from '../agent/AgentRuntime';
import { common } from '@kit.AbilityKit';
import { WorkbenchStore } from '../storage/WorkbenchStore';
import { PersistedWorkbench } from '../workspace/WorkbenchModels';
import { AgentRuntime } from '../agent/AgentRuntime';
import { LocalAgentRuntime } from '../agent/local/LocalAgentRuntime';
import { MachineInstructionsRuntime } from '../instructions/MachineInstructionsRuntime';
import { TerminalPreferences } from '../../features/terminal/model/TerminalPreferences';
import { ApplicationWorkbench, WorkbenchPersistence } from './ApplicationWorkbench';
import { ApplicationService } from './ApplicationService';
import { ApplicationSettings } from './ApplicationSettings';
import { PluginService } from './PluginService';
import { SessionNamingCoordinator } from './SessionNamingCoordinator';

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
    ApplicationRuntime.execution?.foreground(active);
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
    AgentRuntime.configure(context); LocalAgentRuntime.configure(context);
    const state = new ApplicationWorkbench(new WorkbenchStorageAdapter(context));
    const settings = new ApplicationSettings(context);
    PluginService.initialize(context); MachineInstructionsRuntime.configure(context);
    ApplicationRuntime.unsubscribeTargets = state.subscribe((value: PersistedWorkbench): void => {
      PluginService.setHosts(value.hosts);
      if(state.isReady()&&!ApplicationRuntime.wasReady){ApplicationRuntime.wasReady=true;ApplicationRuntime.applyExecution();}
      if(state.isReady())LocalAgentRuntime.manager().restoreTasks(value.tasks);
    });
    const jobRemote=new NetworkProxyRemote(context,()=>{},'jobs.command','application-jobs');
    const gateway=new JobRemoteAdapter(jobRemote);
    const agent=new JobAgentAdapter();
    const jobs=new ApplicationJobService({completed:(hostId:string):void=>RemoteWorkspaceRuntime.refreshHost(hostId),snapshot:()=>state.snapshot(),commit:(base,next)=>state.commit(base,next)},new DeviceApplicationJobStore(context),gateway,agent);
    ApplicationRuntime.jobs=jobs;ApplicationRuntime.jobRemote=jobRemote;
    const listener: AgentViewListener=(view: AgentView):void=>jobs.observe(view);
    ApplicationRuntime.jobListener=listener;AgentRuntime.manager().subscribe(listener);
    const operations = new ApplicationService({jobs, snapshot: () => state.snapshot(),
      commit: (base: PersistedWorkbench, next: PersistedWorkbench) => state.commit(base, next), ready: () => state.isReady(),
      regenerateTitle: (id: string) => ApplicationRuntime.sessionNaming().regenerate(id),
      terminal: () => settings.terminal(), saveTerminal: (value: TerminalPreferences) => settings.saveTerminal(value) });
    ApplicationRuntime.state = state; ApplicationRuntime.preferences = settings; ApplicationRuntime.operations = operations;
    ApplicationRuntime.naming = new SessionNamingCoordinator(state);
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
    ApplicationRuntime.wasReady=false;
    ApplicationRuntime.execution?.dispose();ApplicationRuntime.execution=undefined;CredentialRuntime.backgroundExecution(false);
    if(ApplicationRuntime.jobListener)AgentRuntime.manager().unsubscribe(ApplicationRuntime.jobListener);ApplicationRuntime.jobListener=undefined;
    ApplicationRuntime.jobs?.dispose();ApplicationRuntime.jobs=undefined;ApplicationRuntime.jobRemote?.dispose();ApplicationRuntime.jobRemote=undefined;
    ApplicationRuntime.naming?.dispose(); ApplicationRuntime.naming = undefined;
    ApplicationRuntime.unsubscribeTargets?.(); ApplicationRuntime.unsubscribeTargets = undefined;
    MachineInstructionsRuntime.dispose();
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
