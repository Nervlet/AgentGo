import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const models = loadEts('entry/src/main/ets/core/membership/MembershipModels.ets');
function setup(sandboxOnly = true) {
  let sandbox = true, sandboxError, account = 'current-account';
  const calls = [], requests = [];
  const iap = {
    IAPErrorCode: {}, ProductStatus: { VALID: 0 }, PurchaseQueryType: { ALL: 0, CURRENT_ENTITLEMENT: 2 }, WindowScreenMode: { DIALOG_BOX: 0 },
    queryEnvironmentStatus: async () => {},
    isSandboxActivated: async () => { if (sandboxError) throw sandboxError; return sandbox; },
    queryProducts: async () => [{ id: 'monthly', type: 2, price: '¥8', status: 0 }],
    createPurchase: async (_context, params) => { calls.push(['purchase', params]); return { purchaseData: 'sandbox-receipt' }; },
    queryPurchases: async (_context, params) => { requests.push(params); return { purchaseDataList: [] }; },
    finishPurchase: async (_context, params) => { calls.push(['finish', params]); },
    showManagedSubscriptions: async () => { calls.push(['manage']); }
  };
  const authRequests = [];
  const authentication = {
    HuaweiIDProvider: class { createLoginWithHuaweiIDRequest() { return {}; } },
    AuthenticationController: class { async executeRequest(request) {
      authRequests.push(request); if (!account) throw { code: 1001502001 };
      return { state: request.state, data: { openID: account } };
    } }
  };
  const deviceInfo = { sdkApiVersion: 23 };
  const { HuaweiMembershipPlatform } = loadEts('entry/src/main/ets/core/membership/MembershipDevice.ets', {
    '@kit.AccountKit': { authentication }, '@kit.IAPKit': { iap }, '@kit.BasicServicesKit': { deviceInfo },
    '@kit.ArkTS': { util: { generateRandomUUID: () => 'test-state' } },
    '../credentials/HuksCredentialCipher': {}, '../storage/SettingsFile': {}, './MembershipModels': models
  });
  return { platform: new HuaweiMembershipPlatform({}, sandboxOnly), iap, calls, requests, deviceInfo, authRequests,
    sandbox: value => sandbox = value, sandboxError: value => sandboxError = value, account: value => account = value };
}
test('sandbox is checked at every payment, restore, delivery and management boundary', async () => {
  const f = setup(); const plan = { productId: 'monthly', type: 2, price: '¥8' };
  assert.equal((await f.platform.products([plan]))[0].available, true);
  f.sandbox(false);
  for (const action of [() => f.platform.purchase(plan), () => f.platform.restore(async () => {}),
    () => f.platform.finish({ productType: 2, purchaseToken: 't', purchaseOrderId: 'o' }), () => f.platform.manage('group')]) {
    await assert.rejects(action(), /仅用于沙盒测试/);
  }
  assert.equal(f.calls.length, 0); assert.equal(f.requests.length, 0);
  f.sandboxError({ code: 1001860058 }); await assert.rejects(f.platform.purchase(plan), /尚未加入/);
  f.sandboxError(undefined); f.sandbox(true);
  assert.equal(await f.platform.purchase(plan), 'sandbox-receipt'); assert.equal(f.calls.length, 1);
  assert.deepEqual(Object.keys(f.calls[0][1]).sort(), ['productId', 'productType']);
});
test('identity is obtained silently from native Account Kit without tokens or backend login', async () => {
  const f = setup(); assert.equal(await f.platform.account(), 'current-account');
  assert.equal(f.authRequests[0].forceLogin, false); assert.equal(f.authRequests[0].idTokenSignAlgorithm, undefined);
  f.account(''); await assert.rejects(f.platform.account(), error => error.code === 'NO_ACCOUNT');
});
test('production builds reject sandbox before purchase, restore, delivery or management', async () => {
  const f = setup(false), plan = { productId: 'monthly', type: 2 };
  for (const action of [() => f.platform.products([plan]), () => f.platform.purchase(plan),
    () => f.platform.restore(async () => {}), () => f.platform.finish({ productType: 2, purchaseToken: 't', purchaseOrderId: 'o' }),
    () => f.platform.manage('group')]) {
    await assert.rejects(action(), /当前支付环境为沙盒/);
  }
  assert.equal(f.calls.length, 0); assert.equal(f.requests.length, 0);
  f.sandbox(false); await f.platform.purchase(plan); assert.equal(f.calls.length, 1);
});
test('restore requests current subscriptions, includes finished nonrenewing orders, and exhausts pages', async () => {
  const f = setup(); const receipts = [];
  f.iap.queryPurchases = async (_context, params) => {
    f.requests.push(params);
    return params.continuationToken ? { purchaseDataList: ['last'] } : { purchaseDataList: ['first'], continuationToken: 'page-2' };
  };
  await f.platform.restore(async value => receipts.push(value));
  assert.deepEqual(receipts, ['first', 'last', 'first', 'last']);
  assert.deepEqual(f.requests.map(p => [p.productType, p.queryType]), [[2, 2], [2, 2], [3, 0], [3, 0]]);
  f.iap.queryPurchases = async () => ({ purchaseDataList: [], continuationToken: 'same-page' });
  await assert.rejects(f.platform.restore(async () => {}), /尚未同步完成/);
});
test('API 12 omits nonrenewing queries and cannot show a purchasable single month plan', async () => {
  const f = setup(false); f.deviceInfo.sdkApiVersion = 12;
  const plans = await f.platform.products([{ productId: 'month', type: 3 }, { productId: 'monthly', type: 2 }]);
  assert.equal(plans[0].available, false); assert.equal(plans[1].available, true);
  await f.platform.restore(async () => {}); assert.equal(f.requests.length, 1); assert.equal(f.requests[0].productType, 2);
});

test('restore accepts omitted native receipt lists and still follows continuation pages', async () => {
  const f = setup(); const receipts = [];
  f.iap.queryPurchases = async (_context, params) => {
    f.requests.push(params);
    if (params.productType === 3) return {};
    return params.continuationToken ? { purchaseDataList: ['subscription'] } : { continuationToken: 'next' };
  };
  await f.platform.restore(async value => receipts.push(value));
  assert.deepEqual(receipts, ['subscription']);
  assert.deepEqual(f.requests.map(p => [p.productType, p.continuationToken]), [[2, undefined], [2, 'next'], [3, undefined]]);
});

test('older devices cannot fall through from unsupported sandbox detection to real payment', async () => {
  const f = setup(); f.deviceInfo.sdkApiVersion = 22;
  f.iap.isSandboxActivated = async () => { throw new Error('must not call unsupported API'); };
  await assert.rejects(f.platform.purchase({ productId: 'monthly', type: 2 }), /API 23/); assert.equal(f.calls.length, 0);
});
test('acknowledgement is idempotent only for Huawei PURCHASE_FINISHED', async () => {
  const f = setup(), delivery = { productType: 2, purchaseToken: 'token', purchaseOrderId: 'order' };
  f.iap.finishPurchase = async () => { throw { code: 1001860053 }; }; await f.platform.finish(delivery);
  f.iap.finishPurchase = async () => { throw { code: 1001860005 }; }; await assert.rejects(f.platform.finish(delivery));
});
