import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { rcp } from '@kit.RemoteCommunicationKit';
import { HostProfile } from '../ssh/HostProfile';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { AgentRemoteError } from '../agent/AgentRpcClient';
import { AgentResult } from '../agent/AgentProtocol';
import { SubscriptionDownloadMode, NetworkProxyConfig, NetworkProxyStatus, NetworkProxyNode, NetworkProxyPatch, NetworkProxySnapshot,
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
    if (!NetworkProxyRuntime.instance || NetworkProxyRuntime.instance.closed) throw new Error(localized($r('app.string.settings_core_network_service_is_not_initialized_95')));
    return NetworkProxyRuntime.instance;
  }
  static setHosts(hosts: HostProfile[]): void { NetworkProxyRuntime.current().hosts = hosts.map((host: HostProfile): HostProfile =>
    ({ id: host.id, name: host.name, hostname: host.hostname, port: host.port, username: host.username,
      authentication: host.authentication, credentialId: host.credentialId, localEnvironment: host.localEnvironment, removed: host.removed })); }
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
      if (refresh || target !== 'local' && !current.statuses.has(target)) await current.readStatus(target);
      return current.snapshot(target);
    });
  }
  static load(target: string): Promise<NetworkProxyConfig> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxyConfig> => copyNetworkProxyConfig(await current.loadConfig(target)));
  }
  /** Save shared configuration without copying activation, line choice, leases, or starting an SSH service. */
  static applySynced(target: string, shared: NetworkProxyConfig, expected: string,
    guard: () => void = (): void => {}): Promise<boolean> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<boolean> => {
      guard();
      const old = await current.loadConfig(target);
      guard();
      const actual = old.subscriptionUrl || old.subscriptionContent ? JSON.stringify({ subscriptionUrl: old.subscriptionUrl,
        subscriptionContent: old.subscriptionUrl ? '' : old.subscriptionContent }) : '';
      if (actual !== expected || target === 'local' && current.localLeases > 0) return false;
      if (!shared.subscriptionUrl && !shared.subscriptionContent && old.enabled) return false;
      const next = validateNetworkProxyConfig({ enabled: old.enabled, selectedNode: old.selectedNode,
        subscriptionUrl: shared.subscriptionUrl, subscriptionContent: shared.subscriptionContent, mode: old.mode });
      // Retain a downloaded subscription when only mode changes; caches are not cloud data.
      if (next.subscriptionUrl && next.subscriptionUrl === old.subscriptionUrl) next.subscriptionContent = old.subscriptionContent;
      if (target === 'local' && next.enabled && next.subscriptionUrl && !next.subscriptionContent) {
        await current.ensureLocal();
        guard();
        next.subscriptionContent = await fetchProxySubscription(next.subscriptionUrl, current.native.configuration());
        guard();
      }
      if (next.subscriptionContent) next.subscriptionContent = await current.native.normalize(next.subscriptionContent);
      guard();
      if (current.closed || target === 'local' && current.localLeases > 0) return false;
      next.revision = target === 'local' ? (old.revision ?? 0) + 1 : old.revision;
      await current.store.save(target, next);
      current.configs.set(target, next);
      if (target === 'local') current.localReady = false;
      current.publish(target, current.statuses.get(target) ?? new NetworkProxyStatus());
      return true;
    });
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
  static configurePatch(target: string, patch: NetworkProxyPatch, expectedRevision?: number, downloadMode: SubscriptionDownloadMode = 'current'): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    // Capture only recognized optional fields before entering the asynchronous queue.
    const captured = JSON.parse(JSON.stringify(patch)) as NetworkProxyPatch;
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      if (target !== 'local') return current.applyRemotePatch(target, captured, expectedRevision, downloadMode);
      const previous = await current.loadConfig(target); current.assertRevision(previous, expectedRevision);
      let local: NetworkProxyConfig | undefined;
      if (captured.reuseLocalSubscription === true) {
        if (target === 'local') throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_select_an_ssh_machine_to_reuse_the_subscription_96')));
        current.host(target);
        local = await current.serial('local', async (): Promise<NetworkProxyConfig> => current.loadConfig('local'));
      }
      const next = mergeNetworkProxyPatch(previous, captured, local);
      await current.apply(target, next, false, downloadMode); return current.snapshot(target);
    });
  }
  static update(target: string): Promise<NetworkProxyStatus> {
    return NetworkProxyRuntime.updateView(target).then((value: NetworkProxySnapshot): NetworkProxyStatus => value.status);
  }
  static updateView(target: string, expectedRevision?: number, downloadMode: SubscriptionDownloadMode = 'current'): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      if (target !== 'local') {
        await current.ensureRemoteStatus(target); const saved = await current.loadConfig(target); current.assertRevision(saved, expectedRevision);
        const result = await current.remote.request(current.host(target), 'plugins.update', { pluginId: 'network-proxy', proxyRevision: saved.revision });
        current.publish(target, current.remoteStatus(result)); return current.snapshot(target);
      }
      const config = await current.loadConfig(target);
      current.assertRevision(config, expectedRevision);
      if (!config.enabled || !config.subscriptionUrl) throw new Error(localized($r('app.string.settings_core_save_and_enable_the_subscription_link_first_97')));
      await current.apply(target, config, true, downloadMode); return current.snapshot(target);
    });
  }
  static selectNode(target: string, node: string): Promise<NetworkProxyStatus> {
    return NetworkProxyRuntime.selectNodeView(target, node).then((value: NetworkProxySnapshot): NetworkProxyStatus => value.status);
  }
  static selectNodeView(target: string, node: string, expectedRevision?: number): Promise<NetworkProxySnapshot> {
    const current = NetworkProxyRuntime.current();
    return current.serial(target, async (): Promise<NetworkProxySnapshot> => {
      if (target !== 'local') await current.ensureRemoteStatus(target);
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
      if (!config.enabled) throw new Error(localized($r('app.string.settings_core_enable_network_acceleration_first_98')));
      let status: NetworkProxyStatus;
      if (target === 'local') {
        await current.ensureLocal(); const state = await current.native.status();
        status = await current.native.test(state.node);
      } else {
        const result = await current.remote.request(current.host(target), 'plugins.test', { pluginId: 'network-proxy' });
        if (!result.ok || result.delay === undefined || result.delay < 0) throw new Error(localized($r('app.string.settings_core_connection_test_failed_for_the_selected_connection_84')));
        status = current.remoteStatus(await current.remote.request(current.host(target), 'plugins.status', { pluginId: 'network-proxy' }));
        status.nodes = status.nodes.map((value: NetworkProxyNode): NetworkProxyNode =>
          ({ name: value.name, type: value.type, delay: value.name === result.node ? result.delay! : value.delay }));
        status.message = localized($r('app.string.settings_connection_latency'), Math.round(result.delay));
      }
      current.publish(target, status); return current.snapshot(target);
    });
  }
  static acquireLocal(): Promise<NetworkProxyLease> {
    const current = NetworkProxyRuntime.current();
    return current.serial('local', async (): Promise<NetworkProxyLease> => {
      await current.ensureLocal();
      if (current.closed) throw new Error(localized($r('app.string.settings_core_network_service_closed_99')));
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
      if (this.closed) throw new Error(localized($r('app.string.settings_core_network_service_closed_99')));
      try { return await operation(); }
      catch (error) {
        const message = (error as Error).message.replace(/(?:https?|ss|vmess|vless|trojan):\/\/[^\s]+/gi, localized($r('app.string.settings_core_address_hidden_100'))).slice(0, 300);
        const code = error instanceof NetworkProxyOperationError || error instanceof AgentRemoteError ? error.code : 'OPERATION_FAILED';
        if (code !== 'REVISION_CONFLICT' && code !== 'LOCAL_PROXY_BUSY') {
          const before = this.statuses.get(target) ?? new NetworkProxyStatus();
          this.publish(target, { state: 'error', message, node: before.node, version: before.version, updatedAt: before.updatedAt, nodes: before.nodes });
        }
        throw new NetworkProxyOperationError(code, message || localized($r('app.string.settings_core_network_acceleration_action_failed_101')));
      }
    });
    const tail = result.then((): void => {}, (): void => {});
    this.queues.set(target, tail);
    tail.then((): void => { if (this.queues.get(target) === tail) this.queues.delete(target); });
    return result;
  }
  private publish(target: string, value: NetworkProxyStatus): NetworkProxyStatus {
    if (target !== 'local' && value.enabled !== undefined) {
      const config = this.configs.get(target) ?? new NetworkProxyConfig();
      config.enabled = value.enabled === true; config.mode = value.mode ?? 'rule';
      config.selectedNode = value.node; config.revision = value.proxyRevision ?? 0; this.configs.set(target, config);
    }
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
    const visible = publicNetworkProxyConfig(config);
    if (target !== 'local') {
      visible.hasSubscriptionUrl = status.hasSubscriptionUrl ?? false;
      visible.hasSubscriptionContent = status.hasSubscriptionContent ?? false;
      if (status.enabled === undefined) status.state = 'unknown';
    }
    return { targetId: target, revision: config.revision ?? 0, config: visible, status: copyNetworkProxyStatus(status) };
  }
  private assertRevision(config: NetworkProxyConfig, expected?: number): void {
    if (expected !== undefined && (!Number.isSafeInteger(expected) || expected < 0))
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_invalid_configuration_version_102')));
    if (expected !== undefined && expected !== (config.revision ?? 0))
      throw new NetworkProxyOperationError('REVISION_CONFLICT', localized($r('app.string.settings_core_configuration_updated_elsewhere_reload_before_continuing_103')));
  }
  private host(target: string): HostProfile {
    const host = this.hosts.find((value: HostProfile) => value.id === target && !value.removed);
    if (!host) throw new Error(localized($r('app.string.settings_core_select_an_available_ssh_machine_92')));
    return host;
  }
  private async loadConfig(target: string): Promise<NetworkProxyConfig> {
    let config = this.configs.get(target);
    if (!config) { config = await this.store.load(target); this.configs.set(target, config); }
    return copyNetworkProxyConfig(config);
  }
  private remoteStatus(result: AgentResult): NetworkProxyStatus {
    return { enabled: result.enabled, mode: result.mode === 'global' ? 'global' : 'rule', proxyRevision: result.proxyRevision,
      hasSubscriptionUrl: result.hasSubscriptionUrl, hasSubscriptionContent: result.hasSubscriptionContent,
      state: result.status === 'ready' ? 'running' : result.status ?? 'stopped', message: result.message ?? '',
      node: result.selectedNode ?? '', version: result.version ?? '', updatedAt: result.updatedAt ?? 0,
      nodes: (result.nodes ?? []).map((node): NetworkProxyNode => ({ name: node.name, type: node.type, delay: node.delay ?? -1 })) };
  }
  private async readStatus(target: string, startIfNeeded: boolean = false): Promise<NetworkProxyStatus> {
    const config = await this.loadConfig(target);
    // Browsing an optional plugin must not deploy hundreds of MB to an unused host.
    if (target === 'local' && !config.enabled) return this.publish(target, new NetworkProxyStatus());
    if (target === 'local') {
      await this.ensureLocal(); return this.publish(target, await this.native.status());
    }
    try {
      return this.publish(target, this.remoteStatus(await this.remote.request(this.host(target),
        'plugins.status', { pluginId: 'network-proxy' }, startIfNeeded)));
    } catch (error) {
      if ((error as AgentRemoteError).code !== 'REMOTE_NOT_RUNNING') throw error as Error;
      const unknown = new NetworkProxyStatus(); unknown.state = 'unknown'; unknown.message = localized($r('app.string.settings_proxy_unread'));
      return this.publish(target, unknown);
    }
  }
  private async ensureRemoteStatus(target: string): Promise<void> {
    if (this.statuses.get(target)?.proxyRevision === undefined) await this.readStatus(target, true);
    if (this.statuses.get(target)?.proxyRevision === undefined)
      throw new Error(localized($r('app.string.settings_proxy_update_required')));
  }
  private async applyRemotePatch(target: string, patch: NetworkProxyPatch, expected?: number,
    downloadMode: SubscriptionDownloadMode = 'current'): Promise<NetworkProxySnapshot> {
    const oldCache = await this.loadConfig(target);
    const source = patch.reuseLocalSubscription ? await this.serial('local', async (): Promise<NetworkProxyConfig> => this.loadConfig('local')) : undefined;
    mergeNetworkProxyPatch(oldCache, patch, source, false);
    await this.ensureRemoteStatus(target);
    const old = await this.loadConfig(target); this.assertRevision(old, expected);
    const next: NetworkProxyPatch = { enabled: patch.enabled, mode: patch.mode, selectedNode: patch.selectedNode,
      subscriptionUrl: patch.subscriptionUrl, subscriptionContent: patch.subscriptionContent };
    if (patch.reuseLocalSubscription) {
      next.subscriptionUrl = source?.subscriptionUrl; next.subscriptionContent = source?.subscriptionContent;
      next.selectedNode = patch.selectedNode ?? source?.selectedNode;
    }
    if (next.subscriptionContent && next.subscriptionUrl === undefined) next.subscriptionUrl = '';
    if (next.subscriptionUrl && !next.subscriptionContent) {
      if (next.subscriptionUrl === old.subscriptionUrl && old.subscriptionContent) next.subscriptionContent = old.subscriptionContent;
      else {
      const lease = downloadMode === 'direct' ? undefined : await NetworkProxyRuntime.acquireLocal();
      try { next.subscriptionContent = await fetchProxySubscription(next.subscriptionUrl, lease?.proxy ?? 'no-proxy'); }
      finally { lease?.release(); }
      }
    }
    if (next.subscriptionContent) next.subscriptionContent = await this.native.normalize(next.subscriptionContent);
    let result: AgentResult;
    try {
      result = await this.remote.request(this.host(target), 'plugins.configure', {
        pluginId: 'network-proxy', config: next, proxyRevision: old.revision });
    } catch (error) {
      if ((error as AgentRemoteError).code === 'REVISION_CONFLICT') await this.readStatus(target).catch(() => {});
      throw error as Error;
    }
    this.publish(target, this.remoteStatus(result));
    const cache = await this.loadConfig(target);
    if (next.subscriptionUrl !== undefined) cache.subscriptionUrl = next.subscriptionUrl;
    if (next.subscriptionContent !== undefined) cache.subscriptionContent = next.subscriptionContent;
    this.configs.set(target, cache);
    try { await this.store.save(target, cache); }
    catch (_) { throw new Error(localized($r('app.string.settings_proxy_cache_save_failed'))); }
    return this.snapshot(target);
  }
  private assertLocalIdle(target: string): void {
    if (target === 'local' && this.localLeases > 0) throw new NetworkProxyOperationError('LOCAL_PROXY_BUSY', localized($r('app.string.settings_network_proxy_busy')));
  }
  private async ensureLocal(): Promise<void> {
    if (this.localReady) return;
    const config = await this.loadConfig('local');
    if (!config.enabled) { this.localReady = true; return; }
    if (!config.subscriptionContent) throw new Error(localized($r('app.string.settings_core_cached_subscription_missing_update_the_subscription_in_setti_105')));
    this.publish('local', await this.native.apply(config)); this.localReady = true;
  }
  private async apply(target: string, incoming: NetworkProxyConfig, refresh: boolean, downloadMode: SubscriptionDownloadMode = 'current'): Promise<NetworkProxyStatus> {
    this.assertLocalIdle(target);
    if (downloadMode !== 'direct' && downloadMode !== 'current') throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.settings_core_invalid_network_acceleration_configuration_change_71')));
    const old = await this.loadConfig(target); const next = copyNetworkProxyConfig(incoming);
    if (next.enabled && next.subscriptionUrl) {
      if (!refresh && old.subscriptionUrl === next.subscriptionUrl && old.subscriptionContent) next.subscriptionContent = old.subscriptionContent;
      else {
        this.publish(target, { state: 'starting', message: localized($r('app.string.settings_core_downloading_subscription_106')), node: '', version: '', updatedAt: 0, nodes: [] });
        if (downloadMode === 'direct') {
          next.subscriptionContent = await fetchProxySubscription(next.subscriptionUrl, 'no-proxy');
        } else if (target === 'local') {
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
    // Normalize on the phone before either local activation or SSH delivery.
    if (next.subscriptionContent) next.subscriptionContent = await this.native.normalize(next.subscriptionContent);
    if (this.closed) throw new Error(localized($r('app.string.settings_core_network_service_closed_99')));
    this.assertLocalIdle(target);
    const status = await this.native.apply(next);
    if (next.enabled && status.state !== 'running') throw new Error(status.message || localized($r('app.string.settings_core_network_acceleration_could_not_start_107')));
    if (status.node) next.selectedNode = status.node;
    next.revision = (old.revision ?? 0) + 1;
    try { await this.store.save(target, next); }
    catch (_) {
      try {
        await this.native.apply(old);
      } catch (_) { this.localReady = false; throw new Error(localized($r('app.string.settings_core_could_not_save_configuration_or_fully_restore_the_previous_c_108'))); }
      throw new Error(localized($r('app.string.settings_core_could_not_save_configuration_previous_network_acceleration_c_109')));
    }
    this.configs.set(target, next); if (target === 'local') this.localReady = true;
    status.message = next.enabled ? (refresh ? localized($r('app.string.settings_core_subscription_updated_110')) : localized($r('app.string.settings_core_configuration_saved_network_acceleration_enabled_111'))) : localized($r('app.string.settings_core_configuration_saved_network_acceleration_disabled_112'));
    return this.publish(target, status);
  }
  private async select(target: string, name: string): Promise<NetworkProxyStatus> {
    this.assertLocalIdle(target);
    const old = await this.loadConfig(target);
    if (!old.enabled || !name || name.length > 160 || /[\u0000-\u0008\u000a-\u001f\u007f]/.test(name)) throw new Error(localized($r('app.string.settings_core_select_a_valid_connection_113')));
    if (target === 'local') await this.ensureLocal();
    const previous = target === 'local' ? (await this.native.status()).node :
      (await this.remote.request(this.host(target), 'plugins.status', { pluginId: 'network-proxy' })).selectedNode ?? '';
    const status = target === 'local' ? await this.native.select(name) : this.remoteStatus(await this.remote.request(this.host(target),
      'plugins.select', { pluginId: 'network-proxy', node: name, proxyRevision: old.revision }));
    const next = copyNetworkProxyConfig(old); next.selectedNode = name;
    next.revision = target === 'local' ? (old.revision ?? 0) + 1 : status.proxyRevision;
    try { await this.store.save(target, next); }
    catch (_) {
      if (target === 'local' && previous) await this.native.select(previous);
      else if (target !== 'local') {
        this.publish(target, status); throw new Error(localized($r('app.string.settings_proxy_cache_save_failed')));
      }
      throw new Error(localized($r('app.string.settings_core_could_not_save_connection_selection_try_again_114')));
    }
    this.configs.set(target, next); status.message = localized($r('app.string.settings_core_connection_changed_applies_to_subsequent_connections_115'));
    return this.publish(target, status);
  }
}
