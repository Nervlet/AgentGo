import path from 'node:path';
import { NetworkProxyService, NetworkProxyError } from '../../../plugins/packages/network-proxy/src/service.mjs';
import { managedNetworkExtension } from '../../../plugins/packages/network-proxy/src/extension.mjs';
import { fail, RemoteError } from './errors.mjs';
import { CuratedPluginService } from './curated-plugins.mjs';

export const portableRuntime = process.platform === 'openharmony';

export const BUILTIN_PLUGINS = Object.freeze([
  Object.freeze({ id: 'network-proxy', package: '@agentgo/pi-network-proxy', name: '网络加速', version: '0.1.0', description: '为所选设备上的 Agent 请求配置网络线路', enabled: false, optional: true }),
  Object.freeze({ id: 'session-naming', package: '@agentgo/pi-session-naming', name: '会话自动命名', version: '0.1.0', description: '首轮回复后概括标题，由 App 统一控制开关', enabled: true, optional: true, settingsScope: 'app' })
]);

export class BuiltinPluginService {
  constructor(dataDir, options = {}) {
    this.network = new NetworkProxyService({ directory: path.join(dataDir, 'plugins', 'network-proxy'), ...options });
    this.curated = new CuratedPluginService(path.join(dataDir, 'plugins', 'curated'), { isBusy: options.isBusy, sessionInfo: options.sessionInfo,
      environment: () => this.network.environment(), prepare: () => this.network.prepare(), fetchImpl: (...args) => this.network.fetch(...args), ...options.curated });
    this.network.isBusy = () => this.curated.busy() || this.curated.installations.size > 0;
  }
  start() { return this.curated.start(); }
  async invoke(task) {
    try { return await task(); }
    catch(error) { if (error instanceof NetworkProxyError) throw new RemoteError(error.code, error.message); throw error; }
  }
  requireNetwork(params) { if (params.pluginId !== 'network-proxy') fail('PLUGIN_NOT_FOUND', '此插件不支持该操作'); }
  async list() {
    if (portableRuntime) return { plugins: BUILTIN_PLUGINS.filter(plugin => plugin.id !== 'network-proxy') };
    const state = await this.network.status(); return { plugins: BUILTIN_PLUGINS.map(plugin=>plugin.id==='network-proxy'?{...plugin,enabled:state.enabled}:plugin) }; }
  async handle(method, params) {
    if (portableRuntime && ['network-proxy', 'agent-browser'].includes(params.pluginId))
      fail('PLUGIN_UNAVAILABLE', 'This Runtime does not include the native helpers required by this plugin.');
    if (method.startsWith('plugins.curated.')) {
      if (method === 'plugins.curated.lease') return this.curated.lease(params.sessionId, params.leaseActive);
      const id = params.pluginId;
      if (method === 'plugins.curated.status') return { curatedPlugin: await this.curated.status(id) };
      if (method === 'plugins.curated.configure') return { curatedPlugin: await this.curated.configure(id, params.curatedConfig, params.revision) };
      if (method === 'plugins.curated.install') return { curatedPlugin: await this.curated.install(id, params.requestId, params.revision) };
      if (method === 'plugins.curated.tools') { await this.network.prepare(); return { pluginTools: (await this.curated.tools(id, params.sessionId)).map(tool => ({ name: tool.name, description: tool.description ?? tool.name, parameters: JSON.stringify(tool.inputSchema) })) }; }
      if (method === 'plugins.curated.call') { await this.network.prepare(); return { pluginJob: await this.curated.startTool(id, params.sessionId, params.toolName, JSON.parse(params.argumentsJson), params.requestId) }; }
      if (method === 'plugins.curated.read') return { pluginJob: await this.curated.readTool(params.jobId, params.sessionId) };
      fail('METHOD_NOT_FOUND', '插件不支持此操作');
    }
    if (method === 'plugins.list') return this.list();
    this.requireNetwork(params);
    if(['plugins.configure','plugins.update','plugins.select'].includes(method)&&!Number.isSafeInteger(params.proxyRevision))
      fail('REVISION_CONFLICT','Read the remote proxy state before changing it.');
    return this.invoke(() => {
      switch(method) {
        case 'plugins.status': return this.network.status();
        case 'plugins.configure': return this.network.configure(params.config,params.proxyRevision);
        case 'plugins.update': return this.network.update(params.proxyRevision);
        case 'plugins.select': return this.network.select(params.node,params.proxyRevision);
        case 'plugins.test': return this.network.test(params.node);
        default: fail('METHOD_NOT_FOUND', '插件不支持此操作');
      }
    });
  }
  prepare() { return this.invoke(()=>this.network.prepare()); }
  environment(sessionId) { try { return { ...this.network.environment(), ...this.curated.environment(sessionId) }; } catch(error) { if(error instanceof NetworkProxyError) throw new RemoteError(error.code,error.message); throw error; } }
  fetch(input, init) { return this.invoke(()=>this.network.fetch(input, init)); }
  async close() { await this.curated.close(); await this.network.close(); }
}

export function builtinExtensionFactories(env = process.env) {
  return env.AGENTGO_NETWORK_PROXY ? [{ name: 'agentgo-network-proxy', factory: managedNetworkExtension }] : [];
}
