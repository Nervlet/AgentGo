import {
  CredentialKind, CredentialInfo, CredentialSecret, CredentialRecord, CredentialStorage, CredentialCipher, VaultAccess, SavedCredentialProvider, CredentialReadInterruptedError
} from './Credential';

const UNLOCK_MS = 5 * 60 * 1000;
const BACKGROUND_MS = 30 * 1000;

function publicInfo(info: CredentialInfo): CredentialInfo {
  return { id: info.id, name: info.name, kind: info.kind, algorithm: info.algorithm, publicKey: info.publicKey,
    fingerprint: info.fingerprint, encryptedKey: info.encryptedKey, createdAt: info.createdAt };
}

/** Storage, cryptography and device authentication are injected and independently testable. */
export class CredentialVault implements SavedCredentialProvider {
  private storage: CredentialStorage;
  private cipher: CredentialCipher;
  private access: VaultAccess;
  private clock: () => number;
  private serial: Promise<void> = Promise.resolve();
  private unlocking?: Promise<void>;
  private unlockedUntil: number = 0;
  private backgroundAt: number = -1;
  private epoch: number = 0;
  private connectionEpoch: number = 0;
  private backgroundExecution: boolean = false;
  setBackgroundExecution(active: boolean): void {
    if(this.backgroundExecution===active)return;
    this.backgroundExecution=active;
    if(!active&&this.backgroundAt>=0)this.connectionEpoch++;
  }
  constructor(storage: CredentialStorage, cipher: CredentialCipher, access: VaultAccess,
    clock: () => number = (): number => Date.now()) {
    this.storage = storage; this.cipher = cipher; this.access = access; this.clock = clock;
  }
  isUnlocked(): boolean {
    return this.clock() < this.unlockedUntil &&
      (this.backgroundAt < 0 || this.clock() - this.backgroundAt < BACKGROUND_MS);
  }
  lock(): void { this.unlockedUntil = 0; this.epoch += 1; }
  foreground(active: boolean): void {
    if (!active) {
      if (this.backgroundAt < 0) this.backgroundAt = this.clock();
      if(!this.backgroundExecution)this.connectionEpoch += 1;
    }
    else {
      if (this.backgroundAt >= 0 && this.clock() - this.backgroundAt >= BACKGROUND_MS) this.lock();
      this.backgroundAt = -1;
    }
  }
  async unlock(): Promise<void> {
    if (this.isUnlocked()) return;
    if (this.unlocking) return this.unlocking;
    const epoch = this.epoch;
    this.unlocking = this.access.authenticate().then((): void => {
      if (epoch !== this.epoch) throw new Error('解锁已取消，请重试');
      this.unlockedUntil = this.clock() + UNLOCK_MS;
    });
    try { await this.unlocking; } finally { this.unlocking = undefined; }
  }
  private requireUnlocked(): void {
    if (!this.isUnlocked()) throw new Error('凭据库已锁定，请解锁后继续');
  }
  private async records(): Promise<CredentialRecord[]> {
    const records = await this.storage.read();
    const ids: Set<string> = new Set<string>();
    if (!Array.isArray(records) || records.length > 1000) throw new Error('凭据库数据损坏');
    records.forEach((record: CredentialRecord) => {
      const info = record?.info;
      if (!info || !/^[a-zA-Z0-9-]{1,100}$/.test(info.id) || ids.has(info.id) ||
        typeof info.name !== 'string' || (info.kind !== 'privateKey' && info.kind !== 'password' && info.kind !== 'apiKey' && info.kind !== 'pluginToken') ||
        typeof info.publicKey !== 'string' || typeof info.fingerprint !== 'string' ||
        typeof record.nonce !== 'string' || typeof record.ciphertext !== 'string') throw new Error('凭据库数据损坏');
      ids.add(info.id);
    });
    return records;
  }
  // Existing SSH callers only see SSH credentials. Other consumers select their own purpose explicitly.
  async list(kinds: CredentialKind[] = ['privateKey', 'password']): Promise<CredentialInfo[]> {
    await this.serial.catch(() => {});
    return (await this.records()).filter((record: CredentialRecord) => kinds.includes(record.info.kind))
      .map((record: CredentialRecord) => publicInfo(record.info));
  }
  async read(id: string, kind: string, unlock: boolean): Promise<CredentialSecret> {
    if (unlock) await this.unlock();
    return this.readSecret(id, kind, true);
  }
  /** Using a saved credential in the foreground does not unlock credential management. */
  async readForConnection(id: string, kind: string): Promise<CredentialSecret> {
    if (kind !== 'password' && kind !== 'privateKey' && kind !== 'apiKey') throw new Error('不支持的连接凭据类型');
    return this.readSecret(id, kind, false);
  }
  private requireReadAccess(management: boolean): void {
    if (management) this.requireUnlocked();
    else if (this.backgroundAt >= 0 && !this.backgroundExecution) throw new CredentialReadInterruptedError('BACKGROUND');
  }
  private requireReadContext(management: boolean, epoch: number, connectionEpoch: number): void {
    this.requireReadAccess(management);
    if (epoch !== this.epoch || (!management && connectionEpoch !== this.connectionEpoch)) {
      if (!management) throw new CredentialReadInterruptedError('INTERRUPTED');
      throw new Error('凭据读取已取消，请重试');
    }
  }
  /** OAuth uses its own sealed records but follows the same foreground-only connection boundary. */
  connectionGuard(): () => void {
    this.requireReadAccess(false); const epoch = this.epoch; const connectionEpoch = this.connectionEpoch;
    return (): void => { this.requireReadContext(false, epoch, connectionEpoch); };
  }

  private async readSecret(id: string, kind: string, management: boolean): Promise<CredentialSecret> {
    this.requireReadAccess(management); const epoch = this.epoch; const connectionEpoch = this.connectionEpoch;
    await this.serial.catch(() => {});
    this.requireReadContext(management, epoch, connectionEpoch);
    const records = await this.records();
    this.requireReadContext(management, epoch, connectionEpoch);
    const record = records.find((item: CredentialRecord) => item.info.id === id);
    if (!record) throw new Error('保存的凭据已删除，请重新选择');
    if (record.info.kind !== kind) throw new Error('凭据类型与连接认证方式不匹配');
    this.requireReadContext(management, epoch, connectionEpoch);
    let decoded: string;
    try { decoded = await this.cipher.open(record); }
    catch (error) { this.requireReadContext(management, epoch, connectionEpoch); throw error as Error; }
    const value = JSON.parse(decoded) as CredentialSecret;
    try {
      this.requireReadContext(management, epoch, connectionEpoch);
      if (value.kind !== kind || typeof value.secret !== 'string' ||
        !value.secret || typeof value.passphrase !== 'string') throw new Error('凭据不可用，请重新导入');
      return value;
    } catch (error) {
      value.secret = ''; value.passphrase = '';
      if (error instanceof CredentialReadInterruptedError) throw error;
      throw new Error((error as Error).message);
    }
  }
  private change(action: () => Promise<void>): Promise<void> {
    this.serial = this.serial.catch(() => {}).then(action);
    return this.serial;
  }
  async save(info: CredentialInfo, value: CredentialSecret, expectedName?: string): Promise<void> {
    await this.unlock();
    if (!info.name.trim() || info.name.length > 80 || !/^[a-zA-Z0-9-]{1,100}$/.test(info.id) ||
      (info.kind !== 'privateKey' && info.kind !== 'password' && info.kind !== 'apiKey' && info.kind !== 'pluginToken') ||
      value.kind !== info.kind || !value.secret || value.secret.length > 65536 || value.passphrase.length > 4096)
      throw new Error('请检查凭据名称和内容');
    return this.change(async (): Promise<void> => {
      this.requireUnlocked(); const epoch = this.epoch;
      const records = await this.records();
      if (expectedName !== undefined && !records.some((record: CredentialRecord) => record.info.id === info.id && record.info.name === expectedName))
        throw new Error('凭据已变化，请重新读取后保存');
      const sealed = await this.cipher.seal(info.id, JSON.stringify(value));
      this.requireUnlocked(); if (epoch !== this.epoch) throw new Error('凭据库已锁定');
      const next: CredentialRecord = { info: publicInfo(info), nonce: sealed.nonce, ciphertext: sealed.ciphertext };
      if (records.some((item: CredentialRecord) => item.info.id === info.id)) {
        await this.storage.write(records.map((item: CredentialRecord) => item.info.id === info.id ? next : item));
      } else {
        if (records.length >= 1000) throw new Error('凭据数量已达上限');
        await this.storage.write(records.concat([next]));
      }
    });
  }
  async rename(id: string, name: string, expectedName?: string): Promise<void> {
    await this.unlock();
    if (!name.trim() || name.length > 80) throw new Error('请输入 1–80 字的名称');
    return this.change(async (): Promise<void> => {
      this.requireUnlocked(); const records = await this.records();
      const record = records.find((item: CredentialRecord) => item.info.id === id);
      if (!record) throw new Error('凭据已删除');
      if (expectedName !== undefined && record.info.name !== expectedName) throw new Error('凭据名称已变化，请重新读取后保存');
      record.info.name = name.trim(); await this.storage.write(records);
    });
  }
  async remove(id: string, expectedName?: string): Promise<void> {
    await this.unlock();
    return this.change(async (): Promise<void> => {
      this.requireUnlocked();
      const records = await this.records();
      const record = records.find((item: CredentialRecord) => item.info.id === id);
      if (expectedName !== undefined && (!record || record.info.name !== expectedName))
        throw new Error('凭据已变化，请重新读取后删除');
      await this.storage.write(records.filter((item: CredentialRecord) => item.info.id !== id));
    });
  }
}
