import { localized } from '../../shared/i18n/Localization';
import { MembershipConfig, MembershipVerifier, MembershipPurchase, MembershipDelivery, MembershipPlan, MembershipFailure } from './MembershipModels';

interface PurchaseWrapper { jwsPurchaseOrder?: string; jwsSubscriptionStatus?: string; }
interface PurchaseOrder {
  applicationId: string; environment: string; productId: string; productType: string;
  purchaseToken: string; purchaseOrderId: string; purchaseTime: number; signedTime: number; quantity?: number;
  subGroupId?: string; subscriptionId?: string; finishStatus?: string; needFinish?: boolean;
  revocationTime?: number; purchaseOrderRevocationReasonCode?: string;
}
interface RenewalInfo { autoRenewStatusCode: string; }
interface SubscriptionStatus {
  status: string; expiresTime: number; subscriptionId: string; purchaseToken: string;
  lastPurchaseOrder: PurchaseOrder; recentPurchaseOrderList?: PurchaseOrder[]; renewalInfo?: RenewalInfo;
}
interface SubscriptionGroup {
  applicationId: string; environment: string; packageName: string; subGroupId: string;
  lastSubscriptionStatus?: SubscriptionStatus;
}
function requireReceipt(valid: boolean): void {
  if (!valid) throw new MembershipFailure('INVALID_RECEIPT', localized($r('app.string.settings_core_huawei_purchase_record_verification_failed_restore_purchases_237')));
}
function validateOrder(order: PurchaseOrder, config: MembershipConfig, now: number): void {
  requireReceipt(!!order && order.applicationId === config.appId && order.environment === (config.sandboxOnly ? 'SANDBOX' : 'NORMAL'));
  requireReceipt(membershipPlans(config).some((plan: MembershipPlan): boolean => plan.productId === order.productId && plan.type === Number(order.productType)));
  requireReceipt(typeof order.purchaseToken === 'string' && order.purchaseToken.length > 0 && order.purchaseToken.length <= 256 &&
    typeof order.purchaseOrderId === 'string' && order.purchaseOrderId.length > 0 && order.purchaseOrderId.length <= 256 &&
    Number.isSafeInteger(order.purchaseTime) && order.purchaseTime > 0 && order.purchaseTime <= now + 60000 &&
    Number.isSafeInteger(order.signedTime) && order.signedTime >= order.purchaseTime && order.signedTime <= now + 60000 &&
    (order.quantity === undefined || order.quantity === 1));
}
function revoked(order: PurchaseOrder): boolean { return order.revocationTime !== undefined || order.purchaseOrderRevocationReasonCode !== undefined; }
function delivery(order: PurchaseOrder): MembershipDelivery {
  return { productType: Number(order.productType), purchaseToken: order.purchaseToken, purchaseOrderId: order.purchaseOrderId };
}
/** One calendar month, without extending the term on restore or duplicate delivery. */
export function monthExpiry(start: number): number {
  const result = new Date(start), day = result.getUTCDate();
  result.setUTCDate(1); result.setUTCMonth(result.getUTCMonth() + 1);
  const last = new Date(Date.UTC(result.getUTCFullYear(), result.getUTCMonth() + 1, 0)).getUTCDate();
  result.setUTCDate(Math.min(day, last)); return result.getTime();
}
export function membershipPlans(config: MembershipConfig): MembershipPlan[] {
  return [
    { id: 'month', productId: config.monthProductId, type: 3, name: localized($r('app.string.settings_core_one_month_membership_238')), price: localized($r('app.string.settings_core_awaiting_price_239')), period: localized($r('app.string.settings_core_1_month_240')), renewal: localized($r('app.string.settings_core_does_not_renew_automatically_233')), available: false },
    { id: 'monthly', productId: config.monthlyProductId, type: 2, name: localized($r('app.string.settings_core_monthly_subscription_241')), price: localized($r('app.string.settings_core_awaiting_price_239')), period: localized($r('app.string.settings_core_monthly_242')), renewal: localized($r('app.string.settings_core_renews_monthly_cancel_anytime_243')), available: false },
    { id: 'annual', productId: config.annualProductId, type: 2, name: localized($r('app.string.settings_core_annual_subscription_244')), price: localized($r('app.string.settings_core_awaiting_price_239')), period: localized($r('app.string.settings_core_yearly_245')), renewal: localized($r('app.string.settings_core_renews_annually_cancel_anytime_246')), available: false }
  ];
}
/** Only signed fields determine grants. Callers supply fresh native IAP query results. */
export async function verifyMembershipReceipt(text: string, config: MembershipConfig, verifier: MembershipVerifier, now: number): Promise<MembershipPurchase> {
  try { return await decodeMembershipReceipt(text, config, verifier, now); }
  catch (error) {
    if (error instanceof MembershipFailure) throw error;
    throw new MembershipFailure('INVALID_RECEIPT', localized($r('app.string.settings_core_huawei_purchase_record_verification_failed_restore_purchases_237')));
  }
}
async function decodeMembershipReceipt(text: string, config: MembershipConfig, verifier: MembershipVerifier, now: number): Promise<MembershipPurchase> {
  requireReceipt(typeof text === 'string' && text.length > 0 && text.length < 200000);
  const wrapper = JSON.parse(text) as PurchaseWrapper;
  const subscription = !!wrapper.jwsSubscriptionStatus;
  const jws = wrapper.jwsSubscriptionStatus || wrapper.jwsPurchaseOrder;
  requireReceipt(typeof jws === 'string' && jws.length > 0);
  const payload = await verifier.verify(jws!);
  let order: PurchaseOrder;
  let expiresAt: number;
  let active: boolean;
  let key: string;
  let autoRenew = false;
  let orders: PurchaseOrder[];
  if (subscription) {
    const group = JSON.parse(payload) as SubscriptionGroup;
    requireReceipt(group.applicationId === config.appId && group.packageName === config.packageName &&
      group.environment === (config.sandboxOnly ? 'SANDBOX' : 'NORMAL') && group.subGroupId === config.groupId && !!group.lastSubscriptionStatus);
    const sub = group.lastSubscriptionStatus!;
    order = sub.lastPurchaseOrder; validateOrder(order, config, now);
    requireReceipt(order.productType === '2' && order.subGroupId === config.groupId && typeof sub.subscriptionId === 'string' &&
      sub.subscriptionId.length > 0 && order.subscriptionId === sub.subscriptionId && order.purchaseToken === sub.purchaseToken &&
      ['1', '2', '3', '5'].includes(sub.status) && Number.isSafeInteger(sub.expiresTime) && sub.expiresTime > 0);
    expiresAt = sub.expiresTime; active = sub.status === '1' && !revoked(order) && expiresAt > now;
    autoRenew = sub.renewalInfo?.autoRenewStatusCode === '1'; key = 'group:' + group.subGroupId;
    orders = [order, ...(sub.recentPurchaseOrderList ?? [])];
    for (const item of orders) {
      validateOrder(item, config, now);
      requireReceipt(item.productType === '2' && item.subGroupId === group.subGroupId &&
        item.subscriptionId === sub.subscriptionId && item.purchaseToken === sub.purchaseToken);
    }
  } else {
    order = JSON.parse(payload) as PurchaseOrder; validateOrder(order, config, now);
    requireReceipt(order.productType === '3');
    expiresAt = monthExpiry(order.purchaseTime); active = !revoked(order) && expiresAt > now;
    key = 'order:' + order.purchaseOrderId; orders = [order];
  }
  const deliveries: MembershipDelivery[] = [];
  const seen: Set<string> = new Set<string>();
  for (const item of orders) {
    if (active && !revoked(item) && !seen.has(item.purchaseOrderId) &&
      (item.finishStatus === '2' || (item.needFinish === true && item.finishStatus !== '1'))) deliveries.push(delivery(item));
    seen.add(item.purchaseOrderId);
  }
  return { key, expiresAt, active, productId: order.productId, autoRenew, signedTime: order.signedTime, deliveries };
}
