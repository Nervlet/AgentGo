import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { CredentialVault } from './CredentialVault';
import { DeviceCredentialStorage } from './DeviceCredentialStorage';
import { HuksCredentialCipher } from './HuksCredentialCipher';
import { DeviceVaultAccess } from './DeviceVaultAccess';
import { ConnectionCredentials } from './ConnectionCredentials';

export class CredentialRuntime {
  private static instance?: CredentialVault;
  private static active: boolean = true;
  static configure(context: common.UIAbilityContext): void {
    if (CredentialRuntime.instance) return;
    const storage = new DeviceCredentialStorage(context);
    CredentialRuntime.instance = new CredentialVault(storage, new HuksCredentialCipher(storage), new DeviceVaultAccess());
    CredentialRuntime.instance.foreground(CredentialRuntime.active);
  }
  static vault(): CredentialVault {
    if (!CredentialRuntime.instance) throw new Error(localized($r('app.string.settings_core_credential_store_is_not_initialized_15')));
    return CredentialRuntime.instance;
  }
  static newId(): string { return 'credential-' + util.generateRandomUUID(true); }
  static connections(): ConnectionCredentials { return new ConnectionCredentials(CredentialRuntime.vault()); }
  static foreground(active: boolean): void {
    CredentialRuntime.active = active; CredentialRuntime.instance?.foreground(active);
  }
  static backgroundExecution(active: boolean): void { CredentialRuntime.instance?.setBackgroundExecution(active); }
  static lock(): void { CredentialRuntime.instance?.lock(); }
}
