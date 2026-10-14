import { localized } from '../../shared/i18n/Localization';
import { DeviceMcpRuntime } from '../mcp/DeviceMcpRuntime';
import { DeviceMcpDraft, DeviceMcpServer } from '../mcp/DeviceMcpModels';
import { NetworkProxyMode } from '../network/NetworkProxyModels';
import { PluginService, PluginConfigurationPatch, PluginOperationResult } from './PluginService';

export interface IntegrationToolArgs {
  targetId?: string;
  pluginId?: string;
  expectedRevision?: string;
  enabled?: boolean;
  mode?: string;
  subscriptionUrl?: string;
  subscriptionContent?: string;
  reuseLocalSubscription?: boolean;
  noSandbox?: boolean;
  clearToken?: boolean;
  node?: string;
  transport?: string; command?: string; argumentsJson?: string;
  serverId?: string;
  name?: string;
  url?: string;
}
interface IntegrationTarget { id: string; name: string; }
interface McpToolServer { id: string; name: string; transport: string; url: string; enabled: boolean;
  hasToken: boolean; hasEnvironment: boolean; editable: boolean; revision: string; }
/** Typed application commands are shared by UI and the MCP projection. Native forms alone accept secrets. */
export class ApplicationIntegrations {
  private static publicMcp(server: DeviceMcpServer): McpToolServer {
    return { id: server.id, name: server.name, transport: server.transport, url: server.url, enabled: server.enabled,
      hasToken: server.hasToken, hasEnvironment: server.hasEnvironment, editable: server.editable, revision: server.revision };
  }
  static saveMcp(targetId: string, draft: DeviceMcpDraft): Promise<DeviceMcpServer> { return DeviceMcpRuntime.save(targetId, draft); }
  static removeMcp(targetId: string, serverId: string, expectedRevision: string): Promise<void> { return DeviceMcpRuntime.remove(targetId, serverId, expectedRevision); }
  static installPlugin(pluginId: string, targetId: string, expectedRevision: string, operationId: string = ''): Promise<PluginOperationResult> {
    return PluginService.install(pluginId, targetId, expectedRevision, operationId);
  }
  static configurePlugin(pluginId: string, targetId: string, patch: PluginConfigurationPatch, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.configure(pluginId, targetId, patch, expectedRevision);
  }
  /** Capability validation happens before this adapter; it never accepts credential values. */
  static async execute(name: string, args: IntegrationToolArgs, operationId: string = ''): Promise<string | undefined> {
    if (name === 'list_mcp_servers') return JSON.stringify((await DeviceMcpRuntime.list(args.targetId!)).map(ApplicationIntegrations.publicMcp));
    if (name === 'configure_mcp_server') {
      const server = await ApplicationIntegrations.saveMcp(args.targetId!, { transport: args.transport!, command: args.command, argumentsJson: args.argumentsJson, id: args.serverId, name: args.name!, url: args.url!,
        enabled: args.enabled!, clearToken: args.clearToken, revision: args.expectedRevision });
      return JSON.stringify({ saved: true, server: ApplicationIntegrations.publicMcp(server), message: localized($r('app.string.application_saved_the_configuration_applies_from_the_next_task_on_the_selecte')) });
    }
    if (name === 'remove_mcp_server') {
      await ApplicationIntegrations.removeMcp(args.targetId!, args.serverId!, args.expectedRevision!);
      return JSON.stringify({ removed: true, serverId: args.serverId });
    }
    if (name === 'list_plugins') {
      const plugins = await PluginService.list();
      if (args.targetId) {
        const available = plugins.filter((plugin) => plugin.targets.some((target) => target.targetId === args.targetId));
        if (!available.length) throw new Error(localized($r('app.string.application_configuration_location_was_not_found')));
        return JSON.stringify(await Promise.all(available.map((plugin) => PluginService.get(plugin.id, args.targetId!))));
      }
      const targets: IntegrationTarget[] = plugins[0].targets.map((target): IntegrationTarget =>
        ({ id: target.targetId, name: target.targetId === 'local' ? localized($r('app.string.application_this_phone')) : target.name }));
      return JSON.stringify({ targets, plugins });
    }
    if (name === 'get_plugin_config') return JSON.stringify(await PluginService.get(args.pluginId!, args.targetId!));
    if (name === 'install_plugin') return JSON.stringify(await ApplicationIntegrations.installPlugin(args.pluginId!, args.targetId!, args.expectedRevision!, operationId));
    if (name === 'configure_plugin') {
      const patch: PluginConfigurationPatch = { enabled: args.enabled, mode: args.mode as NetworkProxyMode,
        subscriptionUrl: args.subscriptionUrl, subscriptionContent: args.subscriptionContent, reuseLocalSubscription: args.reuseLocalSubscription,
        noSandbox: args.noSandbox };
      return JSON.stringify(await ApplicationIntegrations.configurePlugin(args.pluginId!, args.targetId!, patch, args.expectedRevision));
    }
    if (name === 'update_plugin_subscription') return JSON.stringify(await PluginService.update(args.pluginId!, args.targetId!, args.expectedRevision));
    if (name === 'select_plugin_node') return JSON.stringify(await PluginService.selectNode(args.pluginId!, args.targetId!, args.node!, args.expectedRevision));
    if (name === 'test_plugin_connection') return JSON.stringify(await PluginService.test(args.pluginId!, args.targetId!, args.expectedRevision));
    return undefined;
  }
}
