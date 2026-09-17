import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { DeviceCredentialStorage } from '../credentials/DeviceCredentialStorage';
import { CredentialRecord } from '../credentials/Credential';
import { NetworkProxyConfig, validateNetworkProxyTarget, validateNetworkProxyConfig, MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES } from './NetworkProxyModels';

interface ProxyEnvelope { format: number; chunks: CredentialRecord[]; }
const MAX_FILE_BYTES: number = 4 * 1024 * 1024;
const MAX_CHUNKS: number = 80;
const CHUNK_CHARACTERS: number = 16000;
// JSON escaping can double a valid YAML subscription's tabs, newlines and backslashes.
const MAX_PLAINTEXT_CHARACTERS: number = MAX_NETWORK_PROXY_SUBSCRIPTION_BYTES * 2 + 16384;

/** Subscription URLs and node credentials stay encrypted, including offline imports. */
export class NetworkProxyStore {
  private directory: string;
  private cipher: HuksCredentialCipher;
  private serial: Promise<void> = Promise.resolve();
  constructor(context: common.UIAbilityContext) {
    this.directory = context.filesDir + '/network-proxy';
    this.cipher = new HuksCredentialCipher(new DeviceCredentialStorage(context));
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
  }
  private path(targetId: string): string { return this.directory + '/' + validateNetworkProxyTarget(targetId) + '.json'; }
  async load(targetId: string): Promise<NetworkProxyConfig> {
    const path = this.path(targetId);
    await this.serial.catch(() => {});
    if (!fileIo.accessSync(path)) return new NetworkProxyConfig();
    if (fileIo.statSync(path).size > MAX_FILE_BYTES) throw new Error('代理配置文件过大');
    let envelope: ProxyEnvelope;
    try { envelope = JSON.parse(fileIo.readTextSync(path)) as ProxyEnvelope; }
    catch (_) { throw new Error('代理配置已损坏，未覆盖原文件'); }
    if (!envelope || envelope.format !== 1 || !Array.isArray(envelope.chunks) || !envelope.chunks.length || envelope.chunks.length > MAX_CHUNKS)
      throw new Error('代理配置已损坏，未覆盖原文件');
    let text = '';
    try {
      for (let index = 0; index < envelope.chunks.length; index++) {
        const chunk = envelope.chunks[index];
        if (!chunk?.info || chunk.info.id !== 'network-proxy-' + targetId + '-' + index)
          throw new Error('代理配置所属设备不匹配');
        if (typeof chunk.nonce !== 'string' || typeof chunk.ciphertext !== 'string' ||
          chunk.nonce.length > 64 || chunk.ciphertext.length > 200000) throw new Error('代理配置密文格式无效');
        text += await this.cipher.open(chunk);
        if (text.length > MAX_PLAINTEXT_CHARACTERS) throw new Error('代理配置文件过大');
      }
      let config: NetworkProxyConfig;
      try { config = JSON.parse(text) as NetworkProxyConfig; }
      catch (_) { throw new Error('代理配置已损坏，未覆盖原文件'); }
      return validateNetworkProxyConfig(config);
    } finally { text = ''; }
  }
  async save(targetId: string, value: NetworkProxyConfig): Promise<void> {
    const path = this.path(targetId);
    // Snapshot before queuing so later form changes cannot change an in-flight save.
    const config = validateNetworkProxyConfig(value);
    this.serial = this.serial.catch(() => {}).then(async (): Promise<void> => { await this.write(path, targetId, config); });
    return this.serial;
  }
  private async write(path: string, targetId: string, config: NetworkProxyConfig): Promise<void> {
    let text = JSON.stringify(config);
    const chunks: CredentialRecord[] = [];
    try {
      if (text.length > MAX_PLAINTEXT_CHARACTERS) throw new Error('代理配置文件过大');
      // Never split a surrogate pair: independently encoded chunks would replace each half with U+FFFD.
      for (let offset = 0; offset < text.length;) {
        let end = Math.min(offset + CHUNK_CHARACTERS, text.length);
        const last = text.charCodeAt(end - 1);
        if (end < text.length && last >= 0xd800 && last <= 0xdbff) end -= 1;
        const id = 'network-proxy-' + targetId + '-' + chunks.length;
        const sealed = await this.cipher.seal(id, text.slice(offset, end));
        chunks.push({ info: { id, name: '网络代理', kind: 'pluginToken', algorithm: '', fingerprint: '',
          publicKey: '', encryptedKey: false, createdAt: Date.now() }, nonce: sealed.nonce, ciphertext: sealed.ciphertext });
        offset = end;
        if (chunks.length > MAX_CHUNKS) throw new Error('代理配置文件过大');
      }
    } finally { text = ''; }
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify({ format: 1, chunks } as ProxyEnvelope));
    const pending = path + '.' + util.generateRandomUUID(true) + '.pending';
    try {
      if (bytes.length > MAX_FILE_BYTES) throw new Error('代理配置文件过大');
      const file = fileIo.openSync(pending, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        let offset = 0;
        while (offset < bytes.length) {
          const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
          if (!Number.isInteger(written) || written <= 0 || written > bytes.length - offset) throw new Error('代理配置未能完整保存');
          offset += written;
        }
        fileIo.fsyncSync(file.fd);
      } finally { fileIo.closeSync(file); }
      fileIo.renameSync(pending, path);
    } finally {
      bytes.fill(0);
      try { if (fileIo.accessSync(pending)) fileIo.unlinkSync(pending); } catch (_) {}
    }
  }
}
