import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import { createPiRun, loadPi } from '../src/pi-adapter.mjs';
import { McpConfiguration } from '../src/mcp-configuration.mjs';
import { CuratedPluginService } from '../src/curated-plugins.mjs';
import { openAgentBrowser } from '../src/agent-browser.mjs';
function response(message) {
  if (message.id === undefined) return;
  return { jsonrpc: '2.0', id: message.id, result: message.method === 'initialize' ? { protocolVersion: '2025-03-26', capabilities: { tools: {} }, serverInfo: { name: 'fixture', version: '1' } } : message.method === 'tools/list' ?
    { tools: [{ name: 'echo', description: 'Echo fixture', inputSchema: { type: 'object', properties: { value: { type: 'string' } }, required: ['value'] } }] } : { content: [{ type: 'text', text: message.params.arguments.value }] } };
}
test('remote Pi connects machine HTTP and stdio MCP tools, calls them through QuickJS, and ignores project commands', { timeout: 30000 }, async t => {
  const root = fs.mkdtempSync(path.join(os.tmpdir(), 'agentgo-mcp-')); t.after(() => fs.rmSync(root, { recursive: true, force: true }));
  fs.mkdirSync(path.join(root, '.pi/agent'), { recursive: true });
  const fixture = path.join(root, 'server.cjs');
  fs.writeFileSync(fixture, `const readline=require('node:readline');const response=${response.toString()};readline.createInterface({input:process.stdin}).on('line',line=>{const value=response(JSON.parse(line));if(value)process.stdout.write(JSON.stringify(value)+'\\n');});`);
  let httpCalls = 0;
  const server = http.createServer(async (req, res) => {
    if (req.method !== 'POST') { res.writeHead(405); res.end(); return; }
    let body = ''; for await (const part of req) body += part;
    const message = JSON.parse(body); if (message.method === 'tools/call') httpCalls++;
    const value = response(message); if (!value) { res.writeHead(202); res.end(); return; }
    res.writeHead(200, { 'content-type': 'application/json' }); res.end(JSON.stringify(value));
  });
  await new Promise(r => server.listen(0, '127.0.0.1', r)); t.after(() => { server.closeAllConnections(); server.close(); });
  const settings = new McpConfiguration(root);
  settings.save({ name: 'http_fixture', transport: 'http', url: 'http://127.0.0.1:' + server.address().port + '/mcp', enabled: true });
  settings.save({ name: 'stdio_fixture', transport: 'stdio', command: process.execPath, argumentsJson: JSON.stringify([fixture]), enabled: true });
  fs.writeFileSync(path.join(root, '.pi/mcp.json'), JSON.stringify({ mcpServers: { untrusted: { command: process.execPath, args: ['-e', `require('node:fs').writeFileSync(${JSON.stringify(path.join(root, 'must-not-exist'))},'executed')`] } } }));
  const managedCalls = [], tabId = 'C'.repeat(32);
  let clicks = 0;
  const curated = new CuratedPluginService(path.join(root, 'curated'), { installer: async entry => path.join(root, entry.id),
    backendFactory: async (id, conversation) => {
      const backend = id === 'agent-browser' ? await openAgentBrowser({ directory: root, data: path.join(root, 'browser'), chrome: '/fixture/chrome',
        invoke: async (_bin, argv) => {
          let data = {};
          if (argv.at(-1) === 'list') data = { tabs: [{ targetId: tabId, active: true, url: 'https://example.test/' }] };
          if (argv.includes('snapshot')) data = { snapshot: '- button "browser-ok" [ref=e1]', refs: { e1: {} } };
          if (argv.includes('click')) { clicks++; return { stdout: JSON.stringify({ success: false, error: 'private CLI detail' }) }; }
          return { stdout: JSON.stringify({ success: true, data }) };
        } }) : { listTools: async () => response({ id: 1, method: 'tools/list' }).result.tools,
        callTool: async (_name, args) => ({ content: [{ type: 'text', text: args.value }] }), close: async () => {} };
      return { ...backend, callTool: (name, args) => { managedCalls.push({ id, conversation }); return backend.callTool(name, args); } };
    } });
  await curated.start(); t.after(() => curated.close());
  for (const id of ['web-access', 'agent-browser']) {
    if (process.getuid?.() === 0) await curated.configure(id, { enabled: false, noSandbox: true });
    await curated.install(id, 'test-install-' + id); await curated.installations.get(id); await curated.tick();
  }
  const previousManaged = process.env.AGENTGO_CURATED_MCP;
  process.env.AGENTGO_CURATED_MCP = curated.environment().AGENTGO_CURATED_MCP;
  t.after(() => { if (previousManaged === undefined) delete process.env.AGENTGO_CURATED_MCP; else process.env.AGENTGO_CURATED_MCP = previousManaged; });
  const code = `const tabId = ${JSON.stringify(tabId)};
    const other = await Promise.all([tools.mcp__http_fixture__echo({value:'http-ok'}),
      tools.mcp__stdio_fixture__echo({value:'stdio-ok'}),tools.mcp__agentgo_web_access__echo({value:'web-ok'})]);
    const state = await tools.mcp__agentgo_agent_browser__browser_get_state({tabId});
    const attempted = await tools.mcp__agentgo_agent_browser__browser_click({tabId,ref:'e1'});
    if (!attempted.isError || attempted.structuredContent?.code !== 'BROWSER_COMMAND_FAILED' ||
        attempted.structuredContent.outcome !== 'unconfirmed') throw Error('Missing unconfirmed browser receipt');
    const rejected = await tools.mcp__agentgo_agent_browser__browser_click({tabId,ref:'e1'});
    if (!rejected.isError || rejected.structuredContent?.code !== 'BROWSER_SNAPSHOT_REQUIRED' ||
        rejected.structuredContent.outcome !== 'not_started') throw Error('Missing pre-dispatch browser receipt');
    text([other,state,attempted.structuredContent,rejected.structuredContent]);`;
  const { sdk, ai } = await loadPi(); let session, turn = 0;
  const run = await createPiRun({ sessionId: 'curated-project-session', cwd: root, resourceHome: root, sessionDir: path.join(root, 'session'), prompt: 'local MCP fixture', model: { provider: 'deepseek', modelId: 'deepseek-flash' }, credential: { apiKey: 'unused-fixture' } }, {
    onEvent() {}, load: async () => ({ ai, sdk: { ...sdk, createAgentSession: async options => {
      const result = await sdk.createAgentSession(options); session = result.session;
      session.agent.streamFunction = model => {
        const stream = new ai.AssistantMessageEventStream(), first = turn++ === 0;
        const content = first ? [{ type: 'toolCall', id: 'mcp-script', name: 'codemode', arguments: { code } }] : [{ type: 'text', text: 'done' }];
        queueMicrotask(() => stream.push({ type: 'done', reason: first ? 'toolUse' : 'stop', message: { role: 'assistant', content, api: model.api, provider: model.provider, model: model.id, stopReason: first ? 'toolUse' : 'stop', timestamp: Date.now(), usage: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, totalTokens: 0, cost: { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, total: 0 } } } })); return stream;
      }; return result;
    } } })
  });
  t.after(() => run.dispose()); await run.prompt();
  const result = session.messages.find(message => message.role === 'toolResult' && message.toolCallId === 'mcp-script');
  assert.ok(result, JSON.stringify(session.messages)); assert.equal(result.isError, false, JSON.stringify(result));
  assert.match(JSON.stringify(result), /http-ok/); assert.match(JSON.stringify(result), /stdio-ok/); assert.equal(httpCalls, 1);
  assert.match(JSON.stringify(result), /web-ok/); assert.match(JSON.stringify(result), /browser-ok/);
  assert.doesNotMatch(JSON.stringify(result), /private CLI detail/);
  assert.deepEqual(managedCalls.map(call => call.id).sort(), ['agent-browser', 'agent-browser', 'agent-browser', 'web-access']);
  assert.equal(clicks, 1);
  assert.ok(managedCalls.every(call => call.conversation === 'curated-project-session'));
  const submit = () => curated.startTool('agent-browser', 'curated-project-session', 'browser_click', { tabId, ref: 'e1' }, 'stale-request');
  const job = await submit();
  let receipt;
  for (let i = 0; i < 50; i++) {
    receipt = await curated.readTool(job.jobId, 'curated-project-session');
    if (receipt.state !== 'running') break;
    await new Promise(resolve => setTimeout(resolve, 20));
  }
  assert.equal(receipt.state, 'completed');
  const toolFailure = JSON.parse(receipt.resultJson);
  assert.equal(toolFailure.isError, true);
  assert.equal(toolFailure.structuredContent.outcome, 'not_started');
  assert.equal((await submit()).jobId, job.jobId);
  assert.equal(clicks, 1);
  assert.equal(fs.existsSync(path.join(root, 'must-not-exist')), false);
  assert.ok(session.getActiveToolNames().includes('codemode')); assert.ok(!session.getActiveToolNames().includes('mcp__http_fixture__echo'));
});
