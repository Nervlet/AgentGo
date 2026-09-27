import { common } from '@kit.AbilityKit';
import { authentication } from '@kit.AccountKit';
import { iap } from '@kit.IAPKit';
import { http } from '@kit.NetworkKit';
import { deviceInfo, BusinessError } from '@kit.BasicServicesKit';
import { util } from '@kit.ArkTS';
import { CredentialRecord, CredentialStorage } from '../credentials/Credential';
import { HuksCredentialCipher } from '../credentials/HuksCredentialCipher';
import { readSettingsFile, writeSettingsFile } from '../storage/SettingsFile';
import { MembershipTransport, MembershipStorage, MembershipSession, MembershipPlatform, MembershipPlan,
  MembershipFailure, MembershipErrorResponse } from './MembershipModels';

export class MembershipHttp implements MembershipTransport {
  private base: string;
  constructor(base: string) { this.base = base.replace(/\/$/, ''); }
  async request(path: string, token: string, body?: string): Promise<string> {
    if (!/^https:\/\/[^/?#]+/.test(this.base)) throw new Error('会员服务尚未配置');
    const request = http.createHttp();
    try {
      const headers: Record<string, string> = { 'Content-Type': 'application/json' };
      if (token) headers['Authorization'] = 'Bearer ' + token;
      const response = await request.request(this.base + path, { method: body === undefined ? http.RequestMethod.GET : http.RequestMethod.POST,
        header: headers, extraData: body, expectDataType: http.HttpDataType.STRING, connectTimeout: 15000, readTimeout: 30000,
        usingCache: false, maxLimit: 1024 * 1024 });
      const text = response.result as string;
      if (response.responseCode !== 200) {
        let error: MembershipErrorResponse = { code: 'UNAVAILABLE', message: '会员服务暂时不可用，请稍后重试' };
        try { error = JSON.parse(text) as MembershipErrorResponse; } catch (_) {}
        throw new MembershipFailure(error.code, error.message);
      }
      return text;
    } finally { request.destroy(); }
  }
}
class MembershipCipherStorage implements CredentialStorage {
  private path: string;
  constructor(context: common.UIAbilityContext) { this.path = context.filesDir + '/membership-session-v1.json'; }
  async read(): Promise<CredentialRecord[]> { const value = readSettingsFile(this.path, 32000); return value ? JSON.parse(value) as CredentialRecord[] : []; }
  async write(records: CredentialRecord[]): Promise<void> { writeSettingsFile(this.path, JSON.stringify(records)); }
}
export class MembershipSecureStorage implements MembershipStorage {
  private storage: MembershipCipherStorage;
  private cipher: HuksCredentialCipher;
  constructor(context: common.UIAbilityContext) {
    this.storage = new MembershipCipherStorage(context);
    this.cipher = new HuksCredentialCipher(this.storage, 'agentgo.membership.aes-gcm.v1');
  }
  async load(): Promise<MembershipSession | undefined> {
    const record = (await this.storage.read())[0];
    return record ? JSON.parse(await this.cipher.open(record)) as MembershipSession : undefined;
  }
  async save(session?: MembershipSession): Promise<void> {
    if (!session) { await this.storage.write([]); return; }
    const sealed = await this.cipher.seal('membership-session', JSON.stringify(session));
    await this.storage.write([{ nonce: sealed.nonce, ciphertext: sealed.ciphertext,
      info: { id: 'membership-session', name: '会员登录', kind: 'pluginToken', algorithm: '', fingerprint: '', publicKey: '', encryptedKey: false, createdAt: Date.now() } }]);
  }
}

export class HuaweiMembershipPlatform implements MembershipPlatform {
  private context: common.UIAbilityContext;
  private sandboxOnly: boolean;
  constructor(context: common.UIAbilityContext, sandboxOnly: boolean = false) { this.context = context; this.sandboxOnly = sandboxOnly; }
  private async checkSandbox(): Promise<void> {
    if (this.sandboxOnly && !await iap.isSandboxActivated(this.context)) {
      throw new MembershipFailure('SANDBOX_REQUIRED', '此版本仅用于沙盒测试，请先将当前华为账号添加到 AGC 沙盒测试账号');
    }
  }
  private failure(error: BusinessError): Error {
    if (error instanceof MembershipFailure) return error;
    if (error.code === 1001860058) return new Error('当前华为账号尚未加入 AGC 沙盒测试账号，请配置后重试');
    if (error.code === 1001860057) return new Error('沙盒测试需要使用调试签名的安装包');
    if (error.code === 1001502012 || error.code === iap.IAPErrorCode.USER_CANCELED) return new MembershipFailure('CANCELLED', '已取消');
    if (error.code === iap.IAPErrorCode.ACCOUNT_TERRITORY_NOT_SUPPORTED) return new MembershipFailure('UNSUPPORTED_REGION', '当前华为账号所在地区暂不支持购买');
    if (error.code === iap.IAPErrorCode.PURCHASE_NOT_PAID) return new Error('订单尚未完成付款，可稍后点击“恢复购买”');
    if (error.code === 1001502003) return new Error('华为登录配置校验失败（1001502003），请核对应用 Client ID、签名 Profile 和登录参数');
    if (error.code === iap.IAPErrorCode.APP_NOT_AUTHORIZED) return new Error('应用内购买未获华为授权（1001860002），请检查 AGC 数字商品服务与签名配置');
    if (error.code === 1001502002) return new Error('应用尚未获得华为账号登录授权（1001502002）');
    if (error.code === 1001500001) return new Error('华为登录签名校验失败（1001500001），请检查 AGC 证书指纹配置');
    return new Error('华为服务暂未完成操作（' + error.code.toString() + '），请稍后重试或恢复购买');
  }
  async login(nonce: string): Promise<string> {
    const request = new authentication.HuaweiIDProvider().createLoginWithHuaweiIDRequest();
    request.forceLogin = true; request.nonce = nonce; request.state = util.generateRandomUUID();
    request.idTokenSignAlgorithm = authentication.IdTokenSignAlgorithm.PS256;
    try {
      const response = await new authentication.AuthenticationController(this.context).executeRequest(request) as authentication.LoginWithHuaweiIDResponse;
      if (response.state !== request.state || !response.data?.idToken) throw new MembershipFailure('INVALID_LOGIN', '登录结果无效，请重试');
      return response.data.idToken;
    } catch (error) { if (error instanceof MembershipFailure) throw error; throw this.failure(error as BusinessError); }
  }
  async products(plans: MembershipPlan[]): Promise<MembershipPlan[]> {
    try {
      await iap.queryEnvironmentStatus(this.context);
      await this.checkSandbox();
      const products: iap.Product[] = [];
      for (const type of [2, 3]) {
        if (type === 3 && deviceInfo.sdkApiVersion < 14) continue;
        const ids = plans.filter((plan: MembershipPlan): boolean => plan.type === type).map((plan: MembershipPlan): string => plan.productId);
        if (ids.length > 0) products.push(...await iap.queryProducts(this.context, { productType: type, productIds: ids }));
      }
      return plans.map((plan: MembershipPlan): MembershipPlan => {
        const product = products.find((item: iap.Product): boolean => item.id === plan.productId && item.type === plan.type);
        return { id: plan.id, productId: plan.productId, type: plan.type, name: plan.name, price: product?.price ?? plan.price,
          period: plan.period, renewal: plan.type === 3 ? '到期不自动续费' : plan.period + '自动续费 ' + (product?.price ?? plan.price) + '，可随时取消',
          available: !!product && (product.status === undefined || product.status === iap.ProductStatus.VALID) };
      });
    } catch (error) { throw this.failure(error as BusinessError); }
  }
  async purchase(plan: MembershipPlan, userId: string): Promise<string> {
    try {
      // Recheck immediately before opening payment: the device account may have changed.
      await this.checkSandbox();
      const result = await iap.createPurchase(this.context, { productId: plan.productId, productType: plan.type,
        developerPayload: userId, applicationUserName: userId });
      return result.purchaseData;
    } catch (error) { throw this.failure(error as BusinessError); }
  }
  async restore(onReceipt: (receipt: string) => Promise<void>): Promise<void> {
    try { await this.checkSandbox(); } catch (error) { throw this.failure(error as BusinessError); }
    for (const type of [2, 3]) {
      if (type === 3 && deviceInfo.sdkApiVersion < 14) continue;
      let cursor: string | undefined = undefined; const seen: Set<string> = new Set<string>();
      // Query ALL so reinstall can recover finished non-renewing orders, too.
      for (let page = 0; page < 100; page++) {
        let result: iap.QueryPurchaseResult;
        try { result = await iap.queryPurchases(this.context, { productType: type, queryType: iap.PurchaseQueryType.ALL, continuationToken: cursor }); }
        catch (error) { throw this.failure(error as BusinessError); }
        for (const receipt of result.purchaseDataList) await onReceipt(receipt);
        if (!result.continuationToken) break;
        if (seen.has(result.continuationToken) || page === 99) throw new Error('购买记录尚未同步完成，请稍后重试');
        cursor = result.continuationToken; seen.add(cursor);
      }
    }
  }
  async manage(groupId: string): Promise<void> {
    try { await this.checkSandbox(); await iap.showManagedSubscriptions(this.context, { windowScreenMode: iap.WindowScreenMode.DIALOG_BOX }, groupId || undefined); }
    catch (error) { throw this.failure(error as BusinessError); }
  }
}
