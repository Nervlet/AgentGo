import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

const models = loadEts('entry/src/main/ets/core/membership/MembershipModels.ets');
test('sandbox build blocks payment after account changes and never falls back to real purchases', async () => {
  let sandbox = true, purchases = 0, sandboxError;
  const iap = {
    IAPErrorCode: {},
    ProductStatus: { VALID: 0 },
    queryEnvironmentStatus: async () => {},
    isSandboxActivated: async () => { if (sandboxError) throw sandboxError; return sandbox; },
    queryProducts: async () => [{ id: 'monthly', type: 2, price: '¥8', status: 0 }],
    createPurchase: async () => { purchases++; return { purchaseData: 'sandbox-receipt' }; }
  };
  const { HuaweiMembershipPlatform } = loadEts('entry/src/main/ets/core/membership/MembershipDevice.ets', {
    '@kit.AccountKit': {}, '@kit.IAPKit': { iap }, '@kit.NetworkKit': {},
    '@kit.BasicServicesKit': { deviceInfo: { sdkApiVersion: 23 } }, '@kit.ArkTS': {},
    '../credentials/HuksCredentialCipher': {}, '../storage/SettingsFile': {}, './MembershipModels': models
  });
  const platform = new HuaweiMembershipPlatform({}, true);
  const plan = { productId: 'monthly', type: 2, price: '¥8' };
  assert.equal((await platform.products([plan]))[0].available, true);
  sandbox = false;
  await assert.rejects(platform.purchase(plan, 'test-user'), /仅用于沙盒测试/);
  assert.equal(purchases, 0);
  sandboxError = { code: 1001860058 };
  await assert.rejects(platform.purchase(plan, 'test-user'), /尚未加入/);
  assert.equal(purchases, 0);
  sandboxError = undefined; sandbox = true;
  assert.equal(await platform.purchase(plan, 'test-user'), 'sandbox-receipt');
  assert.equal(purchases, 1);
});
