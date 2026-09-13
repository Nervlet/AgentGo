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
