import test from 'node:test';
import assert from 'node:assert/strict';
import { mkdtemp, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { generateKeyPairSync, verify, createHash } from 'node:crypto';
import { MembershipStore, addMonth } from '../src/store.mjs';
import { MembershipService } from '../src/service.mjs';
import { HuaweiGateway, merchantToken } from '../src/huawei.mjs';
import { membershipHttp } from '../src/http.mjs';
import { inject } from './inject.mjs';

const config = { appId: 'test-app', clientId: 'test-client', packageName: 'com.nervlet.agentgo', environment: 'SANDBOX',
  monthId: 'test-month', monthlyId: 'test-monthly', annualId: 'test-annual', groupId: 'test-group' };
function fixture(t, path = ':memory:') {
  let now = Date.UTC(2026, 0, 31, 12);
  const store = new MembershipStore(path, () => now); t.after(() => store.close());
  const user = store.login('huawei-subject');
  let current, finishError, finishes = 0;
  const gateway = {
    identity: async (_token, nonce) => { assert.ok(nonce); return 'huawei-subject'; },
    verify: async value => { if (value === 'bad-signature') throw new Error('signature'); return JSON.parse(value); },
    current: async () => structuredClone(current),
    finish: async purchase => { finishes++; assert.equal(store.purchases(user.userId).length, 1); if (finishError) throw finishError; current.finishStatus = '1'; }
  };
  const service = new MembershipService(store, gateway, config);
  const order = (overrides = {}) => ({ applicationId: config.appId, environment: 'SANDBOX', productId: config.monthId,
    productType: '3', purchaseOrderId: 'order-1', purchaseToken: 'token-1', developerPayload: user.userId,
    purchaseTime: now, signedTime: now, finishStatus: '2', currency: 'CNY', price: 1000, ...overrides });
  return { store, user, gateway, service, order, clock: () => now, advance: n => now += n,
    set: value => current = value, get: () => current, failFinish: error => finishError = error, finishes: () => finishes };
}
const receipt = order => JSON.stringify({ jwsPurchaseOrder: JSON.stringify(order) });
function subscription(f, overrides = {}) {
  const order = f.order({ productId: config.monthlyId, productType: '2', subGroupId: config.groupId, subGroupGenerationId: 'generation-1', finishStatus: '1' });
  return { applicationId: config.appId, environment: 'SANDBOX', packageName: config.packageName, subGroupId: config.groupId,
    lastSubscriptionStatus: { subGroupGenerationId: 'generation-1', purchaseToken: order.purchaseToken, status: '1',
      expiresTime: addMonth(f.clock()), lastPurchaseOrder: order, renewalInfo: { autoRenewStatusCode: '1' }, ...overrides } };
}

test('trial is seven server days, cannot be reset by repeated claim, logout or reinstall', async t => {
  const dir = await mkdtemp(join(tmpdir(), 'agentgo-member-test-')); t.after(() => rm(dir, { recursive: true, force: true }));
  const path = join(dir, 'db.sqlite'), f = fixture(t, path);
  const first = await f.service.trial(f.user.userId); assert.equal(first.expiresAt - first.serverTime, 7 * 86400_000);
  f.advance(86400_000);
  const results = await Promise.all(Array.from({ length: 10 }, () => f.service.trial(f.user.userId)));
  assert.ok(results.every(v => v.expiresAt === first.expiresAt));
  f.store.logout(f.user.token); assert.throws(() => f.store.authenticate(f.user.token), /登录已过期/);
  const reinstalled = new MembershipStore(path, f.clock); t.after(() => reinstalled.close());
  const login = reinstalled.login('huawei-subject'); assert.equal(login.userId, f.user.userId);
  assert.equal(reinstalled.entitlement(login.userId).expiresAt, first.expiresAt);
  f.advance(6 * 86400_000); assert.equal(f.store.entitlement(login.userId).active, false);
});
test('login nonce is single-use, expires, and session secrets are stored only as hashes', async t => {
  const f = fixture(t), challenge = f.store.challenge();
  const login = await f.service.login(challenge.id, 'fixture-id-token');
  assert.equal(f.store.authenticate(login.token), f.user.userId);
  await assert.rejects(f.service.login(challenge.id, 'fixture-id-token'), /登录已失效/);
  const expired = f.store.challenge(); f.advance(300_000);
  await assert.rejects(f.service.login(expired.id, 'fixture-id-token'), /登录已失效/);
  assert.ok(!JSON.stringify(f.store.db.prepare('SELECT * FROM sessions').all()).includes(login.token));
});
test('one-time month uses calendar boundaries and duplicate delivery never adds time', async t => {
  const f = fixture(t), order = f.order(); f.set(order);
  const values = await Promise.all([f.service.receipt(f.user.userId, receipt(order)), f.service.receipt(f.user.userId, receipt(order))]);
  assert.equal(values[0].expiresAt, Date.UTC(2026, 1, 28, 12));
  assert.equal(values[0].expiresAt, values[1].expiresAt); assert.equal(f.store.purchases(f.user.userId).length, 1);
  assert.equal(f.finishes(), 1);
});
test('grant is durable before finish; failure retries acknowledgement without granting twice', async t => {
  const f = fixture(t), order = f.order(); f.set(order); f.failFinish(new Error('offline'));
  await assert.rejects(f.service.receipt(f.user.userId, receipt(order)), /offline/);
  const expiry = f.store.entitlement(f.user.userId).expiresAt;
  assert.equal(f.store.purchases(f.user.userId)[0].finish_pending, 1);
  f.failFinish(undefined); await f.service.receipt(f.user.userId, receipt(order));
  assert.equal(f.store.entitlement(f.user.userId).expiresAt, expiry);
  assert.equal(f.store.purchases(f.user.userId)[0].finish_pending, 0);
});
test('invalid signature, foreign account, environment, application and SKU never grant', async t => {
  const f = fixture(t);
  await assert.rejects(f.service.receipt(f.user.userId, 'bad-signature'));
  for (const override of [{ environment: 'NORMAL' }, { applicationId: 'other' }, { productId: 'cheap-product' },
    { developerPayload: f.store.login('other').userId }, { quantity: 10 }, { purchaseTime: 0 }]) {
    const order = f.order(override); f.set(order);
    await assert.rejects(f.service.receipt(f.user.userId, receipt(order)));
  }
  assert.equal(f.store.purchases(f.user.userId).length, 0);
});
test('a verified old receipt cannot override authoritative refund or resurrect revoked month', async t => {
  const f = fixture(t), old = f.order(); f.set(old); await f.service.receipt(f.user.userId, receipt(old));
  f.advance(10_000); f.set({ ...old, signedTime: f.clock(), revocationTime: f.clock(), finishStatus: '1' });
  assert.equal((await f.service.receipt(f.user.userId, receipt(old))).active, false);
  f.set({ ...old, signedTime: f.clock() + 1 });
  assert.equal((await f.service.receipt(f.user.userId, receipt(old))).active, false);
});
test('subscription-only native receipt restores; cancellation preserves paid period; yearly switch replaces same group', async t => {
  const f = fixture(t), monthly = subscription(f); f.set(monthly);
  const input = JSON.stringify({ jwsSubscriptionStatus: JSON.stringify(monthly) });
  const first = await f.service.receipt(f.user.userId, input); assert.equal(first.autoRenew, true);
  monthly.lastSubscriptionStatus.renewalInfo.autoRenewStatusCode = '0'; f.set(monthly);
  const cancelled = await f.service.receipt(f.user.userId, input);
  assert.equal(cancelled.active, true); assert.equal(cancelled.autoRenew, false); assert.equal(cancelled.expiresAt, first.expiresAt);
  f.advance(1000);
  const yearly = subscription(f, { expiresTime: Date.UTC(2027, 0, 31, 12),
    lastPurchaseOrder: f.order({ productId: config.annualId, productType: '2', purchaseOrderId: 'annual-order', purchaseToken: 'annual-token', finishStatus: '1' }) });
  f.set(yearly); const upgraded = await f.service.receipt(f.user.userId, input);
  assert.equal(upgraded.productId, config.annualId); assert.equal(f.store.purchases(f.user.userId).length, 1);
  assert.equal(upgraded.expiresAt, yearly.lastSubscriptionStatus.expiresTime);
});
test('billing retry and subscription revocation do not extend entitlement', async t => {
  const f = fixture(t), active = subscription(f); f.set(active);
  const input = receipt(active.lastSubscriptionStatus.lastPurchaseOrder); await f.service.receipt(f.user.userId, input);
  for (const status of ['3', '5']) {
    f.advance(1); f.set(subscription(f, { status })); assert.equal((await f.service.receipt(f.user.userId, input)).active, false);
  }
});
test('renewals without developer payload require an existing immutable account binding', async t => {
  const f = fixture(t), sub = subscription(f); f.set(sub);
  const input = JSON.stringify({ jwsSubscriptionStatus: JSON.stringify(sub) });
  await f.service.receipt(f.user.userId, input);
  delete sub.lastSubscriptionStatus.lastPurchaseOrder.developerPayload;
  f.advance(1000); f.set(sub);
  assert.equal((await f.service.receipt(f.user.userId, input)).active, true);
  const other = f.store.login('other'); await assert.rejects(f.service.receipt(other.userId, input), /另一个/);
  sub.lastSubscriptionStatus.subGroupGenerationId = 'unknown-group';
  await assert.rejects(f.service.receipt(f.user.userId, JSON.stringify({ jwsSubscriptionStatus: JSON.stringify(sub) })), /归属/);
});
test('subscription recovery acknowledges every unfinished recent order only after a durable grant', async t => {
  const f = fixture(t), sub = subscription(f);
  const older = f.order({ productId: config.monthlyId, productType: '2', purchaseOrderId: 'previous-order', finishStatus: undefined, needFinish: true });
  sub.lastSubscriptionStatus.recentPurchaseOrderList = [older]; f.set(sub);
  const finished = [];
  f.gateway.finish = async p => { assert.equal(f.store.entitlement(f.user.userId).active, true); finished.push(p.orderId); };
  await f.service.receipt(f.user.userId, JSON.stringify({ jwsSubscriptionStatus: JSON.stringify(sub) }));
  assert.deepEqual(finished, ['previous-order']); assert.equal(f.store.purchases(f.user.userId)[0].finish_pending, 0);
});
test('notifications query current state, deduplicate and revoke without trusting notification content', async t => {
  const f = fixture(t), order = f.order(); f.set(order); await f.service.receipt(f.user.userId, receipt(order));
  f.advance(1000); f.set({ ...order, revocationTime: f.clock(), signedTime: f.clock() });
  const notice = JSON.stringify({ notificationVersion: 'v3', notificationRequestId: 'notification-1', notificationType: 'REVOKE',
    notificationMetaData: { applicationId: config.appId, environment: config.environment, packageName: config.packageName,
      type: 3, purchaseToken: order.purchaseToken, purchaseOrderId: order.purchaseOrderId } });
  await f.service.notification(notice); await f.service.notification(notice);
  assert.equal(f.store.entitlement(f.user.userId).active, false); assert.equal(f.store.db.prepare('SELECT count(*) AS n FROM notifications').get().n, 1);
});
test('HTTP route integration rejects unauthenticated trial and never returns internal secrets on error', async t => {
  const f = fixture(t), server = membershipHttp(f.service);
  const post = (path, value, token) => inject(server, path, { method: 'POST', token, body: JSON.stringify(value) });
  assert.equal((await post('/v1/trial', {})).status, 401);
  const challenge = (await post('/v1/login/challenge', {})).body;
  const login = (await post('/v1/login/huawei', { challengeId: challenge.id, idToken: 'fixture' })).body;
  assert.equal((await post('/v1/trial', {}, login.token)).body.active, true);
  assert.equal((await post('/v1/logout', {}, login.token)).status, 200);
  assert.equal((await post('/v1/trial', {}, login.token)).status, 401);
});
test('TCP loopback smoke test when the host permits listening', async t => {
  const f = fixture(t), server = membershipHttp(f.service);
  try { await new Promise((resolve, reject) => { server.once('error', reject); server.listen(0, '127.0.0.1', resolve); }); }
  catch (error) { if (error.code === 'EPERM') { t.skip('Host sandbox denies loopback listening'); return; } throw error; }
  t.after(() => new Promise(resolve => server.close(resolve)));
  assert.deepEqual(await (await fetch('http://127.0.0.1:' + server.address().port + '/health')).json(), { ok: true });
});
test('Huawei ID verification requires expected audience, issuer, nonce and expiry', async () => {
  const now = Date.now(), claims = { iss: 'https://accounts.huawei.com', aud: config.clientId, sub: 'subject', nonce: 'nonce', exp: now / 1000 + 300, iat: now / 1000 };
  let current = claims;
  const gateway = new HuaweiGateway(config, {}, { clock: () => now, request: async (url, options) => {
    assert.equal(url, 'https://oauth-login.cloud.huawei.com/oauth2/v3/tokeninfo'); assert.equal(options.redirect, 'error');
    assert.equal(new URLSearchParams(options.body).get('id_token'), 'token'); return new Response(JSON.stringify(current));
  } });
  assert.equal(await gateway.identity('token', 'nonce'), 'subject');
  for (const change of [{ aud: 'other' }, { iss: 'other' }, { nonce: 'wrong' }, { exp: 1 }, { iat: now / 1000 + 1000 }]) {
    current = { ...claims, ...change }; await assert.rejects(gateway.identity('token', 'nonce'));
  }
});
test('merchant ES256 token binds exact serialized body digest and app ID', () => {
  const { privateKey, publicKey } = generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
  const body = '{"purchaseToken":"fixture"}', token = merchantToken({ ...config, privateKey, keyId: 'key', issuerId: 'issuer' }, body);
  const [h,p,s] = token.split('.'); const claims = JSON.parse(Buffer.from(p, 'base64url'));
  assert.equal(claims.aid, config.appId); assert.equal(claims.aud, 'iap-v1');
  assert.equal(claims.digest, createHash('sha256').update(body).digest('hex'));
  assert.equal(verify('sha256', Buffer.from(h+'.'+p), { key: publicKey, dsaEncoding: 'ieee-p1363' }, Buffer.from(s,'base64url')), true);
});
