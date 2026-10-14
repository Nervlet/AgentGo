import { localized } from '../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { util } from '@kit.ArkTS';
import { MembershipClient } from '../core/membership/MembershipClient';
import { HuaweiJwsVerifier } from '../core/membership/HuaweiJwsVerifier';
import { MembershipConfig } from '../core/membership/MembershipModels';
import { MembershipSecureStorage, HuaweiMembershipPlatform } from '../core/membership/MembershipDevice';

export class MembershipRuntime {
  private static client?: MembershipClient;
  private static config: MembershipConfig = { enabled: false, appId: '', packageName: '', groupId: '', monthProductId: '', monthlyProductId: '', annualProductId: '', privacyUrl: '', termsUrl: '' };
  private static timer: number = -1;
  static configure(context: common.UIAbilityContext): void {
    if (MembershipRuntime.client) return;
    try {
      const bytes = context.resourceManager.getRawFileContentSync('membership.json');
      MembershipRuntime.config = JSON.parse(new util.TextDecoder().decodeToString(bytes)) as MembershipConfig;
    } catch (_) { MembershipRuntime.config = { enabled: true, appId: '', packageName: '', groupId: '', monthProductId: '', monthlyProductId: '', annualProductId: '', privacyUrl: '', termsUrl: '' }; }
    MembershipRuntime.client = new MembershipClient(MembershipRuntime.config, new MembershipSecureStorage(context),
      new HuaweiMembershipPlatform(context, MembershipRuntime.config.sandboxOnly === true),
      new HuaweiJwsVerifier(context.resourceManager.getRawFileContentSync('huawei-iap-root.cer')));
  }
  static manager(): MembershipClient {
    if (!MembershipRuntime.client) throw new Error(localized($r('app.string.app_the_membership_service_is_not_initialized_21'))); return MembershipRuntime.client;
  }
  static settings(): MembershipConfig { return MembershipRuntime.config; }
  static foreground(active: boolean): void {
    if (MembershipRuntime.timer !== -1) clearInterval(MembershipRuntime.timer); MembershipRuntime.timer = -1;
    if (!active || !MembershipRuntime.client) return;
    MembershipRuntime.client.resume().catch(() => {});
    MembershipRuntime.timer = setInterval((): void => { MembershipRuntime.client?.resume().catch(() => {}); }, 300000);
  }
  static assertAccess(): void { MembershipRuntime.manager().assertAccess(); }
  static dispose(): void { MembershipRuntime.foreground(false); MembershipRuntime.client?.dispose(); MembershipRuntime.client = undefined; }
}
