import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';

interface UploadRecord { key: string; token: string; updatedAt: number; }
const MAX_BYTES: number = 256 * 1024;
/** Tokens identify this app/session's partial file; no credentials or remote paths are stored. */
export class RemoteUploadStore {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/agent-uploads-v1.json'; }
  private read(): UploadRecord[] {
    try {
      if (!fileIo.accessSync(this.path) || fileIo.statSync(this.path).size > MAX_BYTES) return [];
      const value = JSON.parse(fileIo.readTextSync(this.path)) as UploadRecord[];
      if (!Array.isArray(value) || value.length > 128) return [];
      const keys: Set<string> = new Set<string>();
      for (const record of value) {
        if (!record || typeof record.key !== 'string' || !record.key || record.key.length > 4096 ||
          typeof record.token !== 'string' || !/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/.test(record.token) ||
          !Number.isSafeInteger(record.updatedAt) || record.updatedAt < 0 || keys.has(record.key)) return [];
        keys.add(record.key);
      }
      return value.map((record: UploadRecord): UploadRecord => ({ key: record.key, token: record.token, updatedAt: record.updatedAt }));
    } catch (_) { return []; }
  }
  token(key: string): string {
    if (!key || key.length > 4096) throw new Error(localized($r('app.string.agent_invalid_transfer_record_id_335')));
    const records = this.read();
    const existing = records.find((record: UploadRecord) => record.key === key);
    if (existing) return existing.token;
    const token = util.generateRandomUUID(true);
    records.push({ key, token, updatedAt: Date.now() });
    this.write(records.slice(-128));
    return token;
  }
  forget(key: string): void {
    try { this.write(this.read().filter((record: UploadRecord) => record.key !== key)); }
    catch (_) { /* A stale token is harmless: the next attempt checks the remote file. */ }
  }
  private write(records: UploadRecord[]): void {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(records));
    if (bytes.length > MAX_BYTES) throw new Error(localized($r('app.string.agent_transfer_recovery_record_is_too_large_336')));
    const temporary = this.path + '.tmp';
    let fd: number = -1;
    try {
      fd = fileIo.openSync(temporary, fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC).fd;
      let offset = 0;
      while (offset < bytes.length) {
        const written = fileIo.writeSync(fd, bytes.slice(offset).buffer as ArrayBuffer);
        if (!Number.isInteger(written) || written <= 0 || written > bytes.length - offset) throw new Error(localized($r('app.string.agent_could_not_write_transfer_record_337')));
        offset += written;
      }
      fileIo.fsyncSync(fd); fileIo.closeSync(fd); fd = -1;
      fileIo.renameSync(temporary, this.path);
    } finally {
      if (fd !== -1) { try { fileIo.closeSync(fd); } catch (_) {} }
      try { if (fileIo.accessSync(temporary)) fileIo.unlinkSync(temporary); } catch (_) {}
    }
  }
}
