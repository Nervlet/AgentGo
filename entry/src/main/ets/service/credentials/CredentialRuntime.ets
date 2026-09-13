import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { CredentialVault } from './CredentialVault';
import { DeviceCredentialStorage } from './DeviceCredentialStorage';
import { HuksCredentialCipher } from './HuksCredentialCipher';
import { DeviceVaultAccess } from './DeviceVaultAccess';
import { ConnectionCredentials } from './ConnectionCredentials';

export class CredentialRuntime {
  private static instance?: CredentialVault;
  static configure(context: common.UIAbilityContext): void {
    if (CredentialRuntime.instance) return;
    const storage = new DeviceCredentialStorage(context);
    CredentialRuntime.instance = new CredentialVault(storage, new HuksCredentialCipher(storage), new DeviceVaultAccess());
  }
  static vault(): CredentialVault {
    if (!CredentialRuntime.instance) throw new Error('凭据库未初始化');
    return CredentialRuntime.instance;
  }
  static newId(): string { return 'credential-' + util.generateRandomUUID(true); }
  static connections(): ConnectionCredentials { return new ConnectionCredentials(CredentialRuntime.vault()); }
  static foreground(active: boolean): void { CredentialRuntime.instance?.foreground(active); }
  static lock(): void { CredentialRuntime.instance?.lock(); }
}
