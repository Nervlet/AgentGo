import { localized } from '../../shared/i18n/Localization';
import { common } from '@kit.AbilityKit';
import { authentication } from '@kit.AccountKit';
import { iap } from '@kit.IAPKit';
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { CredentialRecord, CredentialStorage } from '../credentials/Credential';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { MembershipStorage, MembershipCache, MembershipPlatform, MembershipPlan, MembershipDelivery, MembershipFailure } from './MembershipModels';

class MembershipCipherStorage implements CredentialStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/membership-local-v1.json'; }
  async read(): Promise<CredentialRecord[]> { const value = readSettingsFile(this.path, 32000); return value ? JSON.parse(value) as CredentialRecord[] : []; }
  async write(records: CredentialRecord[]): Promise<void> { writeSettingsFile(this.path, JSON.stringify(records)); }
}
export class MembershipSecureStorage implements MembershipStorage {
  private storage: MembershipCipherStorage;
  private cipher: HuksCredentialCipher;
  constructor(context: common.UIAbilityContext) {
    this.storage = new MembershipCipherStorage(context);
    this.cipher = new HuksCredentialCipher(this.storage, 'agentgo.membership.local.aes-gcm.v1');
  }
  async load(): Promise<MembershipCache | undefined> {
    const record = (await this.storage.read())[0];
    return record ? JSON.parse(await this.cipher.open(record)) as MembershipCache : undefined;
  }
  async save(session: MembershipCache): Promise<void> {
    const sealed = await this.cipher.seal('membership-session', JSON.stringify(session));
    await this.storage.write([{ nonce: sealed.nonce, ciphertext: sealed.ciphertext,
      info: { id: 'membership-session', name: localized($r('app.string.settings_core_local_membership_records_217')), kind: 'pluginToken', algorithm: '', fingerprint: '', publicKey: '', encryptedKey: false, createdAt: Date.now() } }]);
  }
}

export class HuaweiMembershipPlatform implements MembershipPlatform {
  private context: common.UIAbilityContext;
  private sandboxOnly: boolean;
  constructor(context: common.UIAbilityContext, sandboxOnly: boolean = false) { this.context = context; this.sandboxOnly = sandboxOnly; }
  private async checkSandbox(): Promise<void> {
    if (this.sandboxOnly && deviceInfo.sdkApiVersion < 23) {
      throw new MembershipFailure('SANDBOX_UNSUPPORTED', localized($r('app.string.settings_core_this_sandbox_build_requires_harmonyos_6_1_api_23_or_later_218')));
    }
    if (deviceInfo.sdkApiVersion >= 23) {
      const sandbox = await iap.isSandboxActivated(this.context);
      if (this.sandboxOnly && !sandbox) {
        throw new MembershipFailure('SANDBOX_REQUIRED', localized($r('app.string.settings_core_this_build_is_for_sandbox_testing_only_add_the_current_huawe_219')));
      }
      if (!this.sandboxOnly && sandbox) {
        throw new MembershipFailure('PRODUCTION_REQUIRED', localized($r('app.string.settings_core_the_payment_environment_is_sandbox_use_agentgo_dev_for_testi_220')));
      }
    }
  }
  private failure(error: BusinessError): Error {
    if (error instanceof MembershipFailure) return error;
    if (error.code === 1001502001 || error.code === 1001860050) return new MembershipFailure('NO_ACCOUNT', localized($r('app.string.settings_core_sign_in_to_your_huawei_account_in_system_settings_before_res_221')));
    if (error.code === 1001860058) return new Error(localized($r('app.string.settings_core_the_current_huawei_account_is_not_an_agc_sandbox_test_accoun_222')));
    if (error.code === 1001860057) return new Error(localized($r('app.string.settings_core_sandbox_testing_requires_a_debug_signed_package_223')));
    if (error.code === 1001502012 || error.code === iap.IAPErrorCode.USER_CANCELED) return new MembershipFailure('CANCELLED', localized($r('app.string.settings_core_canceled_193')));
    if (error.code === iap.IAPErrorCode.ACCOUNT_TERRITORY_NOT_SUPPORTED) return new MembershipFailure('UNSUPPORTED_REGION', localized($r('app.string.settings_core_purchases_are_unavailable_in_the_current_huawei_account_regi_224')));
    if (error.code === iap.IAPErrorCode.PURCHASE_NOT_PAID) return new Error(localized($r('app.string.settings_core_payment_is_incomplete_select_restore_purchases_later_225')));
    if (error.code === 1001502003) return new Error(localized($r('app.string.settings_core_huawei_sign_in_configuration_verification_failed_1001502003__226')));
    if (error.code === iap.IAPErrorCode.APP_NOT_AUTHORIZED) return new Error(localized($r('app.string.settings_core_in_app_purchases_are_not_authorized_by_huawei_1001860002_che_227')));
    if (error.code === 1001502002) return new Error(localized($r('app.string.settings_core_the_app_is_not_authorized_for_huawei_account_sign_in_1001502_228')));
    if (error.code === 1001500001) return new Error(localized($r('app.string.settings_core_huawei_sign_in_signature_verification_failed_1001500001_chec_229')));
    return new Error(localized($r('app.string.settings_huawei_service_error'), error.code.toString()));
  }
  async account(): Promise<string> {
    const request = new authentication.HuaweiIDProvider().createLoginWithHuaweiIDRequest();
    request.forceLogin = false; request.state = util.generateRandomUUID();
    try {
      const response = await new authentication.AuthenticationController(this.context).executeRequest(request) as authentication.LoginWithHuaweiIDResponse;
      if (response.state !== request.state || !response.data?.openID) throw new MembershipFailure('INVALID_LOGIN', localized($r('app.string.settings_core_invalid_sign_in_result_try_again_232')));
      return response.data.openID;
    } catch (error) { if (error instanceof MembershipFailure) throw error; throw this.failure(error as BusinessError); }
  }
  async products(plans: MembershipPlan[]): Promise<MembershipPlan[]> {
    try {
      await this.checkSandbox();
      await iap.queryEnvironmentStatus(this.context);
      const products: iap.Product[] = [];
      for (const type of [2, 3]) {
        if (type === 3 && deviceInfo.sdkApiVersion < 14) continue;
        const ids = plans.filter((plan: MembershipPlan): boolean => plan.type === type && !!plan.productId).map((plan: MembershipPlan): string => plan.productId);
        if (ids.length > 0) products.push(...await iap.queryProducts(this.context, { productType: type, productIds: ids }));
      }
      return plans.map((plan: MembershipPlan): MembershipPlan => {
        const product = products.find((item: iap.Product): boolean => item.id === plan.productId && item.type === plan.type);
        return { id: plan.id, productId: plan.productId, type: plan.type, name: plan.name, price: product?.price ?? plan.price,
          period: plan.period, renewal: plan.type === 3 ? localized($r('app.string.settings_core_does_not_renew_automatically_233')) : localized($r('app.string.settings_renewal_price'), plan.period, product?.price ?? plan.price),
          available: !!product && (product.status === undefined || product.status === iap.ProductStatus.VALID) };
      });
    } catch (error) { throw this.failure(error as BusinessError); }
  }
  async purchase(plan: MembershipPlan): Promise<string> {
    try {
      // Recheck immediately before opening payment: the device account may have changed.
      await this.checkSandbox();
      const result = await iap.createPurchase(this.context, { productId: plan.productId, productType: plan.type });
      return result.purchaseData;
    } catch (error) { throw this.failure(error as BusinessError); }
  }
  async restore(onReceipt: (receipt: string) => Promise<void>): Promise<void> {
    try { await this.checkSandbox(); } catch (error) { throw this.failure(error as BusinessError); }
    for (const type of [2, 3]) {
      if (type === 3 && deviceInfo.sdkApiVersion < 14) continue;
      let cursor: string | undefined = undefined; const seen: Set<string> = new Set<string>();
      // Subscriptions: current entitlement only. Non-renewing: include finished orders for reinstall recovery.
      for (let page = 0; page < 100; page++) {
        let result: iap.QueryPurchaseResult;
        try { result = await iap.queryPurchases(this.context, { productType: type, queryType: type === 2 ? iap.PurchaseQueryType.CURRENT_ENTITLEMENT : iap.PurchaseQueryType.ALL, continuationToken: cursor }); }
        catch (error) { throw this.failure(error as BusinessError); }
        // Native IAP can omit the receipt list when this page has no purchases.
        for (const receipt of result.purchaseDataList ?? []) await onReceipt(receipt);
        if (!result.continuationToken) break;
        if (seen.has(result.continuationToken) || page === 99) throw new Error(localized($r('app.string.settings_core_purchase_records_have_not_finished_syncing_try_again_later_236')));
        cursor = result.continuationToken; seen.add(cursor);
      }
    }
  }
  async finish(delivery: MembershipDelivery): Promise<void> {
    try { await this.checkSandbox(); await iap.finishPurchase(this.context, delivery); }
    catch (error) {
      // Huawei may have accepted an earlier acknowledgement whose response was lost.
      if ((error as BusinessError).code === 1001860053) return;
      throw this.failure(error as BusinessError);
    }
  }
  async manage(groupId: string): Promise<void> {
    try { await this.checkSandbox(); await iap.showManagedSubscriptions(this.context, { windowScreenMode: iap.WindowScreenMode.DIALOG_BOX }, groupId || undefined); }
    catch (error) { throw this.failure(error as BusinessError); }
  }
}
