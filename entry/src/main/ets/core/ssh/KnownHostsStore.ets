import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { preferences } from '@kit.ArkData';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { HostTrustStore } from './SshTransport';
interface KnownHost { endpoint: string; fingerprint: string; }
/** One bounded record per endpoint; credentials never enter this store. */
export class KnownHostsStore implements HostTrustStore {
  private context: common.UIAbilityContext;
  private pending: Promise<void> = Promise.resolve();
  constructor(context: common.UIAbilityContext) { this.context = context; }
  private async key(endpoint: string): Promise<string> {
    const digest = cryptoFramework.createMd('SHA256');
    await digest.update({ data: new util.TextEncoder().encodeInto(endpoint) });
    const bytes = (await digest.digest()).data;
    let hex: string = '';
    bytes.forEach((value: number) => { hex += value.toString(16).padStart(2, '0'); });
    return 'host_' + hex;
  }
  async get(endpoint: string): Promise<string> {
    await this.pending;
    const storage = await preferences.getPreferences(this.context, { name: 'nervlet_known_hosts' });
    const raw = await storage.get(await this.key(endpoint), '');
    if (raw === '') return '';
    const host = JSON.parse(raw as string) as KnownHost;
    if (!host || host.endpoint !== endpoint || typeof host.fingerprint !== 'string' ||
      !/^SHA256:[A-Za-z0-9+/]{43}$/.test(host.fingerprint)) throw new Error(localized($r('app.string.workspace_host_fingerprint_records_are_corrupted_check_app_storage')));
    return host.fingerprint;
  }
  async put(endpoint: string, fingerprint: string): Promise<void> {
    if (!/^SHA256:[A-Za-z0-9+/]{43}$/.test(fingerprint)) throw new Error(localized($r('app.string.workspace_invalid_host_fingerprint')));
    this.pending = this.pending.catch(() => {}).then(async (): Promise<void> => {
      const storage = await preferences.getPreferences(this.context, { name: 'nervlet_known_hosts' });
      const host: KnownHost = { endpoint, fingerprint };
      await storage.put(await this.key(endpoint), JSON.stringify(host));
      await storage.flush();
    });
    return this.pending;
  }
}
