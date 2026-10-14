import { localized } from '../../shared/i18n/Localization';
import { CredentialCipher, CredentialRecord, CredentialStorage } from '../credentials/Credential';

interface DraftEntry { key: string; value: string; }

/** UI-only drafts. No configuration service or runtime consumes this store. */
export class SettingsDraftStore {
  private values: Map<string, string> = new Map<string, string>();
  private storage: CredentialStorage;
  private cipher: CredentialCipher;
  private onError: (message: string) => void;
  private initialization?: Promise<void>;
  private readable: boolean = false;
  private generation: number = 0;
  private persisted: number = 0;
  private timer: number = -1;
  private writing?: Promise<void>;
  constructor(storage: CredentialStorage, cipher: CredentialCipher, onError: (message: string) => void) {
    this.storage = storage; this.cipher = cipher; this.onError = onError;
  }
  ready(): Promise<void> {
    if (!this.initialization) this.initialization = this.load();
    return this.initialization;
  }
  private async load(): Promise<void> {
    try {
      const records = await this.storage.read(); let text = '';
      const prefix = records.length ? records[0].info.id.split('/')[0] : '';
      for (let index = 0; index < records.length; index++) {
        const record = records[index];
        if (record.info.id !== prefix + '/' + index + '/' + records.length) throw new Error('Invalid draft chunks');
        text += await this.cipher.open(record);
      }
      const entries = text ? JSON.parse(text) as DraftEntry[] : [];
      if (!Array.isArray(entries) || entries.some(entry => typeof entry.key !== 'string' || typeof entry.value !== 'string')) throw new Error('Invalid drafts');
      entries.forEach(entry => { if (!this.values.has(entry.key)) this.values.set(entry.key, entry.value); });
      this.readable = true; this.onError('');
    } catch (_) { this.onError(localized($r('app.string.app_could_not_read_the_saved_draft_the_original_file_138'))); }
  }
  get(key: string): string | undefined { return this.values.get(key); }
  keys(prefix: string): string[] { return Array.from(this.values.keys()).filter(key => key.startsWith(prefix)); }
  put(key: string, value: string): void {
    if (this.values.get(key) === value) return;
    this.values.set(key, value); this.changed();
  }
  remove(key: string): void { if (this.values.delete(key)) this.changed(); }
  private changed(): void {
    this.generation++;
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = setTimeout((): void => { this.timer = -1; this.flush(); }, 250);
  }
  async flush(): Promise<void> {
    if (this.timer !== -1) clearTimeout(this.timer);
    this.timer = -1; await this.ready();
    if (!this.readable) { this.initialization = undefined; await this.ready(); }
    if (!this.readable) return;
    if (!this.writing) this.writing = this.writePending();
    const writing = this.writing;
    await writing;
    if (this.writing === writing) this.writing = undefined;
  }
  private async writePending(): Promise<void> {
    try {
      while (this.persisted !== this.generation) {
        const generation = this.generation;
        const entries: DraftEntry[] = [];
        this.values.forEach((value: string, key: string): void => { entries.push({ key, value }); });
        const text = JSON.stringify(entries); const chunks: string[] = [];
        if (text.length > 4000000) throw new Error('Draft storage limit exceeded');
        // HUKS credentials accept bounded ciphertext. Do not split a surrogate pair.
        for (let start = 0; start < text.length;) {
          let end = Math.min(text.length, start + 24000);
          const last = text.charCodeAt(end - 1);
          if (end < text.length && last >= 0xD800 && last <= 0xDBFF) end--;
          chunks.push(text.slice(start, end)); start = end;
        }
        const records: CredentialRecord[] = []; const batch = 'settings-drafts-' + Date.now() + '-' + generation;
        for (let index = 0; index < chunks.length; index++) {
          const id = batch + '/' + index + '/' + chunks.length;
          const sealed = await this.cipher.seal(id, chunks[index]);
          records.push({ info: { id, name: '', kind: 'pluginToken', algorithm: '', fingerprint: '', publicKey: '', encryptedKey: false, createdAt: 0 },
            nonce: sealed.nonce, ciphertext: sealed.ciphertext });
        }
        await this.storage.write(records); this.persisted = generation; this.onError('');
      }
    } catch (_) { this.onError(localized($r('app.string.app_could_not_save_the_draft_to_this_device_your_139'))); }
  }
}
