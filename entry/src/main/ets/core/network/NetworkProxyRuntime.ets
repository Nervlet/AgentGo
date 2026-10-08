import { common } from '@kit.AbilityKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { HostProfile } from '../ssh/HostProfile';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentResult } from '../agent/AgentProtocol';
import { NetworkProxyConfig, NetworkProxyStatus, NetworkProxyNode, NetworkProxyPatch, NetworkProxySnapshot,
  NetworkProxyOperationError, copyNetworkProxyConfig, copyNetworkProxyStatus, publicNetworkProxyConfig,
  mergeNetworkProxyPatch, validateNetworkProxyConfig, validateNetworkProxyTarget } from './NetworkProxyModels';
import { NetworkProxyStore } from './NetworkProxyStore';
import { NetworkProxyNative } from './NetworkProxyNative';
import { NetworkProxyRemote } from './NetworkProxyRemote';
import { fetchProxySubscription } from './NetworkProxySubscription';

type ProxyListener = (targetId: string, status: NetworkProxyStatus) => void;
type ProxySnapshotListener = (snapshot: NetworkProxySnapshot) => void;

export class NetworkProxyLease {
  proxy: rcp.ProxyConfiguration;
  private releaseAction?: () => void;
  constructor(proxy: rcp.ProxyConfiguration, releaseAction: () => void) { this.proxy = proxy; this.releaseAction = releaseAction; }
  release(): void { const action = this.releaseAction; this.releaseAction = undefined; action?.(); }
}

/** Owns proxy state; UI changes and concurrent model requests use the same serialized control path. */
export class NetworkProxyRuntime {
  private static instance?: NetworkProxyRuntime;
  private store: NetworkProxyStore;
  private native: NetworkProxyNative;
  private remote: NetworkProxyRemote;
  private hosts: HostProfile[] = [];
  private configs: Map<string, NetworkProxyConfig> = new Map<string, NetworkProxyConfig>();
  private statuses: Map<string, NetworkProxyStatus> = new Map<string, NetworkProxyStatus>();
  private queues: Map<string, Promise<void>> = new Map<string, Promise<void>>();
  private listeners: Set<ProxyListener> = new Set<ProxyListener>();
  private snapshotListeners: Set<ProxySnapshotListener> = new Set<ProxySnapshotListener>();
  private localReady: boolean = false;
  private localLeases: number = 0;
  private closed: boolean = false;

  private constructor(context: common.UIAbilityContext) {
    CredentialRuntime.configure(context);
    this.store = new NetworkProxyStore(context);
    this.native = new NetworkProxyNative(context.filesDir + '/network-proxy/core');
    this.remote = new NetworkProxyRemote(context, (target: string, message: string): void => {
      this.publish(target, { state: 'starting', message, node: '', version: '', updatedAt: 0, nodes: [] });
    });
  }
  static configure(context: common.UIAbilityContext): void {
    if (!NetworkProxyRuntime.instance) NetworkProxyRuntime.instance = new NetworkProxyRuntime(context);
  }
  private static current(): NetworkProxyRuntime {
    if (!NetworkProxyRuntime.instance || NetworkProxyRuntime.instance.closed) throw new Error('网络服务未初始化');
    return NetworkProxyRuntime.instance;
  }
  static setHosts(hosts: HostProfile[]): void { NetworkProxyRuntime.current().hosts = hosts.map((host: HostProfile): HostProfile =>
    ({ id: host.id, name: host.name, hostname: host.hostname, port: host.port, username: host.username,
      authentication: host.authentication, credentialId: host.credentialId, removed: host.removed })); }
  static subscribe(listener: ProxyListener): () => void {
    const current = NetworkProxyRuntime.current(); current.listeners.add(listener);
    return (): void => { current.listeners.delete(listener); };
  }
  static subscribeSnapshots(listener: ProxySnapshotListener): () => void {
    const current = NetworkProxyRuntime.current(); current.snapshotListeners.add(listener);
    return (): void => { current.snapshotListeners.delete(listener); };
  }
  static view(target: string, refresh: boolean = false): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      await current.loadConfig(target);
      if (refresh) await current.readStatus(target);
      return current.snapshot(target);
    });
  }
  static load(target: string): Promise<NetworkProxyConfig> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxyConfig> => copyNetworkProxyConfig(await current.loadConfig(target)));
  }
  static status(target: string): Promise<NetworkProxyStatus> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxyStatus> => current.readStatus(target));
  }
  static save(target: string, config: NetworkProxyConfig): Promise<NetworkProxyStatus> {
    const next = validateNetworkProxyConfig(config);
    return NetworkProxyRuntime.configurePatch(target, { enabled: next.enabled, mode: next.mode, selectedNode: next.selectedNode,
      subscriptionUrl: next.subscriptionUrl, subscriptionContent: next.subscriptionContent }).then((value: NetworkProxySnapshot): NetworkProxyStatus => value.status);
  }
  static configurePatch(target: string, patch: NetworkProxyPatch, expectedRevision?: number): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    // Capture only recognized optional fields before entering the asynchronous queue.
    const captured = JSON.parse(JSON.stringify(patch)) as NetworkProxyPatch;
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      const previous = await current.loadConfig(target); current.assertRevision(previous, expectedRevision);
      let local: NetworkProxyConfig | undefined;
      if (captured.reuseLocalSubscription === true) {
        if (target === 'local') throw new NetworkProxyOperationError('INVALID_ARGUMENT', '请选择需要复用订阅的 SSH 机器');
        current.host(target);
        local = await current.serial('local', async (): Promise<NetworkProxyConfig> => current.loadConfig('local'));
      }
      const next = mergeNetworkProxyPatch(previous, captured, local);
      await current.apply(target, next, false); return current.snapshot(target);
    });
  }
  static update(target: string): Promise<NetworkProxyStatus> {
    return NetworkProxyRuntime.updateView(target).then((value: NetworkProxySnapshot): NetworkProxyStatus => value.status);
  }
  static updateView(target: string, expectedRevision?: number): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      const config = await current.loadConfig(target);
      current.assertRevision(config, expectedRevision);
      if (!config.enabled || !config.subscriptionUrl) throw new Error('请先保存并启用订阅链接');
      await current.apply(target, config, true); return current.snapshot(target);
    });
  }
  static selectNode(target: string, node: string): Promise<NetworkProxyStatus> {
    return NetworkProxyRuntime.selectNodeView(target, node).then((value: NetworkProxySnapshot): NetworkProxyStatus => value.status);
  }
  static selectNodeView(target: string, node: string, expectedRevision?: number): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      current.assertRevision(await current.loadConfig(target), expectedRevision);
      await current.select(target, node); return current.snapshot(target);
    });
  }
  static test(target: string): Promise<NetworkProxyStatus> {
    return NetworkProxyRuntime.testView(target).then((value: NetworkProxySnapshot): NetworkProxyStatus => value.status);
  }
  static testView(target: string, expectedRevision?: number): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      const config = await current.loadConfig(target);
      current.assertRevision(config, expectedRevision);
      if (!config.enabled) throw new Error('请先启用代理');
      let status: NetworkProxyStatus;
      if (target === 'local') {
        await current.ensureLocal(); const state = await current.native.status();
        status = await current.native.test(state.node);
      } else {
        const result = await current.remote.request(current.host(target), 'plugins.test', { pluginId: 'network-proxy' });
        if (!result.ok || result.delay === undefined || result.delay < 0) throw new Error('所选线路连接测试失败');
        status = current.remoteStatus(await current.remote.request(current.host(target), 'plugins.status', { pluginId: 'network-proxy' }));
        status.nodes = status.nodes.map((value: NetworkProxyNode): NetworkProxyNode =>
          ({ name: value.name, type: value.type, delay: value.name === result.node ? result.delay! : value.delay }));
        status.message = '连接成功 · ' + Math.round(result.delay) + ' ms';
      }
      current.publish(target, status); return current.snapshot(target);
    });
  }
  static acquireLocal(): Promise<NetworkProxyLease> {
    const current = NetworkProxyRuntime.current();
    return current.serial('local', async (): Promise<NetworkProxyLease> => {
      await current.ensureLocal();
      if (current.closed) throw new Error('网络服务已关闭');
      current.localLeases += 1;
      return new NetworkProxyLease(current.native.configuration(), (): void => { current.localLeases -= 1; });
    });
  }
  static dispose(): void {
    const current = NetworkProxyRuntime.instance;
    NetworkProxyRuntime.instance = undefined;
    if (!current) return;
    current.closed = true; current.listeners.clear(); current.snapshotListeners.clear(); current.remote.dispose();
    // Stop after pending native work so a late start cannot outlive the ability.
    const pending = current.queues.get('local') ?? Promise.resolve();
    pending.then(() => current.native.dispose()).catch(() => {});
  }
  private serial<T>(target: string, operation: () => Promise<T>): Promise<T> {
    validateNetworkProxyTarget(target);
    const previous = this.queues.get(target) ?? Promise.resolve();
    const result = previous.then(async (): Promise<T> => {
      if (this.closed) throw new Error('网络服务已关闭');
      try { return await operation(); }
      catch (error) {
        const message = (error as Error).message.replace(/(?:https?|ss|vmess|vless|trojan):\/\/[^\s]+/gi, '[地址已隐藏]').slice(0, 300);
        const code = error instanceof NetworkProxyOperationError ? error.code : 'OPERATION_FAILED';
        if (code !== 'REVISION_CONFLICT' && code !== 'LOCAL_PROXY_BUSY') {
          const before = this.statuses.get(target) ?? new NetworkProxyStatus();
          this.publish(target, { state: 'error', message, node: before.node, version: before.version, updatedAt: before.updatedAt, nodes: before.nodes });
        }
        throw new NetworkProxyOperationError(code, message || '代理操作失败');
      }
    });
    const tail = result.then((): void => {}, (): void => {});
    this.queues.set(target, tail);
    tail.then((): void => { if (this.queues.get(target) === tail) this.queues.delete(target); });
    return result;
  }
  private publish(target: string, value: NetworkProxyStatus): NetworkProxyStatus {
    this.statuses.set(target, copyNetworkProxyStatus(value));
    if (!this.closed) {
      this.listeners.forEach((listener: ProxyListener): void => { try { listener(target, copyNetworkProxyStatus(value)); } catch (_) {} });
      this.snapshotListeners.forEach((listener: ProxySnapshotListener): void => { try { listener(this.snapshot(target)); } catch (_) {} });
    }
    return copyNetworkProxyStatus(value);
  }
  private snapshot(target: string): NetworkProxySnapshot {
    const config = this.configs.get(target) ?? new NetworkProxyConfig();
    let status = this.statuses.get(target);
    if (!status) { status = new NetworkProxyStatus(); if (config.enabled) status.state = 'idle'; }
    return { targetId: target, revision: config.revision ?? 0, config: publicNetworkProxyConfig(config), status: copyNetworkProxyStatus(status) };
  }
  private assertRevision(config: NetworkProxyConfig, expected?: number): void {
    if (expected !== undefined && (!Number.isSafeInteger(expected) || expected < 0))
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', '配置版本无效');
    if (expected !== undefined && expected !== (config.revision ?? 0))
      throw new NetworkProxyOperationError('REVISION_CONFLICT', '配置已在其他位置更新，请重新读取后再操作');
  }
  private host(target: string): HostProfile {
    const host = this.hosts.find((value: HostProfile) => value.id === target && !value.removed);
    if (!host) throw new Error('请选择可用的 SSH 机器');
    return host;
  }
  private async loadConfig(target: string): Promise<NetworkProxyConfig> {
    let config = this.configs.get(target);
    if (!config) { config = await this.store.load(target); this.configs.set(target, config); }
    return copyNetworkProxyConfig(config);
  }
  private remoteStatus(result: AgentResult): NetworkProxyStatus {
    return { state: result.status === 'ready' ? 'running' : result.status ?? 'stopped', message: result.message ?? '',
      node: result.selectedNode ?? '', version: result.version ?? '', updatedAt: result.updatedAt ?? 0,
      nodes: (result.nodes ?? []).map((node): NetworkProxyNode => ({ name: node.name, type: node.type, delay: node.delay ?? -1 })) };
  }
  private async readStatus(target: string): Promise<NetworkProxyStatus> {
    const config = await this.loadConfig(target);
    // Browsing an optional plugin must not deploy hundreds of MB to an unused host.
    if (!config.enabled) return this.publish(target, new NetworkProxyStatus());
    if (target === 'local') {
      await this.ensureLocal(); return this.publish(target, await this.native.status());
    }
    return this.publish(target, this.remoteStatus(await this.remote.request(this.host(target), 'plugins.status', { pluginId: 'network-proxy' })));
  }
  private assertLocalIdle(target: string): void {
    if (target === 'local' && this.localLeases > 0) throw new NetworkProxyOperationError('LOCAL_PROXY_BUSY', '本机 Agent 正在请求模型，请等本轮完成后修改代理');
  }
  private async ensureLocal(): Promise<void> {
    if (this.localReady) return;
    const config = await this.loadConfig('local');
    if (!config.enabled) { this.localReady = true; return; }
    if (!config.subscriptionContent) throw new Error('代理缺少缓存的订阅，请在设置中更新订阅');
    this.publish('local', await this.native.apply(config)); this.localReady = true;
  }
  private async apply(target: string, incoming: NetworkProxyConfig, refresh: boolean): Promise<NetworkProxyStatus> {
    this.assertLocalIdle(target);
    const old = await this.loadConfig(target); const next = copyNetworkProxyConfig(incoming);
    if (next.enabled && next.subscriptionUrl) {
      if (!refresh && old.subscriptionUrl === next.subscriptionUrl && old.subscriptionContent) next.subscriptionContent = old.subscriptionContent;
      else {
        this.publish(target, { state: 'starting', message: '正在下载订阅…', node: '', version: '', updatedAt: 0, nodes: [] });
        if (target === 'local') {
          // Already inside the local queue: do not recursively acquire it.
          await this.ensureLocal();
          next.subscriptionContent = await fetchProxySubscription(next.subscriptionUrl, this.native.configuration());
        } else {
          // Restore a saved phone proxy before bootstrapping an SSH subscription.
          // Queueing and a lease prevent concurrent local edits from stopping it.
          const lease = await NetworkProxyRuntime.acquireLocal();
          try { next.subscriptionContent = await fetchProxySubscription(next.subscriptionUrl, lease.proxy); }
          finally { lease.release(); }
        }
      }
    } else if (!next.enabled && next.subscriptionUrl && old.subscriptionUrl === next.subscriptionUrl && !next.subscriptionContent) {
      next.subscriptionContent = old.subscriptionContent;
    }
    if (this.closed) throw new Error('网络服务已关闭');
    this.assertLocalIdle(target);
    let status = target === 'local' ? await this.native.apply(next) : this.remoteStatus(await this.remote.request(this.host(target),
      'plugins.configure', { pluginId: 'network-proxy', config: next }));
    if (next.enabled && status.state !== 'running') throw new Error(status.message || '代理未能启动');
    if (status.node) next.selectedNode = status.node;
    next.revision = (old.revision ?? 0) + 1;
    try { await this.store.save(target, next); }
    catch (_) {
      try {
        if (target === 'local') await this.native.apply(old);
        else await this.remote.request(this.host(target), 'plugins.configure', { pluginId: 'network-proxy', config: old });
      } catch (_) { this.localReady = false; throw new Error('配置保存失败，恢复旧配置也未完成，请重新检查代理状态'); }
      throw new Error('配置保存失败，已恢复原代理配置');
    }
    this.configs.set(target, next); if (target === 'local') this.localReady = true;
    status.message = next.enabled ? (refresh ? '订阅已更新' : '配置已保存，网络加速已启用') : '配置已保存，网络加速已关闭';
    return this.publish(target, status);
  }
  private async select(target: string, name: string): Promise<NetworkProxyStatus> {
    this.assertLocalIdle(target);
    const old = await this.loadConfig(target);
    if (!old.enabled || !name || name.length > 160 || /[\u0000-\u001f\u007f]/.test(name)) throw new Error('请选择有效线路');
    if (target === 'local') await this.ensureLocal();
    const previous = target === 'local' ? (await this.native.status()).node :
      (await this.remote.request(this.host(target), 'plugins.status', { pluginId: 'network-proxy' })).selectedNode ?? '';
    const status = target === 'local' ? await this.native.select(name) : this.remoteStatus(await this.remote.request(this.host(target),
      'plugins.select', { pluginId: 'network-proxy', node: name }));
    const next = copyNetworkProxyConfig(old); next.selectedNode = name; next.revision = (old.revision ?? 0) + 1;
    try { await this.store.save(target, next); }
    catch (_) {
      if (previous) {
        if (target === 'local') await this.native.select(previous);
        else await this.remote.request(this.host(target), 'plugins.select', { pluginId: 'network-proxy', node: previous });
      }
      throw new Error('线路选择保存失败，请重试');
    }
    this.configs.set(target, next); status.message = '线路已切换，后续连接生效';
    return this.publish(target, status);
  }
}
