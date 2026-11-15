import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { CredentialRecord, CredentialStorage } from './Credential';
import { SyncChanges } from '../sync/SyncChanges';

/** Only ciphertext and public metadata are written; replacement is atomic. */
export class DeviceCredentialStorage implements CredentialStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/credentials-v1.json'; }
  async read(): Promise<CredentialRecord[]> {
    if (!fileIo.accessSync(this.path)) return [];
    if (fileIo.statSync(this.path).size > 16000000) throw new Error(localized($r('app.string.settings_core_credential_store_file_is_too_large_31')));
    return JSON.parse(fileIo.readTextSync(this.path)) as CredentialRecord[];
  }
  async write(records: CredentialRecord[]): Promise<void> {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(records));
    if (bytes.length > 16000000) throw new Error(localized($r('app.string.settings_core_credential_store_is_full_delete_unused_credentials_first_32')));
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const part = bytes.slice(offset);
        const written = fileIo.writeSync(file.fd, part.buffer);
        if (written <= 0) throw new Error(localized($r('app.string.settings_core_credentials_could_not_be_written_33')));
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
    SyncChanges.saved();
  }
}
