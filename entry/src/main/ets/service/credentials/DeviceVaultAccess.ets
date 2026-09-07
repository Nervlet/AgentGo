import { userAuth } from '@kit.UserAuthenticationKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { VaultAccess } from '../../model/Credential';

/** System authentication gates the app's short-lived vault access lease. */
export class DeviceVaultAccess implements VaultAccess {
  async authenticate(): Promise<void> {
    const types: userAuth.UserAuthType[] = [];
    [userAuth.UserAuthType.FINGERPRINT, userAuth.UserAuthType.FACE, userAuth.UserAuthType.PIN].forEach((type: userAuth.UserAuthType) => {
      try { userAuth.getAvailableStatus(type, userAuth.AuthTrustLevel.ATL1); types.push(type); } catch (_) {}
    });
    if (!types.length) throw new Error('请先在系统设置中启用锁屏密码或生物识别');
    const instance = userAuth.getUserAuthInstance({
      challenge: cryptoFramework.createRandom().generateRandomSync(32).data,
      authType: types, authTrustLevel: userAuth.AuthTrustLevel.ATL1
    }, { title: '解锁 Nervlet 密钥与密码' });
    return new Promise<void>((resolve, reject) => {
      let completed: boolean = false;
      const finish = (success: boolean): void => {
        if (completed) return; completed = true;
        clearTimeout(timeout); try { instance.off('result', callback); } catch (_) {}
        if (success) resolve(); else reject(new Error('未完成身份验证，凭据库仍然锁定'));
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
