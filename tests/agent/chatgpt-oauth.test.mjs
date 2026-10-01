import test from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync, createPublicKey, sign, verify } from 'node:crypto';
import { loadEts } from '../helpers/ets-loader.mjs';
const base = 'entry/src/main/ets/core/agent/oauth/';
const credentials = loadEts(base + 'OAuthCredential.ets');
const codex = loadEts(base + 'CodexOAuth.ets', { './OAuthCredential': credentials }, { setTimeout, clearTimeout });
const { ChatGptOAuth, chatGptCallbackFields } = loadEts(base + 'ChatGptOAuth.ets', { './OAuthCredential': credentials, './CodexOAuth': codex });
const { rsaSpki, validateChatGptClaims } = loadEts(base + 'ChatGptIdentity.ets');
const hostId = 'urn:uuid:11111111-1111-4111-8111-111111111111';
const token = () => ({ access_token: 'fixture-access', refresh_token: 'fixture-refresh', id_token: 'header.claims.signature', expires_in: 3600, token_type: 'Bearer', scope: 'openid offline_access resource.invoke chatgpt.tokens.use.direct' });
function harness() {
  let callback, sequence = 0; const calls = [], saved = [], verified = [];
  const h = { closed: 0, response: token(), modelBody: { models: [{ slug: 'gpt-5.4', visibility: 'list' }, { slug: 'private', visibility: 'hidden' }] } };
  const platform = { hostId: () => hostId, random: () => 'random-' + ++sequence, challenge: async v => 'sha256-' + v,
    listen: async (_state, cancellation) => ({ redirectUri: 'http://127.0.0.1:31415/auth/callback', result: new Promise((resolve, reject) => { callback = resolve; cancellation.subscribe(() => reject(Error('cancelled'))); }), close: () => { h.closed++; } }),
    verify: async (...args) => { verified.push(args); return { subject: 'user-fixture', accountId: 'siwc-fixture' }; } };
  const transport = { post: async (url, body, form) => { calls.push({ url, body: new URLSearchParams(body), form }); return { status: 200, body: JSON.stringify(h.response) }; },
    get: async (url, _c, access) => { assert.equal(url, 'https://api.openai.com/v1/models'); assert.equal(access, h.response.access_token); return { status: 200, body: typeof h.modelBody === 'string' ? h.modelBody : JSON.stringify(h.modelBody) }; } };
  const flow = new ChatGptOAuth(transport, platform, async (value, active) => { assert.equal(active(), true); saved.push(structuredClone(value)); return 'account-fixture'; });
  return Object.assign(h, { flow, calls, saved, verified, platform, callback: value => callback(value), finish: async extra => {
    const address = new URL(flow.status().verificationUri);
    callback('http://127.0.0.1:31415/auth/callback?' + new URLSearchParams({ state: address.searchParams.get('state'), code: 'auth-code', client_id: 'issued_client', ...extra }));
    for (let i = 0; i < 30; i++) await Promise.resolve();
    return flow.status();
  } });
}
test('ChatGPT registers a public client with PKCE, validates identity, and stores only permitted models', async () => {
  const h = harness(); const state = await h.flow.begin(); const url = new URL(state.verificationUri);
  assert.equal(url.origin, 'https://auth.openai.com'); assert.equal(url.searchParams.get('client_id'), 'dynamic_agent_client');
  assert.equal(url.searchParams.get('ext_agent_host_id'), hostId); assert.equal(url.searchParams.get('code_challenge_method'), 'S256');
  assert.equal((await h.finish()).status, 'success'); assert.equal(h.closed, 1);
  assert.equal(h.calls[0].body.get('client_id'), 'issued_client'); assert.equal(h.calls[0].body.get('redirect_uri'), 'http://127.0.0.1:31415/auth/callback');
  assert.equal(h.calls[0].body.get('code_verifier'), 'random-3'); assert.equal(h.calls[0].body.has('client_secret'), false);
  assert.equal(h.verified[0][2], url.searchParams.get('nonce')); assert.deepEqual(h.saved[0].chatgpt.modelIds, ['gpt-5.4']);
  assert.equal(JSON.stringify(h.flow.status()).includes('fixture-access'), false);
  const previous = h.saved[0]; const returning = new URL((await h.flow.begin(previous)).verificationUri);
  assert.equal(returning.searchParams.get('client_id'), 'issued_client'); assert.equal(returning.searchParams.get('id_token_hint'), previous.chatgpt.idToken);
  assert.equal(returning.searchParams.has('agent_name_hint'), false); h.flow.cancel();
});
test('callback substitution, cancellation, missing consent, and malformed catalogs never commit an account', async () => {
  for (const extra of [{ state: 'wrong' }, { client_id: 'dynamic_agent_client' }, { error: 'access_denied' }]) {
    const h = harness(); await h.flow.begin(); assert.equal((await h.finish(extra)).status, 'error'); assert.equal(h.saved.length, 0);
  }
  const h = harness(); await h.flow.begin(); h.flow.cancel(); await new Promise(r => setImmediate(r)); assert.equal(h.saved.length, 0); assert.equal(h.closed, 1);
  for (const invalid of ['scope', 'models']) {
    const h = harness(); if (invalid === 'scope') h.response.scope = 'openid'; else h.modelBody = 'malformed-private-value';
    await h.flow.begin(); const result = await h.finish(); assert.equal(result.status, 'error'); assert.equal(h.saved.length, 0); assert.ok(!result.message.includes('private-value'));
  }
  assert.throws(() => chatGptCallbackFields('http://localhost/cb?state=s&state=s', 'http://localhost/cb', 's'), /重复/);
});
test('ChatGPT refresh rotates credentials, preserves the registered client, and refuses other devices', async () => {
  const h = harness(); await h.flow.begin(); await h.finish(); const previous = h.saved[0];
  h.response.access_token = 'rotated-access'; h.response.refresh_token = 'rotated-refresh'; delete h.response.id_token; delete h.response.scope;
  const refreshed = await h.flow.refresh(previous);
  assert.equal(refreshed.access, 'rotated-access'); assert.equal(refreshed.refresh, 'rotated-refresh'); assert.equal(refreshed.chatgpt.idToken, previous.chatgpt.idToken);
  assert.equal(previous.access, 'fixture-access'); assert.equal(h.calls.at(-1).body.get('grant_type'), 'refresh_token');
  assert.equal(h.calls.at(-1).body.get('client_id'), 'issued_client');
  h.platform.hostId = () => 'urn:uuid:22222222-2222-4222-8222-222222222222';
  await assert.rejects(() => h.flow.refresh(previous), /不属于此设备/);
});
test('OIDC verification rejects wrong issuer/audience/nonce/expiry and RSA conversion verifies a real signature', () => {
  const now = Date.now(), claims = { iss: 'https://auth.openai.com', aud: 'issued_client', nonce: 'nonce', exp: Math.floor(now / 1000) + 300, sub: 'user' };
  validateChatGptClaims(claims, 'issued_client', 'nonce', now);
  for (const change of [{ iss: 'https://other.test' }, { aud: 'other' }, { nonce: 'other' }, { exp: 0 }, { aud: ['issued_client', 'other'] }, { azp: 'other' }, { sub: '' }])
    assert.throws(() => validateChatGptClaims({ ...claims, ...change }, 'issued_client', 'nonce', now));
  const { privateKey, publicKey } = generateKeyPairSync('rsa', { modulusLength: 2048 }); const jwk = publicKey.export({ format: 'jwk' });
  const key = createPublicKey({ key: Buffer.from(rsaSpki(Buffer.from(jwk.n, 'base64url'), Buffer.from(jwk.e, 'base64url'))), format: 'der', type: 'spki' });
  const message = Buffer.from('header.claims'); assert.equal(verify('RSA-SHA256', message, key, sign('RSA-SHA256', message, privateKey)), true);
});
