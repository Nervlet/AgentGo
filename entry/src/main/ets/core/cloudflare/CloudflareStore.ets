import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { DeviceCredentialStorage } from '../credentials/DeviceCredentialStorage';
import { CredentialRecord } from '../credentials/Credential';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { CloudflareConfig, CloudflareStore, cloudflareTarget, validateCloudflare } from './CloudflareModels';

interface CloudflareEnvelope { format: number; record: CredentialRecord; }
/** Both halves of Service Tokens, origin and switch are sealed; plaintext never reaches disk. */
export class DeviceCloudflareStore implements CloudflareStore {
  private directory: string;
  private cipher: HuksCredentialCipher;
  constructor(context: common.UIAbilityContext) {
    this.directory = context.filesDir + '/cloudflare-tunnel';
    this.cipher = new HuksCredentialCipher(new DeviceCredentialStorage(context));
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
  }
  private path(target: string): string { return this.directory + '/' + cloudflareTarget(target) + '.json'; }
  async load(target: string): Promise<CloudflareConfig> {
    const text = readSettingsFile(this.path(target), 40000);
    if (text === undefined) return new CloudflareConfig();
    let envelope: CloudflareEnvelope;
    try { envelope = JSON.parse(text) as CloudflareEnvelope; }
    catch (_) { throw new Error('Cloudflare 配置损坏，原文件已保留'); }
    const record = envelope?.record;
    if (envelope?.format !== 1 || !record?.info || record.info.id !== 'cloudflare-' + target || record.info.kind !== 'pluginToken' ||
      typeof record.nonce !== 'string' || record.nonce.length > 64 || typeof record.ciphertext !== 'string' || record.ciphertext.length > 32000)
      throw new Error('Cloudflare 配置损坏，原文件已保留');
    let plain = '';
    try { plain = await this.cipher.open(record); return validateCloudflare(JSON.parse(plain) as CloudflareConfig); }
    catch (_) { throw new Error('Cloudflare 配置无法解密或已损坏，未覆盖原文件'); }
    finally { plain = ''; }
  }
  async save(target: string, config: CloudflareConfig, beforeCommit?: () => void): Promise<void> {
    const path = this.path(target); const id = 'cloudflare-' + target;
    const sealed = await this.cipher.seal(id, JSON.stringify(validateCloudflare(config)));
    const record: CredentialRecord = { info: { id, name: 'Cloudflare Tunnel', kind: 'pluginToken', algorithm: '', publicKey: '',
      fingerprint: '', encryptedKey: false, createdAt: Date.now() }, nonce: sealed.nonce, ciphertext: sealed.ciphertext };
    beforeCommit?.();
    writeSettingsFile(path, JSON.stringify({ format: 1, record } as CloudflareEnvelope));
  }
}
