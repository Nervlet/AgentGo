import { requireValue, MembershipError } from './store.mjs';

export function membershipPlans(config) {
  return [
    { id: 'month', productId: config.monthId, type: 3, name: '单月会员', price: '¥10', period: '1 个月', renewal: '到期不自动续费' },
    { id: 'monthly', productId: config.monthlyId, type: 2, name: '连续包月', price: '¥8', period: '每月', renewal: '每月自动续费 ¥8，可随时取消' },
    { id: 'annual', productId: config.annualId, type: 2, name: '连续包年', price: '¥60', period: '每年', renewal: '每年自动续费 ¥60，相当于 ¥5/月，可随时取消' }
  ];
}
export class MembershipService {
  constructor(store, gateway, config) { this.store = store; this.gateway = gateway; this.config = config; this.plans = membershipPlans(config); this.locks = new Map(); }
  async locked(userId, action) {
    const previous = this.locks.get(userId) ?? Promise.resolve();
    const next = previous.catch(() => {}).then(action); this.locks.set(userId, next);
    try { return await next; } finally { if (this.locks.get(userId) === next) this.locks.delete(userId); }
  }
  validateApp(value) {
    requireValue(value?.applicationId === this.config.appId && value.environment === this.config.environment &&
      (!value.packageName || value.packageName === this.config.packageName), 'WRONG_APP', '订单不属于当前应用或环境');
  }
  validateOrder(order) {
    this.validateApp(order);
    requireValue(this.plans.some(p => p.productId === order.productId && p.type === Number(order.productType)), 'WRONG_PRODUCT', '不是 AgentGo 会员商品');
    requireValue(typeof order.purchaseToken === 'string' && order.purchaseToken.length > 0 && order.purchaseToken.length <= 256 &&
      typeof order.purchaseOrderId === 'string' && order.purchaseOrderId.length > 0 && order.purchaseOrderId.length <= 256 &&
      Number.isSafeInteger(order.purchaseTime) && order.purchaseTime > 0 && order.purchaseTime <= this.store.clock() + 60_000 &&
      Number.isSafeInteger(order.signedTime) && order.signedTime > 0 && (order.quantity === undefined || order.quantity === 1),
    'INVALID_ORDER', '订单尚未支付或购买数据无效');
  }
  owner(order, group) {
    // Renewal receipts may omit the original developer payload. Only an existing server-side
    // binding can replace it; unbound receipts are never assigned to the currently logged-in user.
    const saved = this.store.purchaseById(group ? 'sub:' + group : 'order:' + order.purchaseOrderId);
    const owner = order.developerPayload || saved?.user_id;
    requireValue(typeof owner === 'string' && (!saved || owner === saved.user_id), 'ORDER_OWNED', '订单账号归属不匹配', 409);
    return owner;
  }
  async login(id, idToken) {
    requireValue(typeof idToken === 'string' && idToken.length > 0 && idToken.length < 16384, 'INVALID_LOGIN', '登录凭据无效', 401);
    const challenge = this.store.takeChallenge(id);
    const subject = await this.gateway.identity(idToken, challenge.nonce);
    return this.store.login(subject);
  }
  async snapshot(userId) {
    return this.locked(userId, async () => { await this.refresh(userId); return this.store.entitlement(userId); });
  }
  async refresh(userId) {
    for (const saved of this.store.purchases(userId)) {
      // Refresh every paid record at most once per five minutes, including cancelled/refunded orders.
      if (this.store.clock() - saved.checked < 300_000 && !saved.finish_pending) continue;
      await this.reconcile(userId, saved.product_type, saved.token, saved.order_id);
    }
  }
  async trial(userId) {
    return this.locked(userId, async () => { await this.refresh(userId); return this.store.trial(userId); });
  }
  async receipt(userId, data) {
    requireValue(typeof data === 'string' && data.length < 100_000, 'INVALID_ORDER', '购买数据无效');
    // Native IAP returns JSON containing jwsPurchaseOrder; never trust its unsigned sibling fields.
    let signed = data;
    if (data.trim().startsWith('{')) {
      try { const wrapper = JSON.parse(data); signed = wrapper.jwsSubscriptionStatus || wrapper.jwsPurchaseOrder; } catch { throw new MembershipError('INVALID_ORDER', '购买数据无效'); }
    }
    const payload = await this.gateway.verify(signed); this.validateApp(payload);
    const order = payload.lastSubscriptionStatus?.lastPurchaseOrder ?? payload; this.validateOrder(order);
    requireValue(this.owner(order, payload.lastSubscriptionStatus?.subGroupGenerationId ?? order.subGroupGenerationId) === userId,
      'ORDER_OWNED', '此订单属于另一个 AgentGo 账号', 409);
    return this.locked(userId, async () => {
      await this.reconcile(userId, Number(order.productType), order.purchaseToken, order.purchaseOrderId);
      return this.store.entitlement(userId);
    });
  }
  async reconcile(userId, type, token, orderId) {
    const queriedAt = this.store.clock();
    const current = await this.gateway.current(type, token, orderId); this.validateApp(current);
    const sub = type === 2 ? current.lastSubscriptionStatus : undefined;
    const order = type === 2 ? sub?.lastPurchaseOrder : current;
    this.validateOrder(order);
    requireValue(this.owner(order, sub?.subGroupGenerationId) === userId, 'ORDER_OWNED', '此订单属于另一个 AgentGo 账号', 409);
    requireValue(type === Number(order.productType) && (type === 2 || (order.purchaseToken === token && order.purchaseOrderId === orderId)),
      'INVALID_ORDER', '订单查询结果不匹配');
    if (type === 2) requireValue(current.subGroupId === this.config.groupId && typeof sub.subGroupGenerationId === 'string' &&
      sub.subGroupGenerationId.length > 0 && ['1','2','3','5'].includes(sub.status) && Number.isSafeInteger(sub.expiresTime),
    'INVALID_ORDER', '订阅状态无效');
    const deliveries = [...new Map([order, ...(type === 2 ? sub.recentPurchaseOrderList ?? [] : [])]
      .map(item => [item.purchaseOrderId, item])).values()].filter(item =>
      (item.finishStatus === '2' || (item.needFinish === true && item.finishStatus !== '1')) &&
      !item.revocationTime && item.purchaseOrderRevocationReasonCode === undefined);
    for (const delivery of deliveries) {
      this.validateOrder(delivery);
      requireValue(Number(delivery.productType) === type && (!delivery.developerPayload || delivery.developerPayload === userId),
        'ORDER_OWNED', '待发货订单账号归属不匹配', 409);
    }
    const purchase = { id: type === 2 ? 'sub:' + sub.subGroupGenerationId : 'order:' + order.purchaseOrderId,
      token: order.purchaseToken, orderId: order.purchaseOrderId, productId: order.productId, type,
      purchaseTime: order.purchaseTime, expires: type === 2 ? (sub.status === '1' ? sub.expiresTime : 0) : 0,
      revoked: type === 2 ? sub.status === '5' : !!order.revocationTime || order.purchaseOrderRevocationReasonCode !== undefined,
      autoRenew: type === 2 && sub.renewalInfo?.autoRenewStatusCode === '1',
      signed: type === 2 ? queriedAt : order.signedTime, needsFinish: deliveries.length > 0 };
    this.store.save(userId, purchase);
    // Durable grant precedes acknowledgement; retryable failures remain in SQLite.
    if (purchase.needsFinish && !purchase.revoked && (type !== 2 || sub.status === '1')) {
      for (const delivery of deliveries) {
        await this.gateway.finish({ ...purchase, token: delivery.purchaseToken, orderId: delivery.purchaseOrderId });
      }
      this.store.finished(purchase.id);
    }
  }
  async notification(jws) {
    const notice = await this.gateway.verify(jws);
    requireValue(notice.notificationVersion === 'v3' && typeof notice.notificationRequestId === 'string' &&
      notice.notificationRequestId.length <= 256, 'INVALID_NOTIFICATION', '通知格式无效');
    const data = notice.notificationMetaData; this.validateApp(data);
    if (notice.notificationType === 'TEST' || this.store.seen(notice.notificationRequestId)) return;
    requireValue([2,3].includes(data.type), 'WRONG_PRODUCT', '不支持的商品类型');
    const known = this.store.purchaseByToken(data.purchaseToken);
    const orderId = data.purchaseOrderId || known?.order_id;
    requireValue(orderId, 'ORDER_NOT_READY', '等待订单同步后重试', 503);
    const current = await this.gateway.current(data.type, data.purchaseToken, orderId); this.validateApp(current);
    const order = data.type === 2 ? current.lastSubscriptionStatus?.lastPurchaseOrder : current;
    this.validateOrder(order);
    const userId = this.owner(order, current.lastSubscriptionStatus?.subGroupGenerationId);
    requireValue(typeof userId === 'string' && this.store.hasUser(userId), 'ORDER_NOT_READY', '等待账号同步后重试', 503);
    await this.locked(userId, async () => {
      await this.reconcile(userId, data.type, data.purchaseToken, orderId);
      this.store.notified(notice.notificationRequestId);
    });
  }
}
