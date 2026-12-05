import { localized } from '../../shared/i18n/Localization';
import {
  CredentialKind, CredentialInfo, CredentialSecret, CredentialRecord, CredentialStorage, CredentialCipher, VaultAccess,
  SavedCredentialProvider, CredentialReadInterruptedError, CredentialSyncGuard, syncCredentialInfo
} from './Credential';

const UNLOCK_MS = 5 * 60 * 1000;
const BACKGROUND_MS = 30 * 1000;

function publicInfo(info: CredentialInfo): CredentialInfo {
  const copied = syncCredentialInfo(info);
  if (info.syncProtected) copied.syncProtected = true;
  if (info.deviceOnly) copied.deviceOnly = true;
  return copied;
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
  private syncEpoch: number = 0;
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
      if (this.backgroundAt < 0) { this.backgroundAt = this.clock(); this.syncEpoch++; }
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
      if (epoch !== this.epoch) throw new Error(localized($r('app.string.settings_core_unlock_canceled_try_again_16')));
      this.unlockedUntil = this.clock() + UNLOCK_MS;
    });
    try { await this.unlocking; } finally { this.unlocking = undefined; }
  }
  /** Granting sync never opens credential management or changes its short-lived unlock lease. */
  async authorizeSync(): Promise<void> {
    const guard = this.syncGuard((): void => {});
    guard();
    await this.access.authenticate('sync');
    guard();
  }
  private syncGuard(authorized: CredentialSyncGuard): CredentialSyncGuard {
    const epoch = this.syncEpoch;
    return (): void => {
      if (this.backgroundAt >= 0 || epoch !== this.syncEpoch) throw new Error('SYNC_CANCELLED');
      authorized();
    };
  }
  private requireUnlocked(): void {
    if (!this.isUnlocked()) throw new Error(localized($r('app.string.settings_core_credential_store_is_locked_unlock_to_continue_17')));
  }
  private async records(): Promise<CredentialRecord[]> {
    const records = await this.storage.read();
    const ids: Set<string> = new Set<string>();
    if (!Array.isArray(records) || records.length > 1000) throw new Error(localized($r('app.string.settings_core_credential_store_data_is_corrupted_18')));
    records.forEach((record: CredentialRecord) => {
      const info = record?.info;
      if (!info || !/^[a-zA-Z0-9-]{1,100}$/.test(info.id) || ids.has(info.id) ||
        typeof info.name !== 'string' || (info.kind !== 'privateKey' && info.kind !== 'password' && info.kind !== 'apiKey' && info.kind !== 'pluginToken') ||
        typeof info.publicKey !== 'string' || typeof info.fingerprint !== 'string' ||
        typeof record.nonce !== 'string' || typeof record.ciphertext !== 'string') throw new Error(localized($r('app.string.settings_core_credential_store_data_is_corrupted_18')));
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
  async readForConnection(id: string, kind: string, allowDeviceOnly: boolean = false): Promise<CredentialSecret> {
    if (kind !== 'password' && kind !== 'privateKey' && kind !== 'apiKey') throw new Error(localized($r('app.string.settings_core_unsupported_connection_credential_type_19')));
    return this.readSecret(id, kind, false, undefined, allowDeviceOnly);
  }
  async readForSync(id: string, kind: string, authorized: CredentialSyncGuard): Promise<CredentialSecret> {
    if (kind !== 'password' && kind !== 'privateKey' && kind !== 'apiKey') throw new Error('SYNC_INVALID');
    return this.readSecret(id, kind, false, this.syncGuard(authorized));
  }
  private requireReadAccess(management: boolean): void {
    if (management) this.requireUnlocked();
    else if (this.backgroundAt >= 0 && !this.backgroundExecution) throw new CredentialReadInterruptedError('BACKGROUND');
  }
  private requireReadContext(management: boolean, epoch: number, connectionEpoch: number): void {
    this.requireReadAccess(management);
    if (epoch !== this.epoch || (!management && connectionEpoch !== this.connectionEpoch)) {
      if (!management) throw new CredentialReadInterruptedError('INTERRUPTED');
      throw new Error(localized($r('app.string.settings_core_credential_reading_canceled_try_again_14')));
    }
  }
  /** OAuth uses its own sealed records but follows the same foreground-only connection boundary. */
  connectionGuard(): () => void {
    this.requireReadAccess(false); const epoch = this.epoch; const connectionEpoch = this.connectionEpoch;
    return (): void => { this.requireReadContext(false, epoch, connectionEpoch); };
  }

  private async readSecret(id: string, kind: string, management: boolean,
    sync?: CredentialSyncGuard, allowDeviceOnly: boolean = false): Promise<CredentialSecret> {
    const epoch = this.epoch;
    const connectionEpoch = this.connectionEpoch;
    const guard = sync ?? ((): void => this.requireReadContext(management, epoch, connectionEpoch));
    guard();
    await this.serial.catch(() => {});
    guard();
    const records = await this.records();
    guard();
    const record = records.find((item: CredentialRecord) => item.info.id === id);
    if (!record) throw new Error(localized($r('app.string.settings_core_saved_credentials_were_deleted_select_again_20')));
    if (sync && record.info.deviceOnly) throw new Error('SYNC_INVALID');
    if (record.info.deviceOnly && !management && !allowDeviceOnly)
      throw new Error(localized($r('app.string.settings_device_credential_requires_local_ssh')));
    if (record.info.kind !== kind) throw new Error(localized($r('app.string.settings_core_credential_type_does_not_match_the_connection_authentication_21')));
    guard();
    let decoded: string;
    try { decoded = await this.cipher.open(record); }
    catch (error) { guard(); throw error as Error; }
    const value = JSON.parse(decoded) as CredentialSecret;
    try {
      guard();
      if (value.kind !== kind || typeof value.secret !== 'string' ||
        !value.secret || typeof value.passphrase !== 'string') throw new Error(localized($r('app.string.settings_core_credentials_unavailable_import_them_again_22')));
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
  async protectForSync(ids: string[], authorized: CredentialSyncGuard): Promise<void> {
    const guard = this.syncGuard(authorized);
    guard();
    await this.change(async (): Promise<void> => {
      guard();
      const records = await this.records();
      guard();
      let changed = false;
      records.forEach((record: CredentialRecord) => {
        if (ids.includes(record.info.id) && !record.info.deviceOnly && !record.info.syncProtected) { record.info.syncProtected = true; changed = true; }
      });
      if (changed) { guard(); await this.storage.write(records); }
    });
  }
  /** Authorized foreground sync compares the full previous value inside the write queue. */
  async applySynced(id: string, info: CredentialInfo | undefined, secret: CredentialSecret | undefined,
    expected: string, authorized: CredentialSyncGuard): Promise<boolean> {
    const guard = this.syncGuard(authorized);
    guard();
    let applied = false;
    await this.change(async (): Promise<void> => {
      guard();
      const records = await this.records();
      guard();
      const current = records.find((record: CredentialRecord) => record.info.id === id);
      if (current?.info.deviceOnly || info?.deviceOnly) return;
      let actual = '';
      if (current) {
        const old = JSON.parse(await this.cipher.open(current)) as CredentialSecret;
        try { guard(); actual = JSON.stringify({ info: syncCredentialInfo(current.info), secret: old }); }
        finally { old.secret = ''; old.passphrase = ''; }
      }
      if (actual !== expected) return;
      const next = records.filter((record: CredentialRecord) => record.info.id !== id);
      if (info && secret) {
        if (info.id !== id || !/^[a-zA-Z0-9-]{1,100}$/.test(id) || typeof info.name !== 'string' ||
          !info.name.trim() || info.name.length > 80 || typeof info.algorithm !== 'string' ||
          typeof info.publicKey !== 'string' || typeof info.fingerprint !== 'string' || typeof info.encryptedKey !== 'boolean' ||
          !Number.isSafeInteger(info.createdAt) || info.createdAt < 0 ||
          !['privateKey', 'password', 'apiKey'].includes(info.kind) || secret.kind !== info.kind ||
          typeof secret.secret !== 'string' || !secret.secret || secret.secret.length > 65536 ||
          typeof secret.passphrase !== 'string' || secret.passphrase.length > 4096) throw new Error('SYNC_INVALID');
        const sealed = await this.cipher.seal(id, JSON.stringify(secret));
        const imported = publicInfo(info); imported.syncProtected = true;
        next.push({ info: imported, nonce: sealed.nonce, ciphertext: sealed.ciphertext });
      }
      if (next.length > 1000) throw new Error('SYNC_LIMIT');
      guard();
      await this.storage.write(next); applied = true;
    });
    return applied;
  }
  async save(info: CredentialInfo, value: CredentialSecret, expectedName?: string): Promise<void> {
    await this.unlock();
    if (!info.name.trim() || info.name.length > 80 || !/^[a-zA-Z0-9-]{1,100}$/.test(info.id) ||
      (info.kind !== 'privateKey' && info.kind !== 'password' && info.kind !== 'apiKey' && info.kind !== 'pluginToken') ||
      value.kind !== info.kind || !value.secret || value.secret.length > 65536 || value.passphrase.length > 4096)
      throw new Error(localized($r('app.string.settings_core_check_the_credential_name_and_content_23')));
    return this.change(async (): Promise<void> => {
      this.requireUnlocked(); const epoch = this.epoch;
      const records = await this.records();
      if (expectedName !== undefined && !records.some((record: CredentialRecord) => record.info.id === info.id && record.info.name === expectedName))
        throw new Error(localized($r('app.string.settings_core_credentials_changed_reload_before_saving_24')));
      const sealed = await this.cipher.seal(info.id, JSON.stringify(value));
      this.requireUnlocked(); if (epoch !== this.epoch) throw new Error(localized($r('app.string.settings_core_credential_store_is_locked_25')));
      const copied = publicInfo(info);
      const current = records.find((record: CredentialRecord) => record.info.id === info.id);
      if (current?.info.syncProtected) copied.syncProtected = true;
      if (current?.info.deviceOnly) copied.deviceOnly = true;
      const next: CredentialRecord = { info: copied, nonce: sealed.nonce, ciphertext: sealed.ciphertext };
      if (records.some((item: CredentialRecord) => item.info.id === info.id)) {
        await this.storage.write(records.map((item: CredentialRecord) => item.info.id === info.id ? next : item));
      } else {
        if (records.length >= 1000) throw new Error(localized($r('app.string.settings_core_credential_limit_reached_26')));
        await this.storage.write(records.concat([next]));
      }
    });
  }
  async rename(id: string, name: string, expectedName?: string): Promise<void> {
    await this.unlock();
    if (!name.trim() || name.length > 80) throw new Error(localized($r('app.string.settings_core_enter_a_name_with_1_80_characters_27')));
    return this.change(async (): Promise<void> => {
      this.requireUnlocked(); const records = await this.records();
      const record = records.find((item: CredentialRecord) => item.info.id === id);
      if (!record) throw new Error(localized($r('app.string.settings_core_credentials_deleted_28')));
      if (expectedName !== undefined && record.info.name !== expectedName) throw new Error(localized($r('app.string.settings_core_credential_name_changed_reload_before_saving_29')));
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
        throw new Error(localized($r('app.string.settings_core_credentials_changed_reload_before_deleting_30')));
      await this.storage.write(records.filter((item: CredentialRecord) => item.info.id !== id));
    });
  }
}
