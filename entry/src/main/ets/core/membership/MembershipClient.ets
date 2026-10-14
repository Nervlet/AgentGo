import { localized } from '../../shared/i18n/Localization';
import { MembershipConfig, MembershipStorage, MembershipPlatform, MembershipVerifier, MembershipCache,
  MembershipEntitlement, MembershipView, MembershipListener, MembershipPlan, MembershipFailure, MembershipPurchase,
  membershipPurchaseConfigured } from './MembershipModels';
import { membershipPlans, verifyMembershipReceipt } from './MembershipReceipts';

const DAY = 86400000;
/** All grants come from native Huawei IAP or an explicitly started local trial. */
export class MembershipClient {
  private config: MembershipConfig;
  private storage: MembershipStorage;
  private platform: MembershipPlatform;
  private verifier: MembershipVerifier;
  private cache: MembershipCache;
  private state: MembershipView;
  private listeners: Set<MembershipListener> = new Set<MembershipListener>();
  private clock: () => number;
  private initialized: Promise<void>;
  private writes: Promise<void> = Promise.resolve();
  private storageFailed: boolean = false;
  private closed: boolean = false;
  private nextAttempt: number = 0;
  constructor(config: MembershipConfig, storage: MembershipStorage, platform: MembershipPlatform,
    verifier: MembershipVerifier, clock: () => number = (): number => Date.now()) {
    this.config = config; this.storage = storage; this.platform = platform; this.verifier = verifier; this.clock = clock;
    this.cache = { scope: this.scope(), accountId: '', checkedAt: 0, observedAt: 0, trialStartedAt: 0, finishPending: false };
    this.state = { configured: config.enabled, purchaseConfigured: membershipPurchaseConfigured(config),
      busy: false, action: '', error: '', notice: '', plans: config.enabled ? membershipPlans(config) : [] };
    this.initialized = this.initialize();
  }
  private scope(): string {
    return [this.config.appId, this.config.packageName, this.config.sandboxOnly ? 'SANDBOX' : 'NORMAL', this.config.groupId,
      this.config.monthProductId, this.config.monthlyProductId, this.config.annualProductId].join('|');
  }
  private async initialize(): Promise<void> {
    if (!this.config.enabled) return;
    try {
      const saved = await this.storage.load();
      if (this.closed) return;
      if (saved) {
        if (!Number.isSafeInteger(saved.trialStartedAt) || saved.trialStartedAt < 0 ||
          !Number.isSafeInteger(saved.observedAt) || saved.observedAt < saved.trialStartedAt ||
          !Number.isSafeInteger(saved.checkedAt) || saved.checkedAt < 0 || typeof saved.accountId !== 'string' ||
          typeof saved.finishPending !== 'boolean') throw new Error(localized($r('app.string.settings_core_invalid_cache_191')));
        // Local trial belongs to this installation. Paid grants are isolated by app, products and environment.
        if (saved.scope === this.scope()) {
          const paid = saved.paid;
          if (paid && (!Number.isSafeInteger(paid.validUntil) || !Number.isSafeInteger(paid.expiresAt) ||
            paid.validUntil > paid.expiresAt || paid.validUntil > saved.checkedAt + 3 * DAY || paid.source !== 'paid' || !saved.accountId)) throw new Error(localized($r('app.string.settings_core_invalid_cache_191')));
          this.cache = saved;
        } else { this.cache.trialStartedAt = saved.trialStartedAt; this.cache.observedAt = saved.observedAt; }
      }
    } catch (_) { this.storageFailed = true; this.state.error = localized($r('app.string.settings_core_cannot_read_local_membership_records_check_storage_and_retry_192')); }
    this.publish();
  }
  private entitlement(): MembershipEntitlement {
    const now = this.clock(), paid = this.cache.paid;
    const usable = !this.storageFailed && now >= this.cache.observedAt - 1000;
    if (paid?.active && usable && now < paid.validUntil && now < paid.expiresAt) return paid;
    const expiresAt = this.cache.trialStartedAt ? this.cache.trialStartedAt + 7 * DAY : 0;
    if (expiresAt > now && usable) return { expiresAt, validUntil: expiresAt, active: true, source: 'trial', productId: '', autoRenew: false, trialAvailable: false };
    return { expiresAt: paid?.expiresAt ?? expiresAt, validUntil: 0, active: false, source: paid ? 'paid' : 'trial',
      productId: paid?.productId ?? '', autoRenew: paid?.autoRenew ?? false, trialAvailable: !this.cache.trialStartedAt && usable };
  }
  view(): MembershipView { return { configured: this.state.configured, purchaseConfigured: this.state.purchaseConfigured,
    busy: this.state.busy, action: this.state.action,
    error: this.state.error, notice: this.state.notice, entitlement: this.entitlement(), plans: this.state.plans.slice() }; }
  subscribe(listener: MembershipListener): () => void { this.listeners.add(listener); listener(this.view()); return (): void => { this.listeners.delete(listener); }; }
  dispose(): void { this.closed = true; this.listeners.clear(); }
  private publish(): void { if (!this.closed) this.listeners.forEach((listener: MembershipListener): void => listener(this.view())); }
  private async persist(): Promise<void> {
    if (this.closed) throw new MembershipFailure('CANCELLED', localized($r('app.string.settings_core_canceled_193')));
    this.cache.observedAt = Math.max(this.cache.observedAt, this.clock());
    const value = JSON.parse(JSON.stringify(this.cache)) as MembershipCache;
    const pending = this.writes.then(async (): Promise<void> => { await this.storage.save(value); });
    this.writes = pending.catch((): void => { this.storageFailed = true; });
    await pending;
  }
  private checkClock(): void {
    if (this.clock() < this.cache.observedAt - 1000) throw new Error(localized($r('app.string.settings_core_system_clock_moved_backward_restore_the_correct_time_and_ret_194')));
    if (this.storageFailed) throw new Error(localized($r('app.string.settings_core_cannot_read_or_save_local_membership_records_check_storage_a_195')));
  }
  private async run(action: string, operation: () => Promise<void>): Promise<void> {
    await this.initialized;
    if (this.closed || this.state.busy || !this.config.enabled) return;
    this.state.busy = true; this.state.action = action; this.state.error = ''; this.state.notice = ''; this.publish();
    try { this.checkClock(); await operation(); }
    catch (error) {
      if ((error as MembershipFailure).code === 'NO_ACCOUNT' && this.cache.accountId) {
        this.cache.accountId = ''; this.cache.paid = undefined; this.cache.checkedAt = 0; this.cache.finishPending = false;
        await this.persist().catch(() => {});
      }
      if ((error as MembershipFailure).code !== 'CANCELLED') this.state.error = (error as Error).message || localized($r('app.string.settings_core_action_incomplete_try_again_196'));
    }
    finally { this.state.busy = false; this.state.action = ''; this.publish(); }
  }
  private async account(): Promise<string> {
    let account = '';
    try { account = await this.platform.account(); }
    catch (error) {
      if ((error as MembershipFailure).code === 'NO_ACCOUNT') {
        this.cache.accountId = ''; this.cache.paid = undefined; this.cache.checkedAt = 0; this.cache.finishPending = false; await this.persist();
      }
      throw error as Error;
    }
    if (!account) throw new Error(localized($r('app.string.settings_core_cannot_confirm_the_current_huawei_account_197')));
    if (account !== this.cache.accountId) {
      this.cache.accountId = account; this.cache.paid = undefined; this.cache.checkedAt = 0; this.cache.finishPending = false;
      this.nextAttempt = 0; await this.persist(); this.publish();
    }
    return account;
  }
  private async sync(): Promise<void> {
    const account = await this.account();
    const purchases: Map<string, MembershipPurchase> = new Map<string, MembershipPurchase>();
    await this.platform.restore(async (receipt: string): Promise<void> => {
      const value = await verifyMembershipReceipt(receipt, this.config, this.verifier, this.clock());
      const old = purchases.get(value.key);
      if (!old || value.signedTime > old.signedTime || (value.signedTime === old.signedTime && !value.active)) purchases.set(value.key, value);
    });
    // Never bind a response across a Huawei account switch while a paginated query is in flight.
    if (await this.account() !== account) throw new Error(localized($r('app.string.settings_core_huawei_account_changed_restore_purchases_again_198')));
    if (this.closed) return;
    const now = this.clock(); let best: MembershipPurchase | undefined;
    purchases.forEach((value: MembershipPurchase): void => { if (value.active && value.expiresAt > now && (!best || value.expiresAt > best.expiresAt)) best = value; });
    this.cache.paid = best ? { expiresAt: best.expiresAt, validUntil: Math.min(best.expiresAt, now + 3 * DAY),
      active: true, source: 'paid', productId: best.productId, autoRenew: best.autoRenew, trialAvailable: false } : undefined;
    this.cache.checkedAt = now;
    this.cache.finishPending = Array.from(purchases.values()).some((purchase: MembershipPurchase): boolean => purchase.deliveries.length > 0);
    await this.persist(); this.publish();
    // Persist the grant before confirming delivery. A failure is retried through the next native query.
    for (const purchase of Array.from(purchases.values())) {
      for (const delivery of purchase.deliveries) {
        if (this.closed) return;
        await this.platform.finish(delivery);
      }
    }
    if (this.cache.finishPending) { this.cache.finishPending = false; await this.persist(); }
    this.nextAttempt = 0;
  }
  async open(force: boolean = false): Promise<void> {
    await this.run(localized($r('app.string.settings_core_updating_199')), async (): Promise<void> => {
      this.state.plans = await this.platform.products(membershipPlans(this.config));
      await this.account();
      if (force || this.needsRefresh()) await this.sync();
    });
  }
  async trial(): Promise<void> {
    await this.run(localized($r('app.string.settings_core_claiming_200')), async (): Promise<void> => {
      if (this.cache.trialStartedAt) throw new Error(localized($r('app.string.settings_core_free_trial_already_claimed_on_this_device_201')));
      if (this.entitlement().active) throw new Error(localized($r('app.string.settings_core_current_membership_is_still_active_202')));
      this.cache.trialStartedAt = this.clock(); await this.persist();
      this.state.notice = localized($r('app.string.settings_core_your_7_day_device_trial_has_started_you_will_not_be_charged__203'));
    });
  }
  async purchase(id: string): Promise<void> {
    await this.run(localized($r('app.string.settings_core_processing_purchase_204')), async (): Promise<void> => {
      if (!this.state.purchaseConfigured) throw new Error(localized($r('app.string.settings_core_product_or_membership_agreement_configuration_incomplete_pur_205')));
      await this.sync();
      if (this.cache.paid?.active && this.clock() < this.cache.paid.expiresAt) throw new Error(localized($r('app.string.settings_core_current_membership_is_still_active_change_subscription_plans_206')));
      const plan = this.state.plans.find((item: MembershipPlan): boolean => item.id === id);
      if (!plan?.available) throw new Error(localized($r('app.string.settings_core_this_plan_is_unavailable_refresh_and_retry_207')));
      const account = this.cache.accountId;
      const receipt = await this.platform.purchase(plan);
      // Validate the payment response but reconcile the current account before granting anything.
      await verifyMembershipReceipt(receipt, this.config, this.verifier, this.clock());
      if (await this.account() !== account) throw new Error(localized($r('app.string.settings_core_huawei_account_changed_restore_purchases_using_the_account_t_208')));
      await this.sync();
      if (!this.cache.paid?.active) throw new Error(localized($r('app.string.settings_core_payment_result_not_synced_yet_restore_purchases_later_209')));
      this.state.notice = localized($r('app.string.settings_core_membership_activated_210'));
    });
  }
  async restore(): Promise<void> {
    await this.run(localized($r('app.string.settings_core_restoring_purchases_211')), async (): Promise<void> => { await this.sync(); this.state.notice = localized($r('app.string.settings_core_purchase_records_synced_for_the_current_huawei_account_212')); });
  }
  async manage(): Promise<void> {
    await this.run(localized($r('app.string.settings_core_manage_subscription_213')), async (): Promise<void> => { await this.platform.manage(this.config.groupId); await this.sync(); });
  }
  async refresh(): Promise<void> { await this.restore(); }
  private needsRefresh(): boolean { return this.cache.finishPending || !this.cache.checkedAt || this.clock() >= this.cache.checkedAt + DAY ||
    (!!this.cache.paid && this.clock() >= this.cache.paid.validUntil); }
  async resume(): Promise<void> {
    await this.initialized;
    if (this.closed || !this.config.enabled || this.state.busy) return;
    await this.run(localized($r('app.string.settings_core_verifying_membership_214')), async (): Promise<void> => {
      // Identity checks are silent and happen on every foreground, including within the offline lease.
      await this.account();
      if (this.needsRefresh() && this.clock() >= this.nextAttempt) {
        this.nextAttempt = this.clock() + 300000; await this.sync();
      }
      await this.persist();
    });
  }
  assertAccess(): void {
    if (!this.config.enabled) return;
    this.checkClock();
    if (!this.entitlement().active) throw new Error(localized($r('app.string.settings_core_membership_expired_or_needs_verification_claim_the_device_tr_215')));
    this.cache.observedAt = Math.max(this.cache.observedAt, this.clock());
    this.persist().catch((): void => { this.state.error = localized($r('app.string.settings_core_could_not_save_membership_records_check_storage_and_retry_216')); this.publish(); });
  }
}
