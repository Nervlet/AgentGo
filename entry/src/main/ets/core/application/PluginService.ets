import { localized } from '../../shared/i18n/Localization';
import { SessionNamingPreferences } from './SessionNamingPreferences';
import { CuratedPluginRuntime } from '../plugins/CuratedPluginRuntime';
import { CuratedPluginState, isCuratedPlugin } from '../plugins/CuratedPluginModels';
import { common } from '@kit.AbilityKit';
import { LinuxSandboxRuntime } from '../linux/LinuxSandboxRuntime';
import { LinuxSandboxSnapshot } from '../linux/LinuxSandboxModels';
import { HostProfile } from '../ssh/HostProfile';
import { NetworkProxyRuntime } from '../network/NetworkProxyRuntime';
import { SubscriptionDownloadMode, NetworkProxyPatch, NetworkProxySnapshot, NetworkProxyOperationError, PublicNetworkProxyConfig,
  NetworkProxyStatus, validateNetworkProxyTarget } from '../network/NetworkProxyModels';

export class PluginTarget {
  targetId: string = 'local';
  name: string = localized($r('app.string.application_this_device_agentgo'));
  kind: string = 'local';
}
export class BuiltinPluginSummary {
  id: string = 'network-proxy';
  name: string = localized($r('app.string.application_network_acceleration'));
  description: string = localized($r('app.string.application_configure_network_routes_for_model_requests_and_resource_download'));
  targets: PluginTarget[] = [];
}
export class PluginSnapshot {
  linux?: LinuxSandboxSnapshot;
  curated?: CuratedPluginState;
  pluginId: string = 'network-proxy';
  targetId: string = 'local';
  targetName: string = localized($r('app.string.application_this_device_agentgo'));
  revision: string = '0';
  config: PublicNetworkProxyConfig = new PublicNetworkProxyConfig();
  status: NetworkProxyStatus = new NetworkProxyStatus();
}
export interface PluginOperationResult { message: string; snapshot: PluginSnapshot; }
export class PluginOperationError extends Error {
  code: string;
  snapshot?: PluginSnapshot;
  constructor(code: string, message: string, snapshot?: PluginSnapshot) {
    super(message.replace(/(?:https?|ss|ssr|vmess|vless|trojan|hysteria2|tuic):\/\/[^\s]+/gi, localized($r('app.string.application_address_hidden'))).slice(0, 300) || localized($r('app.string.application_plugin_operation_failed')));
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
    const targets: PluginTarget[] = [{ targetId: 'local', name: localized($r('app.string.application_this_device_agentgo')), kind: 'local' }];
    PluginService.hosts.filter((host: HostProfile): boolean => !host.removed).forEach((host: HostProfile): void => {
      targets.push({ targetId: host.id, name: host.name, kind: 'ssh' });
    });
    const plugins: BuiltinPluginSummary[] = [{ id: 'network-proxy', name: localized($r('app.string.application_network_acceleration')),
      description: localized($r('app.string.application_configure_network_routes_for_model_requests_and_resource_download')), targets }];
    plugins.push({ id: 'session-naming', name: localized($r('app.string.application_automatic_chat_naming')), description: localized($r('app.string.application_enabled_by_default_generates_short_titles_after_the_first_reply_f')),
      targets: [{targetId: 'local', name: localized($r('app.string.application_all_chats_app_wide_setting')), kind: 'app'}] });
    plugins.push({ id: 'local-linux', name: localized($r('app.string.application_local_linux')), description: localized($r('app.string.application_enabled_by_default_downloads_linux_as_needed_to_run_commands_and_')),
      targets: [{ targetId: 'local', name: localized($r('app.string.application_this_device_phone_workspace')), kind: 'local' }] });
    ['web-access', 'browser-use'].forEach((id: string): void => { plugins.push({ id, name: id === 'web-access' ? 'Web Access' : 'Browser Use',
      description: id === 'web-access' ? localized($r('app.string.application_curated_third_party_plugin_web_search_text_extraction_and_paginat')) : localized($r('app.string.application_curated_third_party_plugin_local_headless_browser_with_login_stat')),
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
  static async configure(pluginId: string, targetId: string, patch: PluginConfigurationPatch, expectedRevision?: string, downloadMode: SubscriptionDownloadMode = 'current'): Promise<PluginOperationResult> {
    if (pluginId === 'local-linux') {
      PluginService.validateLinuxTarget(targetId);
      if (typeof patch.enabled !== 'boolean' || patch.mode !== undefined || patch.subscriptionUrl !== undefined || patch.subscriptionContent !== undefined ||
        patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined || patch.noSandbox !== undefined)
        throw new Error(localized($r('app.string.application_local_linux_only_supports_enabling_or_disabling')));
      await LinuxSandboxRuntime.service().setEnabled(patch.enabled, PluginService.parseRevision(expectedRevision));
      return { message: patch.enabled ? localized($r('app.string.application_local_linux_enabled')) : localized($r('app.string.application_local_linux_paused_software_and_workspace_files_are_preserved')), snapshot: PluginService.linuxSnapshot() };
    }
    if (isCuratedPlugin(pluginId)) return PluginService.configureCurated(pluginId, targetId, patch, expectedRevision);
    if (pluginId === 'session-naming') {
      try {
        PluginService.validateNamingTarget(targetId);
        if (patch.mode !== undefined || patch.subscriptionUrl !== undefined || patch.subscriptionContent !== undefined || patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined || patch.noSandbox !== undefined) throw new Error(localized($r('app.string.application_automatic_naming_only_supports_enabling_or_disabling')));
        if (patch.enabled === undefined) throw new Error(localized($r('app.string.application_specify_whether_to_enable_automatic_naming')));
        SessionNamingPreferences.setEnabled(patch.enabled, PluginService.parseRevision(expectedRevision));
        return { message: patch.enabled ? localized($r('app.string.application_automatic_naming_enabled')) : localized($r('app.string.application_automatic_naming_disabled')), snapshot: PluginService.namingSnapshot() };
      } catch (error) { throw PluginService.failure(error as Error, 'CONFIGURATION_FAILED', PluginService.namingSnapshot()); }
    }
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => {
      if (patch.noSandbox !== undefined ||
        Object.keys(patch).some((key: string): boolean => !['enabled', 'mode', 'subscriptionUrl', 'subscriptionContent', 'selectedNode', 'reuseLocalSubscription', 'noSandbox'].includes(key)))
        throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.application_network_acceleration_configuration_contains_fields_for_other_plug')));
      const network: NetworkProxyPatch = { enabled: patch.enabled, mode: patch.mode, subscriptionUrl: patch.subscriptionUrl,
        subscriptionContent: patch.subscriptionContent, selectedNode: patch.selectedNode, reuseLocalSubscription: patch.reuseLocalSubscription };
      return NetworkProxyRuntime.configurePatch(targetId, network, PluginService.parseRevision(expectedRevision), downloadMode);
    });
  }
  static setEnabled(pluginId: string, targetId: string, enabled: boolean, expectedRevision?: string, downloadMode: SubscriptionDownloadMode = 'current'): Promise<PluginOperationResult> {
    return PluginService.configure(pluginId, targetId, { enabled }, expectedRevision, downloadMode);
  }
  static update(pluginId: string, targetId: string, expectedRevision?: string, downloadMode: SubscriptionDownloadMode = 'current'): Promise<PluginOperationResult> {
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => NetworkProxyRuntime.updateView(targetId, PluginService.parseRevision(expectedRevision), downloadMode));
  }
  static selectNode(pluginId: string, targetId: string, node: string, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => NetworkProxyRuntime.selectNodeView(targetId, node, PluginService.parseRevision(expectedRevision)));
  }
  static test(pluginId: string, targetId: string, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.mutate(pluginId, targetId, (): Promise<NetworkProxySnapshot> => NetworkProxyRuntime.testView(targetId, PluginService.parseRevision(expectedRevision)));
  }
  private static curatedSnapshot(target: string, state: CuratedPluginState): PluginSnapshot {
    return { pluginId: state.id, targetId: target, targetName: PluginService.hosts.find((host: HostProfile): boolean => host.id === target)?.name ?? localized($r('app.string.application_ssh_host')),
      revision: state.revision, curated: state, config: { enabled: state.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: state.state, message: state.message, version: '', updatedAt: 0, node: '', nodes: [] } };
  }
  static async install(id: string, target: string, revision: string, operationId: string = ''): Promise<PluginOperationResult> {
    let snapshot: PluginSnapshot | undefined = undefined;
    try {
      if (id === 'local-linux') {
        PluginService.validateLinuxTarget(target);
        snapshot = PluginService.linuxSnapshot();
        if (revision !== snapshot.revision) throw new Error(localized($r('app.string.application_configuration_changed_read_it_again')));
        LinuxSandboxRuntime.service().install();
        return { message: localized($r('app.string.application_preparing_local_linux_check_plugin_status')), snapshot: PluginService.linuxSnapshot() };
      }
      if (!isCuratedPlugin(id)) throw new Error(localized($r('app.string.application_this_plugin_does_not_support_installation')));
      snapshot = await PluginService.get(id, target);
      const state = await CuratedPluginRuntime.install(id, target, revision, operationId);
      return { message: state.message || localized($r('app.string.application_installation_submitted_check_plugin_status')), snapshot: PluginService.curatedSnapshot(target, state) };
    } catch (error) { throw PluginService.failure(error as Error, 'INSTALLATION_FAILED', snapshot); }
  }
  private static async configureCurated(id: string, target: string, patch: PluginConfigurationPatch, revision?: string): Promise<PluginOperationResult> {
    let snapshot: PluginSnapshot | undefined = undefined;
    try {
      snapshot = await PluginService.get(id, target);
      if ((patch.enabled === undefined && patch.noSandbox === undefined) || patch.mode !== undefined || patch.subscriptionUrl !== undefined ||
        patch.subscriptionContent !== undefined || patch.selectedNode !== undefined || patch.reuseLocalSubscription !== undefined ||
        (patch.noSandbox !== undefined && id !== 'browser-use'))
        throw new Error(localized($r('app.string.application_curated_plugins_support_enabling_and_disabling_browser_use_also_s')));
      const state = await CuratedPluginRuntime.save(id, target, { enabled: patch.enabled ?? snapshot.curated!.enabled,
        noSandbox: patch.noSandbox }, revision ?? snapshot.revision);
      return { message: state.enabled ? localized($r('app.string.application_plugin_enabled')) : localized($r('app.string.application_plugin_disabled')), snapshot: PluginService.curatedSnapshot(target, state) };
    } catch (error) { throw PluginService.failure(error as Error, 'CONFIGURATION_FAILED', snapshot); }
  }
  private static validateNamingTarget(targetId: string): void {
    if (targetId !== 'local') throw new Error(localized($r('app.string.application_automatic_naming_is_an_app_wide_setting_use_local_it_applies_to_p')));
  }
  private static validateLinuxTarget(targetId: string): void { if (targetId !== 'local') throw new Error(localized($r('app.string.application_use_the_local_target_for_local_linux'))); }
  private static linuxSnapshot(): PluginSnapshot {
    const value = LinuxSandboxRuntime.view();
    return { pluginId: 'local-linux', targetId: 'local', targetName: localized($r('app.string.application_this_device_phone_workspace')), revision: value.revision.toString(), linux: value,
      config: { enabled: value.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: value.state, message: value.message, version: 'Alpine Linux / ARM64 TCI', updatedAt: 0, node: '', nodes: [] } };
  }
  private static namingSnapshot(): PluginSnapshot {
    const value = SessionNamingPreferences.view();
    return { pluginId: 'session-naming', targetId: 'local', targetName: localized($r('app.string.application_all_chats')), revision: value.revision.toString(),
      config: { enabled: value.enabled, mode: 'rule', selectedNode: '', hasSubscriptionUrl: false, hasSubscriptionContent: false },
      status: { state: value.enabled ? 'enabled' : 'disabled', message: localized($r('app.string.application_names_chats_after_the_first_reply_manual_names_take_priority')), node: '', version: '', updatedAt: 0, nodes: [] } };
  }
  private static parseRevision(value?: string): number | undefined {
    if (value === undefined) return undefined;
    if (typeof value !== 'string' || !/^(0|[1-9][0-9]*)$/.test(value))
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.application_invalid_configuration_revision')));
    const revision = Number(value);
    if (!Number.isSafeInteger(revision) || revision.toString() !== value)
      throw new NetworkProxyOperationError('INVALID_ARGUMENT', localized($r('app.string.application_invalid_configuration_revision')));
    return revision;
  }
  private static validate(pluginId: string, targetId: string): void {
    if (pluginId !== 'network-proxy') throw new NetworkProxyOperationError('PLUGIN_NOT_FOUND', localized($r('app.string.application_built_in_plugin_was_not_found')));
    validateNetworkProxyTarget(targetId);
    if (targetId !== 'local' && !PluginService.hosts.some((host: HostProfile): boolean => host.id === targetId && !host.removed))
      throw new NetworkProxyOperationError('TARGET_NOT_FOUND', localized($r('app.string.application_ssh_host_was_not_found')));
  }
  private static present(value: NetworkProxySnapshot): PluginSnapshot {
    return { pluginId: 'network-proxy', targetId: value.targetId,
      targetName: value.targetId === 'local' ? localized($r('app.string.application_this_device_agentgo')) : PluginService.hosts.find((host: HostProfile): boolean => host.id === value.targetId)?.name ?? localized($r('app.string.application_ssh_host')),
      revision: value.revision.toString(), config: value.config, status: value.status };
  }
  private static failure(error: Error, code: string, snapshot?: PluginSnapshot): PluginOperationError {
    return new PluginOperationError(error instanceof NetworkProxyOperationError ? error.code : code, error.message, snapshot);
  }
  private static async mutate(pluginId: string, targetId: string, operation: () => Promise<NetworkProxySnapshot>): Promise<PluginOperationResult> {
    try {
      PluginService.validate(pluginId, targetId);
      const snapshot = PluginService.present(await operation());
      return { message: snapshot.status.message || localized($r('app.string.application_operation_completed')), snapshot };
    } catch (error) {
      let snapshot: PluginSnapshot | undefined = undefined;
      try { snapshot = await PluginService.get(pluginId, targetId); } catch (_) {}
      throw PluginService.failure(error as Error, 'OPERATION_FAILED', snapshot);
    }
  }
}
