import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const secretModel = loadEts('entry/src/main/ets/core/agent/oauth/OAuthCredential.ets');
const oauth = loadEts('entry/src/main/ets/core/agent/oauth/CodexOAuth.ets', { './OAuthCredential': secretModel }, { setTimeout, clearTimeout });
function harness() {
  const requests = []; let acquired = 0, released = 0, closed = 0, cancelled = 0;
  let fetchAction = async () => ({ statusCode: 200, toString: () => '{"ok":true}' });
  class Request { constructor(...args) { this.args = args; requests.push(this); } }
  const session = { fetch: async request => {
    const response = await fetchAction(request);
    const data = new TextEncoder().encode(response.toString());
    // Real RCP consumes the body through this callback, leaving no Response.body.
    for (const byte of data) request.args[6].tracing.httpEventsHandler.onDataReceive(Uint8Array.of(byte).buffer);
    return { statusCode: response.statusCode, body: undefined, toString: () => { throw Error('RCP streaming response has no body'); } };
  }, cancel: () => { cancelled++; }, close: () => { closed++; } };
  const { NativeOAuthTransport } = loadEts('entry/src/main/ets/core/agent/oauth/NativeOAuthTransport.ets', {
    '@kit.RemoteCommunicationKit': { rcp: { Request, createSession: () => session } },
    '@kit.ArkTS': { util: { TextEncoder: class { encodeInto(value) { return new TextEncoder().encode(value); } }, TextDecoder: class { decodeToString(bytes) { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); } } } },
    '../../network/NetworkProxyRuntime': { NetworkProxyRuntime: { acquireLocal: async () => {
      acquired++; return { proxy: { url: 'http://127.0.0.1:1234' }, release: () => { released++; } };
    } } }, './CodexOAuth': oauth
  });
  return { transport: new NativeOAuthTransport(), requests, counts: () => ({ acquired, released, closed, cancelled }), fetch: fn => { fetchAction = fn; } };
}
test('OAuth goes through a native proxy lease and exact HTTPS endpoints without redirects or verbose tracing', async () => {
  const h = harness(); const response = await h.transport.post(oauth.CODEX_TOKEN_URL, 'refresh_token=secret', true, new oauth.OAuthCancellation());
  assert.equal(response.status, 200); const args = h.requests[0].args;
  assert.equal(args[0], 'https://auth.openai.com/oauth/token'); assert.equal(args[1], 'POST');
  assert.equal(args[6].transfer.autoRedirect, false); assert.equal(args[6].tracing.verbose, false);
  assert.equal(args[6].proxy.url, 'http://127.0.0.1:1234');
  assert.deepEqual(h.counts(), { acquired: 1, released: 1, closed: 1, cancelled: 0 });
  for (const address of ['http://auth.openai.com/oauth/token', oauth.CODEX_TOKEN_URL + '?access=secret', 'https://auth.openai.com.evil.test/oauth/token'])
    await assert.rejects(h.transport.post(address, '', true, new oauth.OAuthCancellation()), /请求无效/);
  assert.equal(h.requests.length, 1);
});
test('redirects, oversized bodies and raw native failures stay generic and always release the proxy lease', async () => {
  const h = harness();
  for (const action of [async () => ({ statusCode: 302, toString: () => 'secret-location' }),
    async () => { throw Error('secret-refresh in native exception'); },
    async request => { request.args[6].tracing.httpEventsHandler.onDataReceive(new ArrayBuffer(128 * 1024 + 1)); return { statusCode: 200, toString: () => '{}' }; }]) {
    h.fetch(action); await assert.rejects(h.transport.post(oauth.CODEX_TOKEN_URL, 'secret', true, new oauth.OAuthCancellation()),
      error => !error.message.includes('secret') && /无法连接/.test(error.message));
  }
  assert.equal(h.counts().released, 3); assert.equal(h.counts().closed, 3); assert.equal(h.counts().cancelled, 1);
});
test('explicit login cancellation cancels native transfer and never returns a late token body', async () => {
  const h = harness(), cancellation = new oauth.OAuthCancellation(); let finish;
  h.fetch(() => new Promise(resolve => { finish = resolve; }));
  const pending = h.transport.post(oauth.CODEX_TOKEN_URL, 'secret', true, cancellation);
  for (let i = 0; i < 10; i++) await Promise.resolve();
  cancellation.cancel(); finish({ statusCode: 200, toString: () => 'secret-access' });
  await assert.rejects(pending, /已取消/);
  assert.equal(h.counts().cancelled, 1); assert.equal(h.counts().released, 1); assert.equal(h.counts().closed, 1);
});

test('native OAuth errors preserve numeric diagnostics without leaking raw failures', async () => {
  const h = harness();
  h.fetch(async () => { throw Object.assign(Error('secret refresh token'), { code: 2300060 }); });
  await assert.rejects(h.transport.post(oauth.CODEX_USER_CODE_URL, '{}', false, new oauth.OAuthCancellation()),
    e => e instanceof oauth.OAuthTransportError && e.message.includes('2300060') && !e.message.includes('secret'));
});

test('OAuth reads streamed JSON with multi-byte characters across chunk boundaries', async () => {
 const h = harness(); const body = JSON.stringify({ user_code: 'ABCD', note: '日本 🌏' });
 h.fetch(async () => ({statusCode:200, toString: () => body}));
 const response = await h.transport.post(oauth.CODEX_USER_CODE_URL, '{}', false, new oauth.OAuthCancellation());
 assert.equal(response.body, body);
});

test('ChatGPT GET transport sends access tokens only to the exact model directory',async()=>{
 const h=harness(),cancel=new oauth.OAuthCancellation();
 await h.transport.get('https://api.openai.com/v1/models',cancel,'fixture-access');
 assert.equal(h.requests[0].args[1],'GET');assert.equal(h.requests[0].args[2].Authorization,'Bearer fixture-access');
 await h.transport.get('https://auth.openai.com/.well-known/jwks.json',cancel);assert.equal(h.requests[1].args[2].Authorization,undefined);
 for(const url of ['https://api.openai.com/v1/models?x=1','https://auth.openai.com/.well-known/jwks.json','https://evil.test/models'])await assert.rejects(h.transport.get(url,cancel,'fixture-access'));
 assert.equal(h.requests.length,2);
});
