import { localized } from '../../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { fileIo } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { CredentialRecord } from '../../credentials/Credential';
import { DeviceCredentialStorage } from '../../credentials/DeviceCredentialStorage';
import { HuksCredentialCipher } from '../../credentials/HuksCredentialCipher';
import { OAuthCredential, OAuthSecretStorage, copyOAuthCredential, clearOAuthCredential } from './OAuthCredential';

/** Immutable HUKS-sealed records. The public account file commits only a record reference. */
export class DeviceOAuthStorage implements OAuthSecretStorage {
  private directory: string;
  private cipher: HuksCredentialCipher;
  constructor(context: common.UIAbilityContext) {
    this.directory = context.filesDir + '/agent-oauth';
    this.cipher = new HuksCredentialCipher(new DeviceCredentialStorage(context));
    if (!fileIo.accessSync(this.directory)) fileIo.mkdirSync(this.directory);
  }
  private path(id: string): string {
    if (!/^agent-oauth-[a-zA-Z0-9-]{1,80}$/.test(id)) throw new Error(localized($r('app.string.agent_invalid_sign_in_credential_reference_477')));
    return this.directory + '/' + id + '.json';
  }
  async read(id: string): Promise<OAuthCredential> {
    const path = this.path(id);
    if (!fileIo.accessSync(path)) throw new Error(localized($r('app.string.agent_sign_in_credentials_are_no_longer_valid_sign_in_478')));
    if (fileIo.statSync(path).size > 160000) throw new Error(localized($r('app.string.agent_invalid_sign_in_credential_file_479')));
    try {
      const record = JSON.parse(fileIo.readTextSync(path)) as CredentialRecord;
      if (!record?.info || record.info.id !== id || record.info.kind !== 'pluginToken' ||
        typeof record.nonce !== 'string' || typeof record.ciphertext !== 'string') throw new Error('invalid');
      let text = await this.cipher.open(record);
      try { return copyOAuthCredential(JSON.parse(text) as OAuthCredential); }
      finally { text = ''; }
    } catch (_) { throw new Error(localized($r('app.string.agent_could_not_read_sign_in_credentials_sign_in_again_480'))); }
  }
  async write(id: string, value: OAuthCredential): Promise<void> {
    const path = this.path(id); const snapshot = copyOAuthCredential(value);
    const pending = path + '.pending';
    try {
      if (fileIo.accessSync(path)) throw new Error(localized($r('app.string.agent_sign_in_credential_reference_already_exists_481')));
      const sealed = await this.cipher.seal(id, JSON.stringify(snapshot));
      const record: CredentialRecord = { info: { id, name: localized($r('app.string.agent_model_sign_in_482')), kind: 'pluginToken', algorithm: '',
        fingerprint: '', publicKey: '', encryptedKey: false, createdAt: Date.now() },
        nonce: sealed.nonce, ciphertext: sealed.ciphertext };
      const bytes = new util.TextEncoder().encodeInto(JSON.stringify(record));
      const file = fileIo.openSync(pending, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      try {
        let offset = 0;
        while (offset < bytes.length) {
          const written = fileIo.writeSync(file.fd, bytes.slice(offset).buffer);
          if (!Number.isInteger(written) || written <= 0 || written > bytes.length - offset) throw new Error(localized($r('app.string.agent_could_not_save_sign_in_credentials_483')));
          offset += written;
        }
        fileIo.fsyncSync(file.fd);
      } finally { bytes.fill(0); fileIo.closeSync(file); }
      fileIo.renameSync(pending, path);
    } catch (_) { throw new Error(localized($r('app.string.agent_could_not_save_sign_in_credentials_try_again_484'))); }
    finally {
      clearOAuthCredential(snapshot);
      try { if (fileIo.accessSync(pending)) fileIo.unlinkSync(pending); } catch (_) {}
    }
  }
  async remove(id: string): Promise<void> { const path = this.path(id); if (fileIo.accessSync(path)) fileIo.unlinkSync(path); }
}
