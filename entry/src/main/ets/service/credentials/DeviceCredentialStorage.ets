import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { CredentialRecord, CredentialStorage } from '../../model/Credential';

/** Only ciphertext and public metadata are written; replacement is atomic. */
export class DeviceCredentialStorage implements CredentialStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/credentials-v1.json'; }
  async read(): Promise<CredentialRecord[]> {
    if (!fileIo.accessSync(this.path)) return [];
    if (fileIo.statSync(this.path).size > 16000000) throw new Error('凭据库文件过大');
    return JSON.parse(fileIo.readTextSync(this.path)) as CredentialRecord[];
  }
  async write(records: CredentialRecord[]): Promise<void> {
    const bytes = new util.TextEncoder().encodeInto(JSON.stringify(records));
    if (bytes.length > 16000000) throw new Error('凭据库空间已满，请先删除不用的凭据');
    const file = fileIo.openSync(this.path + '.tmp', fileIo.OpenMode.CREATE | fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.TRUNC);
    try {
      let offset: number = 0;
      while (offset < bytes.length) {
        const part = bytes.slice(offset);
        const written = fileIo.writeSync(file.fd, part.buffer);
        if (written <= 0) throw new Error('凭据未能写入');
        offset += written;
      }
      fileIo.fsyncSync(file.fd);
    } finally { fileIo.closeSync(file); }
    fileIo.renameSync(this.path + '.tmp', this.path);
  }
}
