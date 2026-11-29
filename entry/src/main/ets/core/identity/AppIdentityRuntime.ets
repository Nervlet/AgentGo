import { common } from '@kit.AbilityKit';
import { systemDateTime } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { HuaweiIdentity, IdentityDriver, IdentityView, IdentityError, IdentityReply, IdentityClaims, IdentityConsent,
  IdentityClock, IdentitySendResult } from './HuaweiIdentity';
import { NativeHuaweiIdentity } from './NativeHuaweiIdentity';

interface IdentityConsentSetting { enabled: boolean; }
/** Application sign-in is separate from model-provider OAuth, SSH identity, and cloud-sync ownership. */
export class AppIdentityRuntime {
  private static identity?: HuaweiIdentity;
  private static active: boolean = true;
  private static loginRequest: number = 0;
  static requestSignIn(): void { AppStorage.setOrCreate('identityLoginRequest', ++AppIdentityRuntime.loginRequest); }
  private static listeners: Set<() => void> = new Set<() => void>();
  static subscribe(listener: () => void): () => void {
    AppIdentityRuntime.listeners.add(listener); return (): void => { AppIdentityRuntime.listeners.delete(listener); };
  }
  static signedIn(): boolean { try { AppIdentityRuntime.access(); return true; } catch (_) { return false; } }
  static configure(context: common.UIAbilityContext): void {
    if (AppIdentityRuntime.identity) return;
    const path = context.filesDir + '/huawei-sign-in.json';
    let native: NativeHuaweiIdentity | undefined;
    const driver: IdentityDriver = {
      authorize: async (interactive: boolean, state: string, nonce: string): Promise<IdentityReply> => {
        if (!native) native = new NativeHuaweiIdentity(context);
        return native.authorize(interactive, state, nonce);
      },
      verify: async (token: string, nonce: string): Promise<IdentityClaims> => {
        if (!native) throw new IdentityError();
        return native.verify(token, nonce);
      }
    };
    const consent: IdentityConsent = {
      read: (): boolean => {
        const saved = readSettingsFile(path, 1024);
        return !!saved && (JSON.parse(saved) as IdentityConsentSetting).enabled === true;
      },
      write: (enabled: boolean): void => {
        const setting: IdentityConsentSetting = { enabled }; writeSettingsFile(path, JSON.stringify(setting));
      }
    };
    const clock: IdentityClock = { now: (): number => Date.now(),
      monotonic: (): number => systemDateTime.getUptime(systemDateTime.TimeType.STARTUP) };
    const identity = new HuaweiIdentity(driver, consent, clock, (): string => util.generateRandomUUID(), (view: IdentityView): void => {
        AppStorage.setOrCreate<IdentityView>('appIdentity', view);
        AppIdentityRuntime.listeners.forEach((listener) => { try { listener(); } catch (_) {} });
      });
    AppIdentityRuntime.identity = identity;
    AppStorage.setOrCreate<IdentityView>('appIdentity', identity.snapshot());
    identity.foreground(AppIdentityRuntime.active);
  }
  static access(): () => void {
    if (!AppIdentityRuntime.identity) throw new IdentityError();
    return AppIdentityRuntime.identity.access();
  }
  static restoreForSend(): Promise<IdentitySendResult> { return AppIdentityRuntime.identity?.restoreForSend() ?? Promise.resolve('cancelled'); }
  static signIn(): Promise<void> { return AppIdentityRuntime.identity?.signIn() ?? Promise.reject(new IdentityError()); }
  static cancelSignIn(): void { AppIdentityRuntime.identity?.cancelSignIn(); }
  static signOut(): void { AppIdentityRuntime.identity?.signOut(); }
  static foreground(active: boolean): void { AppIdentityRuntime.active = active; AppIdentityRuntime.identity?.foreground(active); }
  static dispose(): void { AppIdentityRuntime.identity?.dispose(); AppIdentityRuntime.identity = undefined; AppIdentityRuntime.listeners.clear(); }
}
