import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const secretModel = loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets');
const oauth = loadEts('entry/src/main/ets/core/agent/oauth/CodexOAuth.ets', { './OAuthCredential': secretModel }, { setTimeout, clearTimeout });
const token = accountId => 'header.' + Buffer.from(JSON.stringify({ exp: 99999999, 'https://api.openai.com/auth': { chatgpt_account_id: accountId } })).toString('base64url') + '.signature';
const reply = (status, body) => ({ status, body: JSON.stringify(body) });
const tick = async () => { for (let n = 0; n < 20; n++) await Promise.resolve(); };
function harness(responses = []) {
  let now = 1000; const calls = [], waits = [], committed = [], events = []; let pending;
  const transport = { async post(url, body, form, cancellation) {
    calls.push({ url, body, form }); cancellation.check();
    const response = responses.shift(); return typeof response === 'function' ? await response(cancellation) : response;
  } };
  const timer = { wait(ms, cancellation) {
    waits.push(ms); return new Promise((resolve, reject) => {
      const off = cancellation.subscribe(() => reject(Error('cancelled')));
      pending = () => { now += ms; off(); resolve(); };
    });
  } };
  const client = new oauth.CodexOAuth(transport, value => Buffer.from(value, 'base64url').toString(), async (value, active) => {
    assert.equal(active(), true); committed.push(structuredClone(value)); return 'account-codex';
  }, timer, () => now);
  client.subscribe(value => events.push(value));
  return { client, calls, waits, committed, events, advance: async () => { const fn = pending; pending = undefined; fn?.(); await tick(); }, setTime: value => { now = value; } };
}
const device = (interval = 1) => reply(200, { device_auth_id: 'secret-device-id', user_code: 'ABCD-EFGH', interval });
const authorization = () => reply(200, { authorization_code: 'secret-code', code_verifier: 'secret-verifier' });
const credentials = (accountId = 'org-fixture') => reply(200, { access_token: token(accountId), refresh_token: 'secret-refresh', expires_in: 3600 });

test('device code uses fixed upstream exchange, isolated public state, and continues without a UI subscriber', async () => {
  const h = harness([device('1'), reply(403, {}), authorization(), credentials()]);
  const unsubscribe = h.client.subscribe(state => { state.userCode = 'changed'; });
  const initial = await h.client.begin(); unsubscribe();
  assert.equal(initial.status, 'pending'); assert.equal(initial.verificationUri, 'https://auth.openai.com/codex/device');
  assert.equal(h.client.status().userCode, 'ABCD-EFGH');
  assert.equal(JSON.stringify(initial).includes('secret-device-id'), false);
  await h.advance(); assert.equal(h.client.status().status, 'pending');
  await h.advance(); assert.equal(h.client.status().status, 'success');
  assert.equal(h.committed[0].accountId, 'org-fixture'); assert.equal(h.committed[0].refresh, 'secret-refresh');
  const params = new URLSearchParams(h.calls[3].body);
  assert.equal(params.get('redirect_uri'), 'https://auth.openai.com/deviceauth/callback');
  assert.equal(params.get('code_verifier'), 'secret-verifier');
  assert.equal(h.events.some(value => JSON.stringify(value).includes('secret-')), false);
  assert.deepEqual(h.calls.map(value => value.url), [oauth.CODEX_USER_CODE_URL, oauth.CODEX_DEVICE_TOKEN_URL, oauth.CODEX_DEVICE_TOKEN_URL, oauth.CODEX_TOKEN_URL]);
});

test('slow_down grows poll interval, pending waits, and deadline expires without further requests', async () => {
  const h = harness([device(1), reply(400, { error: 'slow_down' }), reply(429, {}), reply(404, {})]);
  await h.client.begin(); await h.advance(); await h.advance();
  assert.deepEqual(h.waits, [1000, 6000, 11000]);
  h.setTime(901000); await h.advance();
  assert.equal(h.client.status().status, 'expired'); assert.equal(h.calls.length, 3);
});

test('cancel aborts wait and ignores late network/exchange results; fresh begin can retry', async () => {
  let resolve;
  const h = harness([device(), () => new Promise(done => { resolve = done; })]);
  await h.client.begin(); await h.advance(); h.client.cancel(); resolve(authorization()); await tick();
  assert.equal(h.client.status().status, 'cancelled'); assert.equal(h.committed.length, 0); assert.equal(h.calls.length, 2);
  const pending = harness([device()]); await pending.client.begin(); pending.client.cancel(); await tick();
  assert.equal(pending.client.status().status, 'cancelled'); assert.equal(pending.calls.length, 1);
});

test('malformed and provider errors never echo raw secrets; denied auth is terminal', async () => {
  for (const response of [reply(500, { error: 'secret-refresh' }), reply(200, { device_auth_id: 'secret-device-id', user_code: 'CODE', interval: -1 })]) {
    const h = harness([response]); const state = await h.client.begin(); assert.equal(state.status, 'error'); assert.equal(JSON.stringify(state).includes('secret'), false);
  }
  const denied = harness([device(), reply(403, { error: 'access_denied' })]); await denied.client.begin(); await denied.advance();
  assert.equal(denied.client.status().status, 'error'); assert.equal(denied.committed.length, 0);
});

test('refresh exchanges only at fixed token endpoint and rejects missing or changed account claims', async () => {
  const h = harness([credentials(), credentials('different'), reply(200, { access_token: 'secret-raw', refresh_token: 'secret-refresh', expires_in: 60 })]);
  const old = { access: token('org-fixture'), refresh: 'refresh-old', expiresAt: 10, accountId: 'org-fixture' };
  const next = await h.client.refresh(old); assert.equal(next.accountId, 'org-fixture');
  assert.equal(new URLSearchParams(h.calls[0].body).get('grant_type'), 'refresh_token');
  await assert.rejects(h.client.refresh(old), /刷新失败/); await assert.rejects(h.client.refresh(old), /刷新失败/);
  assert.equal(h.calls.every(value => value.url === oauth.CODEX_TOKEN_URL), true);
});

test('network polling errors back off and recover instead of clearing a browser login', async () => {
  const h = harness([device(), () => { throw Error('secret transport body'); }, authorization(), credentials()]);
  await h.client.begin(); await h.advance(); assert.equal(h.client.status().status, 'pending'); assert.equal(h.waits[1], 5000);
  await h.advance(); assert.equal(h.client.status().status, 'success');
});

test('device-code UI distinguishes HTTP refusal from safe native transport errors', async () => {
  const http = harness([reply(403, { secret: 'hidden' })]);
  assert.match((await http.client.begin()).message, /HTTP 403/);
  assert.ok(!http.client.status().message.includes('hidden'));
  const network = harness([() => { throw new oauth.OAuthTransportError('无法连接 Codex 登录服务（网络错误 2300060）'); }]);
  assert.match((await network.client.begin()).message, /2300060/);
});

test('refresh separates token rejection, throttling and service failures without exposing bodies or clearing login',async()=>{
 const old={access:token('org-fixture'),refresh:'private-refresh',expiresAt:10,accountId:'org-fixture'};
 for(const status of [400,401,429,503]){
  const h=harness([reply(status,{error:'PRIVATE_UPSTREAM_BODY',refresh_token:old.refresh})]);
  await assert.rejects(h.client.refresh(old),error=>error instanceof oauth.OAuthAuthorizationError&&
   error.status===status&&!error.message.includes('PRIVATE')&&!error.message.includes('private-refresh'));
  assert.equal(old.refresh,'private-refresh');assert.equal(h.committed.length,0);
 }
 const transportError=new oauth.OAuthTransportError('Network request failed');
 const h=harness([()=>{throw transportError;}]);
 await assert.rejects(h.client.refresh(old),error=>error===transportError);
 assert.equal(old.refresh,'private-refresh');
});
