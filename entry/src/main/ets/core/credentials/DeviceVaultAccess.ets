import { localized } from '../../shared/i18n/Localization';
import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { VaultAccess } from './Credential';

/** System identity verification for credential management and explicit sync authorization. */
export class DeviceVaultAccess implements VaultAccess {
  async authenticate(purpose?: 'sync'): Promise<void> {
    const types: userAuth.UserAuthType[] = [];
    [userAuth.UserAuthType.FINGERPRINT, userAuth.UserAuthType.FACE, userAuth.UserAuthType.PIN].forEach((type: userAuth.UserAuthType) => {
      try { userAuth.getAvailableStatus(type, userAuth.AuthTrustLevel.ATL1); types.push(type); } catch (_) {}
    });
    if (!types.length) throw new Error(localized($r('app.string.settings_core_enable_a_lock_screen_password_or_biometrics_in_system_settin_34')));
    const instance = userAuth.getUserAuthInstance({
      challenge: cryptoFramework.createRandom().generateRandomSync(32).data,
      authType: types, authTrustLevel: userAuth.AuthTrustLevel.ATL1
    }, { title: localized(purpose === 'sync' ? $r('app.string.sync_authorize_title') :
      $r('app.string.settings_core_unlock_agentgo_keys_passwords_35')) });
    return new Promise<void>((resolve, reject) => {
      let completed: boolean = false;
      const finish = (success: boolean): void => {
        if (completed) return; completed = true;
        clearTimeout(timeout); try { instance.off('result', callback); } catch (_) {}
        if (success) resolve(); else reject(new Error(localized($r('app.string.settings_core_identity_verification_incomplete_the_credential_store_remain_36'))));
      };
      const callback: userAuth.IAuthCallback = { onResult: (result: userAuth.UserAuthResult): void => {
        finish(result.result === userAuth.UserAuthResultCode.SUCCESS);
      } };
      const timeout = setTimeout((): void => { try { instance.cancel(); } catch (_) {} finish(false); }, 60000);
      try { instance.on('result', callback); instance.start(); }
      catch (_) { finish(false); }
    });
  }
}
