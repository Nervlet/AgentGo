import { test } from 'node:test';
import assert from 'node:assert/strict';
import { McpClient } from '@earendil-works/pi-mcp';
import { BuiltinMcpTransport, createBuiltinMcp } from '../src/builtin-mcp.mjs';
import manifest from '../../application/capabilities.json' with { type: 'json' };

test('real Pi MCP client negotiates, pages every App tool, validates and invokes the native service', async () => {
  const calls = [];
  const server = await createBuiltinMcp(async (...args) => { calls.push(args); return '{"projects":[]}'; });
  try {
    assert.equal(server.tools.length, manifest.capabilities.length);
    assert.equal(server.tools.find(tool => tool.name === 'list_projects').annotations.readOnlyHint, true);
    assert.equal(await server.call('durable-42', 'list_projects', {}), '{"projects":[]}');
    assert.deepEqual(calls[0].slice(0, 3), ['durable-42', 'list_projects', {}]);
    await assert.rejects(server.call('bad', 'archive_session', { sessionId: 'global-other', archived: 'yes' }));
    assert.equal(calls.length, 1);
  } finally { await server.close(); }
});

test('local shell is offered only by the supported on-device catalog, with no mount or host arguments', async () => {
  const calls = [];
  const invoke = async (...args) => { calls.push(args); return '{"exitCode":0}'; };
  const unsupported = await createBuiltinMcp(invoke);
  const supported = await createBuiltinMcp(invoke, { localShell: true });
  try {
    assert.equal(unsupported.tools.some(tool => tool.name === 'local_shell'), false);
    await assert.rejects(unsupported.call('hidden', 'local_shell', { command: 'pwd' }));
    const tool = supported.tools.find(tool => tool.name === 'local_shell');
    assert.equal(tool.annotations.readOnlyHint, false);
    assert.deepEqual(Object.keys(tool.inputSchema.properties).sort(), ['command', 'timeoutSeconds']);
    await assert.rejects(supported.call('invalid', 'local_shell', { command: 'pwd', timeoutSeconds: 61 }));
    assert.equal(await supported.call('supported', 'local_shell', { command: 'pwd' }), '{"exitCode":0}');
    assert.deepEqual(calls.map(call => call.slice(0, 3)), [['supported', 'local_shell', { command: 'pwd' }]]);
  } finally { await Promise.all([unsupported.close(), supported.close()]); }
});

test('closing the internal MCP connection cancels waiters and signals accepted native work', async () => {
  let started, signal;
  const ready = new Promise(resolve => { started = resolve; });
  const server = await createBuiltinMcp(async (_id, _name, _args, callSignal) => {
    signal = callSignal; started();
    return new Promise(resolve => callSignal.addEventListener('abort', () => resolve('结果需核对'), { once: true }));
  });
  const pending = assert.rejects(server.call('op', 'list_projects', {}));
  await ready; await server.close(); await pending; assert.equal(signal.aborted, true);
});

test('unsupported methods and malformed cursors fail as protocol errors', async () => {
  const client = new McpClient({ name: 'test', version: '1' });
  await client.connect(new BuiltinMcpTransport(async () => 'unused'));
  try {
    await assert.rejects(client.request('tools/list', { cursor: '../escape' }));
    await assert.rejects(client.request('files/delete', {}));
    await assert.rejects(client.callTool('list_projects', {}), /operation ID/);
  } finally { await client.close(); }
});
