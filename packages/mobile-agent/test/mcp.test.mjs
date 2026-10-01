import test from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { createPhoneMcp } from '../src/mcp.mjs';

test('phone MCP uses the installed Pi client to initialize, discover and call over the native bridge', { timeout: 10000 }, async t => {
  const requests = [], packets = [];
  const server = http.createServer(async (req, res) => {
    if (req.method !== 'POST') { res.writeHead(405); res.end(); return; }
    let body = ''; for await (const chunk of req) body += chunk;
    const message = JSON.parse(body); requests.push(message);
    if (!message.id) { res.writeHead(202); res.end(); return; }
    const result = message.method === 'initialize' ? { protocolVersion: '2025-03-26', capabilities: { tools: {} }, serverInfo: { name: 'fixture', version: '1' } } : message.method === 'tools/list' ?
      { tools: [{ name: 'echo', description: 'Echo fixture', inputSchema: { type: 'object', properties: { value: { type: 'string' } }, required: ['value'] } }] } :
      { content: [{ type: 'text', text: message.params.arguments.value }] };
    res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify({ jsonrpc: '2.0', id: message.id, result }));
  });
  await new Promise(r => server.listen(0, '127.0.0.1', r));
  t.after(() => { server.closeAllConnections(); server.close(); });
  const config = { id: 'mcp-12345678', revision: 'rev1', enabled: true, name: 'Fixture', url: 'http://127.0.0.1:' + server.address().port + '/mcp' };
  const mcp = createPhoneMcp(packet => {
    packets.push(packet); if (packet.kind !== 'mcp.http') return;
    void (async () => {
      try {
        const response = await fetch(packet.url, { method: packet.method, headers: packet.headers, body: packet.body || undefined });
        mcp.receive({ id: packet.id, kind: 'http.headers', status: response.status, headers: Object.fromEntries(response.headers) });
        const body = Buffer.from(await response.arrayBuffer());
        if (body.length) mcp.receive({ id: packet.id, kind: 'http.chunk', data: body.toString('base64') });
        mcp.receive({ id: packet.id, kind: 'http.end' });
      } catch (error) { mcp.receive({ id: packet.id, kind: 'http.error', error: error.message }); }
    })();
  }, { taskId: 'task', runId: 'run' }, [config]);
  t.after(() => mcp.close());
  assert.equal(packets.length, 0, 'MCP stays disconnected until requested');
  const result = await mcp.discover(); assert.equal(result.servers[0].connected, true, JSON.stringify(result));
  assert.equal(mcp.definitions.length, 1);
  assert.equal(JSON.parse(await mcp.definitions[0].call({ value: 'hello' }, new AbortController().signal)).content[0].text, 'hello');
  assert.ok(requests.some(r => r.method === 'tools/call' && r.params.name === 'echo'));
  assert.ok(packets.every(p => p.serverId === config.id && p.expectedRevision === 'rev1'));
  assert.ok(packets.every(p => p.id.startsWith('run-http-mcp-')));
  assert.ok(!packets.some(p => p.headers?.authorization));
  await mcp.discover(); assert.equal(requests.filter(r => r.method === 'initialize').length, 1);
});
