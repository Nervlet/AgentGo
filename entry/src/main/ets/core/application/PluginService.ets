import { SessionNamingPreferences } from './SessionNamingPreferences';
import { CuratedPluginRuntime } from '../plugins/CuratedPluginRuntime';
import { CuratedPluginState, isCuratedPlugin } from '../plugins/CuratedPluginModels';
import { common } from '@kit.AbilityKit';
import { LinuxSandboxRuntime } from '../linux/LinuxSandboxRuntime';
import { LinuxSandboxSnapshot } from '../linux/LinuxSandboxModels';
import { HostProfile } from '../ssh/HostProfile';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';
import { NetworkProxyPatch, NetworkProxySnapshot, NetworkProxyOperationError, PublicNetworkProxyConfig,
  NetworkProxyStatus, validateNetworkProxyTarget } from '../network/NetworkProxyModels';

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
  linux?: LinuxSandboxSnapshot;
  curated?: CuratedPluginState;
  pluginId: string = 'network-proxy';
  targetId: string = 'local';
  targetName: string = '本机 · AgentGo';
  revision: string = '0';
  config: PublicNetworkProxyConfig = new PublicNetworkProxyConfig();
  status: NetworkProxyStatus = new NetworkProxyStatus();
}
export interface PluginOperationResult { message: string; snapshot: PluginSnapshot; }
export class PluginOperationError extends Error {
  code: string;
  snapshot?: PluginSnapshot;
  constructor(code: string, message: string, snapshot?: PluginSnapshot) {
    super(message.replace(/(?:https?|ss|ssr|vmess|vless|trojan|hysteria2|tuic):\/\/[^\s]+/gi, '[地址已隐藏]').slice(0, 300) || '插件操作失败');
    this.code = code; this.snapshot = snapshot;
  }
}
export class PluginConfigurationPatch extends NetworkProxyPatch { noSandbox?: boolean; }

type PluginListener = (snapshot: PluginSnapshot) => void;

/** Shared application boundary for settings and Agent tools; secrets never leave it on reads. */
export class PluginService {
  private static hosts: HostProfile[] = [];
  static initialize(context: common.UIAbilityContext): void { NetworkProxyRuntime.configure(context); SessionNamingPreferences.initialize(context); CuratedPluginRuntime.configure(context); LinuxSandboxRuntime.configure(context); }
  static setHosts(hosts: HostProfile[]): void {
    PluginService.hosts = hosts.map((host: HostProfile): HostProfile => ({ id: host.id, name: host.name,
      hostname: host.hostname, port: host.port, username: host.username, authentication: host.authentication,
      credentialId: host.credentialId, removed: host.removed }));
    NetworkProxyRuntime.setHosts(PluginService.hosts);
    CuratedPluginRuntime.setHosts(PluginService.hosts);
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
    plugins.push({ id: 'local-linux', name: '本机 Linux', description: '默认开启，按需下载 Linux 环境，在手机运行命令并读写手机工作区',
      targets: [{ targetId: 'local', name: '本机 · 手机工作区', kind: 'local' }] });
    ['web-access', 'browser-use'].forEach((id: string): void => { plugins.push({ id, name: id === 'web-access' ? 'Web Access' : 'Browser Use',
      description: id === 'web-access' ? '精选第三方插件：网页搜索、正文提取和结果分页' : '精选第三方插件：本地无头浏览器、按会话保存登录状态',
      targets: targets.filter((target: PluginTarget): boolean => target.kind === 'ssh') }); });
    return Promise.resolve(plugins);
  }
  static subscribe(listener: PluginListener): () => void {
    const stopNetwork = NetworkProxyRuntime.subscribeSnapshots((value: NetworkProxySnapshot): void => { listener(PluginService.present(value)); });
    const stopNaming = SessionNamingPreferences.subscribe(() => listener(PluginService.namingSnapshot()));
    const stopLinux = LinuxSandboxRuntime.subscribe(() => listener(PluginService.linuxSnapshot()));
    const stopCurated = CuratedPluginRuntime.subscribe((target: string, value: CuratedPluginState): void => listener(PluginService.curatedSnapshot(target, value)));
    return () => { stopNetwork(); stopNaming(); stopLinux(); stopCurated(); };
  }
  static async get(pluginId: string, targetId: string, refresh: boolean = false): Promise<PluginSnapshot> {
    if (pluginId === 'local-linux') { PluginService.validateLinuxTarget(targetId); return PluginService.linuxSnapshot(); }
    if (isCuratedPlugin(pluginId)) return PluginService.curatedSnapshot(targetId, await CuratedPluginRuntime.status(pluginId, targetId));
    if (pluginId === 'session-naming') { PluginService.validateNamingTarget(targetId); return PluginService.namingSnapshot(); }
    PluginService.validate(pluginId, targetId);
    return PluginService.present(await NetworkProxyRuntime.view(targetId, refresh));
  }
  static async configure(pluginId: string, targetId: string, patch: PluginConfigurationPatch, expectedRevision?: string): Promise<PluginOperationResult> {
    if (pluginId === 'local-linux') {
      PluginService.validateLinuxTarget(targetId);
      if (typeof patch.enabled !== 'boolean' || patch.mode !== undefined || patch.subscriptionUrl !== undefined || patch.subscriptionContent !== undefined ||
        patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined || patch.noSandbox !== undefined)
        throw new Error('本机 Linux 只支持启用开关');
      await LinuxSandboxRuntime.service().setEnabled(patch.enabled, PluginService.parseRevision(expectedRevision));
      return { message: patch.enabled ? '本机 Linux 已启用' : '本机 Linux 已暂停，软件与工作文件保留', snapshot: PluginService.linuxSnapshot() };
    }
    if (isCuratedPlugin(pluginId)) return PluginService.configureCurated(pluginId, targetId, patch, expectedRevision);
    if (pluginId === 'session-naming') {
      try {
        PluginService.validateNamingTarget(targetId);
        if (patch.mode !== undefined || patch.subscriptionUrl !== undefined || patch.subscriptionContent !== undefined || patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined || patch.noSandbox !== undefined) throw new Error('自动命名只支持启用开关');
        if (patch.enabled === undefined) throw new Error('请指定是否开启自动命名');
        SessionNamingPreferences.setEnabled(patch.enabled, PluginService.parseRevision(expectedRevision));
        return { message: patch.enabled ? '自动命名已开启' : '自动命名已关闭', snapshot: PluginService.namingSnapshot() };
      } catch (error) { throw PluginService.failure(error as Error, 'CONFIGURATION_FAILED', PluginService.namingSnapshot()); }
    }
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => {
      if (patch.noSandbox !== undefined ||
        Object.keys(patch).some((key: string): boolean => !['enabled', 'mode', 'subscriptionUrl', 'subscriptionContent', 'selectedNode', 'reuseLocalSubscription', 'noSandbox'].includes(key)))
        throw new NetworkProxyOperationError('INVALID_ARGUMENT', '网络代理配置包含其他插件的字段');
      const network: NetworkProxyPatch = { enabled: patch.enabled, mode: patch.mode, subscriptionUrl: patch.subscriptionUrl,
        subscriptionContent: patch.subscriptionContent, selectedNode: patch.selectedNode, reuseLocalSubscription: patch.reuseLocalSubscription };
      return NetworkProxyRuntime.configurePatch(targetId, network, PluginService.parseRevision(expectedRevision));
    });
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
  private static curatedSnapshot(target: string, state: CuratedPluginState): PluginSnapshot {
    return { pluginId: state.id, targetId: target, targetName: PluginService.hosts.find((host: HostProfile): boolean => host.id === target)?.name ?? 'SSH 机器',
      revision: state.revision, curated: state, config: { enabled: state.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: state.state, message: state.message, version: '', updatedAt: 0, node: '', nodes: [] } };
  }
  static async install(id: string, target: string, revision: string, operationId: string = ''): Promise<PluginOperationResult> {
    let snapshot: PluginSnapshot | undefined = undefined;
    try {
      if (id === 'local-linux') {
        PluginService.validateLinuxTarget(target);
        snapshot = PluginService.linuxSnapshot();
        if (revision !== snapshot.revision) throw new Error('配置已更新，请重新读取');
        LinuxSandboxRuntime.service().install();
        return { message: '正在准备本机 Linux，请查询插件状态', snapshot: PluginService.linuxSnapshot() };
      }
      if (!isCuratedPlugin(id)) throw new Error('此插件不支持安装操作');
      snapshot = await PluginService.get(id, target);
      const state = await CuratedPluginRuntime.install(id, target, revision, operationId);
      return { message: state.message || '安装任务已提交，请读取插件状态', snapshot: PluginService.curatedSnapshot(target, state) };
    } catch (error) { throw PluginService.failure(error as Error, 'INSTALLATION_FAILED', snapshot); }
  }
  private static async configureCurated(id: string, target: string, patch: PluginConfigurationPatch, revision?: string): Promise<PluginOperationResult> {
    let snapshot: PluginSnapshot | undefined = undefined;
    try {
      snapshot = await PluginService.get(id, target);
      if ((patch.enabled === undefined && patch.noSandbox === undefined) || patch.mode !== undefined || patch.subscriptionUrl !== undefined ||
        patch.subscriptionContent !== undefined || patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined ||
        (patch.noSandbox !== undefined && id !== 'browser-use'))
        throw new Error('精选插件支持启用开关，Browser Use 还支持浏览器沙箱设置');
      const state = await CuratedPluginRuntime.save(id, target, { enabled: patch.enabled ?? snapshot.curated!.enabled,
        noSandbox: patch.noSandbox }, revision ?? snapshot.revision);
      return { message: state.enabled ? '插件已启用' : '插件已停用', snapshot: PluginService.curatedSnapshot(target, state) };
    } catch (error) { throw PluginService.failure(error as Error, 'CONFIGURATION_FAILED', snapshot); }
  }
  private static validateNamingTarget(targetId: string): void {
    if (targetId !== 'local') throw new Error('自动命名为 App 统一设置，请使用 local；同时影响本机与 SSH 会话');
  }
  private static validateLinuxTarget(targetId: string): void { if (targetId !== 'local') throw new Error('本机 Linux 请使用 local 目标'); }
  private static linuxSnapshot(): PluginSnapshot {
    const value = LinuxSandboxRuntime.view();
    return { pluginId: 'local-linux', targetId: 'local', targetName: '本机 · 手机工作区', revision: value.revision.toString(), linux: value,
      config: { enabled: value.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: value.state, message: value.message, version: 'Alpine Linux / ARM64 TCI', updatedAt: 0, node: '', nodes: [] } };
  }
  private static namingSnapshot(): PluginSnapshot {
    const value = SessionNamingPreferences.view();
    return { pluginId: 'session-naming', targetId: 'local', targetName: '全部会话', revision: value.revision.toString(),
      config: { enabled: value.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: value.enabled ? 'enabled' : 'disabled', message: '首轮回复后命名，手动名称优先', node: '', version: '', updatedAt: 0, nodes: [] } };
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
  private static failure(error: Error, code: string, snapshot?: PluginSnapshot): PluginOperationError {
    return new PluginOperationError(error instanceof NetworkProxyOperationError ? error.code : code, error.message, snapshot);
  }
  private static async mutate(pluginId: string, targetId: string, operation: () => Promise<NetworkProxySnapshot>): Promise<PluginOperationResult> {
    try {
      PluginService.validate(pluginId, targetId);
      const snapshot = PluginService.present(await operation());
      return { message: snapshot.status.message || '操作已完成', snapshot };
    } catch (error) {
      let snapshot: PluginSnapshot | undefined = undefined;
      try { snapshot = await PluginService.get(pluginId, targetId); } catch (_) {}
      throw PluginService.failure(error as Error, 'OPERATION_FAILED', snapshot);
    }
  }
}
