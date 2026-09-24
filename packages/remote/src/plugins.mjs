import path from 'node:path';
import { NetworkProxyService, NetworkProxyError } from '../../../plugins/packages/network-proxy/src/service.mjs';
import { managedNetworkExtension } from '../../../plugins/packages/network-proxy/src/extension.mjs';
import { fail, RemoteError } from './errors.mjs';

export const BUILTIN_PLUGINS = Object.freeze([
  Object.freeze({ id: 'network-proxy', package: '@agentgo/pi-network-proxy', name: '网络代理', version: '0.1.0', description: 'Mihomo 规则分流，仅用于 Agent 的模型和工具请求', enabled: false, optional: true }),
  Object.freeze({ id: 'session-naming', package: '@agentgo/pi-session-naming', name: '会话自动命名', version: '0.1.0', description: '首轮回复后概括标题，由 App 统一控制开关', enabled: true, optional: true, settingsScope: 'app' })
]);

export class BuiltinPluginService {
  constructor(dataDir, options = {}) { this.network = new NetworkProxyService({ directory: path.join(dataDir, 'plugins', 'network-proxy'), ...options }); }
  async invoke(task) {
    try { return await task(); }
    catch(error) { if (error instanceof NetworkProxyError) throw new RemoteError(error.code, error.message); throw error; }
  }
  requireNetwork(params) { if (params.pluginId !== 'network-proxy') fail('PLUGIN_NOT_FOUND', '此插件不支持该操作'); }
  async list() { const state = await this.network.status(); return { plugins: BUILTIN_PLUGINS.map(plugin=>plugin.id==='network-proxy'?{...plugin,enabled:state.enabled}:plugin) }; }
  async handle(method, params) {
    if (method === 'plugins.list') return this.list();
    this.requireNetwork(params);
    return this.invoke(() => {
      switch(method) {
        case 'plugins.status': return this.network.status();
        case 'plugins.configure': return this.network.configure(params.config);
        case 'plugins.update': return this.network.update();
        case 'plugins.select': return this.network.select(params.node);
        case 'plugins.test': return this.network.test(params.node);
        default: fail('METHOD_NOT_FOUND', '插件不支持此操作');
      }
    });
  }
  prepare() { return this.invoke(()=>this.network.prepare()); }
  environment() { try { return this.network.environment(); } catch(error) { if(error instanceof NetworkProxyError) throw new RemoteError(error.code,error.message); throw error; } }
  fetch(input, init) { return this.invoke(()=>this.network.fetch(input, init)); }
  close() { return this.network.close(); }
}

export function builtinExtensionFactories(env = process.env) {
  return env.AGENTGO_NETWORK_PROXY ? [{ name: 'agentgo-network-proxy', factory: managedNetworkExtension }] : [];
}
