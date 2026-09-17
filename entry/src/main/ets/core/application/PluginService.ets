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
  static initialize(context: common.UIAbilityContext): void { NetworkProxyRuntime.configure(context); }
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
    return Promise.resolve(plugins);
  }
  static subscribe(listener: PluginListener): () => void {
    return NetworkProxyRuntime.subscribeSnapshots((value: NetworkProxySnapshot): void => { listener(PluginService.present(value)); });
  }
  static async get(pluginId: string, targetId: string, refresh: boolean = false): Promise<PluginSnapshot> {
    PluginService.validate(pluginId, targetId);
    return PluginService.present(await NetworkProxyRuntime.view(targetId, refresh));
  }
  static async nodes(pluginId: string, targetId: string, refresh: boolean = false): Promise<NetworkProxyNode[]> {
    return (await PluginService.get(pluginId, targetId, refresh)).status.nodes;
  }
  static configure(pluginId: string, targetId: string, patch: NetworkProxyPatch, expectedRevision?: string): Promise<PluginOperationResult> {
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
