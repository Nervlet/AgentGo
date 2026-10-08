import mihomo from 'libagentgo_proxy.so';
import { rcp } from '@kit.RemoteCommunicationKit';
import { certificateManager } from '@kit.DeviceCertificateKit';
import { deviceInfo } from '@kit.BasicServicesKit';
import { NetworkProxyConfig, NetworkProxyNode, NetworkProxyStatus } from './NetworkProxyModels';

interface NativeProxyResult {
  running: boolean;
  port?: number;
  username?: string;
  password?: string;
  nodes?: NetworkProxyNode[];
  selectedNode?: string;
  version?: string;
  delay?: number;
  ok?: boolean;
}

/** Only this adapter holds the temporary loopback credentials. */
export class NetworkProxyNative {
  private homeDir: string;
  private proxy: rcp.ProxyConfiguration = 'system';
  constructor(homeDir: string) { this.homeDir = homeDir; }
  private statusOf(result: NativeProxyResult): NetworkProxyStatus {
    return { state: result.running ? 'running' : 'stopped', message: '', node: result.selectedNode ?? '',
      version: result.version ?? '', updatedAt: Date.now(), nodes: (result.nodes ?? []).map((node: NetworkProxyNode): NetworkProxyNode =>
        ({ name: node.name, type: node.type, delay: node.delay ?? -1 })) };
  }
  async apply(config: NetworkProxyConfig): Promise<NetworkProxyStatus> {
    if (!config.enabled) {
      await mihomo.stop(); this.proxy = 'system';
      return new NetworkProxyStatus();
    }
    if (deviceInfo.sdkApiVersion < 18) throw new Error('本机代理需要 HarmonyOS API 18 或更新版本，SSH 端代理仍可单独使用');
    const caDirectory = certificateManager.getCertificateStorePath({ certType: certificateManager.CertType.CA_CERT_SYSTEM });
    const result = JSON.parse(await mihomo.start(JSON.stringify({ homeDir: this.homeDir, caDirectory,
      subscriptionContent: config.subscriptionContent, mode: config.mode, selectedNode: config.selectedNode }))) as NativeProxyResult;
    if (!result.running || !result.port || !Number.isInteger(result.port) || result.port < 1 || result.port > 65535 ||
      !result.username || !result.password) throw new Error('本机代理未能启动');
    this.proxy = { url: 'http://127.0.0.1:' + result.port, createTunnel: 'auto',
      security: { serverAuthentication: { credential: { username: result.username, password: result.password }, authenticationType: 'basic' } } };
    return this.statusOf(result);
  }
  configuration(): rcp.ProxyConfiguration { return this.proxy; }
  async status(): Promise<NetworkProxyStatus> { return this.statusOf(JSON.parse(await mihomo.status()) as NativeProxyResult); }
  async select(name: string): Promise<NetworkProxyStatus> {
    return this.statusOf(JSON.parse(await mihomo.selectNode(name)) as NativeProxyResult);
  }
  async test(name: string): Promise<NetworkProxyStatus> {
    const result = JSON.parse(await mihomo.testNode(name, 'https://www.gstatic.com/generate_204')) as NativeProxyResult;
    const status = await this.status();
    if (result.ok === false || result.delay === undefined || result.delay < 0) throw new Error('所选线路连接测试失败');
    status.nodes = status.nodes.map((node: NetworkProxyNode): NetworkProxyNode =>
      ({ name: node.name, type: node.type, delay: node.name === name ? result.delay! : node.delay }));
    status.message = '连接成功 · ' + Math.round(result.delay) + ' ms';
    return status;
  }
  async dispose(): Promise<void> { this.proxy = 'system'; await mihomo.stop(); }
}
