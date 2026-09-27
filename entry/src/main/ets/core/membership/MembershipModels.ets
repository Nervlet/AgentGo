export interface MembershipConfig { enabled: boolean; serverUrl: string; privacyUrl: string; termsUrl: string; sandboxOnly?: boolean; }
export interface MembershipPlan { id: string; productId: string; type: number; name: string; price: string; period: string; renewal: string; available: boolean; }
export interface MembershipEntitlement {
  userId: string; serverTime: number; expiresAt: number; active: boolean; source: string;
  productId: string; autoRenew: boolean; trialAvailable: boolean; refreshAfter: number; validUntil: number;
}
export interface MembershipCache { entitlement: MembershipEntitlement; receivedAt: number; observedAt: number; serverUrl: string; }
export interface MembershipSession { token: string; expiresAt: number; userId: string; cache?: MembershipCache; }
export interface MembershipChallenge { id: string; nonce: string; }
export interface MembershipCatalog { plans: MembershipPlan[]; groupId: string; }
export interface MembershipErrorResponse { code: string; message: string; }
export interface MembershipView {
  configured: boolean; signedIn: boolean; busy: boolean; action: string; error: string; notice: string;
  userId: string; entitlement?: MembershipEntitlement; plans: MembershipPlan[];
}
export interface MembershipTransport { request(path: string, token: string, body?: string): Promise<string>; }
export interface MembershipStorage { load(): Promise<MembershipSession | undefined>; save(value?: MembershipSession): Promise<void>; }
export interface MembershipPlatform {
  login(nonce: string): Promise<string>;
  products(plans: MembershipPlan[]): Promise<MembershipPlan[]>;
  purchase(plan: MembershipPlan, userId: string): Promise<string>;
  restore(onReceipt: (receipt: string) => Promise<void>): Promise<void>;
  manage(groupId: string): Promise<void>;
}
export type MembershipListener = (view: MembershipView) => void;
export class MembershipFailure extends Error {
  code: string;
  constructor(code: string, message: string) { super(message); this.code = code; }
}
