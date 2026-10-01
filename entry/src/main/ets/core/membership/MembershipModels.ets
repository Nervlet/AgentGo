export interface MembershipConfig {
  enabled: boolean; sandboxOnly?: boolean; appId: string; packageName: string; groupId: string;
  monthProductId: string; monthlyProductId: string; annualProductId: string; privacyUrl: string; termsUrl: string;
}
export interface MembershipPlan { id: string; productId: string; type: number; name: string; price: string; period: string; renewal: string; available: boolean; }
export interface MembershipEntitlement {
  expiresAt: number; active: boolean; source: string; productId: string; autoRenew: boolean; trialAvailable: boolean; validUntil: number;
}
export interface MembershipCache {
  scope: string; accountId: string; checkedAt: number; observedAt: number; trialStartedAt: number; finishPending: boolean;
  paid?: MembershipEntitlement;
}
export interface MembershipView {
  configured: boolean; purchaseConfigured: boolean; busy: boolean; action: string; error: string; notice: string;
  entitlement?: MembershipEntitlement; plans: MembershipPlan[];
}
export function membershipPurchaseConfigured(config: MembershipConfig): boolean {
  return [config.groupId, config.monthProductId, config.monthlyProductId, config.annualProductId]
    .every((value: string): boolean => typeof value === 'string' && value.trim().length > 0) &&
    (config.sandboxOnly === true || (typeof config.privacyUrl === 'string' && config.privacyUrl.startsWith('https://') &&
    typeof config.termsUrl === 'string' && config.termsUrl.startsWith('https://')));
}
export interface MembershipStorage { load(): Promise<MembershipCache | undefined>; save(value: MembershipCache): Promise<void>; }
export interface MembershipDelivery { productType: number; purchaseToken: string; purchaseOrderId: string; }
export interface MembershipPurchase {
  key: string; expiresAt: number; active: boolean; productId: string; autoRenew: boolean; signedTime: number;
  deliveries: MembershipDelivery[];
}
export interface MembershipPlatform {
  account(): Promise<string>;
  products(plans: MembershipPlan[]): Promise<MembershipPlan[]>;
  purchase(plan: MembershipPlan): Promise<string>;
  restore(onReceipt: (receipt: string) => Promise<void>): Promise<void>;
  finish(delivery: MembershipDelivery): Promise<void>;
  manage(groupId: string): Promise<void>;
}
export interface MembershipVerifier { verify(jws: string): Promise<string>; }
export type MembershipListener = (view: MembershipView) => void;
export class MembershipFailure extends Error {
  code: string;
  constructor(code: string, message: string) { super(message); this.code = code; }
}
