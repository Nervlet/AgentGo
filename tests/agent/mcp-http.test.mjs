import test from 'node:test';
import assert from 'node:assert/strict';
import { loadEts } from '../helpers/ets-loader.mjs';
const packet = { kind: 'mcp.http', id: 'run-http-mcp-server-1', taskId: 'task', runId: 'run', serverId: 'server', expectedRevision: 'rev', url: 'https://mcp.test/api', method: 'POST', body: '{}', headers: { authorization: 'must-not-forward', Cookie: 'must-not-forward', 'MCP-Session-ID': 'session' } };
const bytes = text => new TextEncoder().encode(text).buffer;
function harness(fetcher, acquire = async () => ({ release() {} })) {
  const sent = [], requests = []; let closed = 0, cancelled = 0;
  class Request { constructor(url, method, headers, body, _a, _b, options) { Object.assign(this, { url, method, headers, body, options }); } }
  const session = { fetch: async r => { requests.push(r); return fetcher(r.options.tracing.httpEventsHandler); }, cancel() { cancelled++; }, close() { closed++; } };
  const { McpHttp } = loadEts('entry/src/main/ets/core/mcp/McpHttp.ets', {
    '@kit.RemoteCommunicationKit': { rcp: { Request, createSession: () => session } },
    '@kit.ArkTS': { util: { Base64Helper: class { encodeToStringSync(v) { return Buffer.from(v).toString('base64'); } } } },
    './McpService': { McpService: { manager: () => ({ connection: async () => ({ url: packet.url, revision: 'rev', enabled: true, token: 'native-mcp-secret' }) }) } },
    '../network/NetworkProxyRuntime': { NetworkProxyRuntime: { acquireLocal: acquire } }
  });
  return { http: new McpHttp(), sent, requests, counts: () => ({ closed, cancelled }), send: value => sent.push(value) };
}
test('MCP native transport binds token to saved URL and revision, strips untrusted headers and follows no redirects', async () => {
  const h = harness(async e => { e.onStatusCodeReceive(200); e.onHeaderReceive({ 'content-type': 'application/json', 'set-cookie': 'private' }); e.onDataReceive(bytes('{"ok":true}')); return { statusCode: 200 }; });
  await h.http.request(packet, h.send, () => true);
  assert.equal(h.requests[0].headers.Authorization, 'Bearer native-mcp-secret'); assert.equal(h.requests[0].headers.authorization, undefined); assert.equal(h.requests[0].headers.Cookie, undefined);
  assert.equal(h.requests[0].headers['MCP-Session-ID'], 'session'); assert.equal(h.requests[0].options.transfer.autoRedirect, false);
  assert.ok(!JSON.stringify(h.sent).includes('secret')); assert.ok(!JSON.stringify(h.sent).includes('private'));
  for (const change of [{ url: 'https://evil.test' }, { expectedRevision: 'stale' }, { method: 'PUT' }]) {
    await h.http.request({ ...packet, ...change }, h.send, () => true); assert.equal(h.sent.at(-1).kind, 'http.error');
  }
  assert.equal(h.requests.length, 1);
});
test('MCP proxy negotiation cannot expose an authentication error body or redirect response', async () => {
  for (const status of [302, 401, 403, 500]) {
    const h = harness(async e => { e.onStatusCodeReceive(200); e.onHeaderReceive({}); e.onHeaderReceive({ 'content-type': 'application/json' }); e.onDataReceive(bytes('native-mcp-secret')); return { statusCode: status }; });
    await h.http.request(packet, h.send, () => true); assert.equal(h.sent.length, 1); assert.equal(h.sent[0].kind, 'http.error'); assert.ok(!JSON.stringify(h.sent).includes('secret'));
  }
});
test('MCP stop while proxy starts never dispatches a request and releases the native lease', async () => {
  let release, released = 0; const h = harness(async () => ({ statusCode: 200 }), () => new Promise(resolve => { release = resolve; }));
  const pending = h.http.request(packet, h.send, () => true); await new Promise(r => setImmediate(r));
  h.http.cancelRun('run'); release({ release() { released++; } }); await pending;
  assert.equal(h.requests.length, 0); assert.equal(h.sent.length, 0); assert.equal(released, 1); assert.deepEqual(h.counts(), { cancelled: 1, closed: 1 });
});
