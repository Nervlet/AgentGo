import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
import { MembershipStore } from '../../packages/membership-server/src/store.mjs';
import { MembershipService } from '../../packages/membership-server/src/service.mjs';
import { membershipHttp } from '../../packages/membership-server/src/http.mjs';
import { inject } from '../../packages/membership-server/test/inject.mjs';
import { validateMembershipConfig } from '../../scripts/validate-membership-config.mjs';

const models = loadEts('entry/src/main/ets/core/membership/MembershipModels.ets');
const { MembershipClient } = loadEts('entry/src/main/ets/core/membership/MembershipClient.ets', { './MembershipModels': models });
test('enabled builds require HTTPS legal/API URLs and real Huawei metadata', () => {
  const config = { enabled: true, serverUrl: 'https://billing.agentgo.test', termsUrl: 'https://agentgo.test/terms', privacyUrl: 'https://agentgo.test/privacy' };
  const metadata = [{ name: 'app_id', value: '123' }, { name: 'client_id', value: '456' }];
  assert.doesNotThrow(() => validateMembershipConfig(config, metadata));
  assert.throws(() => validateMembershipConfig(config));
  assert.throws(() => validateMembershipConfig({ ...config, serverUrl: 'http://localhost' }, metadata));
  assert.throws(() => validateMembershipConfig({ ...config, termsUrl: '' }, metadata));
  assert.doesNotThrow(() => validateMembershipConfig({ enabled: false }));
});
function setup(t, enabled = true) {
  let time = Date.UTC(2026, 8, 24), record, offline = false, receipt, purchases = 0, loginWait;
  const config = { appId: 'app', clientId: 'client', packageName: 'com.nervlet.agentgo', environment: 'SANDBOX', monthId: 'month', monthlyId: 'monthly', annualId: 'annual', groupId: 'group' };
  const store = new MembershipStore(':memory:', () => time); t.after(() => store.close());
  const gateway = { identity: async () => 'subject', verify: async value => JSON.parse(value), current: async () => JSON.parse(receipt), finish: async () => {} };
  const server = membershipHttp(new MembershipService(store, gateway, config));
  const transport = { async request(path, token, body) {
    if (offline) throw new Error('网络断开');
    const result = await inject(server, path, { token, body, method: body === undefined ? 'GET' : 'POST' });
    if (result.status !== 200) throw new models.MembershipFailure(result.body.code, result.body.message);
    return result.text;
  } };
  const storage = { load: async () => record, save: async value => { record = value; } };
  const platform = { login: async nonce => { assert.ok(nonce); if (loginWait) await loginWait; return 'test-token'; },
    products: async plans => plans.map(p => ({ ...p, available: true })),
    purchase: async (plan, userId) => { purchases++; receipt = JSON.stringify({ applicationId: 'app', environment: 'SANDBOX',
      productId: plan.productId, productType: '3', purchaseOrderId: 'order', purchaseToken: 'purchase-token',
      developerPayload: userId, purchaseTime: time, signedTime: time, finishStatus: '1' }); return JSON.stringify({ jwsPurchaseOrder: receipt }); },
    restore: async callback => { if (receipt) await callback(JSON.stringify({ jwsPurchaseOrder: receipt })); }, manage: async () => {} };
  const create = () => new MembershipClient({ enabled, serverUrl: 'https://membership.example', termsUrl: '', privacyUrl: '' }, transport, storage, platform, () => time);
  const client = create(); t.after(() => client.dispose());
  return { client, create, store, platform, transport, record: () => record, advance: n => time += n, offline: value => offline = value,
    purchases: () => purchases, waitLogin: promise => loginWait = promise };
}
test('client → HTTP handler → SQLite: Huawei fixture login, trial, purchase, restart and logout', async t => {
  const f = setup(t); await f.client.open(); assert.equal(f.client.view().plans.length, 3);
  assert.throws(() => f.client.assertAccess(), /登录/);
  await f.client.login(); assert.equal(f.client.view().signedIn, true); assert.ok(f.record().token);
  await f.client.trial(); assert.equal(f.client.view().entitlement.source, 'trial'); f.client.assertAccess();
  await f.client.purchase('month'); assert.equal(f.client.view().entitlement.source, 'paid'); assert.equal(f.purchases(), 1);
  const restored = f.create(); t.after(() => restored.dispose()); await restored.resume(); restored.assertAccess();
  assert.equal(restored.view().entitlement.expiresAt, f.client.view().entitlement.expiresAt);
  await restored.logout(); assert.equal(f.record(), undefined); assert.throws(() => restored.assertAccess(), /登录/);
});
test('network error preserves bounded lease but cannot extend it', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial(); f.offline(true);
  f.advance(60_000); await f.client.refresh(); assert.match(f.client.view().error, /网络断开/); f.client.assertAccess();
  f.advance(3 * 86400_000); assert.throws(() => f.client.assertAccess(), /核验/);
});
test('clock rollback invalidates access until server refresh', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial(); f.advance(-10_000);
  assert.throws(() => f.client.assertAccess(), /时间已变化/); assert.equal(f.client.view().entitlement, undefined);
  await f.client.refresh(); f.client.assertAccess();
});
test('double tap login or buy is serialized; cancelled payment does not show an error', async t => {
  const f = setup(t); let release; f.waitLogin(new Promise(resolve => release = resolve));
  const first = f.client.login(); await Promise.resolve(); await Promise.resolve();
  await f.client.login(); release(); await first;
  await f.client.open(); await f.client.trial();
  await Promise.all([f.client.purchase('month'), f.client.purchase('month')]); assert.equal(f.purchases(), 1);
  f.advance(32 * 86400_000); await f.client.refresh();
  await f.client.login();
  f.platform.purchase = async () => { throw new models.MembershipFailure('CANCELLED', 'cancel'); };
  await f.client.purchase('month'); assert.equal(f.client.view().error, ''); assert.equal(f.client.view().busy, false);
});
test('revoked session clears persisted login and blocks new work', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial(); f.store.logout(f.record().token);
  await f.client.refresh(); assert.equal(f.client.view().signedIn, false); assert.equal(f.record(), undefined);
  assert.throws(() => f.client.assertAccess(), /登录/);
});
test('unconfigured edition is explicit, does not call Huawei and preserves current use', async t => {
  const f = setup(t, false); f.platform.login = async () => { throw new Error('must not run'); };
  await f.client.open(); await f.client.login(); assert.equal(f.client.view().configured, false); f.client.assertAccess();
  assert.equal(f.client.view().error, ''); assert.equal(f.record(), undefined);
});
test('disposing while login is pending cannot write a late session', async t => {
  const f = setup(t); let release; f.waitLogin(new Promise(resolve => release = resolve));
  const pending = f.client.login(); await Promise.resolve(); await Promise.resolve();
  f.client.dispose(); release(); await pending; assert.equal(f.record(), undefined);
  assert.equal(f.store.db.prepare('SELECT count(*) AS n FROM sessions').get().n, 0);
});
test('membership settings route survives narrow/wide transitions', () => {
  const nav = loadEts('entry/src/main/ets/features/settings/model/SettingsNavigation.ets');
  const pages = ['overview', 'membership'];
  assert.equal(nav.settingsCategory(pages), 'membership'); assert.equal(nav.settingsRootDetail(pages), true);
  assert.deepEqual(Array.from(nav.adaptSettingsPages(pages, 320)), pages);
  assert.deepEqual(Array.from(nav.adaptSettingsPages(pages, 1000)), pages);
  assert.equal(nav.settingsUseSplit(320), false); assert.equal(nav.settingsUseSplit(1000), true);
});

test('encrypted storage cache survives offline restart without Huawei IAP', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial();
  const end = f.client.view().entitlement.expiresAt;
  f.platform.restore = async () => { throw new Error('IAP unavailable'); };
  f.offline(true); f.advance(25 * 3600_000);
  const restarted = f.create(); t.after(() => restarted.dispose());
  await restarted.resume(); restarted.assertAccess();
  assert.equal(restarted.view().entitlement.expiresAt, end);
  assert.match(restarted.view().error, /网络断开/);
  f.advance(47 * 3600_000); assert.throws(() => restarted.assertAccess(), /核验/);
});
test('foreground uses entitlement refresh, throttles switches and never restores IAP', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial();
  let requests = 0; const request = f.transport.request;
  f.transport.request = async (...args) => { requests++; return request(...args); };
  f.platform.restore = async () => { throw new Error('must not call IAP'); };
  await f.client.resume(); await f.client.resume(); assert.equal(requests, 0);
  f.advance(86400_000 - 1); await f.client.resume(); assert.equal(requests, 0);
  f.advance(1); await f.client.resume(); assert.equal(requests, 1);
  assert.equal(f.client.view().error, ''); f.client.assertAccess();
  f.offline(true); f.advance(86400_000); await f.client.resume(); await f.client.resume();
  assert.equal(requests, 2);
});
test('cache never authorizes beyond trial expiry or after clock rollback on restart', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial();
  f.advance(7 * 86400_000 - 1000); await f.client.refresh();
  assert.equal(f.client.view().entitlement.validUntil, f.client.view().entitlement.expiresAt);
  f.offline(true); f.advance(2000);
  const expired = f.create(); t.after(() => expired.dispose()); await expired.resume();
  assert.throws(() => expired.assertAccess(), /核验/);
  f.advance(-10000); const rollback = f.create(); t.after(() => rollback.dispose());
  await rollback.resume(); assert.throws(() => rollback.assertAccess(), /核验/);
});

test('manual verification ignores daily refresh interval', async t => {
  const f = setup(t); await f.client.login(); await f.client.trial();
  f.store.logout(f.record().token);
  await f.client.open(true);
  assert.equal(f.client.view().signedIn, false);
  assert.throws(() => f.client.assertAccess(), /登录/);
});
