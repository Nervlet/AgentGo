import { nativeProxyMessage } from './NativeProxyMessages';
import { localized } from '../../shared/i18n/Localization';
import mihomo from 'libagentgo_proxy.so';
import { connection } from '@kit.NetworkKit';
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
  private async call(action: () => Promise<string>): Promise<string> {
    try { return await action(); }
    catch (error) { throw new Error(nativeProxyMessage((error as Error).message)); }
  }
  private statusOf(result: NativeProxyResult): NetworkProxyStatus {
    return { state: result.running ? 'running' : 'stopped', message: '', node: result.selectedNode ?? '',
      version: result.version ?? '', updatedAt: Date.now(), nodes: (result.nodes ?? []).map((node: NetworkProxyNode): NetworkProxyNode =>
        ({ name: node.name, type: node.type, delay: node.delay ?? -1 })) };
  }
  normalize(content: string): Promise<string> { return this.call((): Promise<string> => mihomo.normalize(content)); }
  async apply(config: NetworkProxyConfig): Promise<NetworkProxyStatus> {
    if (!config.enabled) {
      await this.call((): Promise<string> => mihomo.stop()); this.proxy = 'system';
      return new NetworkProxyStatus();
    }
    if (deviceInfo.sdkApiVersion < 18) throw new Error(localized($r('app.string.settings_core_on_device_network_acceleration_requires_harmonyos_api_18_or__82')));
    let dnsServers: string[];
    try {
      const network = await connection.getDefaultNet();
      const properties = await connection.getConnectionProperties(network);
      dnsServers = properties.dnses.map((address: connection.NetAddress): string => address.address);
    } catch (_) { throw new Error(nativeProxyMessage('AGENTGO_PROXY_DNS_UNAVAILABLE')); }
    const caDirectory = certificateManager.getCertificateStorePath({ certType: certificateManager.CertType.CA_CERT_SYSTEM });
    const result = JSON.parse(await this.call((): Promise<string> => mihomo.start(JSON.stringify({ homeDir: this.homeDir, caDirectory, dnsServers,
      subscriptionContent: config.subscriptionContent, mode: config.mode, selectedNode: config.selectedNode })))) as NativeProxyResult;
    if (!result.running || !result.port || !Number.isInteger(result.port) || result.port < 1 || result.port > 65535 ||
      !result.username || !result.password) throw new Error(localized($r('app.string.settings_core_on_device_network_acceleration_could_not_start_83')));
    this.proxy = { url: 'http://127.0.0.1:' + result.port, createTunnel: 'auto',
      security: { serverAuthentication: { credential: { username: result.username, password: result.password }, authenticationType: 'basic' } } };
    return this.statusOf(result);
  }
  configuration(): rcp.ProxyConfiguration { return this.proxy; }
  async status(): Promise<NetworkProxyStatus> { return this.statusOf(JSON.parse(await this.call((): Promise<string> => mihomo.status())) as NativeProxyResult); }
  async select(name: string): Promise<NetworkProxyStatus> {
    return this.statusOf(JSON.parse(await this.call((): Promise<string> => mihomo.selectNode(name))) as NativeProxyResult);
  }
  async test(name: string): Promise<NetworkProxyStatus> {
    const result = JSON.parse(await this.call((): Promise<string> => mihomo.testNode(name, 'https://www.gstatic.com/generate_204'))) as NativeProxyResult;
    const status = await this.status();
    if (result.ok === false || result.delay === undefined || result.delay < 0) throw new Error(localized($r('app.string.settings_core_connection_test_failed_for_the_selected_connection_84')));
    status.nodes = status.nodes.map((node: NetworkProxyNode): NetworkProxyNode =>
      ({ name: node.name, type: node.type, delay: node.name === name ? result.delay! : node.delay }));
    status.message = localized($r('app.string.settings_connection_latency'), Math.round(result.delay));
    return status;
  }
  async dispose(): Promise<void> { this.proxy = 'system'; await this.call((): Promise<string> => mihomo.stop()); }
}
