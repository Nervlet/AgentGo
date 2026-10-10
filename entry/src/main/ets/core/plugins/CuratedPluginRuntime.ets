import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { HostProfile } from '../ssh/HostProfile';
import { NetworkProxyRemote } from '../network/NetworkProxyRemote';
import { AgentParams, AgentResult } from '../agent/AgentProtocol';
import { CuratedPluginConfig, CuratedPluginState, CuratedToolDefinition, CuratedToolJob, isCuratedPlugin } from './CuratedPluginModels';

type Listener = (target: string, state: CuratedPluginState) => void;
/** Settings and global Codemode share the same authenticated management channel. */
export class CuratedPluginRuntime {
  private static instance?: CuratedPluginRuntime;
  private static diagnosticHandler?: (state: CuratedPluginState) => void;
  static setDiagnosticHandler(handler: (state: CuratedPluginState) => void): void { CuratedPluginRuntime.diagnosticHandler = handler; }
  private hosts: HostProfile[] = [];
  private remote: NetworkProxyRemote;
  private listeners: Set<Listener> = new Set<Listener>();
  private activeSessions: Set<string> = new Set<string>();
  private leases: Map<string, Set<string>> = new Map<string, Set<string>>();
  private leaseTimer: number = -1;
  private constructor(context: common.UIAbilityContext) {
    this.remote = new NetworkProxyRemote(context, (): void => {}, 'plugins.curated', 'curated-plugins');
  }
  static configure(context: common.UIAbilityContext): void {
    if (!CuratedPluginRuntime.instance) CuratedPluginRuntime.instance = new CuratedPluginRuntime(context);
  }
  private static current(): CuratedPluginRuntime {
    if (!CuratedPluginRuntime.instance) throw new Error('插件服务未初始化');
    return CuratedPluginRuntime.instance;
  }
  static setHosts(hosts: HostProfile[]): void { CuratedPluginRuntime.current().hosts = hosts.filter((host: HostProfile): boolean => !host.removed); }
  static subscribe(listener: Listener): () => void {
    const service = CuratedPluginRuntime.current(); service.listeners.add(listener);
    return (): void => { service.listeners.delete(listener); };
  }
  private host(target: string): HostProfile {
    const host = this.hosts.find((host: HostProfile): boolean => host.id === target && !host.removed);
    if (!host) throw new Error('请选择已保存的 SSH 机器；手机通过这台机器使用插件');
    return host;
  }
  private async request(target: string, method: string, params: AgentParams): Promise<AgentResult> {
    const result = await this.remote.request(this.host(target), method, params);
    if (result.curatedPlugin) {
      try { CuratedPluginRuntime.diagnosticHandler?.(result.curatedPlugin); } catch (_) {}
      this.listeners.forEach((listener: Listener): void => listener(target, result.curatedPlugin!));
    }
    return result;
  }
  static async status(id: string, target: string): Promise<CuratedPluginState> {
    if (!isCuratedPlugin(id)) throw new Error('找不到这个精选插件');
    const result = await CuratedPluginRuntime.current().request(target, 'plugins.curated.status', { pluginId: id });
    if (!result.curatedPlugin) throw new Error('远端未返回插件状态');
    return result.curatedPlugin;
  }
  static async install(id: string, target: string, revision: string, operationId: string = ''): Promise<CuratedPluginState> {
    const result = await CuratedPluginRuntime.current().request(target, 'plugins.curated.install', { pluginId: id, revision, requestId: operationId || util.generateRandomUUID(true) });
    if (!result.curatedPlugin) throw new Error('请重新读取插件安装状态');
    return result.curatedPlugin;
  }
  static async save(id: string, target: string, config: CuratedPluginConfig, revision: string): Promise<CuratedPluginState> {
    const result = await CuratedPluginRuntime.current().request(target, 'plugins.curated.configure', { pluginId: id, curatedConfig: config, revision });
    if (!result.curatedPlugin) throw new Error('请重新读取插件配置');
    return result.curatedPlugin;
  }
  static async tools(id: string, target: string, session: string): Promise<CuratedToolDefinition[]> {
    await CuratedPluginRuntime.current().touch(target, session);
    const result = await CuratedPluginRuntime.current().request(target, 'plugins.curated.tools', { pluginId: id, sessionId: session });
    return result.pluginTools ?? [];
  }
  static async call(id: string, target: string, session: string, tool: string, argumentsJson: string, operationId: string): Promise<CuratedToolJob> {
    await CuratedPluginRuntime.current().touch(target, session);
    const result = await CuratedPluginRuntime.current().request(target, 'plugins.curated.call',
      { pluginId: id, sessionId: session, toolName: tool, argumentsJson, requestId: operationId });
    if (!result.pluginJob) throw new Error('操作结果未确认，请先读取原任务');
    return result.pluginJob;
  }
  static async read(target: string, session: string, jobId: string): Promise<CuratedToolJob> {
    await CuratedPluginRuntime.current().touch(target, session);
    const result = await CuratedPluginRuntime.current().request(target, 'plugins.curated.read', { sessionId: session, jobId });
    if (!result.pluginJob) throw new Error('没有找到插件任务');
    return result.pluginJob;
  }
  static beginSession(session: string): void { CuratedPluginRuntime.instance?.activeSessions.add(session); }
  private async touch(target: string, session: string): Promise<void> {
    if (!this.activeSessions.has(session)) return;
    let targets = this.leases.get(session);
    if (!targets) { targets = new Set<string>(); this.leases.set(session, targets); }
    targets.add(target);
    await this.request(target, 'plugins.curated.lease', { sessionId: session, leaseActive: true });
    if (!this.activeSessions.has(session)) {
      await this.request(target, 'plugins.curated.lease', { sessionId: session, leaseActive: false }); return;
    }
    if (this.leaseTimer < 0) this.leaseTimer = setInterval((): void => {
      this.leases.forEach((targets: Set<string>, owner: string): void => targets.forEach((host: string): void => {
        this.request(host, 'plugins.curated.lease', { sessionId: owner, leaseActive: true }).catch(() => {});
      }));
    }, 10000);
  }
  static releaseSession(session: string): void {
    const service = CuratedPluginRuntime.instance; if (!service) return;
    service.activeSessions.delete(session);
    const targets = service.leases.get(session); service.leases.delete(session);
    targets?.forEach((target: string): void => { service.request(target, 'plugins.curated.lease', { sessionId: session, leaseActive: false }).catch(() => {}); });
    if (!service.leases.size && service.leaseTimer >= 0) { clearInterval(service.leaseTimer); service.leaseTimer = -1; }
  }
  static dispose(): void {
    CuratedPluginRuntime.diagnosticHandler = undefined;
    const service = CuratedPluginRuntime.instance; if (!service) return;
    if (service.leaseTimer >= 0) clearInterval(service.leaseTimer);
    service.activeSessions.clear(); service.leases.clear(); service.remote.dispose(); service.listeners.clear(); CuratedPluginRuntime.instance = undefined;
  }
}
