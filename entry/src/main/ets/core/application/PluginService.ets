import { SessionNamingPreferences } from './SessionNamingPreferences';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../ssh/HostProfile';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';
import { NetworkProxyPatch, NetworkProxySnapshot, NetworkProxyOperationError, PublicNetworkProxyConfig,
  NetworkProxyStatus, NetworkProxyNode, validateNetworkProxyTarget } from '../network/NetworkProxyModels';

export class PluginTarget {
  targetId: string = 'local';
  name: string = '本机 · AgentGo';
  kind: string = 'local';
}
export class BuiltinPluginSummary {
  id: string = 'network-proxy';
  name: string = '网络代理';
  description: string = '为本机 AgentGo 或指定 SSH 机器上的 Pi 配置应用内网络代理';
  targets: PluginTarget[] = [];
}
export class PluginSnapshot {
  pluginId: string = 'network-proxy';
  targetId: string = 'local';
  targetName: string = '本机 · AgentGo';
  revision: string = '0';
  config: PublicNetworkProxyConfig = new PublicNetworkProxyConfig();
  status: NetworkProxyStatus = new NetworkProxyStatus();
}
export class PluginOperationResult {
  applied: boolean = false;
  errorCode: string = '';
  message: string = '';
  snapshot: PluginSnapshot = new PluginSnapshot();
}
type PluginListener = (snapshot: PluginSnapshot) => void;

/** Shared application boundary for settings and Agent tools; secrets never leave it on reads. */
export class PluginService {
  private static hosts: HostProfile[] = [];
  static initialize(context: common.UIAbilityContext): void { NetworkProxyRuntime.configure(context); SessionNamingPreferences.initialize(context); }
  static setHosts(hosts: HostProfile[]): void {
    PluginService.hosts = hosts.map((host: HostProfile): HostProfile => ({ id: host.id, name: host.name,
      hostname: host.hostname, port: host.port, username: host.username, authentication: host.authentication,
      credentialId: host.credentialId, removed: host.removed }));
    NetworkProxyRuntime.setHosts(PluginService.hosts);
  }
  static list(): Promise<BuiltinPluginSummary[]> {
    const targets: PluginTarget[] = [{ targetId: 'local', name: '本机 · AgentGo', kind: 'local' }];
    PluginService.hosts.filter((host: HostProfile): boolean => !host.removed).forEach((host: HostProfile): void => {
      targets.push({ targetId: host.id, name: host.name, kind: 'ssh' });
    });
    const plugins: BuiltinPluginSummary[] = [{ id: 'network-proxy', name: '网络代理',
      description: '为本机 AgentGo 或指定 SSH 机器上的 Pi 配置应用内网络代理', targets }];
    plugins.push({ id: 'session-naming', name: '会话自动命名', description: '默认开启，首轮回复后生成简短标题；统一作用于全局和项目会话',
      targets: [{targetId: 'local', name: '全部会话 · App 统一设置', kind: 'app'}] });
    return Promise.resolve(plugins);
  }
  static subscribe(listener: PluginListener): () => void {
    const stopNetwork = NetworkProxyRuntime.subscribeSnapshots((value: NetworkProxySnapshot): void => { listener(PluginService.present(value)); });
    const stopNaming = SessionNamingPreferences.subscribe(() => listener(PluginService.namingSnapshot()));
    return () => { stopNetwork(); stopNaming(); };
  }
  static async get(pluginId: string, targetId: string, refresh: boolean = false): Promise<PluginSnapshot> {
    if (pluginId === 'session-naming') { PluginService.validateNamingTarget(targetId); return PluginService.namingSnapshot(); }
    PluginService.validate(pluginId, targetId);
    return PluginService.present(await NetworkProxyRuntime.view(targetId, refresh));
  }
  static async nodes(pluginId: string, targetId: string, refresh: boolean = false): Promise<NetworkProxyNode[]> {
    return (await PluginService.get(pluginId, targetId, refresh)).status.nodes;
  }
  static configure(pluginId: string, targetId: string, patch: NetworkProxyPatch, expectedRevision?: string): Promise<PluginOperationResult> {
    if (pluginId === 'session-naming') {
      try {
        PluginService.validateNamingTarget(targetId);
        if (patch.mode !== undefined || patch.subscriptionUrl !== undefined || patch.subscriptionContent !== undefined || patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined) throw new Error('自动命名只支持启用开关');
        if (patch.enabled === undefined) throw new Error('请指定是否开启自动命名');
        SessionNamingPreferences.setEnabled(patch.enabled, PluginService.parseRevision(expectedRevision));
        const result: PluginOperationResult = { applied: true, errorCode: '', message: patch.enabled ? '自动命名已开启' : '自动命名已关闭', snapshot: PluginService.namingSnapshot() }; return Promise.resolve(result);
      } catch (error) { const result: PluginOperationResult = { applied: false, errorCode: 'CONFIGURATION_FAILED', message: (error as Error).message, snapshot: PluginService.namingSnapshot() }; return Promise.resolve(result); }
    }
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> =>
      NetworkProxyRuntime.configurePatch(targetId, patch, PluginService.parseRevision(expectedRevision)));
  }
  static setEnabled(pluginId: string, targetId: string, enabled: boolean, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.configure(pluginId, targetId, { enabled }, expectedRevision);
  }
  static update(pluginId: string, targetId: string, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => NetworkProxyRuntime.updateView(targetId, PluginService.parseRevision(expectedRevision)));
  }
  static selectNode(pluginId: string, targetId: string, node: string, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => NetworkProxyRuntime.selectNodeView(targetId, node, PluginService.parseRevision(expectedRevision)));
  }
  static test(pluginId: string, targetId: string, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => NetworkProxyRuntime.testView(targetId, PluginService.parseRevision(expectedRevision)));
  }
  private static validateNamingTarget(targetId: string): void {
    if (targetId !== 'local') throw new Error('自动命名为 App 统一设置，请使用 local；同时影响本机与 SSH 会话');
  }
  private static namingSnapshot(): PluginSnapshot {
    const value = SessionNamingPreferences.view();
    return { pluginId: 'session-naming', targetId: 'local', targetName: '全部会话', revision: value.revision.toString(),
      config: { enabled: value.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: value.enabled ? 'enabled' : 'disabled', message: '首轮回复后命名，手动名称优先', node: '', version: '0.1.0', updatedAt: 0, nodes: [] } };
  }
  private static parseRevision(value?: string): number | undefined {
    if (value === undefined) return undefined;
    if (typeof value !== 'string' || !/^(0|[1-9][0-9]*)$/.test(value))
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', '配置版本无效');
    const revision = Number(value);
    if (!Number.isSafeInteger(revision) || revision.toString() !== value)
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', '配置版本无效');
    return revision;
  }
  private static validate(pluginId: string, targetId: string): void {
    if (pluginId !== 'network-proxy') throw new NetworkProxyOperationError('PLUGIN_NOT_FOUND', '找不到这个内置插件');
    validateNetworkProxyTarget(targetId);
    if (targetId !== 'local' && !PluginService.hosts.some((host: HostProfile): boolean => host.id === targetId && !host.removed))
      throw new NetworkProxyOperationError('TARGET_NOT_FOUND', '找不到这台 SSH 机器');
  }
  private static present(value: NetworkProxySnapshot): PluginSnapshot {
    return { pluginId: 'network-proxy', targetId: value.targetId,
      targetName: value.targetId === 'local' ? '本机 · AgentGo' : PluginService.hosts.find((host: HostProfile): boolean => host.id === value.targetId)?.name ?? 'SSH 机器',
      revision: value.revision.toString(), config: value.config, status: value.status };
  }
  private static async mutate(pluginId: string, targetId: string, operation: () => Promise<NetworkProxySnapshot>): Promise<PluginOperationResult> {
    try {
      PluginService.validate(pluginId, targetId);
      const snapshot = PluginService.present(await operation());
      return { applied: true, errorCode: '', message: snapshot.status.message || '操作已完成', snapshot };
    } catch (error) {
      const code = error instanceof NetworkProxyOperationError ? error.code : 'OPERATION_FAILED';
      let snapshot = new PluginSnapshot();
      try { snapshot = await PluginService.get(pluginId, targetId); } catch (_) {}
      const message = (error as Error).message.replace(/(?:https?|ss|ssr|vmess|vless|trojan|hysteria2|tuic):\/\/[^\s]+/gi, '[地址已隐藏]').slice(0, 300);
      return { applied: false, errorCode: code, message: message || '插件操作失败', snapshot };
    }
  }
}
