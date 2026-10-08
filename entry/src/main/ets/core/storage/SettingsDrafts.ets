import { common } from '@kit.AbilityKit';
import { CredentialRecord, CredentialStorage } from '../credentials/Credential';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { readSettingsFile, writeSettingsFile } from './SettingsFile';
import { SettingsDraftStore } from './SettingsDraftStore';

class DraftStorage implements CredentialStorage {
  private path: string;
  constructor(path: string) { this.path = path; }
  async read(): Promise<CredentialRecord[]> {
    const text = readSettingsFile(this.path, 16000000);
    return text ? JSON.parse(text) as CredentialRecord[] : [];
  }
  async write(records: CredentialRecord[]): Promise<void> {
    const text = JSON.stringify(records);
    if (text.length > 16000000) throw new Error('Draft storage limit exceeded');
    writeSettingsFile(this.path, text);
  }
}

/** Encrypted, device-local UI state, deliberately separate from effective settings. */
export class SettingsDrafts {
  private static store?: SettingsDraftStore;
  static configure(context: common.UIAbilityContext): void {
    if (SettingsDrafts.store) return;
    const storage = new DraftStorage(context.filesDir + '/settings-drafts.sealed.json');
    SettingsDrafts.store = new SettingsDraftStore(storage, new HuksCredentialCipher(storage, 'agentgo.settings-drafts.v1'),
      (message: string): void => { AppStorage.setOrCreate('settingsDraftError', message); });
  }
  static async ready(): Promise<void> { await SettingsDrafts.store?.ready(); }
  static get(key: string): string | undefined { return SettingsDrafts.store?.get(key); }
  static read<T>(key: string): T | undefined {
    const value = SettingsDrafts.get(key);
    return value ? JSON.parse(value) as T : undefined;
  }
  static keys(prefix: string): string[] { return SettingsDrafts.store?.keys(prefix) ?? []; }
  static put(key: string, value: string): void { SettingsDrafts.store?.put(key, value); }
  static remove(key: string): void { SettingsDrafts.store?.remove(key); }
  static async flush(): Promise<void> { await SettingsDrafts.store?.flush(); }
}
