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

/** Composition root. Pages subscribe to this state; they never supply the Agent's state. */
export class ApplicationRuntime {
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
    ApplicationRuntime.unsubscribeTargets = state.subscribe((value: PersistedWorkbench): void => PluginService.setHosts(value.hosts));
    const operations = new ApplicationService({ snapshot: () => state.snapshot(),
      commit: (base: PersistedWorkbench, next: PersistedWorkbench) => state.commit(base, next), ready: () => state.isReady(),
      regenerateTitle: (id: string) => ApplicationRuntime.sessionNaming().regenerate(id),
      terminal: () => settings.terminal(), saveTerminal: (value: TerminalPreferences) => settings.saveTerminal(value) });
    ApplicationRuntime.state = state; ApplicationRuntime.preferences = settings; ApplicationRuntime.operations = operations;
    ApplicationRuntime.naming = new SessionNamingCoordinator(state);
    LocalAgentRuntime.manager().setTools((name, args, sourceId) => ApplicationRuntime.service().execute(name, args, sourceId));
  }
  static sessionNaming(): SessionNamingCoordinator {
    if (!ApplicationRuntime.naming) throw new Error('自动命名尚未就绪'); return ApplicationRuntime.naming;
  }
  static dispose(): void {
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
