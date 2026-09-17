import fs from 'node:fs/promises';
import path from 'node:path';
import os from 'node:os';
import { NetworkProxyService } from './service.mjs';
import { installProxyTransport } from './transport.mjs';

const emptyParameters = { type: 'object', properties: {}, additionalProperties: false };
async function managedStatus() {
  const settings = JSON.parse(await fs.readFile(process.env.AGENTGO_NETWORK_PROXY, 'utf8'));
  const config = JSON.parse(await fs.readFile(process.env.AGENTGO_PROXY_CONTROL, 'utf8'));
  const response = await fetch(`http://${config['external-controller']}/proxies/AgentGo`, { headers: { Authorization: `Bearer ${config.secret}` }, signal: AbortSignal.timeout(5000) });
  if (!response.ok) throw Error('代理状态暂时不可用');
  const group = await response.json();
  return { enabled: settings.enabled, mode: settings.mode, selectedNode: group.now || settings.selectedNode, nodes: group.all || [] };
}

/** Factory used by AgentGo's explicit built-in extension loader. */
export function managedNetworkExtension(pi) {
  pi.registerTool({ name: 'network_proxy_status', label: '网络代理状态', description: '查看当前 Agent 专用网络代理是否可用、规则模式及节点。不会显示订阅凭据。', parameters: emptyParameters,
    async execute() { try { return { content: [{ type: 'text', text: JSON.stringify(await managedStatus()) }], details: {} }; } catch { throw Error('代理状态暂时不可用，请在 App 网络代理设置中检查'); } }
  });
  pi.registerCommand('proxy', { description: '查看 AgentGo 管理的网络代理状态', async handler(_args, ctx) {
    try { const value = await managedStatus(); ctx.ui.notify(`${value.mode === 'rule' ? '规则分流' : 'Agent 全部代理'} · ${value.selectedNode}`, 'info'); }
    catch { ctx.ui.notify('代理状态暂时不可用，请在 App 网络代理设置中检查', 'warning'); }
  } });
}

/** Standard Pi package entry point; no server installation or package downloads. */
export default function networkProxyExtension(pi) {
  if (process.env.AGENTGO_NETWORK_PROXY) { managedNetworkExtension(pi); return; }
  const directory = process.env.AGENTGO_PROXY_DIRECTORY || path.join(os.homedir(), '.pi', 'agent', 'network-proxy');
  const service = new NetworkProxyService({ directory, ...(process.env.AGENTGO_MIHOMO_PATH ? { executable: process.env.AGENTGO_MIHOMO_PATH } : {}) });
  let release = () => {}, original = new Map();
  const restore = () => { release(); release = () => {}; for (const [key, value] of original) { if (value === undefined) delete process.env[key]; else process.env[key] = value; } original.clear(); };
  async function activate() {
    restore(); await service.prepare();
    for (const [key, value] of Object.entries(service.environment())) { original.set(key, process.env[key]); process.env[key] = value; }
    release = installProxyTransport();
  }
  pi.on('session_start', activate);
  pi.on('session_shutdown', async () => { restore(); await service.close(); });
  pi.registerTool({ name: 'network_proxy_status', label: '网络代理状态', description: '读取当前 Pi 专用代理状态，不显示订阅或节点凭据。', parameters: emptyParameters,
    async execute() { return { content: [{ type: 'text', text: JSON.stringify(await service.status()) }], details: {} }; }
  });
  pi.registerTool({ name: 'network_proxy_test', label: '测试代理', description: '测试当前选中代理节点的连通性。', parameters: emptyParameters,
    async execute() { return { content: [{ type: 'text', text: JSON.stringify(await service.test()) }], details: {} }; }
  });
  pi.registerCommand('proxy', { description: '网络代理：status / test / on / off / select 节点 / import YAML绝对路径', async handler(args, ctx) {
    try {
      const [command = 'status', ...rest] = args.trim().split(/\s+/); let result;
      if (command === 'on' || command === 'off') { result = await service.configure({ enabled: command === 'on' }); await activate(); }
      else if (command === 'test') result = await service.test();
      else if (command === 'select') result = await service.select(rest.join(' '));
      else if (command === 'import') {
        const file = rest.join(' '); if (!path.isAbsolute(file)) throw Error('请提供 YAML 文件的绝对路径');
        const stat = await fs.stat(file); if (!stat.isFile() || stat.size > 512 * 1024) throw Error('订阅文件应小于 512 KiB');
        result = await service.configure({ enabled: true, subscriptionContent: await fs.readFile(file, 'utf8') }); await activate();
      } else if (command === 'status') result = await service.status();
      else throw Error('支持 status、test、on、off、select、import');
      ctx.ui.notify(JSON.stringify(result), 'info');
    } catch (error) { ctx.ui.notify(error.code ? error.message : '代理操作失败，请检查内核和配置文件', 'error'); }
  } });
}
