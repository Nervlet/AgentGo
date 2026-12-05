import { localized } from '../../shared/i18n/Localization';
export type CredentialKind = 'privateKey' | 'password' | 'apiKey' | 'pluginToken';
export interface CredentialInfo {
  id: string;
  name: string;
  kind: CredentialKind;
  algorithm: string;
  fingerprint: string;
  publicKey: string;
  encryptedKey: boolean;
  createdAt: number;
  /** Local retention marker: automatic orphan cleanup must not discard another device's credential. */
  syncProtected?: boolean;
  /** Created for a connection that only exists on this device. */
  deviceOnly?: boolean;
}
export interface CredentialSecret { kind: CredentialKind; secret: string; passphrase: string; }
export function syncCredentialInfo(info: CredentialInfo): CredentialInfo {
  return { id: info.id, name: info.name, kind: info.kind, algorithm: info.algorithm, publicKey: info.publicKey,
    fingerprint: info.fingerprint, encryptedKey: info.encryptedKey, createdAt: info.createdAt };
}
export interface SealedCredential { nonce: string; ciphertext: string; }
export interface CredentialRecord extends SealedCredential { info: CredentialInfo; }
export interface CredentialStorage {
  read(): Promise<CredentialRecord[]>;
  write(records: CredentialRecord[]): Promise<void>;
}
export interface CredentialCipher {
  seal(id: string, value: string): Promise<SealedCredential>;
  open(record: CredentialRecord): Promise<string>;
}
export interface VaultAccess { authenticate(purpose?: 'sync'): Promise<void>; }
/** A foreground sync operation checks its persisted authorization and cancellation generation. */
export type CredentialSyncGuard = () => void;
export interface SavedCredentialProvider {
  read(id: string, kind: string, unlock: boolean, allowDeviceOnly?: boolean): Promise<CredentialSecret>;
}

export type CredentialReadInterruption = 'BACKGROUND' | 'INTERRUPTED';
/** A lifecycle interruption is recoverable; it is not an invalid credential. */
export class CredentialReadInterruptedError extends Error {
  code: CredentialReadInterruption;
  constructor(code: CredentialReadInterruption) {
    super(code === 'BACKGROUND' ? localized($r('app.string.settings_core_return_to_the_app_before_connecting_13')) : localized($r('app.string.settings_core_credential_reading_canceled_try_again_14')));
    this.name = 'CredentialReadInterruptedError'; this.code = code;
  }
}
