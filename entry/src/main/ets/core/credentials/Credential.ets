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
}
export interface CredentialSecret { kind: CredentialKind; secret: string; passphrase: string; }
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
export interface VaultAccess { authenticate(): Promise<void>; }
export interface SavedCredentialProvider {
  read(id: string, kind: string, unlock: boolean): Promise<CredentialSecret>;
}

export type CredentialReadInterruption = 'BACKGROUND' | 'INTERRUPTED';
/** A lifecycle interruption is recoverable; it is not an invalid credential. */
export class CredentialReadInterruptedError extends Error {
  code: CredentialReadInterruption;
  constructor(code: CredentialReadInterruption) {
    super(code === 'BACKGROUND' ? '请返回 App 后连接' : '凭据读取已取消，请重试');
    this.name = 'CredentialReadInterruptedError'; this.code = code;
  }
}
