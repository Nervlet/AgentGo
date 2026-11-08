import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

function harness(reply = {}) {
  let request, closed = 0, cancelled = 0, now = 100000;
  const requests = [];
  const replies = Array.isArray(reply) ? reply : [reply];
  const session = {
    async fetch(value) {
      request = value; requests.push(value);
      const reply = replies[requests.length - 1] ?? {};
      now += reply.elapsed ?? 0;
      if (reply.error) throw reply.error;
      const payload = Buffer.from(reply.content ?? 'proxies:\n  - name: node');
      let offset = 0;
      for (const size of reply.chunks ?? [payload.length]) {
        const data = new Uint8Array(size); data.set(payload.subarray(offset, offset + size)); offset += size;
        value.options.tracing.httpEventsHandler.onDataReceive(data.buffer);
        if (cancelled) throw new Error('cancelled URL https://sub.example/private-token');
      }
      return { statusCode: reply.status ?? 200, headers: reply.headers ?? {}, body: undefined, toString: () => { throw Error('RCP streaming response has no body'); } };
    },
    cancel() { cancelled++; }, close() { closed++; }
  };
  class Request {
    constructor(address, method, headers, _body, _cookies, _ranges, options) {
      this.address = address; this.method = method; this.headers = headers; this.options = options;
    }
  }
  const { fetchProxySubscription } = loadEts('entry/src/main/ets/core/network/NetworkProxySubscription.ets', {
    '@kit.RemoteCommunicationKit': { rcp: { createSession: () => session, Request } },
    './NetworkProxyModels': loadEts('entry/src/main/ets/core/network/NetworkProxyModels.ets', { '@kit.ArkTS': { url: { URL: { parseURL: (value, base) => new URL(value, base) } } } }),
    '@kit.ArkTS': { url: { URL: { parseURL: (value, base) => new URL(value, base) } }, util: { TextDecoder: class { decodeToString(bytes) { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); } } } }
  }, { Date: class extends Date { static now() { return now; } } });
  return { fetch: proxy => fetchProxySubscription('https://sub.example/private-token', proxy ?? 'no-proxy'),
    get request() { return request; }, get requests() { return requests; }, get closed() { return closed; }, get cancelled() { return cancelled; } };
}

test('subscription fetch uses chosen app proxy, bounded timeouts, system trust and no automatic redirects or verbose trace', async () => {
  const proxy = { url: 'http://127.0.0.1:3456' }, h = harness();
  assert.equal(await h.fetch(proxy), 'proxies:\n  - name: node');
  assert.equal(h.request.options.proxy, proxy);
  assert.equal(h.request.method, 'GET');
  assert.equal(h.request.headers['User-Agent'], 'clash.meta');
  assert.equal(h.request.options.transfer.autoRedirect, false);
  assert.equal(h.request.options.security.remoteValidation, 'system');
  assert.equal(h.request.options.tracing.verbose, false);
  assert.ok(h.request.options.transfer.timeout.connectMs > 0 && h.request.options.transfer.timeout.transferMs <= 45000);
  assert.equal(h.closed, 1);
});

test('subscription fetch rejects redirects without a location, non-200 results and empty bodies and always releases session', async () => {
  for (const [reply, message] of [[{ status: 302 }, /跳转/], [{ status: 401 }, /HTTP 401/], [{ content: ' \n\t ' }, /为空/]]) {
    const h = harness(reply); await assert.rejects(h.fetch(), message); assert.equal(h.closed, 1);
  }
});

test('subscription fetch enforces streaming and decoded UTF-8 limits without exposing subscription secrets', async () => {
  const exact = harness({ content: '🌏'.repeat(512 * 1024 / 4), chunks: [512 * 1024] });
  assert.equal(Buffer.byteLength(await exact.fetch()), 512 * 1024); assert.equal(exact.cancelled, 0); assert.equal(exact.closed, 1);
  const stream = harness({ chunks: [256 * 1024, 256 * 1024 + 1] });
  await assert.rejects(stream.fetch(), /512 KiB/); assert.equal(stream.cancelled, 1); assert.equal(stream.closed, 1);
  const decoded = harness({ content: '中'.repeat(Math.floor(512 * 1024 / 3) + 1) });
  await assert.rejects(decoded.fetch(), /512 KiB/); assert.equal(decoded.closed, 1);
  const secret = harness({ error: new Error('TLS failed at https://sub.example/private-token') });
  await assert.rejects(secret.fetch(), error => error.message.includes('无法下载') && !error.message.includes('private-token'));
  assert.equal(secret.closed, 1);
});

test('subscription errors expose only numeric transport codes', async () => {
  for (const code of [2300060, 'private-token']) {
    const h = harness({ error: Object.assign(new Error('private-token'), { code }) });
    await assert.rejects(h.fetch(), e => !e.message.includes('private-token') && (typeof code !== 'number' || e.message.includes(String(code))));
  }
});

test('subscription streaming preserves UTF-8 split across response chunks', async () => {
  const content = 'proxies: 日本节点 🌏';
  const h = harness({ content, chunks: Array(Buffer.byteLength(content)).fill(1) });
  assert.equal(await h.fetch(), content);
});

test('follows five same-origin HTTPS redirects and discards intermediate response bodies', async () => {
  const locations = ['/one', 'two', '?new=token', 'https://SUB.EXAMPLE:443/three', '//sub.example/final'];
  const h = harness([...locations.map((location, index) => ({ status: [301,302,303,307,308][index], headers: { Location: location }, content: 'redirect body' })), { content: 'proxies: final' }]);
  assert.equal(await h.fetch(), 'proxies: final');
  assert.deepEqual(h.requests.map(r => r.address), ['https://sub.example/private-token', 'https://sub.example/one', 'https://sub.example/two', 'https://sub.example/two?new=token', 'https://sub.example/three', 'https://sub.example/final']);
  assert.ok(h.requests.every(r => r.options.proxy === 'no-proxy' && r.options.security.remoteValidation === 'system' && !r.options.transfer.autoRedirect));
  assert.equal(h.closed, 1);
});

test('rejects cross-origin, HTTP, credentials, fragments and ambiguous locations before sending another request', async () => {
  for (const location of ['https://other.example/private-token','//other.example/private-token','http://sub.example/private-token', 'https://sub.example:444/private-token', 'https://user:private-token@sub.example/final', 'https://@sub.example/final', '/final#private-token', '/final\n', '\\other.example', 'https:////other.example/']) {
    const h = harness({ status: 302, headers: { location } });
    await assert.rejects(h.fetch(), e => /跳转/.test(e.message) && !e.message.includes('private-token'));
    assert.equal(h.requests.length, 1, location); assert.equal(h.closed, 1);
  }
  for (const headers of [{ location: ['/one','/two'] }, { location: '/one', Location: '/two' }]) {
    const h = harness({ status: 302, headers }); await assert.rejects(h.fetch(), /跳转/); assert.equal(h.requests.length, 1);
  }
});

test('rejects loops and a sixth redirect without making a seventh request', async () => {
  const loop = harness({ status: 302, headers: { location: '/private-token' } });
  await assert.rejects(loop.fetch(), /循环/); assert.equal(loop.requests.length, 1);
  const h = harness(Array.from({length: 6}, (_, index) => ({status: 302, headers: { location: '/step' + index }})));
  await assert.rejects(h.fetch(), /5/); assert.equal(h.requests.length, 6); assert.equal(h.closed, 1);
});

test('does not accept login pages, HTTP errors or TLS failures after a redirect', async () => {
  for (const reply of [{status: 403}, {headers: {'content-type':'text/html; charset=utf-8'}, content: 'login'}, {content:'\n<!DOCTYPE html><html>login</html>'}, {content:' <HTML>login'}, {error:Object.assign(Error('private-token'),{code:1007900060})}]) {
    const h = harness([{status:302,headers:{location:'/final'}},reply]);
    await assert.rejects(h.fetch(), e => !e.message.includes('private-token'));
    assert.equal(h.requests.length, 2); assert.equal(h.closed, 1);
  }
});

test('does not expose a transport error that mimics the localized subscription prefix', async () => {
  const h = harness({ error: new Error('订阅 private-token') });
  await assert.rejects(h.fetch(), e => !e.message.includes('private-token'));
});

test('redirects share one download deadline instead of restarting the timeout', async () => {
  const h = harness([{ status:302, headers:{location:'/one'}, elapsed:10000 }, { status:302, headers:{location:'/two'}, elapsed:10000 }, {content:'proxies: final'}]);
  await h.fetch();
  assert.deepEqual(h.requests.map(r=>r.options.transfer.timeout.transferMs),[45000,35000,25000]);
  const expired = harness({status:302,headers:{location:'/one'},elapsed:45000});
  await assert.rejects(expired.fetch(),/超时/);assert.equal(expired.requests.length,1);assert.equal(expired.closed,1);
});
