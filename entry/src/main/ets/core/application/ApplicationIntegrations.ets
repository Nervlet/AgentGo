import { McpService, McpServerDraft, McpServerInfo } from '../mcp/McpService';
import { CloudflarePatch, CloudflarePublicConfig } from '../cloudflare/CloudflareModels';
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
  hostname?: string;
  clearToken?: boolean;
  node?: string;
  serverId?: string;
  name?: string;
  url?: string;
}
interface IntegrationTarget { id: string; name: string; }
/** Typed application commands are shared by UI and the MCP projection. Native forms alone accept secrets. */
export class ApplicationIntegrations {
  static saveMcp(draft: McpServerDraft): Promise<McpServerInfo> { return McpService.manager().save(draft); }
  static removeMcp(serverId: string, expectedRevision: string): Promise<void> { return McpService.manager().remove(serverId, expectedRevision); }
  static saveCloudflare(targetId: string, patch: CloudflarePatch, expectedRevision: string): Promise<CloudflarePublicConfig> {
    return PluginService.saveCloudflare(targetId, patch, expectedRevision);
  }
  static installPlugin(pluginId: string, targetId: string, expectedRevision: string, operationId: string = ''): Promise<PluginOperationResult> {
    return PluginService.install(pluginId, targetId, expectedRevision, operationId);
  }
  static configurePlugin(pluginId: string, targetId: string, patch: PluginConfigurationPatch, expectedRevision?: string): Promise<PluginOperationResult> {
    return PluginService.configure(pluginId, targetId, patch, expectedRevision);
  }
  /** Capability validation happens before this adapter; it never accepts credential values. */
  static async execute(name: string, args: IntegrationToolArgs, operationId: string = ''): Promise<string | undefined> {
    if (name === 'list_mcp_servers') return JSON.stringify(await McpService.manager().list());
    if (name === 'configure_mcp_server') {
      const server = await ApplicationIntegrations.saveMcp({ id: args.serverId, name: args.name!, url: args.url!,
        enabled: args.enabled!, clearToken: args.clearToken, revision: args.expectedRevision });
      return JSON.stringify({ saved: true, server, message: '已保存；新配置从下一次全局任务生效。' });
    }
    if (name === 'remove_mcp_server') {
      await ApplicationIntegrations.removeMcp(args.serverId!, args.expectedRevision!);
      return JSON.stringify({ removed: true, serverId: args.serverId });
    }
    if (name === 'list_plugins') {
      const plugins = await PluginService.list();
      if (args.targetId) {
        const available = plugins.filter((plugin) => plugin.targets.some((target) => target.targetId === args.targetId));
        if (!available.length) throw new Error('找不到指定配置位置');
        return JSON.stringify(await Promise.all(available.map((plugin) => PluginService.get(plugin.id, args.targetId!))));
      }
      const targets: IntegrationTarget[] = plugins[0].targets.map((target): IntegrationTarget =>
        ({ id: target.targetId, name: target.targetId === 'local' ? '此手机' : target.name }));
      return JSON.stringify({ targets, plugins });
    }
    if (name === 'get_plugin_config') return JSON.stringify(await PluginService.get(args.pluginId!, args.targetId!));
    if (name === 'install_plugin') return JSON.stringify(await ApplicationIntegrations.installPlugin(args.pluginId!, args.targetId!, args.expectedRevision!, operationId));
    if (name === 'configure_plugin') {
      const patch: PluginConfigurationPatch = { enabled: args.enabled, mode: args.mode as NetworkProxyMode,
        subscriptionUrl: args.subscriptionUrl, subscriptionContent: args.subscriptionContent, reuseLocalSubscription: args.reuseLocalSubscription,
        noSandbox: args.noSandbox, hostname: args.hostname, clearToken: args.clearToken };
      return JSON.stringify(await ApplicationIntegrations.configurePlugin(args.pluginId!, args.targetId!, patch, args.expectedRevision));
    }
    if (name === 'update_plugin_subscription') return JSON.stringify(await PluginService.update(args.pluginId!, args.targetId!, args.expectedRevision));
    if (name === 'select_plugin_node') return JSON.stringify(await PluginService.selectNode(args.pluginId!, args.targetId!, args.node!, args.expectedRevision));
    if (name === 'test_plugin_connection') return JSON.stringify(await PluginService.test(args.pluginId!, args.targetId!, args.expectedRevision));
    return undefined;
  }
}
