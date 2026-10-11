import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { validateMembershipConfig } from '../../scripts/validate-membership-config.cjs';

const models = loadEts('entry/src/main/ets/core/membership/MembershipModels.ets');
const receipts = loadEts('entry/src/main/ets/core/membership/MembershipReceipts.ets', { './MembershipModels': models });
const { MembershipClient } = loadEts('entry/src/main/ets/core/membership/MembershipClient.ets', { './MembershipModels': models, './MembershipReceipts': receipts });
const DAY = 86400000;
const config = { enabled: true, sandboxOnly: true, appId: 'app', packageName: 'com.nervlet.agentgo',
  groupId: 'group', monthProductId: 'month', monthlyProductId: 'monthly', annualProductId: 'annual',
  termsUrl: 'https://agentgo.test/terms', privacyUrl: 'https://agentgo.test/privacy?id=1' };
function setup(t, overrides = {}) {
  let time = Date.UTC(2026, 8, 24), record, offline = false, account = 'huawei-a', data = [], purchases = 0, finishError = false, storageError = false, restored = 0;
  const deliveries = [];
  const verifier = { verify: async value => { if (value === 'tampered') throw new Error('bad signature'); return value; } };
  const order = (changes = {}) => ({ applicationId: 'app', environment: 'SANDBOX', productId: 'month', productType: '3',
    purchaseToken: 'token', purchaseOrderId: 'order', purchaseTime: time, signedTime: time, finishStatus: '2', ...changes });
  const wrap = value => JSON.stringify({ [value.lastSubscriptionStatus ? 'jwsSubscriptionStatus' : 'jwsPurchaseOrder']: JSON.stringify(value) });
  const storage = { load: async () => structuredClone(record), save: async value => { if (storageError) throw new Error('disk full'); record = structuredClone(value); } };
  const platform = {
    account: async () => { if (offline) throw new Error('offline'); if (!account) throw new models.MembershipFailure('NO_ACCOUNT', 'no account'); return account; },
    products: async plans => { if (offline) throw new Error('offline'); return plans.map(p => ({ ...p, price: '¥8', available: true })); },
    purchase: async () => { purchases++; data = [order()]; return wrap(data[0]); },
    restore: async callback => { restored++; if (offline) throw new Error('offline'); for (const value of data) await callback(wrap(value)); },
    finish: async value => { assert.ok(record?.paid, 'durable grant before finishing'); if (finishError) throw new Error('finish failed'); deliveries.push(value.purchaseOrderId); },
    manage: async () => {}
  };
  const create = (custom = {}) => new MembershipClient({ ...config, ...overrides, ...custom }, storage, platform, verifier, () => time);
  const client = create(); t.after(() => client.dispose());
  return { client, create, platform, storage, verifier, order, wrap, deliveries, now: () => time, record: () => record,
    advance: n => time += n, offline: value => offline = value, account: value => account = value, data: value => data = value,
    failFinish: value => finishError = value, failStorage: value => storageError = value, purchases: () => purchases, restores: () => restored };
}
function subscription(f, changes = {}, orderChanges = {}) {
  return { applicationId: 'app', environment: 'SANDBOX', packageName: config.packageName, subGroupId: 'group', lastSubscriptionStatus: {
    status: '1', subscriptionId: 'sub', purchaseToken: 'token', expiresTime: f.now() + 31 * DAY,
    renewalInfo: { autoRenewStatusCode: '1' }, lastPurchaseOrder: f.order({ productId: 'monthly', productType: '2',
      subGroupId: 'group', subscriptionId: 'sub', ...orderChanges }), ...changes } };
}
test('client-only builds require matching app and products, legal URLs, and reject a backend URL', () => {
  const metadata = [{ name: 'app_id', value: 'app' }, { name: 'client_id', value: 'client' }];
  assert.doesNotThrow(() => validateMembershipConfig(config, metadata));
  for (const invalid of [{ groupId: '' }, { monthlyProductId: 'month' }, { appId: 'other' }, { serverUrl: 'https://server.test' }, { privacyUrl: 'http://localhost' }]) {
    assert.throws(() => validateMembershipConfig({ ...config, ...invalid }, metadata));
  }
  assert.doesNotThrow(() => validateMembershipConfig({ enabled: false }));
});
test('local trial needs neither network nor Huawei login, lasts seven days and cannot be extended', async t => {
  const f = setup(t); f.offline(true); await f.client.trial();
  assert.equal(f.client.view().error, ''); f.client.assertAccess();
  const end = f.client.view().entitlement.expiresAt;
  f.advance(DAY); await f.client.trial(); assert.match(f.client.view().error, /已领取/);
  const restarted = f.create(); t.after(() => restarted.dispose()); await restarted.resume(); restarted.assertAccess();
  assert.equal(restarted.view().entitlement.expiresAt, end);
  f.advance(6 * DAY); assert.throws(() => restarted.assertAccess(), /到期/);
});
test('incomplete purchase configuration is limited to debug sandbox and cannot open payment', async t => {
  const pending = { groupId: '', monthProductId: '', monthlyProductId: '', annualProductId: '', privacyUrl: '', termsUrl: '' };
  const metadata = [{ name: 'app_id', value: 'app' }, { name: 'client_id', value: 'client' }];
  assert.doesNotThrow(() => validateMembershipConfig({ ...config, ...pending }, metadata, 'debug'));
  assert.throws(() => validateMembershipConfig({ ...config, ...pending }, metadata, 'release'));
  assert.throws(() => validateMembershipConfig({ ...config, ...pending, sandboxOnly: false }, metadata, 'debug'));
  assert.throws(() => validateMembershipConfig({ ...config, ...pending, privacyUrl: 'http://localhost' }, metadata, 'debug'));
  assert.throws(() => validateMembershipConfig({ ...config, ...pending, appId: 'other' }, metadata, 'debug'));
  const f = setup(t, pending); await f.client.open();
  assert.equal(f.client.view().configured, true);
  assert.equal(f.client.view().purchaseConfigured, false);
  await f.client.purchase('annual'); assert.match(f.client.view().error, /尚未配置/);
  assert.equal(f.purchases(), 0);
  await f.client.trial(); f.client.assertAccess();
  assert.equal(f.client.view().entitlement.source, 'trial');
});
test('sandbox purchases use real configured products without accepting production terms', async t => {
  const f = setup(t, { privacyUrl: '', termsUrl: '' }); await f.client.open();
  assert.equal(f.client.view().purchaseConfigured, true);
  await f.client.purchase('month'); assert.equal(f.purchases(), 1);
  const production = setup(t, { sandboxOnly: false, privacyUrl: '', termsUrl: '' }); await production.client.open();
  assert.equal(production.client.view().purchaseConfigured, false);
  await production.client.purchase('month'); assert.equal(production.purchases(), 0);
});
test('purchase, durable delivery and restore never add time twice', async t => {
  const f = setup(t); await f.client.open(); await f.client.purchase('month');
  assert.equal(f.client.view().error, ''); assert.equal(f.purchases(), 1); assert.equal(f.client.view().entitlement.source, 'paid');
  assert.deepEqual(f.deliveries, ['order']); const end = f.client.view().entitlement.expiresAt;
  await f.client.restore(); assert.equal(f.client.view().entitlement.expiresAt, end);
  const restarted = f.create(); t.after(() => restarted.dispose()); await restarted.resume(); restarted.assertAccess();
  assert.equal(restarted.view().entitlement.expiresAt, end);
});
test('failed delivery keeps a durable grant and retries; storage failure never confirms delivery', async t => {
  const f = setup(t); f.data([f.order()]); f.failFinish(true); await f.client.restore();
  assert.match(f.client.view().error, /finish failed/); f.client.assertAccess();
  f.failFinish(false); await f.client.restore(); assert.deepEqual(f.deliveries, ['order']);
  const g = setup(t); g.failStorage(true); g.data([g.order()]); await g.client.restore();
  assert.equal(g.deliveries.length, 0); assert.throws(() => g.client.assertAccess(), /存储/);
});
test('pending delivery retries on foreground and survives restart instead of waiting a day', async t => {
  const f = setup(t); f.data([f.order()]); f.failFinish(true); await f.client.restore();
  assert.equal(f.record().finishPending, true);
  const restarted = f.create(); t.after(() => restarted.dispose()); f.failFinish(false);
  await restarted.resume(); assert.equal(f.record().finishPending, false); assert.deepEqual(f.deliveries, ['order']);
});
test('short sandbox subscription refreshes at expiry even within the daily refresh interval', async t => {
  const f = setup(t); f.data([subscription(f, { expiresTime: f.now() + 300000 })]); await f.client.restore();
  const initial = f.restores(); f.advance(300000); f.data([subscription(f, { expiresTime: f.now() + 300000 })]);
  await f.client.resume(); assert.equal(f.restores(), initial + 1); f.client.assertAccess();
});
test('paid offline lease expires at 72 hours and restart cannot extend it', async t => {
  const f = setup(t); f.data([f.order()]); await f.client.restore(); f.offline(true); f.advance(25 * 3600000);
  const restarted = f.create(); t.after(() => restarted.dispose()); await restarted.resume(); restarted.assertAccess();
  f.advance(47 * 3600000); assert.throws(() => restarted.assertAccess(), /核验/);
});
test('rollback remains blocked after refresh and restart', async t => {
  const f = setup(t); await f.client.trial(); f.advance(-10000); assert.throws(() => f.client.assertAccess(), /回拨/);
  await f.client.refresh(); assert.throws(() => f.client.assertAccess(), /回拨/);
  const restarted = f.create(); t.after(() => restarted.dispose()); await restarted.resume(); assert.throws(() => restarted.assertAccess(), /回拨/);
});
test('known account switch or logout clears paid grant even if subsequent IAP query fails', async t => {
  const f = setup(t); f.data([f.order()]); await f.client.restore(); f.account('huawei-b');
  f.platform.restore = async () => { throw new Error('offline'); }; await f.client.resume();
  assert.equal(f.record().paid, undefined); assert.throws(() => f.client.assertAccess());
  f.account(''); await f.client.resume(); assert.equal(f.record().accountId, '');
});
test('account change in the middle of a paginated restore cannot assign the purchase to the new account', async t => {
  const f = setup(t); f.platform.restore = async callback => { await callback(f.wrap(f.order())); f.account('huawei-b'); };
  await f.client.restore(); assert.match(f.client.view().error, /已切换/); assert.equal(f.deliveries.length, 0); assert.throws(() => f.client.assertAccess());
});
test('cancel renewal preserves paid period; expiration, retry, refund and empty current records remove it', async t => {
  const f = setup(t); let sub = subscription(f, { renewalInfo: { autoRenewStatusCode: '0' } });
  f.data([sub]); await f.client.restore(); f.client.assertAccess(); assert.equal(f.client.view().entitlement.autoRenew, false);
  for (const status of ['2', '3', '5']) {
    f.data([subscription(f, { status })]); await f.client.restore(); assert.throws(() => f.client.assertAccess());
  }
  f.data([f.order({ revocationTime: f.now(), purchaseOrderRevocationReasonCode: '1' })]); await f.client.restore(); assert.throws(() => f.client.assertAccess());
  f.data([f.order()]); await f.client.restore(); f.client.assertAccess(); f.data([]); await f.client.restore(); assert.throws(() => f.client.assertAccess());
});
test('invalid app, product, environment, signature or unsigned subscription never grants or finishes', async t => {
  for (const change of [{ applicationId: 'other' }, { environment: 'NORMAL' }, { productId: 'other' }, { purchaseTime: 0 }, { quantity: 2 }]) {
    const f = setup(t); f.data([f.order(change)]); await f.client.restore(); assert.match(f.client.view().error, /校验失败/); assert.equal(f.deliveries.length, 0); assert.throws(() => f.client.assertAccess());
  }
  const f = setup(t);
  await assert.rejects(receipts.verifyMembershipReceipt(JSON.stringify({ jwsPurchaseOrder: 'tampered' }), config, f.verifier, f.now()), /校验失败/);
  await assert.rejects(receipts.verifyMembershipReceipt(JSON.stringify({ ...subscription(f), jwsPurchaseOrder: JSON.stringify(f.order({ productType: '2' })) }), config, f.verifier, f.now()));
});
test('partial restore does not grant its early pages and production never loads sandbox paid cache', async t => {
  const f = setup(t); f.platform.restore = async callback => { await callback(f.wrap(f.order())); throw new Error('page failed'); };
  await f.client.restore(); assert.throws(() => f.client.assertAccess()); assert.equal(f.deliveries.length, 0);
  const g = setup(t); g.data([g.order()]); await g.client.restore();
  g.offline(true); const production = g.create({ sandboxOnly: false }); t.after(() => production.dispose()); await production.resume(); assert.throws(() => production.assertAccess());
});
test('double purchase is serialized and cancellation leaves local trial intact', async t => {
  const f = setup(t); await f.client.open(); await Promise.all([f.client.purchase('month'), f.client.purchase('month')]); assert.equal(f.purchases(), 1);
  const g = setup(t); await g.client.open(); await g.client.trial(); g.platform.purchase = async () => { throw new models.MembershipFailure('CANCELLED', 'cancel'); };
  await g.client.purchase('month'); assert.equal(g.client.view().error, ''); g.client.assertAccess();
});
test('foreground throttles refresh failures but manual restore is immediate', async t => {
  const f = setup(t); await f.client.open(); let queries = 0;
  f.platform.restore = async () => { queries++; throw new Error('offline'); };
  f.advance(DAY); await f.client.resume(); await f.client.resume(); assert.equal(queries, 1);
  await f.client.restore(); assert.equal(queries, 2);
});
test('month clamps end-of-month in UTC; expired records cannot resurrect entitlement', async t => {
  assert.equal(receipts.monthExpiry(Date.UTC(2026, 0, 31, 12)), Date.UTC(2026, 1, 28, 12));
  const f = setup(t); f.data([f.order({ purchaseTime: f.now() - 40 * DAY })]); await f.client.restore(); assert.throws(() => f.client.assertAccess());
});
test('disabled build has no Huawei calls and settings navigation survives resizing', async t => {
  const f = setup(t, { enabled: false }); f.platform.account = async () => { throw new Error('must not run'); };
  await f.client.open(); await f.client.restore(); await f.client.trial(); f.client.assertAccess(); assert.equal(f.record(), undefined);
  const nav = loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets'); const pages = ['overview', 'membership'];
  assert.deepEqual(Array.from(nav.adaptSettingsPages(pages, 320)), pages); assert.deepEqual(Array.from(nav.adaptSettingsPages(pages, 1000)), pages);
});

test('logout reported by IAP mid-query removes cached paid access', async t => {
  const f = setup(t); f.data([f.order()]); await f.client.restore();
  f.platform.restore = async () => { throw new models.MembershipFailure('NO_ACCOUNT', 'no account'); };
  await f.client.restore(); assert.equal(f.record().paid, undefined); assert.throws(() => f.client.assertAccess());
});
