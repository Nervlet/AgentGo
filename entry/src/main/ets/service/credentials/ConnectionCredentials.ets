import { CredentialSecret, SavedCredentialProvider } from '../../model/Credential';
import { CredentialVault } from './CredentialVault';

/** Connection-only adapter. It grants no management lease and retains no plaintext. */
export class ConnectionCredentials implements SavedCredentialProvider {
  private vault: CredentialVault;
  constructor(vault: CredentialVault) { this.vault = vault; }
  read(id: string, kind: string, _unlock: boolean): Promise<CredentialSecret> {
    return this.vault.readForConnection(id, kind);
  }
}
