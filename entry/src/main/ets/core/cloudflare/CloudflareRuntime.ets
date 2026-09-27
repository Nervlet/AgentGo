import { deviceInfo } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { certificateManager } from '@kit.DeviceCertificateKit';
import sshCore from 'libssh_core.so';
import { CredentialRuntime } from '../credentials/CredentialRuntime';
import { HostProfile } from '../ssh/HostProfile';
import { TunnelOptions } from '../ssh/RoutedSshTransport';
import { DeviceCloudflareStore } from './CloudflareStore';
import { CloudflareService } from './CloudflareService';
import { CloudflarePublicConfig, CloudflarePatch } from './CloudflareModels';

export class CloudflareRuntime {
  private static instance?: CloudflareService;
  private static hosts: HostProfile[] = [];
  static configure(context: common.UIAbilityContext): void {
    CredentialRuntime.configure(context);
    if (!CloudflareRuntime.instance) CloudflareRuntime.instance = new CloudflareService(new DeviceCloudflareStore(context));
  }
  static service(): CloudflareService {
    if (!CloudflareRuntime.instance) throw new Error('Cloudflare 插件尚未初始化'); return CloudflareRuntime.instance;
  }
  static setHosts(hosts: HostProfile[]): void {
    CloudflareRuntime.hosts = hosts.filter((host: HostProfile): boolean => !host.removed);
    CloudflareRuntime.service().setTargets(CloudflareRuntime.hosts.map((host: HostProfile): string => host.id));
  }
  static async configureHost(target: string, patch: CloudflarePatch, revision: number): Promise<CloudflarePublicConfig> {
    await CredentialRuntime.vault().unlock();
    const check = CredentialRuntime.vault().connectionGuard(); check();
    return CloudflareRuntime.service().configure(target, patch, revision, check);
  }
  private static caDirectory(): string {
    if (deviceInfo.sdkApiVersion < 18) throw new Error('Cloudflare Tunnel 需要 HarmonyOS API 18 或更新版本');
    return certificateManager.getCertificateStorePath({ certType: certificateManager.CertType.CA_CERT_SYSTEM });
  }
  static async resolve(target: string): Promise<TunnelOptions | undefined> {
    const guard = CredentialRuntime.vault().connectionGuard();
    const config = await CloudflareRuntime.service().connection(target);
    try {
      guard();
      if (!config.enabled) return undefined;
      return { hostname: config.hostname, clientId: config.clientId, clientSecret: config.clientSecret,
        caDirectory: CloudflareRuntime.caDirectory() };
    } finally { config.clientId = ''; config.clientSecret = ''; }
  }
  /** Only tests the saved Tunnel + SSH handshake. Never submits SSH credentials or trusts a host. */
  static async test(target: string, revision: number): Promise<string> {
    const host = CloudflareRuntime.hosts.find((item: HostProfile): boolean => item.id === target);
    if (!host) throw new Error('SSH 连接已移除');
    const guard = CredentialRuntime.vault().connectionGuard();
    const config = await CloudflareRuntime.service().connection(target);
    let handle = 0;
    try {
      guard();
      if (config.revision !== revision) throw new Error('配置已变化，请重新读取');
      if (!config.hostname || !config.clientId) throw new Error('请先保存域名和 Service Token');
      handle = sshCore.createTunnel(host.hostname, host.port, 'true', 1, 384, 0, config.hostname, config.clientId, config.clientSecret,
        CloudflareRuntime.caDirectory());
      config.clientId = ''; config.clientSecret = '';
      if (!handle) throw new Error('无法创建测试连接，请关闭不使用的连接');
      const deadline = Date.now() + 35000;
      while (Date.now() < deadline) {
        guard();
        const state = sshCore.pollData(handle);
        if (state.phase === 'verify') return 'Tunnel 与 SSH 握手通过；尚未验证 SSH 登录。主机指纹：' + state.fingerprint;
        if (state.phase === 'error' || state.phase === 'closed') throw new Error(state.message || '测试连接已关闭');
        await new Promise<void>((resolve): void => { setTimeout(resolve, 50); });
      }
      throw new Error('连接测试超时，请检查 Tunnel 和源站 SSH');
    } finally { config.clientId = ''; config.clientSecret = ''; if (handle) sshCore.close(handle); }
  }
}
