import { MembershipConfig, MembershipTransport, MembershipStorage, MembershipPlatform, MembershipSession,
  MembershipChallenge, MembershipCatalog, MembershipEntitlement, MembershipView, MembershipListener, MembershipPlan, MembershipFailure } from './MembershipModels';

/** UI and Agent entry points share this state. No UI visibility controls membership. */
export class MembershipClient {
  private config: MembershipConfig;
  private transport: MembershipTransport;
  private storage: MembershipStorage;
  private platform: MembershipPlatform;
  private session?: MembershipSession;
  private state: MembershipView;
  private groupId: string = '';
  private listeners: Set<MembershipListener> = new Set<MembershipListener>();
  private receivedAt: number = 0;
  private latestClock: number = 0;
  private clock: () => number;
  private initialized: Promise<void>;
  private closed: boolean = false;
  private nextAttempt: number = 0;
  constructor(config: MembershipConfig, transport: MembershipTransport, storage: MembershipStorage,
    platform: MembershipPlatform, clock: () => number = (): number => Date.now()) {
    this.config = config; this.transport = transport; this.storage = storage; this.platform = platform; this.clock = clock;
    this.state = { configured: config.enabled, signedIn: false, busy: false, action: '', error: '', notice: '', userId: '', plans: [] };
    this.initialized = this.initialize();
  }
  private async initialize(): Promise<void> {
    if (!this.config.enabled) return;
    try { const session = await this.storage.load(); if (this.closed) return; this.session = session;
      this.state.signedIn = !!this.session; this.state.userId = this.session?.userId ?? '';
      const cache = this.session?.cache;
      if (cache && cache.serverUrl === this.config.serverUrl && cache.entitlement.userId === this.session?.userId &&
        Number.isFinite(cache.receivedAt) && Number.isFinite(cache.observedAt) && this.clock() >= cache.observedAt - 1000) {
        this.validate(cache.entitlement);
        this.state.entitlement = cache.entitlement; this.receivedAt = cache.receivedAt; this.latestClock = cache.observedAt;
      }
      this.publish();
    } catch (_) { this.state.error = '登录信息无法读取，请重新登录'; this.publish(); }
  }
  view(): MembershipView { return { configured: this.state.configured, signedIn: this.state.signedIn, busy: this.state.busy,
    action: this.state.action, error: this.state.error, notice: this.state.notice, userId: this.state.userId,
    entitlement: this.state.entitlement, plans: this.state.plans.slice() }; }
  subscribe(listener: MembershipListener): () => void { this.listeners.add(listener); listener(this.view()); return (): void => { this.listeners.delete(listener); }; }
  dispose(): void { this.closed = true; this.listeners.clear(); this.session = undefined; this.state.entitlement = undefined; }
  private publish(): void { if (!this.closed) this.listeners.forEach((listener: MembershipListener): void => listener(this.view())); }
  private async api(path: string, body?: string): Promise<string> {
    if (this.closed) throw new MembershipFailure('CANCELLED', '已取消');
    try {
      const result = await this.transport.request(path, this.session?.token ?? '', body);
      if (this.closed) throw new MembershipFailure('CANCELLED', '已取消');
      return result;
    }
    catch (error) {
      if (this.closed) throw new MembershipFailure('CANCELLED', '已取消');
      if ((error as MembershipFailure).code === 'UNAUTHORIZED') {
        this.session = undefined; this.state.signedIn = false; this.state.userId = ''; this.state.entitlement = undefined;
        await this.storage.save();
      }
      throw error as Error;
    }
  }
  private validate(value: MembershipEntitlement): void {
    if (!Number.isFinite(value.serverTime) || !Number.isFinite(value.validUntil) || !Number.isFinite(value.expiresAt) ||
      !Number.isFinite(value.refreshAfter) || value.validUntil > value.serverTime + 3 * 86400000 || value.validUntil > value.expiresAt) throw new Error('会员状态校验失败');
  }
  private async accept(text: string): Promise<void> {
    const value = JSON.parse(text) as MembershipEntitlement;
    if (this.closed || !this.session || value.userId !== this.session.userId) return;
    this.validate(value);
    this.state.entitlement = value; this.receivedAt = this.clock(); this.latestClock = this.receivedAt;
    await this.persistCache(); this.publish();
  }
  private async persistCache(): Promise<void> {
    if (!this.session || !this.state.entitlement || this.closed) return;
    this.session.cache = { entitlement: this.state.entitlement, receivedAt: this.receivedAt,
      observedAt: Math.max(this.latestClock, this.clock()), serverUrl: this.config.serverUrl };
    await this.storage.save(this.session);
  }
  private async run(action: string, operation: () => Promise<void>): Promise<void> {
    await this.initialized;
    if (this.closed || this.state.busy) return;
    if (!this.config.enabled) return;
    this.state.busy = true; this.state.action = action; this.state.error = ''; this.state.notice = ''; this.publish();
    try { await operation(); }
    catch (error) { if ((error as MembershipFailure).code !== 'CANCELLED') this.state.error = (error as Error).message || '操作未完成，请重试'; }
    finally { this.state.busy = false; this.state.action = ''; this.publish(); }
  }
  private async catalog(): Promise<void> {
    this.state.plans = [];
    const catalog = JSON.parse(await this.api('/v1/plans')) as MembershipCatalog;
    this.groupId = catalog.groupId;
    this.state.plans = await this.platform.products(catalog.plans);
  }
  async open(force: boolean = false): Promise<void> {
    await this.run('正在更新', async (): Promise<void> => {
      if (this.session && (force || this.needsRefresh())) await this.accept(await this.api('/v1/membership'));
      await this.catalog();
    });
  }
  async login(): Promise<void> {
    await this.run('正在登录', async (): Promise<void> => {
      const challenge = JSON.parse(await this.api('/v1/login/challenge', '{}')) as MembershipChallenge;
      const idToken = await this.platform.login(challenge.nonce);
      const session = JSON.parse(await this.api('/v1/login/huawei', JSON.stringify({ challengeId: challenge.id, idToken }))) as MembershipSession;
      if (this.closed) return;
      await this.storage.save(session); this.session = session; this.state.signedIn = true; this.state.userId = session.userId;
      await this.accept(await this.api('/v1/membership'));
      this.state.notice = '登录成功';
    });
  }
  async logout(): Promise<void> {
    await this.run('正在退出', async (): Promise<void> => {
      // A failed revoke keeps the session available for retry, rather than pretending the server logged out.
      await this.api('/v1/logout', '{}'); await this.storage.save(); this.session = undefined;
      this.state.signedIn = false; this.state.userId = ''; this.state.entitlement = undefined;
    });
  }
  async trial(): Promise<void> {
    await this.run('正在领取', async (): Promise<void> => {
      this.assertSignedIn(); await this.accept(await this.api('/v1/trial', '{}')); this.state.notice = '7 天试用已开启，到期不会扣费';
    });
  }
  async purchase(id: string): Promise<void> {
    await this.run('正在处理购买', async (): Promise<void> => {
      this.assertSignedIn(); await this.accept(await this.api('/v1/membership'));
      if (this.state.entitlement?.source === 'paid' && this.state.entitlement.active) throw new Error('当前会员仍有效；连续订阅请在“管理订阅”中调整套餐');
      const plan = this.state.plans.find((item: MembershipPlan): boolean => item.id === id);
      if (!plan?.available) throw new Error('此套餐暂不可购买，请刷新后重试');
      const receipt = await this.platform.purchase(plan, this.session!.userId);
      await this.accept(await this.api('/v1/purchases', JSON.stringify({ purchaseData: receipt })));
      this.state.notice = '会员已开通';
    });
  }
  private assertSignedIn(): void { if (!this.session) throw new Error('请先登录华为账号'); }
  private async restoreReceipts(): Promise<void> {
    await this.platform.restore(async (receipt: string): Promise<void> => {
      try { await this.accept(await this.api('/v1/purchases', JSON.stringify({ purchaseData: receipt }))); }
      catch (error) { if ((error as MembershipFailure).code !== 'ORDER_OWNED') throw error as Error; }
    });
    await this.accept(await this.api('/v1/membership'));
  }
  async restore(): Promise<void> {
    await this.run('正在恢复购买', async (): Promise<void> => { this.assertSignedIn(); await this.restoreReceipts(); this.state.notice = '购买记录已同步'; });
  }
  async manage(): Promise<void> {
    await this.run('管理订阅', async (): Promise<void> => { this.assertSignedIn(); await this.platform.manage(this.groupId); });
  }
  async refresh(): Promise<void> {
    await this.run('正在同步会员', async (): Promise<void> => { if (this.session) await this.accept(await this.api('/v1/membership')); });
  }
  private needsRefresh(): boolean {
    const value = this.state.entitlement;
    return !value || this.clock() < this.latestClock - 1000 ||
      value.serverTime + Math.max(0, this.clock() - this.receivedAt) >= Math.min(value.refreshAfter, value.validUntil);
  }
  async resume(): Promise<void> {
    await this.initialized;
    if (this.closed || !this.session || this.state.busy) return;
    if (this.clock() < this.latestClock - 1000) this.state.entitlement = undefined;
    if (!this.needsRefresh() || this.clock() < this.nextAttempt) return;
    // Retry failures at most every five minutes; foreground switches never query IAP.
    this.nextAttempt = this.clock() + 300000;
    await this.run('', async (): Promise<void> => { await this.accept(await this.api('/v1/membership')); });
    await this.persistCache();
  }
  assertAccess(): void {
    if (!this.config.enabled) return;
    const now = this.clock(), value = this.state.entitlement;
    if (now < this.latestClock - 1000) { this.state.entitlement = undefined; throw new Error('系统时间已变化，请在设置 → 账号与会员中刷新状态'); }
    this.latestClock = Math.max(this.latestClock, now);
    if (!this.session) throw new Error('请在设置 → 账号与会员中登录，并领取 7 天试用');
    if (!value || !value.active || value.serverTime + Math.max(0, now - this.receivedAt) >= value.validUntil) {
      throw new Error('会员已到期或需要联网核验，请在设置 → 账号与会员中查看');
    }
  }
}
