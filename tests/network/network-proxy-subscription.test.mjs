import { test } from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';

function harness(reply = {}) {
  let request, closed = 0, cancelled = 0;
  const session = {
    async fetch(value) {
      request = value;
      if (reply.error) throw reply.error;
      const payload = Buffer.from(reply.content ?? 'proxies:\n  - name: node');
      let offset = 0;
      for (const size of reply.chunks ?? [payload.length]) {
        const data = new Uint8Array(size); data.set(payload.subarray(offset, offset + size)); offset += size;
        value.options.tracing.httpEventsHandler.onDataReceive(data.buffer);
        if (cancelled) throw new Error('cancelled URL https://sub.example/private-token');
      }
      return { statusCode: reply.status ?? 200, body: undefined, toString: () => { throw Error('RCP streaming response has no body'); } };
    },
    cancel() { cancelled++; }, close() { closed++; }
  };
  class Request {
    constructor(address, method, headers, _body, _cookies, _ranges, options) {
      this.address = address; this.method = method; this.headers = headers; this.options = options;
    }
  }
  class Encoder { encodeInto(text) { return Uint8Array.from(Buffer.from(text)); } }
  const { fetchProxySubscription } = loadEts('entry/src/main/ets/core/network/NetworkProxySubscription.ets', {
    '@kit.RemoteCommunicationKit': { rcp: { createSession: () => session, Request } },
    '@kit.ArkTS': { util: { TextEncoder: Encoder, TextDecoder: class { decodeToString(bytes) { return new TextDecoder('utf-8', { fatal: true }).decode(bytes); } } } }
  });
  return { fetch: proxy => fetchProxySubscription('https://sub.example/private-token', proxy ?? 'no-proxy'),
    get request() { return request; }, get closed() { return closed; }, get cancelled() { return cancelled; } };
}

test('subscription fetch uses chosen app proxy, bounded timeouts and no redirects or verbose trace', async () => {
  const proxy = { url: 'http://127.0.0.1:3456' }, h = harness();
  assert.equal(await h.fetch(proxy), 'proxies:\n  - name: node');
  assert.equal(h.request.options.proxy, proxy);
  assert.equal(h.request.method, 'GET');
  assert.equal(h.request.headers['User-Agent'], 'clash.meta');
  assert.equal(h.request.options.transfer.autoRedirect, false);
  assert.equal(h.request.options.tracing.verbose, false);
  assert.ok(h.request.options.transfer.timeout.connectMs > 0 && h.request.options.transfer.timeout.transferMs <= 45000);
  assert.equal(h.closed, 1);
});

test('subscription fetch rejects redirects, non-200 results and empty bodies and always releases session', async () => {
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
