import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { HostProfile } from '../ssh/HostProfile';
import { NetworkProxyRemote } from '../network/NetworkProxyRemote';
import { McpService, McpServerInfo } from './McpService';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { DeviceMcpServer, DeviceMcpDraft, DeviceMcpSecrets } from './DeviceMcpModels';

type Listener = (targetId: string, progress?: string) => void;
/** One management API; each device owns and executes its own configuration. */
export class DeviceMcpRuntime {
  private static current?: DeviceMcpRuntime;
  private hosts: HostProfile[] = [];
  private remote: NetworkProxyRemote;
  private listeners: Set<Listener> = new Set<Listener>();
  private stopLocal: () => void;
  private constructor(context: common.UIAbilityContext) {
    this.remote = new NetworkProxyRemote(context, (target: string, message: string): void => this.publish(target, message), 'mcp.configure', 'mcp-settings');
    this.stopLocal = McpService.manager().subscribe((): void => this.publish('local'));
  }
  static configure(context: common.UIAbilityContext): void {
    if (!DeviceMcpRuntime.current) DeviceMcpRuntime.current = new DeviceMcpRuntime(context);
  }
  private static service(): DeviceMcpRuntime {
    if (!DeviceMcpRuntime.current) throw new Error(localized($r('app.string.settings_core_mcp_service_is_not_ready_44')));
    return DeviceMcpRuntime.current;
  }
  static setHosts(hosts: HostProfile[]): void { DeviceMcpRuntime.service().hosts = hosts.filter(host => !host.removed && host.localEnvironment !== 'hishell'); }
  private host(targetId: string): HostProfile {
    const host = this.hosts.find(item => item.id === targetId);
    if (!host) throw new Error(localized($r('app.string.settings_core_select_a_saved_ssh_device_45')));
    return host;
  }
  static targetKey(targetId: string): string {
    if (targetId === 'local') return 'local';
    const host = DeviceMcpRuntime.service().host(targetId);
    return JSON.stringify([host.id, host.hostname, host.port, host.username, host.authentication, host.credentialId]);
  }
  static subscribe(listener: Listener): () => void {
    const service = DeviceMcpRuntime.service(); service.listeners.add(listener);
    return (): void => { service.listeners.delete(listener); };
  }
  private publish(targetId: string, progress?: string): void { this.listeners.forEach(listener => { try { listener(targetId, progress); } catch (_) {} }); }
  private static local(server: McpServerInfo): DeviceMcpServer {
    return { id: server.id, name: server.name, url: server.url, enabled: server.enabled, hasToken: server.hasToken,
      revision: server.revision, transport: 'http', command: '', argumentsJson: '[]', hasEnvironment: false, editable: true };
  }
  static async list(targetId: string): Promise<DeviceMcpServer[]> {
    if (targetId === 'local') return (await McpService.manager().list()).map(DeviceMcpRuntime.local);
    const service = DeviceMcpRuntime.service(); const key = DeviceMcpRuntime.targetKey(targetId);
    const result = await service.remote.request(service.host(targetId), 'mcp.list', {});
    if (key !== DeviceMcpRuntime.targetKey(targetId)) throw new Error(localized($r('app.string.settings_core_device_connection_changed_reload_46')));
    if (!result.mcpServers) throw new Error(localized($r('app.string.settings_core_the_remote_machine_returned_no_mcp_configuration_47')));
    return result.mcpServers;
  }
  /** Explicit authenticated native preview; intentionally absent from ApplicationIntegrations and MCP tools. */
  static async savedSecrets(targetId: string, id: string, revision: string): Promise<DeviceMcpSecrets> {
    return DeviceMcpRuntime.readSavedValues(targetId, id, revision, true);
  }
  /** Configuration preview; credential tokens remain confined to the authenticated path. */
  static async savedEnvironment(targetId: string, id: string, revision: string): Promise<string> {
    if (targetId === 'local') return '';
    const value = await DeviceMcpRuntime.readSavedValues(targetId, id, revision, false);
    try { return value.environmentJson; }
    finally { value.token = ''; value.environmentJson = ''; }
  }
  private static async readSavedValues(targetId: string, id: string, revision: string, requireUnlock: boolean): Promise<DeviceMcpSecrets> {
    if (requireUnlock && !CredentialRuntime.vault().isUnlocked()) throw new Error(localized($r('app.string.settings_core_complete_identity_verification_first_48')));
    let value: DeviceMcpSecrets;
    if (targetId === 'local') value = { token: await McpService.manager().savedToken(id, revision), environmentJson: '' };
    else {
      const service = DeviceMcpRuntime.service();
      const key = DeviceMcpRuntime.targetKey(targetId);
      const result = await service.remote.request(service.host(targetId), 'mcp.readSecrets', { mcpServerId: id, revision });
      value = result.mcpSecrets ?? { token: '', environmentJson: '' };
      try {
        if (key !== DeviceMcpRuntime.targetKey(targetId)) throw new Error(localized($r('app.string.settings_core_device_connection_changed_49')));
        if (!result.mcpSecrets || typeof value.token !== 'string' || typeof value.environmentJson !== 'string') throw new Error(localized($r('app.string.settings_core_the_remote_machine_returned_no_valid_saved_configuration_50')));
      } catch (error) { value.token = ''; value.environmentJson = ''; throw error as Error; }
    }
    if (requireUnlock && !CredentialRuntime.vault().isUnlocked()) { value.token = ''; value.environmentJson = ''; throw new Error(localized($r('app.string.settings_core_credential_store_is_locked_25'))); }
    return value;
  }
  static async save(targetId: string, draft: DeviceMcpDraft): Promise<DeviceMcpServer> {
    if (targetId === 'local') {
      if (draft.transport !== 'http' || draft.command || draft.environmentJson || draft.clearEnvironment) throw new Error(localized($r('app.string.settings_core_on_device_mcp_currently_supports_http_services_51')));
      return DeviceMcpRuntime.local(await McpService.manager().save(draft));
    }
    const service = DeviceMcpRuntime.service(); const key = DeviceMcpRuntime.targetKey(targetId);
    const result = await service.remote.request(service.host(targetId), 'mcp.save', { mcpDraft: draft });
    if (key !== DeviceMcpRuntime.targetKey(targetId)) throw new Error(localized($r('app.string.settings_core_the_action_completed_on_the_original_device_but_the_connecti_52')));
    if (!result.mcpServer) throw new Error(localized($r('app.string.settings_core_save_result_unconfirmed_reload_to_check_53')));
    service.publish(targetId); return result.mcpServer;
  }
  static async remove(targetId: string, id: string, revision: string): Promise<void> {
    if (targetId === 'local') { await McpService.manager().remove(id, revision); return; }
    const service = DeviceMcpRuntime.service(); const key = DeviceMcpRuntime.targetKey(targetId);
    const result = await service.remote.request(service.host(targetId), 'mcp.remove', { mcpServerId: id, revision });
    if (key !== DeviceMcpRuntime.targetKey(targetId)) throw new Error(localized($r('app.string.settings_core_the_action_completed_on_the_original_device_but_the_connecti_52')));
    if (!result.removed) throw new Error(localized($r('app.string.settings_core_deletion_result_unconfirmed_reload_to_check_54')));
    service.publish(targetId);
  }
  static dispose(): void {
    const service = DeviceMcpRuntime.current; if (!service) return;
    service.stopLocal(); service.remote.dispose(); service.listeners.clear(); DeviceMcpRuntime.current = undefined;
  }
}
