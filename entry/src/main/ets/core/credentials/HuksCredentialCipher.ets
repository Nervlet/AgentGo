import { localized } from '../../shared/i18n/Localization';
import { huks } from '@kit.UniversalKeystoreKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { CredentialCipher, CredentialRecord, CredentialStorage, SealedCredential } from './Credential';

const KEY_ALIAS = 'nervlet.credentials.aes-gcm.v1';
export class HuksCredentialCipher implements CredentialCipher {
  private storage: CredentialStorage;
  private keyAlias: string;
  private keyReady?: Promise<void>;
  constructor(storage: CredentialStorage, keyAlias: string = KEY_ALIAS) { this.storage = storage; this.keyAlias = keyAlias; }
  private async ensureKey(): Promise<void> {
    if (!this.keyReady) this.keyReady = this.prepareKey();
    try { await this.keyReady; } catch (error) { this.keyReady = undefined; throw new Error((error as Error).message); }
  }
  private async prepareKey(): Promise<void> {
    if (await huks.hasKeyItem(this.keyAlias, { properties: [] })) return;
    if ((await this.storage.read()).length > 0) throw new Error(localized($r('app.string.settings_core_device_encryption_key_unavailable_import_credentials_again_37')));
    await huks.generateKeyItem(this.keyAlias, { properties: [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT | huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT }
    ] });
  }
  private async crypt(id: string, data: Uint8Array, nonce: Uint8Array, encrypt: boolean): Promise<Uint8Array> {
    const properties: huks.HuksParam[] = [
      { tag: huks.HuksTag.HUKS_TAG_ALGORITHM, value: huks.HuksKeyAlg.HUKS_ALG_AES },
      { tag: huks.HuksTag.HUKS_TAG_KEY_SIZE, value: huks.HuksKeySize.HUKS_AES_KEY_SIZE_256 },
      { tag: huks.HuksTag.HUKS_TAG_PURPOSE, value: encrypt ? huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_ENCRYPT : huks.HuksKeyPurpose.HUKS_KEY_PURPOSE_DECRYPT },
      { tag: huks.HuksTag.HUKS_TAG_BLOCK_MODE, value: huks.HuksCipherMode.HUKS_MODE_GCM },
      { tag: huks.HuksTag.HUKS_TAG_PADDING, value: huks.HuksKeyPadding.HUKS_PADDING_NONE },
      { tag: huks.HuksTag.HUKS_TAG_NONCE, value: nonce },
      { tag: huks.HuksTag.HUKS_TAG_ASSOCIATED_DATA, value: new util.TextEncoder().encodeInto('nervlet.credentials.v1:' + id) }
    ];
    if (!encrypt) properties.push({ tag: huks.HuksTag.HUKS_TAG_AE_TAG, value: data.slice(-16) });
    const options: huks.HuksOptions = { properties, inData: encrypt ? data : data.slice(0, -16) };
    const session = await huks.initSession(this.keyAlias, options);
    try {
      const result = await huks.finishSession(session.handle, options);
      if (!result.outData) throw new Error(localized($r('app.string.settings_core_device_encryption_service_returned_no_data_38')));
      return result.outData;
    } catch (_) {
      await huks.abortSession(session.handle, { properties: [] }).catch(() => {});
      throw new Error(encrypt ? localized($r('app.string.settings_core_credential_encryption_failed_nothing_was_saved_39')) : localized($r('app.string.settings_core_credential_decryption_failed_import_again_40')));
    } finally { options.inData?.fill(0); }
  }
  async seal(id: string, value: string): Promise<SealedCredential> {
    await this.ensureKey();
    const nonce = cryptoFramework.createRandom().generateRandomSync(12).data;
    const bytes = new util.TextEncoder().encodeInto(value);
    try {
      const ciphertext = await this.crypt(id, bytes, nonce, true);
      const base64 = new util.Base64Helper();
      return { nonce: base64.encodeToStringSync(nonce), ciphertext: base64.encodeToStringSync(ciphertext) };
    } finally { bytes.fill(0); }
  }
  async open(record: CredentialRecord): Promise<string> {
    // Never generate a replacement key when opening existing encrypted data.
    const base64 = new util.Base64Helper();
    const nonce = base64.decodeSync(record.nonce); const ciphertext = base64.decodeSync(record.ciphertext);
    if (nonce.length !== 12 || ciphertext.length < 17 || ciphertext.length > 150000) throw new Error(localized($r('app.string.settings_core_invalid_encrypted_credential_format_41')));
    const bytes = await this.crypt(record.info.id, ciphertext, nonce, false);
    try { return new util.TextDecoder('utf-8', { fatal: true }).decodeToString(bytes); }
    finally { bytes.fill(0); }
  }
}
